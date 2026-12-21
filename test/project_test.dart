import 'dart:convert';
import 'dart:io';

import 'package:keepflow/core/utils/formatters.dart';
import 'package:keepflow/data/db/app_database.dart';
import 'package:keepflow/data/models/models.dart';
import 'package:keepflow/data/repositories/ledger_repository.dart';
import 'package:keepflow/data/repositories/project_repository.dart';
import 'package:keepflow/services/cloud_sync.dart';
import 'package:keepflow/services/project_pdf.dart';
import 'package:keepflow/services/receipt_pdf.dart';
import 'package:keepflow/state/ledger_controller.dart';
import 'package:keepflow/state/project_controller.dart';
import 'package:keepflow/state/settings_controller.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

final _made = DateTime(2027, 1, 1);
var _n = 0;

Project job({double price = 500000, DateTime? finished}) =>
    Project(accountId: 'a1', clientId: 'p1', price: price, startOn: DateTime(2027, 3, 1), finishedOn: finished, createdAt: _made, updatedAt: _made);

ProjectHeading heading(String name, double planned) =>
    ProjectHeading(id: 'h-$name', accountId: 'a1', name: name, planned: planned, sortOrder: _n++, createdAt: _made, updatedAt: _made);

ProjectCost cost(String? headingId, double amount, DateTime at, {String note = ''}) => ProjectCost(
  id: 'c${_n++}',
  accountId: 'a1',
  headingId: headingId,
  amount: amount,
  occurredAt: at,
  note: note,
  createdBy: 'me',
  createdAt: at,
  updatedAt: at,
);

ProjectReceipt paid(double amount, DateTime at, {String note = ''}) =>
    ProjectReceipt(id: 'r${_n++}-aaaa-4bbb-8ccc-dddddddddddd', accountId: 'a1', amount: amount, occurredAt: at, note: note, createdBy: 'me', createdAt: at, updatedAt: at);

ProjectPriceChange change(double amount, DateTime at, String reason) =>
    ProjectPriceChange(id: 'x${_n++}', accountId: 'a1', amount: amount, reason: reason, occurredAt: at, createdBy: 'me', createdAt: at, updatedAt: at);

final client = Person(id: 'p1', accountId: 'a1', name: 'Bilal Ahmed', phone: '0300 1234567', createdAt: _made, updatedAt: _made);

/// The cloud's REST API: without migration 0019 until [migrated].
class _FakeCloud {
  final Database db;
  bool migrated = false;
  final uploads = <String, List<Map<String, dynamic>>>{};

  _FakeCloud(HttpServer server, this.db) {
    server.listen(_answer);
  }

  Future<void> _answer(HttpRequest req) async {
    final body = await utf8.decoder.bind(req).join();
    final table = req.uri.pathSegments.last;
    final res = req.response..headers.contentType = ContentType.json;
    if (req.uri.pathSegments.contains('rpc') || req.uri.pathSegments.contains('functions')) {
      res.write('[]');
    } else if (table.startsWith('project') && !migrated) {
      res.statusCode = 404;
      res.write(jsonEncode({'code': 'PGRST205', 'message': "Could not find the table 'public.$table'"}));
    } else if (req.method == 'POST') {
      final sent = jsonDecode(body);
      (uploads[table] ??= []).addAll(sent is List ? sent.cast() : [sent as Map<String, dynamic>]);
      res.statusCode = 201;
    } else if (table == 'account_members') {
      res.write(
        jsonEncode([
          for (final m in await db.query('account_members')) {...m, 'updated_at': m['joined_at']},
        ]),
      );
    } else {
      res.write('[]');
    }
    await res.close();
  }
}

class _Cloud extends CloudSync {
  _Cloud(super.ledger, super.settings);

  @override
  bool get available => true;
}

void main() {
  setUp(() => Fmt.currency = 'Rs');

  final march = DateTime(2027, 3, 10), april = DateTime(2027, 4, 10), may = DateTime(2027, 5, 10);
  final materials = heading('Materials', 100000), labour = heading('Labour', 200000), transport = heading('Transport', 0);

  test('agreed 500,000, received 200,000, spent 150,000: 300,000 still to come, profit so far 50,000', () {
    final b = ProjectBook.of(
      project: job(),
      people: [client],
      headings: [materials, labour, transport],
      costs: [cost(materials.id, 90000, march), cost(labour.id, 60000, april)],
      receipts: [paid(150000, march), paid(50000, april)],
    );
    expect((b.agreed, b.received, b.toCome, b.spent, b.profit), (500000.0, 200000.0, 300000.0, 150000.0, 50000.0));
    expect(b.budget, 300000);
    expect(b.expectedProfit, 200000, reason: 'the agreed price less the budget');
    expect(b.clientName, 'Bilal Ahmed');

    final none = ProjectBook.of(project: job(), headings: [transport], receipts: [paid(600000, march)]);
    expect(none.expectedProfit, isNull, reason: 'no budget, nothing to expect');
    expect(none.toCome, -100000, reason: 'paid more than agreed');

    final cents = ProjectBook.of(project: job(price: 0.3), receipts: [paid(0.1, march), paid(0.2, march)]);
    expect(cents.toCome, 0, reason: 'added up in whole cents');
  });

  test('a heading planned at 100,000 with 110,000 spent shows as over by 10,000', () {
    final b = ProjectBook.of(
      project: job(),
      headings: [materials, labour, transport],
      costs: [
        cost(materials.id, 60000, march),
        cost(materials.id, 50000, april),
        cost(labour.id, 150000, april),
        cost(transport.id, 8000, april),
        cost('gone', 2000, may),
        cost(null, 1000, may),
      ],
    );
    final [m, l, t, none] = b.byHeading;
    expect((m.name, m.spent, m.over, m.overBy, m.costs), ('Materials', 110000.0, true, 10000.0, 2));
    expect((l.spent, l.over, l.left, l.used), (150000.0, false, 50000.0, 0.75));
    expect((t.budgeted, t.over), (false, false), reason: 'no amount planned is no budget to go over');
    expect((none.name, none.spent, none.costs), ('No heading', 3000.0, 2), reason: 'a deleted heading still counts');
    expect([for (final h in b.overHeadings) h.name], ['Materials']);
    expect(b.spent, 271000, reason: 'every cost counts in the total');
    expect(b.overBudget, 0, reason: '271,000 of a 300,000 budget');
    expect([for (final l in b.lines(heading: materials.id)) l.amount], [50000, 60000], reason: 'newest first');
    expect(b.lines(heading: '').length, 2);
  });

  test('raising the agreed price changes still to come and expected profit, and is listed with its reason', () {
    final before = ProjectBook.of(project: job(), headings: [materials, labour], receipts: [paid(200000, march)]);
    final raise = change(50000, april, 'Extra room');
    final after = ProjectBook.of(
      project: job(),
      headings: [materials, labour],
      receipts: [paid(200000, march)],
      changes: [change(-10000, may, 'No paint'), raise],
    );
    expect((before.toCome, before.expectedProfit), (300000.0, 200000.0));
    expect((after.agreed, after.toCome, after.expectedProfit), (540000.0, 340000.0, 240000.0));
    expect([for (final (c, price) in after.priceSteps) (c.reason, c.amount, price)], [
      ('Extra room', 50000.0, 550000.0),
      ('No paint', -10000.0, 540000.0),
    ]);
    expect(after.agreedAt(march), 500000);
    expect(after.agreedAt(april), 550000);
    final history = after.lines();
    expect([for (final l in history) (l.kind, l.note, l.amount)], [
      (ProjectLineKind.price, 'No paint', -10000.0),
      (ProjectLineKind.price, 'Extra room', 50000.0),
      (ProjectLineKind.receipt, '', 200000.0),
    ]);
    expect(history.first.priceAfter, 540000);
    expect(after.lines(kind: ProjectLineKind.receipt).single.amount, 200000);
  });

  test('the client statement shows the price, each payment and the balance due, and a payment has a receipt', () async {
    final first = paid(150000, march, note: 'Advance');
    final second = paid(50000, may);
    final b = ProjectBook.of(
      project: job(),
      people: [client],
      headings: [materials],
      costs: [cost(materials.id, 110000, april)],
      changes: [change(50000, april, 'Extra room')],
      receipts: [first, second],
    );
    final s = projectStatement(b, name: 'House on Mall Road', issuer: 'Raza Builders', date: may);
    expect(s.due, 350000);
    expect(s.text, contains('To Bilal Ahmed'));
    expect(s.text, contains('Price agreed: ${Fmt.money(500000)}'));
    expect(s.text, contains('10 Apr 2027, Extra room: +${Fmt.money(50000)}'));
    expect(s.text, contains('Price now: ${Fmt.money(550000)}'));
    expect(s.text, contains('10 Mar 2027, Advance: ${Fmt.money(150000)}'));
    expect(s.text, contains('10 May 2027: ${Fmt.money(50000)}'));
    expect(s.text, contains('Total received: ${Fmt.money(200000)}'));
    expect(s.text, contains('Balance due: ${Fmt.money(350000)}'));
    expect(s.text, isNot(contains('110')), reason: 'costs are not for the client');

    final r1 = projectReceipt(b, first.id, name: 'House on Mall Road', issuer: 'Raza Builders')!;
    expect(r1.lines, [('Agreed price', 500000.0)]);
    expect((r1.amount, r1.outstanding), (150000.0, 350000.0));
    final r2 = projectReceipt(b, second.id, name: 'House on Mall Road', issuer: 'Raza Builders')!;
    expect(r2.lines, [('Agreed price', 550000.0), ('Received before', 150000.0)]);
    expect(r2.outstanding, 350000);
    expect(r2.text, contains('Balance due: ${Fmt.money(350000)}'));

    for (final pdf in [
      await ProjectPdf.statement(s),
      await ProjectPdf.summary(b, name: 'House on Mall Road', issuer: 'Raza Builders'),
      await ReceiptPdf.build(r2),
    ]) {
      expect(String.fromCharCodes(pdf.take(5)), '%PDF-');
    }
    final long = ProjectBook.of(project: job(), receipts: [for (var i = 0; i < 120; i++) paid(1000, march.add(Duration(days: i)))]);
    final pages = await ProjectPdf.statement(projectStatement(long, name: 'Long job', issuer: 'Raza Builders'));
    final count = RegExp(r'/Count (\d+)').firstMatch(latin1.decode(pages))?.group(1);
    expect(int.parse(count ?? '0'), greaterThan(1), reason: 'a long list runs onto more pages');
  });

  group('on the device', () {
    TestWidgetsFlutterBinding.ensureInitialized();
    HttpOverrides.global = null;
    sqfliteFfiInit();

    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    late Directory dir;
    late LedgerRepository repo;
    late LedgerController ledger;
    late ProjectController project;

    setUp(() async {
      dir = await Directory.systemTemp.createTemp('cash_flow_project');
      SharedPreferences.setMockInitialValues({});
      final settings = SettingsController(await SharedPreferences.getInstance());
      final db = await AppDatabase.openWith(databaseFactoryFfi, '${dir.path}/cash_flow.db');
      repo = LedgerRepository(db, Actor(settings.userId, 'Ali'));
      ledger = LedgerController(repo, settings);
      await ledger.load();
      await ledger.selectAccount(await ledger.createAccount('House on Mall Road', type: AccountType.project));
      project = ProjectController(ledger);
      await project.load();
    });

    tearDown(() async {
      project.dispose();
      await repo.db.close();
      await dir.delete(recursive: true);
    });

    Future<void> setUpJob() => project.save(
      newClient: (name: 'Bilal Ahmed', phone: '0300 1234567'),
      price: 500000,
      startOn: today,
      budget: [
        for (final h in project.startingBudget) (id: h.id, name: h.name, planned: h.name == 'Materials' ? 100000.0 : 0.0),
      ],
    );

    test('set up, costs, payments and price changes; a finished project refuses new entries until reopened', () async {
      expect(project.canWrite, false, reason: 'not set up yet');
      await setUpJob();
      expect(project.canWrite, true);
      expect([for (final h in project.book.headings) h.name], ['Materials', 'Labour', 'Transport', 'Other']);
      expect(project.book.client?.phone, '0300 1234567');
      final m = project.book.headings.first;

      final c = await project.addCost(headingId: m.id, amount: 110000, at: today, note: 'Cement 50 bags');
      await project.receive(amount: 200000, at: today, note: 'Advance');
      await project.changePrice(amount: 50000, reason: 'Extra room', at: today);
      expect((project.book.toCome, project.book.profit), (350000.0, 90000.0));
      expect(project.book.headingState(m.id)!.overBy, 10000);
      expect(await project.costNotes(), ['Cement 50 bags']);

      await project.updateCost(c.copyWith(amount: 90000));
      expect(project.book.headingState(m.id)!.over, false);
      await project.finish(today);
      expect((project.book.finished, project.canWrite), (true, false));
      await expectLater(project.addCost(headingId: m.id, amount: 5000, at: today), throwsA(isA<ProjectFinished>()));
      await expectLater(project.receive(amount: 5000, at: today), throwsA(isA<ProjectFinished>()));
      await expectLater(project.changePrice(amount: 5000, reason: 'More', at: today), throwsA(isA<ProjectFinished>()));
      await expectLater(project.deleteCost(c), throwsA(isA<ProjectFinished>()));
      expect((project.book.spent, project.book.received, project.book.profit), (90000.0, 200000.0, 110000.0));

      await project.reopen();
      await project.receive(amount: 5000, at: today);
      expect(project.book.received, 205000);
      await project.deleteCost(c);
      expect(project.book.spent, 0);
      await project.updateCost(c.copyWith(amount: 1000));
      expect(project.book.spent, 0, reason: 'a deleted cost stays deleted');
      await expectLater(project.changePrice(amount: 0.001, reason: 'Nothing', at: today), throwsArgumentError);
      final loose = await project.addCost(amount: 700, at: today);
      await project.updateCost(loose.copyWith(headingId: m.id).copyWith(noHeading: true, note: 'Tea'));
      expect(project.book.costs.single.headingId, isNull);
      await project.deleteCost(project.book.costs.single);

      final permits = await project.addHeading('Permits');
      expect(project.book.headings.last.id, permits.id);
      final kept = [for (final h in project.book.headings) if (h.name != 'Transport') (id: h.id, name: h.name, planned: h.planned)];
      await project.save(
        clientId: project.book.project!.clientId,
        price: 520000,
        startOn: today,
        budget: [for (final h in kept) h.name == 'Labour' ? (id: h.id, name: 'Workers', planned: 80000.0) : h],
        removed: [project.book.headings.firstWhere((h) => h.name == 'Transport').id],
      );
      expect([for (final h in project.book.headings) (h.name, h.planned)], [
        ('Materials', 100000.0),
        ('Workers', 80000.0),
        ('Other', 0.0),
        ('Permits', 0.0),
      ]);
      expect(project.book.agreed, 570000, reason: 'the first price corrected, the change kept');
    });

    test('the starting headings have the same ids on every device', () async {
      await setUpJob();
      final other = ProjectRepository(repo);
      expect(
        [for (final h in project.book.headings) h.id],
        [for (final (code, _) in ProjectHeading.starting) ProjectRepository.headingId(project.accountId, code)],
      );
      // A second device setting it up offline writes the same rows again.
      await other.save(accountId: project.accountId, price: 500000, startOn: today, budget: project.startingBudget);
      expect((await other.headings(project.accountId)).length, 4);
    });

    test('a database from before Project upgrades with nothing changed, and old backups restore', () async {
      final home = (await repo.accounts()).firstWhere((a) => a.name == 'Personal');
      await repo.addEntry(accountId: home.id, type: EntryType.cashOut, amount: 120, note: 'Milk', occurredAt: today);
      final before = await repo.dump();
      // Back to version 12: without this phase's tables.
      for (final t in [...AppDatabase.projectTables, ...AppDatabase.invoiceTables, ...AppDatabase.groceryTables, ...AppDatabase.bookingTables, ...AppDatabase.clinicTables]) {
        before.remove(t);
        await repo.db.execute('DROP TABLE $t');
      }
      await repo.db.delete('sync_outbox');
      await repo.db.setVersion(12);
      await repo.db.close();

      final db = await AppDatabase.openWith(databaseFactoryFfi, '${dir.path}/cash_flow.db');
      repo = LedgerRepository(db, repo.actor);
      expect(await db.getVersion(), AppDatabase.version);
      expect((await repo.entries(accountId: home.id)).single.note, 'Milk');
      for (final t in [...AppDatabase.projectTables, ...AppDatabase.invoiceTables, ...AppDatabase.groceryTables, ...AppDatabase.bookingTables, ...AppDatabase.clinicTables]) {
        expect(await db.query(t), isEmpty);
      }
      expect(await db.query('sync_outbox'), isEmpty, reason: 'nothing new to upload for old data');

      await ProjectRepository(repo).save(accountId: home.id, price: 1000, startOn: today);
      expect([for (final r in await db.query('sync_outbox')) r['tbl']], ['projects']);
      await repo.restore(before);
      expect(await db.query('projects'), isEmpty);
      expect((await repo.entries(accountId: home.id)).single.amount, 120);
    });

    test('sync: a project waits for migration 0019, then the job, costs and payments upload', () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      final cloud = _FakeCloud(server, repo.db);
      await Supabase.initialize(
        url: 'http://127.0.0.1:${server.port}',
        publishableKey: 'test',
        authOptions: const FlutterAuthClientOptions(localStorage: EmptyLocalStorage(), detectSessionInUri: false),
      );
      await Supabase.instance.client.auth.recoverSession(
        jsonEncode({
          'access_token': 'test',
          'token_type': 'bearer',
          'user': {
            'id': '00000000-0000-4000-8000-000000000010',
            'aud': 'authenticated',
            'app_metadata': <String, Object>{},
            'user_metadata': <String, Object>{},
            'created_at': '2026-12-01T00:00:00Z',
          },
        }),
      );

      await setUpJob();
      await project.addCost(headingId: project.book.headings.first.id, amount: 110000, at: today);
      await project.receive(amount: 200000, at: today);
      await project.changePrice(amount: 50000, reason: 'Extra room', at: today);
      final sync = _Cloud(ledger, ledger.settings);
      await sync.start();
      expect(sync.status, SyncState.synced);
      expect(sync.error, isNull);
      expect(cloud.uploads['projects'], isNull);
      expect(cloud.uploads['people']!.single['name'], 'Bilal Ahmed');

      cloud.migrated = true;
      sync.didChangeAppLifecycleState(AppLifecycleState.resumed);
      await sync.sync();
      expect(sync.status, SyncState.synced);
      expect(sync.error, isNull);
      final job = cloud.uploads['projects']!.single;
      expect((job['id'], job['price'], job['start_on']), (project.accountId, 500000, dayCode(today)));
      expect(cloud.uploads['project_headings']!.length, 4);
      expect(cloud.uploads['project_costs']!.single['created_by'], '00000000-0000-4000-8000-000000000010');
      expect(cloud.uploads['project_receipts']!.single['amount'], 200000);
      expect(cloud.uploads['project_price_changes']!.single['reason'], 'Extra room');
      expect(await repo.db.query('sync_outbox'), isEmpty);
      sync.dispose();
    });
  });
}
