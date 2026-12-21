import 'dart:convert';
import 'dart:io';

import 'package:keepflow/data/db/app_database.dart';
import 'package:keepflow/data/models/models.dart';
import 'package:keepflow/data/repositories/ledger_repository.dart';
import 'package:keepflow/services/cloud_sync.dart';
import 'package:keepflow/services/reminders.dart';
import 'package:keepflow/state/ledger_controller.dart';
import 'package:keepflow/state/savings_controller.dart';
import 'package:keepflow/state/settings_controller.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// The cloud's REST API: without migration 0012 until [migrated].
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
    } else if (table.startsWith('savings_') && !migrated) {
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
  TestWidgetsFlutterBinding.ensureInitialized();
  HttpOverrides.global = null;
  sqfliteFfiInit();

  final today = dayOf(DateTime.now());

  SavingsGoal goal({double target = 100000, DateTime? by, DateTime? made, String account = 'a'}) => SavingsGoal(
    id: 'g',
    accountId: account,
    name: 'Phone',
    target: target,
    targetOn: by,
    color: 0xFF0369A1,
    createdAt: made ?? today,
    updatedAt: today,
  );

  SavingsEntry line(double amount, {SavingsKind kind = SavingsKind.add, DateTime? at, String who = 'me'}) =>
      SavingsEntry(
        id: '$amount$at$kind',
        accountId: 'a',
        goalId: 'g',
        kind: kind,
        amount: amount,
        occurredAt: at ?? today,
        createdBy: who,
        createdAt: today,
        updatedAt: today,
      );

  test('progress: percent and left, a withdrawal, and over 100%', () {
    final g = goal();
    final quarter = GoalProgress.of(g, [line(25000)]);
    expect(quarter.percent, 25);
    expect(quarter.left, 75000);
    expect(quarter.status, GoalStatus.onTrack);

    final less = GoalProgress.of(g, [line(25000), line(5000, kind: SavingsKind.withdraw)]);
    expect(less.saved, 20000);
    expect(less.percent, 20);
    expect(less.left, 80000);

    expect(GoalProgress.of(g, [line(29000)]).percent, 29, reason: 'never rounded up to a mark not reached');
    expect(GoalProgress.of(g, [line(99999)]).reached, isFalse);

    final reached = GoalProgress.of(g, [line(60000), line(40000)]);
    expect(reached.status, GoalStatus.reached);
    expect(reached.left, 0);
    expect(reached.reachedOn, today);
    final over = GoalProgress.of(g, [line(60000), line(52000)]);
    expect(over.percent, 112);
    expect(over.over, 12000);
    expect(over.status, GoalStatus.reached);

    final dropped = GoalProgress.of(g, [line(100000), line(10000, kind: SavingsKind.withdraw)]);
    expect(dropped.status, GoalStatus.onTrack);
    expect(dropped.reachedOn, isNull);
  });

  test('the monthly amount: 75,000 left over 5 months is 15,000 a month', () {
    final g = goal(by: addMonths(today, 5));
    expect(GoalProgress.of(g, [line(25000)]).perMonth, 15000);
    expect(GoalProgress.of(goal(by: addMonths(today, 5)), []).perMonth, 20000);
    expect(GoalProgress.of(goal(), [line(25000)]).perMonth, isNull, reason: 'no date');
    expect(GoalProgress.of(goal(by: today), [line(25000)]).perMonth, isNull, reason: 'the day has come');
    final thirds = GoalProgress.of(goal(by: addMonths(today, 3)), []);
    expect(thirds.perMonthShown, 33334, reason: 'shown rounded up, so it never falls short');
    expect(GoalProgress.of(g, [line(25000)]).perMonthShown, 15000);

    final jan19 = DateTime(2027, 1, 19);
    expect(savingMonths(jan19, DateTime(2027, 6, 19)), 5);
    expect(savingMonths(jan19, DateTime(2027, 6, 25)), 6, reason: 'a part month still gets a saving');
    expect(savingMonths(jan19, DateTime(2027, 2, 1)), 1);
    expect(savingMonths(jan19, jan19), 0);
    expect(savingMonths(DateTime(2027, 1, 31), DateTime(2027, 2, 28)), 1);
    expect(monthsBetween(jan19, DateTime(2027, 6, 18)), 4);
    expect(addMonths(DateTime(2027, 1, 31), 1), DateTime(2027, 2, 28));
  });

  test('status: behind its pace, on track, the day passed; no date gives the average and when', () {
    final started = addMonths(today, -3);
    final g = goal(made: started, by: addMonths(today, 2));
    expect(GoalProgress.of(g, [line(20000, at: started)]).status, GoalStatus.behind);
    expect(GoalProgress.of(g, [line(20000, at: started)]).shortOfPace, 40000);
    expect(GoalProgress.of(g, [line(60000, at: started)]).status, GoalStatus.onTrack);
    expect(GoalProgress.of(goal(made: started, by: dayAfter(today, -1)), [line(90000)]).status, GoalStatus.behind);
    expect(GoalProgress.of(goal(by: addMonths(today, 6)), []).status, GoalStatus.onTrack, reason: 'just started');
    final headStart = GoalProgress.of(goal(by: addMonths(today, 6)), [line(20000, at: addMonths(today, -6))]);
    expect(headStart.status, GoalStatus.onTrack, reason: 'money from before the goal is a head start');

    final open = GoalProgress.of(goal(made: addMonths(today, -4)), [line(40000)]);
    expect(open.status, GoalStatus.onTrack);
    expect(open.averagePerMonth, closeTo(10000, 300));
    expect(daysBetween(today, open.eta!), closeTo(183, 6), reason: '60,000 more at about 10,000 a month');
    expect(GoalProgress.of(goal(), []).eta, isNull);
  });

  test('milestones are told once each, and old ones never', () {
    SavingsBook book(double saved) => SavingsBook.of([goal()], [line(saved)]);
    final key = markKey(goal());
    var (marks, news) = newMarks(book(60000), {});
    expect(marks, {key: 50});
    expect(news, isEmpty, reason: 'first seen: only noted');
    (marks, news) = newMarks(book(76000), marks);
    expect([for (final (_, m) in news) m], [75]);
    (marks, news) = newMarks(book(30000), marks);
    expect(marks, {key: 75});
    expect(news, isEmpty);
    (marks, news) = newMarks(book(100000), marks);
    expect([for (final (_, m) in news) m], [100]);

    SavingsBook raised(double saved) => SavingsBook.of([goal().copyWith(target: 200000)], [line(saved)]);
    (marks, news) = newMarks(raised(100000), marks);
    expect(news, isEmpty, reason: 'a new target is only noted');
    (marks, news) = newMarks(raised(200000), marks);
    expect([for (final (_, m) in news) m], [100], reason: 'and reaching it is told');
  });

  test('reminder days: weekly on the day, monthly on the last day of a short month', () {
    final weekly = goal().copyWith(remind: RemindEvery.weekly, remindDay: DateTime.friday);
    final days = remindDays(weekly, DateTime(2027, 1, 19, 15));
    expect(days.first, DateTime(2027, 1, 22));
    expect(days[1], DateTime(2027, 1, 29));
    final monthly = goal().copyWith(remind: RemindEvery.monthly, remindDay: 31);
    expect(remindDays(monthly, DateTime(2027, 1, 31)).take(3), [
      DateTime(2027, 1, 31),
      DateTime(2027, 2, 28),
      DateTime(2027, 3, 31),
    ]);
    final plan = Reminders.plan([
      DueItem(key: 'k', due: dayAfter(today, 1), title: 'Savings', say: (_) => 'Save', nudge: true),
    ], DateTime.now());
    expect(plan.single.$2, DateTime(today.year, today.month, today.day + 1, 10), reason: 'a nudge comes once');

    final crowded = Reminders.plan([
      for (var i = 1; i <= Reminders.most; i++)
        DueItem(key: 'n$i', due: dayAfter(today, i), title: 'Savings', say: (_) => 'Save', nudge: true),
      DueItem(key: 'debt', due: dayAfter(today, 60), title: 'Debts', say: (_) => 'Due'),
    ], DateTime.now());
    expect(crowded, hasLength(Reminders.most));
    expect(
      crowded.where((r) => r.$3 == 'Debts'),
      hasLength(Reminders.times(dayAfter(today, 60)).length),
      reason: 'nudges never push out money that is due',
    );
  });

  group('on the device', () {
    late Directory dir;
    late LedgerRepository repo;
    late LedgerController ledger;
    late SavingsController savings;

    setUp(() async {
      dir = await Directory.systemTemp.createTemp('cash_flow_savings');
      SharedPreferences.setMockInitialValues({});
      final settings = SettingsController(await SharedPreferences.getInstance());
      final db = await AppDatabase.openWith(databaseFactoryFfi, '${dir.path}/cash_flow.db');
      repo = LedgerRepository(db, Actor(settings.userId, 'Ali'));
      ledger = LedgerController(repo, settings);
      await ledger.load();
      await ledger.selectAccount(await ledger.createAccount('Family savings', type: AccountType.savings));
      savings = SavingsController(ledger);
      await savings.load();
    });

    tearDown(() async {
      savings.dispose();
      await repo.db.close();
      await dir.delete(recursive: true);
    });

    test('adding passes a mark once; who added what; deleting a goal takes its lines', () async {
      final phone = await savings.addGoal(goal(account: savings.accountId));
      expect(await savings.addEntry(goal: phone, kind: SavingsKind.add, amount: 20000, at: today), isNull);
      expect(await savings.addEntry(goal: phone, kind: SavingsKind.add, amount: 10000, at: today), 25);
      await savings.addEntry(goal: phone, kind: SavingsKind.withdraw, amount: 10000, at: today);
      expect(await savings.addEntry(goal: phone, kind: SavingsKind.add, amount: 10000, at: today), isNull);
      expect(savings.goal(phone.id)!.saved, 30000);
      expect(savings.goal(phone.id)!.byWho, {repo.actor.id: 30000});
      expect(await repo.entries(accountId: ledger.current!.id), isEmpty, reason: 'savings are not a cash book');

      await savings.deleteGoal(phone);
      expect(savings.book.goals, isEmpty);
      expect(await savings.repo.entries(), isEmpty);
    });

    test('a database from before the Savings Goal upgrades with nothing changed, and old backups restore', () async {
      final home = (await repo.accounts()).firstWhere((a) => a.name == 'Personal');
      await repo.addEntry(accountId: home.id, type: EntryType.cashOut, amount: 120, note: 'Milk', occurredAt: today);
      final before = await repo.dump();
      // Back to version 5: without this phase's tables, or any later.
      for (final t in [...AppDatabase.savingsTables, ...AppDatabase.committeeTables, ...AppDatabase.billsTables, ...AppDatabase.groupTables, ...AppDatabase.rentTables, ...AppDatabase.feeTables, ...AppDatabase.staffTables, ...AppDatabase.projectTables, ...AppDatabase.invoiceTables, ...AppDatabase.groceryTables, ...AppDatabase.bookingTables, ...AppDatabase.clinicTables]) {
        before.remove(t);
        await repo.db.execute('DROP TABLE $t');
      }
      await repo.db.delete('sync_outbox');
      await repo.db.setVersion(5);
      await repo.db.close();

      final db = await AppDatabase.openWith(databaseFactoryFfi, '${dir.path}/cash_flow.db');
      repo = LedgerRepository(db, repo.actor);
      expect(await db.getVersion(), AppDatabase.version);
      expect((await repo.entries(accountId: home.id)).single.note, 'Milk');
      expect(await db.query('savings_goals'), isEmpty);
      expect(await db.query('sync_outbox'), isEmpty, reason: 'nothing new to upload for old data');

      await db.insert('savings_goals', goal(account: home.id).toRow());
      expect([for (final r in await db.query('sync_outbox')) r['tbl']], ['savings_goals']);
      await repo.restore(before);
      expect(await db.query('savings_goals'), isEmpty);
      expect((await repo.entries(accountId: home.id)).single.amount, 120);
    });

    test('sync: savings wait for migration 0012, then upload', () async {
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
            'id': '00000000-0000-4000-8000-000000000006',
            'aud': 'authenticated',
            'app_metadata': <String, Object>{},
            'user_metadata': <String, Object>{},
            'created_at': '2026-12-01T00:00:00Z',
          },
        }),
      );

      final hajj = await savings.addGoal(
        goal(target: 900000, by: addMonths(today, 24), account: savings.accountId).copyWith(name: 'Hajj'),
      );
      await savings.addEntry(goal: hajj, kind: SavingsKind.add, amount: 50000, at: today);
      final sync = _Cloud(ledger, ledger.settings);
      await sync.start();
      expect(sync.status, SyncState.synced);
      expect(sync.error, isNull);
      expect(sync.pending, 0);
      expect(cloud.uploads['savings_goals'], isNull);
      expect(cloud.uploads['entries'], isNull, reason: 'nothing in the cash book');

      cloud.migrated = true;
      sync.didChangeAppLifecycleState(AppLifecycleState.resumed);
      await sync.sync();
      expect(sync.status, SyncState.synced);
      expect(sync.error, isNull);
      expect(cloud.uploads['savings_goals']!.single['target_on'], dayCode(addMonths(today, 24)));
      final added = cloud.uploads['savings_entries']!.single;
      expect((added['amount'], added['created_by']), (50000, '00000000-0000-4000-8000-000000000006'));
      expect(await repo.db.query('sync_outbox'), isEmpty);
      sync.dispose();
    });
  });
}
