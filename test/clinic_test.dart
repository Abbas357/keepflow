import 'dart:convert';
import 'dart:io';

import 'package:keepflow/core/utils/formatters.dart';
import 'package:keepflow/data/db/app_database.dart';
import 'package:keepflow/data/models/models.dart';
import 'package:keepflow/data/repositories/clinic_repository.dart';
import 'package:keepflow/data/repositories/ledger_repository.dart';
import 'package:keepflow/services/cloud_sync.dart';
import 'package:keepflow/state/clinic_controller.dart';
import 'package:keepflow/state/ledger_controller.dart';
import 'package:keepflow/state/settings_controller.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

var _n = 0;
final _made = DateTime(2027, 1, 1);

final _ali = Person(id: 'p1', accountId: 'a1', name: 'Ali Raza', phone: '0300 1234567', createdAt: _made, updatedAt: _made);
final _sara = Person(id: 'p2', accountId: 'a1', name: 'Sara Ahmed', createdAt: _made, updatedAt: _made);

ClinicDoctor doctor(String id, String name, ShareKind kind, double value) =>
    ClinicDoctor(id: id, accountId: 'a1', name: name, shareKind: kind, shareValue: value, createdAt: _made, updatedAt: _made);

final _ayesha = doctor('d1', 'Dr Ayesha', ShareKind.percent, 40);
final _bilal = doctor('d2', 'Dr Bilal', ShareKind.fixed, 300);
final _owner = doctor('d3', 'Me', ShareKind.none, 0);

ClinicService service(String id, String name, double fee, {bool share = true, ServiceKind kind = ServiceKind.other}) =>
    ClinicService(id: id, accountId: 'a1', name: name, fee: fee, shareApplies: share, kind: kind, createdAt: _made, updatedAt: _made);

final _consult = service('s1', 'Consultation', 1000, kind: ServiceKind.consultation);
final _followUp = service('s2', 'Follow up', 500, kind: ServiceKind.followUp);
final _test = service('s3', 'Test', 800, share: false);

ClinicVisit visit(String id, ClinicDoctor d, DateTime at, {String person = 'p1', double discount = 0, bool free = false, DateTime? made}) =>
    ClinicVisit(
      id: id,
      accountId: 'a1',
      personId: person,
      doctorId: d.id,
      occurredAt: at,
      discount: discount,
      free: free,
      shareKind: d.shareKind,
      shareValue: d.shareValue,
      createdBy: 'me',
      createdAt: made ?? at,
      updatedAt: made ?? at,
    );

VisitLine line(String visit, ClinicService s, {double? fee}) => VisitLine(
  id: 'l${_n++}',
  accountId: 'a1',
  visitId: visit,
  serviceId: s.id,
  name: s.name,
  fee: fee ?? s.fee,
  shareApplies: s.shareApplies,
  sortOrder: _n,
  createdAt: _made,
  updatedAt: _made,
);

ClinicPayment pay(String visit, double amount, DateTime at, {PayMethod method = PayMethod.cash}) => ClinicPayment(
  id: 'x${_n++}',
  accountId: 'a1',
  visitId: visit,
  receiptId: 'r${_n++}',
  amount: amount,
  occurredAt: at,
  method: method,
  createdBy: 'me',
  createdAt: at,
  updatedAt: at,
);

ClinicCost cost(String what, double amount, DateTime at, {bool fromCash = true}) => ClinicCost(
  id: 'c${_n++}',
  accountId: 'a1',
  what: what,
  amount: amount,
  occurredAt: at,
  fromCash: fromCash,
  createdBy: 'me',
  createdAt: at,
  updatedAt: at,
);

ClinicPayout payout(ClinicDoctor d, double amount, DateTime at, {bool fromCash = true}) => ClinicPayout(
  id: 'o${_n++}',
  accountId: 'a1',
  doctorId: d.id,
  amount: amount,
  occurredAt: at,
  fromCash: fromCash,
  createdBy: 'me',
  createdAt: at,
  updatedAt: at,
);

/// The cloud's REST API: without migration 0023 until [migrated].
class _FakeCloud {
  final Database db;
  bool migrated = false;
  final uploads = <String, List<Map<String, dynamic>>>{};
  final theirs = <String, List<Map<String, dynamic>>>{};

  _FakeCloud(HttpServer server, this.db) {
    server.listen(_answer);
  }

  Future<void> _answer(HttpRequest req) async {
    final body = await utf8.decoder.bind(req).join();
    final table = req.uri.pathSegments.last;
    final res = req.response..headers.contentType = ContentType.json;
    if (req.uri.pathSegments.contains('rpc') || req.uri.pathSegments.contains('functions')) {
      res.write('[]');
    } else if (table.startsWith('clinic') && !migrated) {
      res.statusCode = 404;
      res.write(jsonEncode({'code': 'PGRST205', 'message': "Could not find the table 'public.$table'"}));
    } else if (req.method == 'POST') {
      final sent = jsonDecode(body);
      (uploads[table] ??= []).addAll(sent is List ? sent.cast() : [sent as Map<String, dynamic>]);
      res.statusCode = 201;
    } else if (table == 'account_members') {
      res.write(jsonEncode([for (final m in await db.query('account_members')) {...m, 'updated_at': m['joined_at']}]));
    } else {
      res.write(jsonEncode(theirs.remove(table) ?? const []));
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

  final now = DateTime(2027, 1, 20, 18);
  DateTime jan(int day, [int hour = 9, int minute = 0]) => DateTime(2027, 1, day, hour, minute);

  ClinicBook book(
    List<ClinicVisit> visits, {
    List<VisitLine> lines = const [],
    List<ClinicPayment> payments = const [],
    List<ClinicCost> costs = const [],
    List<ClinicPayout> payouts = const [],
    int followUpDays = 7,
  }) => ClinicBook.of(
    details: ClinicDetails(accountId: 'a1', name: 'City Clinic', followUpDays: followUpDays, createdAt: _made),
    doctors: [_ayesha, _bilal, _owner],
    services: [_consult, _followUp, _test],
    visits: visits,
    lines: lines,
    payments: payments,
    costs: costs,
    payouts: payouts,
    people: [_ali, _sara],
    now: now,
  );

  test('12 visits at 1,000 with a 40% share earn the doctor 4,800; 3,000 paid to them leaves 1,800 owed', () {
    final visits = [for (var i = 0; i < 12; i++) visit('v$i', _ayesha, jan(2 + i % 6, 9 + i ~/ 6))];
    final b = book(visits, lines: [for (final v in visits) line(v.id, _consult)], payouts: [payout(_ayesha, 3000, jan(15))]);
    final s = b.shareOf(_ayesha, DateTime(2027, 1), DateTime(2027, 2));
    expect((s.patients, s.charged, s.share, s.paidInPeriod, s.owed), (12, 12000.0, 4800.0, 3000.0, 1800.0));
    expect(b.shareOf(_ayesha, DateTime(2027, 2), DateTime(2027, 3)).owed, 1800, reason: 'what is owed to them carries on');
  });

  test('consultation 1,000 and a test 800 less 300, with 1,000 paid: 1,500 charged, 500 owed; the share is on the consultation after its part of the discount', () {
    final b = book([visit('v1', _ayesha, jan(5), discount: 300)], lines: [line('v1', _consult), line('v1', _test)], payments: [pay('v1', 1000, jan(5))]);
    final v = b.visit('v1')!;
    expect((v.fees, v.discount, v.charged, v.paid, v.owed, v.payText), (1800.0, 300.0, 1500.0, 1000.0, 500.0, 'Part paid'));
    // 300 is spread by fees: 166.67 comes off the consultation, so 40% of 833.33.
    expect(v.share, 333.33);
    expect(b.owedTotal, 500);
    expect(b.dues.single.person.name, 'Ali Raza');
  });

  test('a fixed share is paid per patient but never more than the patient was charged; no share for the owner', () {
    final b = book(
      [
        visit('v1', _bilal, jan(5)),
        visit('v2', _bilal, jan(5, 10), discount: 900),
        visit('v3', _bilal, jan(5, 11), free: true),
        visit('v4', _owner, jan(5, 12)),
      ],
      lines: [line('v1', _consult), line('v2', _consult), line('v3', _consult), line('v4', _consult)],
    );
    expect([for (final id in ['v1', 'v2', 'v3', 'v4']) b.visit(id)!.share], [300.0, 100.0, 0.0, 0.0]);
    final s = b.shareOf(_bilal, DateTime(2027, 1), DateTime(2027, 2));
    expect((s.patients, s.charged, s.share), (3, 1100.0, 400.0));
    expect(shareText(_ayesha.rule), '40% of what is charged');
    expect(() => shareCents((kind: ShareKind.percent, value: 40), 0), returnsNormally);
  });

  test('tokens start at 1 each day for each doctor, in the order patients came, whichever was typed in first', () {
    final b = book([
      visit('a1', _ayesha, jan(5, 9)),
      visit('b1', _bilal, jan(5, 9, 5)),
      visit('a3', _ayesha, jan(5, 11), made: jan(5, 8)),
      // Taken offline on another phone and synced later: still token 2.
      visit('a2', _ayesha, jan(5, 10), made: jan(5, 23)),
      visit('b2', _bilal, jan(5, 12)),
      visit('n1', _ayesha, jan(6, 9)),
    ]);
    expect([for (final id in ['a1', 'a2', 'a3', 'b1', 'b2', 'n1']) b.visit(id)!.token], [1, 2, 3, 1, 2, 1]);
    expect([for (final v in b.onDay(jan(5), doctorId: 'd1')) v.tokenText], ['Token 1', 'Token 2', 'Token 3']);
    expect(b.day(jan(5)).byDoctor.map((d) => (d.name, d.patients)), [('Dr Ayesha', 3), ('Dr Bilal', 2)]);
  });

  test('a free visit counts as a patient, adds nothing charged and earns no share', () {
    final b = book([visit('v1', _ayesha, jan(5), free: true), visit('v2', _ayesha, jan(5, 10))], lines: [line('v1', _consult), line('v2', _consult)]);
    final d = b.day(jan(5));
    expect((d.patients, d.charged, d.discounts, d.owed), (2, 1000.0, 1000.0, 1000.0));
    final v = b.visit('v1')!;
    expect((v.charged, v.share, v.payText, v.owing), (0.0, 0.0, 'Free', false));
  });

  test('9,000 collected in cash with 1,200 of costs paid from it closes the day at 7,800; a card payment and a bank cost stay out of the drawer', () {
    final b = book(
      [visit('v1', _ayesha, jan(5)), visit('v2', _ayesha, jan(5, 10), person: 'p2'), visit('v3', _owner, jan(5, 11))],
      lines: [line('v1', _consult, fee: 5000), line('v2', _consult, fee: 4000), line('v3', _consult, fee: 2000)],
      payments: [pay('v1', 5000, jan(5)), pay('v2', 4000, jan(5, 10)), pay('v3', 2000, jan(5, 11), method: PayMethod.card)],
      costs: [cost('Staff lunch', 700, jan(5, 13)), cost('Supplies', 500, jan(5, 14)), cost('Rent', 30000, jan(5, 15), fromCash: false)],
    );
    final d = b.day(jan(5));
    expect(d.byMethod, {PayMethod.cash: 9000.0, PayMethod.card: 2000.0});
    expect((d.collected, d.cashIn, d.cashCosts, d.drawer), (11000.0, 9000.0, 1200.0, 7800.0));
    final paid = book(b.visits.map((v) => v.visit).toList(), payouts: [payout(_ayesha, 1000, jan(5, 16))]).day(jan(5));
    expect(paid.cashPayouts, 1000, reason: 'a doctor paid from the cash comes off the drawer too');
  });

  test('the follow up fee is offered when last seen within the follow up days; patients who owe pay the oldest visit first', () {
    final b = book(
      [visit('v1', _ayesha, jan(2)), visit('v2', _ayesha, jan(9)), visit('v3', _ayesha, jan(12), person: 'p2')],
      lines: [line('v1', _consult), line('v2', _followUp), line('v3', _consult)],
      payments: [pay('v1', 400, jan(2))],
    );
    expect(b.followUp('p1', jan(9)), true, reason: '7 days after');
    expect(b.followUp('p1', jan(17)), false, reason: '8 days after the last visit');
    expect(b.followUp('p1', jan(9), except: 'v2'), true);
    expect(b.followUp('p2', jan(12)), false, reason: 'a first visit');
    expect(book(b.visits.map((v) => v.visit).toList(), followUpDays: 0).followUp('p1', jan(9)), false);

    expect([for (final d in b.dues) (d.person.name, d.owed, d.since)], [('Ali Raza', 1100.0, DateTime(2027, 1, 2)), ('Sara Ahmed', 1000.0, DateTime(2027, 1, 12))]);
    expect([for (final (v, amount) in b.allocate('p1', 800)) (v.id, amount)], [('v1', 600.0), ('v2', 200.0)]);
    expect(() => b.allocate('p1', 1200), throwsArgumentError);
    expect(() => b.allocate('p1', 0), throwsArgumentError);
  });

  test('the visit receipt shows the token, the services, the discount, paid and owed', () {
    final b = book([visit('v1', _ayesha, jan(5), discount: 300)], lines: [line('v1', _consult), line('v1', _test)], payments: [pay('v1', 1000, jan(5))]);
    final r = visitReceipt(b.visit('v1')!, issuer: 'City Clinic');
    expect((r.title, r.number, r.payer, r.amount, r.outstanding), ('Visit receipt', 'Token 1', 'Ali Raza', 1000.0, 500.0));
    expect([for (final l in r.lines) (l.$1, l.$2)], [('Consultation', 1000.0), ('Test', 800.0), ('Discount', -300.0)]);
  });

  group('on the device', () {
    TestWidgetsFlutterBinding.ensureInitialized();
    HttpOverrides.global = null;
    sqfliteFfiInit();

    final today = DateTime.now();
    final day = DateTime(today.year, today.month, today.day);
    late Directory dir;
    late LedgerRepository repo;
    late LedgerController ledger;
    late ClinicController c;
    late ClinicDoctor ayesha;
    late ClinicService consult, labTest;

    setUp(() async {
      dir = await Directory.systemTemp.createTemp('cash_flow_clinic');
      SharedPreferences.setMockInitialValues({});
      final settings = SettingsController(await SharedPreferences.getInstance());
      final db = await AppDatabase.openWith(databaseFactoryFfi, '${dir.path}/cash_flow.db');
      repo = LedgerRepository(db, Actor(settings.userId, 'Ali'));
      ledger = LedgerController(repo, settings);
      await ledger.load();
      await ledger.selectAccount(await ledger.createAccount('City Clinic', type: AccountType.clinic));
      c = ClinicController(ledger);
      await c.load();
      await c.setUp(
        ClinicDetails(accountId: ledger.current!.id, address: 'Main Road'),
        [(name: 'Dr Ayesha', kind: ShareKind.percent, value: 40)],
        [
          (name: 'Consultation', fee: 1000, shareApplies: true, kind: ServiceKind.consultation),
          (name: 'Test', fee: 800, shareApplies: false, kind: ServiceKind.other),
        ],
      );
      ayesha = c.book.doctors.single;
      consult = c.book.consultation!;
      labTest = c.book.services.firstWhere((s) => s.name == 'Test');
    });

    tearDown(() async {
      c.dispose();
      await repo.db.close();
      await dir.delete(recursive: true);
    });

    ServiceDraft of(ClinicService s, {double? fee}) => (serviceId: s.id, name: s.name, fee: fee ?? s.fee, shareApplies: s.shareApplies);

    test('a visit with part paid and a Cash In line; a later payment takes the oldest first; what is paid cannot be edited away', () async {
      final home = ledger.accounts.firstWhere((a) => a.name == 'Personal');
      final first = await c.saveVisit(
        newPerson: (name: 'Ali Raza', phone: '0300 1234567', email: ''),
        doctorId: ayesha.id,
        at: dayAfter(day, -2),
        age: 34,
        lines: [of(consult), of(labTest)],
        discount: 300,
        reason: 'Staff family',
        paidNow: 1000,
        cashBook: home,
      );
      var v = c.visit(first.id)!;
      expect((v.charged, v.paid, v.owed, v.token, v.visit.rule.kind), (1500.0, 1000.0, 500.0, 1, ShareKind.percent));
      final line = (await repo.entries(accountId: home.id)).single;
      expect((line.amount, line.type, line.note), (1000.0, EntryType.cashIn, 'Clinic: Ali Raza, Dr Ayesha'));
      await expectLater(
        c.saveVisit(personId: first.personId, doctorId: ayesha.id, at: day, lines: [of(consult)], paidNow: 1500),
        throwsArgumentError,
      );

      final second = await c.saveVisit(personId: first.personId, doctorId: ayesha.id, at: day, lines: [of(consult)]);
      expect(c.book.dueOf(first.personId)!.owed, 1500);
      final receipt = await c.receive(personId: first.personId, amount: 700, at: day, cashBook: home);
      expect((c.visit(first.id)!.owed, c.visit(second.id)!.owed), (0.0, 800.0));
      expect(c.book.receipt(receipt)!.rows.map((r) => r.$2.amount), [500.0, 200.0]);
      expect((await repo.entries(accountId: home.id)).length, 2);
      await c.deleteReceipt(receipt);
      expect((await repo.entries(accountId: home.id)).length, 1, reason: 'taking a payment back takes its Cash In line too');
      expect(c.visit(first.id)!.owed, 500);

      await expectLater(
        c.saveVisit(id: first.id, personId: first.personId, doctorId: ayesha.id, at: first.occurredAt, lines: [of(consult, fee: 600)]),
        throwsA(isA<ClinicLocked>()),
      );
      await expectLater(c.deleteVisit(c.visit(first.id)!), throwsA(isA<ClinicLocked>()));
      await c.saveVisit(id: first.id, personId: first.personId, doctorId: ayesha.id, at: first.occurredAt, lines: [of(consult)], age: 34);
      v = c.visit(first.id)!;
      expect((v.charged, v.owed, v.lines.length), (1000.0, 0.0, 1));

      await c.setSeen(c.visit(second.id)!, seen: true);
      expect(c.visit(second.id)!.status, VisitStatus.seen);
      await c.saveDoctor(id: ayesha.id, name: 'Dr Ayesha', kind: ShareKind.percent, value: 50);
      expect(c.visit(second.id)!.share, 400, reason: 'a visit keeps the share it was taken with');
      await expectLater(c.saveDoctor(name: 'Dr Zed', kind: ShareKind.percent, value: 120), throwsArgumentError);

      await c.payDoctor(doctorId: ayesha.id, amount: 500, at: day);
      expect(c.book.shareOf(c.book.doctor(ayesha.id)!, day, dayAfter(day, 1)).owed, 300);
      await expectLater(c.deleteDoctor(c.book.doctor(ayesha.id)!), throwsA(isA<ClinicLocked>()));
      await c.addCost(what: 'Supplies', amount: 200, at: day);
      expect(c.book.day(day).drawer, 0 - 200 - 500, reason: 'nothing came in as cash today, 200 and 500 went out');
      expect(await c.costNames(), ['Supplies']);
    });

    test('I am reminded on the morning of a next visit date, and not once the patient has come', () async {
      final v = await c.saveVisit(
        newPerson: (name: 'Sara Ahmed', phone: '', email: ''),
        doctorId: ayesha.id,
        at: dayAfter(day, -7),
        lines: [of(consult)],
        paidNow: 1000,
        nextOn: dayAfter(day, 3),
      );
      final due = (await clinicDue(repo)).single;
      expect((due.key, due.due, due.nudge, due.say(0)), ('clinic:next:${v.id}', dayAfter(day, 3), true, 'Due back today: Sara Ahmed, to see Dr Ayesha'));
      expect(c.book.dueBack(dayAfter(day, 3)).single.id, v.id);
      expect(nextVisitText(c.visit(v.id)!, c.issuer), contains(Fmt.day(dayAfter(day, 3))));

      await c.saveVisit(personId: v.personId, doctorId: ayesha.id, at: day, lines: [of(consult)], paidNow: 1000);
      expect(await clinicDue(repo), isEmpty);
      expect(c.book.dueBack(dayAfter(day, 3)), isEmpty);
    });

    test('a database from before Clinic upgrades with nothing changed, and old backups restore', () async {
      final home = (await repo.accounts()).firstWhere((a) => a.name == 'Personal');
      await repo.addEntry(accountId: home.id, type: EntryType.cashOut, amount: 120, note: 'Milk', occurredAt: day);
      final before = await repo.dump();
      // Back to version 16: without this phase's tables.
      for (final t in AppDatabase.clinicTables) {
        before.remove(t);
        await repo.db.execute('DROP TABLE $t');
      }
      await repo.db.delete('sync_outbox');
      await repo.db.setVersion(16);
      await repo.db.close();

      final db = await AppDatabase.openWith(databaseFactoryFfi, '${dir.path}/cash_flow.db');
      repo = LedgerRepository(db, repo.actor);
      expect(await db.getVersion(), AppDatabase.version);
      expect((await repo.entries(accountId: home.id)).single.note, 'Milk');
      for (final t in AppDatabase.clinicTables) {
        expect(await db.query(t), isEmpty);
      }
      expect(await db.query('sync_outbox'), isEmpty, reason: 'nothing new to upload for old data');

      await ClinicRepository(repo).saveService(accountId: home.id, name: 'Dressing', fee: 300);
      expect([for (final r in await db.query('sync_outbox')) r['tbl']], ['clinic_services']);
      await repo.restore(before);
      expect(await db.query('clinic_services'), isEmpty);
      expect((await repo.entries(accountId: home.id)).single.amount, 120);
    });

    test('sync: the clinic waits for migration 0023, then uploads; a visit taken offline on another phone takes its place in the tokens', () async {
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

      final mine = await c.saveVisit(
        newPerson: (name: 'Ali Raza', phone: '0300 1234567', email: ''),
        doctorId: ayesha.id,
        at: DateTime(day.year, day.month, day.day, 10),
        lines: [of(consult)],
        paidNow: 600,
      );
      final sync = _Cloud(ledger, ledger.settings);
      await sync.start();
      expect((sync.status, sync.error), (SyncState.synced, null));
      expect(cloud.uploads['clinic_visits'], isNull);
      expect(cloud.uploads['people']!.single['name'], 'Ali Raza');

      cloud.migrated = true;
      final stamp = DateTime.now().toUtc().toIso8601String();
      const theirs = '00000000-0000-4000-8000-0000000000aa';
      cloud.theirs['clinic_visits'] = [
        {
          'id': theirs,
          'account_id': ledger.current!.id,
          'person_id': mine.personId,
          'doctor_id': ayesha.id,
          'occurred_at': DateTime(day.year, day.month, day.day, 9).toUtc().toIso8601String(),
          'age': null,
          'discount': 0,
          'free': 1,
          'reason': 'Neighbour',
          'share_kind': 'percent',
          'share_value': 40,
          'seen_at': null,
          'next_on': null,
          'created_by': '00000000-0000-4000-8000-000000000020',
          'created_at': stamp,
          'updated_at': stamp,
          'deleted_at': null,
        },
      ];
      cloud.theirs['clinic_visit_lines'] = [
        {
          'id': ClinicRepository.partId(theirs, 'line:0'),
          'account_id': ledger.current!.id,
          'visit_id': theirs,
          'service_id': consult.id,
          'name': 'Consultation',
          'fee': 1000,
          'share_applies': 1,
          'sort_order': 0,
          'created_at': stamp,
          'updated_at': stamp,
          'deleted_at': null,
        },
      ];
      sync.didChangeAppLifecycleState(AppLifecycleState.resumed);
      await sync.sync();
      expect((sync.status, sync.error), (SyncState.synced, null));
      expect(cloud.uploads['clinic_details'], hasLength(1));
      expect(cloud.uploads['clinic_doctors'], hasLength(1));
      expect(cloud.uploads['clinic_services'], hasLength(2));
      expect(cloud.uploads['clinic_visits'], hasLength(1));
      expect(cloud.uploads['clinic_visit_lines'], hasLength(1));
      final up = cloud.uploads['clinic_payments']!.single;
      expect((up['amount'], up['method'], up['created_by']), (600, 'cash', '00000000-0000-4000-8000-000000000010'));
      expect(cloud.uploads['clinic_visits']!.single['free'], 0, reason: 'a flag goes up as 0 or 1');
      expect(await repo.db.query('sync_outbox'), isEmpty);

      await c.load();
      expect((c.visit(theirs)!.token, c.visit(mine.id)!.token), (1, 2), reason: 'they came first');
      expect((c.visit(theirs)!.charged, c.book.day(day).patients), (0.0, 2));
      sync.dispose();
    });
  });
}
