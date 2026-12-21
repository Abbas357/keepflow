import 'dart:convert';
import 'dart:io';

import 'package:keepflow/data/db/app_database.dart';
import 'package:keepflow/data/models/models.dart';
import 'package:keepflow/data/repositories/ledger_repository.dart';
import 'package:keepflow/services/cloud_sync.dart';
import 'package:keepflow/services/reminders.dart';
import 'package:keepflow/state/debts.dart';
import 'package:keepflow/state/ledger_controller.dart';
import 'package:keepflow/state/settings_controller.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// The cloud's REST API: without migration 0010 until [migrated], and never with the notify-debts Edge Function deployed.
class _FakeCloud {
  final Database db;
  bool migrated = false;
  final uploads = <String, List<Map<String, dynamic>>>{};
  final asked = <Map<String, dynamic>>[];

  _FakeCloud(HttpServer server, this.db) {
    server.listen(_answer);
  }

  Future<void> _answer(HttpRequest req) async {
    final body = await utf8.decoder.bind(req).join();
    final segments = req.uri.pathSegments;
    final table = segments.last;
    final res = req.response..headers.contentType = ContentType.json;
    if (segments.contains('functions')) {
      asked.add(jsonDecode(body) as Map<String, dynamic>);
      res.statusCode = 404;
      res.write(jsonEncode({'code': 'NOT_FOUND', 'message': 'Requested function was not found'}));
    } else if (segments.contains('rpc')) {
      res.write('[]');
    } else if ((table == 'people' || table == 'debt_entries') && !migrated) {
      res.statusCode = 404;
      res.write(jsonEncode({'code': 'PGRST205', 'message': "Could not find the table 'public.$table'"}));
    } else if (req.method == 'POST') {
      final rows = jsonDecode(body);
      (uploads[table] ??= []).addAll(rows is List ? rows.cast() : [rows as Map<String, dynamic>]);
      res.statusCode = 201;
    } else if (table == 'account_members') {
      res.write(jsonEncode([
        for (final m in await db.query('account_members')) {...m, 'updated_at': m['joined_at']},
      ]));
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
  TestWidgetsFlutterBinding.ensureInitialized();
  HttpOverrides.global = null;
  sqfliteFfiInit();

  late Directory dir;
  late LedgerRepository repo;
  late LedgerController ledger;
  final today = dayOf(DateTime.now());
  DateTime day(int fromToday) => today.add(Duration(days: fromToday));

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('cash_flow_debts');
    SharedPreferences.setMockInitialValues({});
    final settings = SettingsController(await SharedPreferences.getInstance());
    final db = await AppDatabase.openWith(databaseFactoryFfi, '${dir.path}/cash_flow.db');
    repo = LedgerRepository(db, Actor(settings.userId, 'Ali'));
    ledger = LedgerController(repo, settings);
    await ledger.load();
    await ledger.selectAccount(await ledger.createAccount('Loans', type: AccountType.debt));
  });

  tearDown(() async {
    await repo.db.close();
    await dir.delete(recursive: true);
  });

  Future<Person> person(String name, {String email = ''}) => ledger.addPerson(name: name, email: email);
  PersonDebt of(Person p) => ledger.debts.person(p.id)!;

  test('a part payment leaves the rest owed on the same date, and shows what is left', () async {
    final sara = await person('Sara');
    final give = await ledger.addDebt(person: sara, kind: DebtKind.give, amount: 5000, at: day(0), dueOn: day(7));
    await ledger.addDebt(person: sara, kind: DebtKind.settle, amount: 2000, at: day(1));

    final debt = of(sara);
    expect(debt.balance, 3000);
    expect(debt.theyOwe, isTrue);
    expect(debt.nextDue, day(7));
    expect(debt.lotOf(give.id)!.remaining, 3000);
    expect(debt.entries.last.isIn, isTrue, reason: 'money they returned comes in');
    expect(ledger.debts.toGet, 3000);
    expect(debt.dueLabel(today), 'Due in 7 days');
  });

  test('money back pays off the oldest debt first, so the next date takes over', () async {
    final omar = await person('Omar');
    await ledger.addDebt(person: omar, kind: DebtKind.give, amount: 1000, at: day(-5), dueOn: day(2));
    final second = await ledger.addDebt(person: omar, kind: DebtKind.give, amount: 2500, at: day(-1), dueOn: day(20));
    expect(of(omar).status(today), DebtStatus.dueSoon);

    await ledger.addDebt(person: omar, kind: DebtKind.settle, amount: 1500, at: day(0));
    final debt = of(omar);
    expect(debt.nextDue, day(20));
    expect(debt.open.single.entry.id, second.id);
    expect(debt.open.single.remaining, 2000);
    expect(debt.status(today), DebtStatus.open);
  });

  test('a take, then a settle, moves money the other way and clears You will give', () async {
    final bank = await person('Bilal');
    await ledger.addDebt(person: bank, kind: DebtKind.take, amount: 8000, at: day(0), dueOn: day(30));
    expect(of(bank).iOwe, isTrue);
    expect(ledger.debts.toGive, 8000);
    expect(ledger.debts.net, -8000);

    final back = await ledger.addDebt(person: bank, kind: DebtKind.settle, amount: 8000, at: day(3));
    expect(back.isIn, isFalse, reason: 'paying back is money out');
    expect(of(bank).isSettled, isTrue);
    expect(of(bank).status(today), DebtStatus.settled);
    expect(ledger.debts.toGive, 0);
    expect(ledger.debts.net, 0);
  });

  test('an overdue debt says by how many days and sorts first; editing and deleting follow', () async {
    final later = await person('Asad');
    await ledger.addDebt(person: later, kind: DebtKind.give, amount: 700, at: day(-1), dueOn: day(9));
    final late = await person('Zara');
    final give = await ledger.addDebt(person: late, kind: DebtKind.give, amount: 300, at: day(-10), dueOn: day(-3));
    await person('Nida');

    expect(of(late).dueLabel(today), 'Overdue by 3 days');
    expect(ledger.debts.people.map((p) => p.person.name), ['Zara', 'Asad', 'Nida']);

    await ledger.updateDebt(give.copyWith(dueOn: day(1)));
    expect(of(late).dueLabel(today), 'Due tomorrow');
    await ledger.deleteDebt(give);
    expect(of(late).isSettled, isTrue);
    expect(ledger.debts.toGet, 700);
    // Settled people go last, below anyone still owing.
    expect(ledger.debts.people.first.person.name, 'Asad');
  });

  test('reminders: the day before, three times on the day, then daily and less often', () async {
    final due = DateTime(2026, 3, 10);
    final times = Reminders.times(due);
    expect(times.take(4), [
      (DateTime(2026, 3, 9, 10), 1),
      (DateTime(2026, 3, 10, 9), 0),
      (DateTime(2026, 3, 10, 13), 0),
      (DateTime(2026, 3, 10, 18), 0),
    ]);
    final late = [for (final (_, d) in times.skip(4)) -d];
    expect(late.take(8), [1, 2, 3, 4, 5, 6, 7, 10]);
    expect(late.last, greaterThan(300), reason: 'still reminded months later, until settled');

    final sara = await person('Sara');
    final give = await ledger.addDebt(person: sara, kind: DebtKind.give, amount: 900, at: day(0), dueOn: day(1));
    final items = await debtsDue(repo);
    expect(items.single.key, 'debt:${give.id}');
    expect(items.single.title, 'Loans');
    expect(items.single.say(1), contains('Collect'));
    expect(items.single.say(-2), startsWith('Overdue by 2 days: Sara owes you'));

    final plan = Reminders.plan(items, DateTime.now());
    expect(plan.first.$1, Reminders.firstId);
    expect(plan.map((p) => p.$2), everyElement(isA<DateTime>().having((t) => t.isAfter(DateTime.now()), 'future', true)));
    expect([for (final p in plan) p.$2], [...plan.map((p) => p.$2)]..sort());
    expect(plan.first.$2.isBefore(day(2)), isTrue);
    expect(Reminders.plan([for (var i = 0; i < 9; i++) items.single], DateTime.now()), hasLength(Reminders.most));

    await ledger.addDebt(person: sara, kind: DebtKind.settle, amount: 900, at: day(0));
    expect(await debtsDue(repo), isEmpty, reason: 'settling takes its reminders away');
  });

  test('a database from before the Debt Tracker upgrades with nothing changed, and old backups restore', () async {
    final home = (await repo.accounts()).firstWhere((a) => a.name == 'Personal');
    await repo.addEntry(accountId: home.id, type: EntryType.cashOut, amount: 120, note: 'Milk', occurredAt: day(0));
    final before = await repo.dump();
    before
      ..remove('people')
      ..remove('debt_entries');
    // Back to version 3: the same tables without this phase's two, or any later.
    for (final t in ['people', 'debt_entries', ...AppDatabase.shopTables, ...AppDatabase.savingsTables, ...AppDatabase.committeeTables, ...AppDatabase.billsTables, ...AppDatabase.groupTables, ...AppDatabase.rentTables, ...AppDatabase.feeTables, ...AppDatabase.staffTables, ...AppDatabase.projectTables, ...AppDatabase.invoiceTables, ...AppDatabase.groceryTables, ...AppDatabase.bookingTables, ...AppDatabase.clinicTables]) {
      await repo.db.execute('DROP TABLE $t');
    }
    await repo.db.delete('sync_outbox');
    await repo.db.setVersion(3);
    await repo.db.close();

    final db = await AppDatabase.openWith(databaseFactoryFfi, '${dir.path}/cash_flow.db');
    repo = LedgerRepository(db, repo.actor);
    expect(await db.getVersion(), AppDatabase.version);
    expect((await repo.entries(accountId: home.id)).single.note, 'Milk');
    expect(await db.query('people'), isEmpty);
    expect(await db.query('sync_outbox'), isEmpty, reason: 'nothing new to upload for old data');

    final p = await repo.addPerson(accountId: home.id, name: 'Kamran');
    expect([for (final r in await db.query('sync_outbox')) r['tbl']], ['people']);

    await repo.restore(before);
    expect(await repo.people(), isEmpty);
    expect((await repo.entries(accountId: home.id)).single.amount, 120);
    expect(p.name, 'Kamran');
  });

  test('sync: debts wait for migration 0010, and without the Edge Function nothing fails', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final cloud = _FakeCloud(server, repo.db);
    await Supabase.initialize(
      url: 'http://127.0.0.1:${server.port}',
      publishableKey: 'test',
      authOptions: const FlutterAuthClientOptions(localStorage: EmptyLocalStorage(), detectSessionInUri: false),
    );
    await Supabase.instance.client.auth.recoverSession(jsonEncode({
      'access_token': 'test',
      'token_type': 'bearer',
      'user': {
        'id': '00000000-0000-4000-8000-000000000002',
        'aud': 'authenticated',
        'app_metadata': <String, Object>{},
        'user_metadata': <String, Object>{},
        'created_at': '2026-12-01T00:00:00Z',
      },
    }));

    final sara = await person('Sara', email: 'sara@example.com');
    await ledger.addDebt(person: sara, kind: DebtKind.give, amount: 5000, at: day(0), dueOn: day(7));
    final sync = _Cloud(ledger, ledger.settings);
    await sync.start();

    expect(sync.status, SyncState.synced);
    expect(sync.error, isNull);
    expect(sync.pending, 0);
    expect(cloud.uploads['people'], isNull);
    expect(cloud.asked, isEmpty, reason: 'nobody to tell until the debts are in the cloud');

    cloud.migrated = true;
    sync.didChangeAppLifecycleState(AppLifecycleState.resumed);
    await sync.sync();
    expect(sync.status, SyncState.synced);
    expect(sync.error, isNull);
    expect(cloud.uploads['people']!.single['email'], 'sara@example.com');
    expect(cloud.uploads['debt_entries']!.single['due_on'], dayCode(day(7)));
    expect(cloud.asked.first['account_ids'], [ledger.current!.id]);
    expect(await repo.db.query('sync_outbox'), isEmpty);
    sync.dispose();
  });
}
