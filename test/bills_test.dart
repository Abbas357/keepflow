import 'dart:convert';
import 'dart:io';

import 'package:keepflow/core/utils/formatters.dart';
import 'package:keepflow/data/db/app_database.dart';
import 'package:keepflow/data/models/models.dart';
import 'package:keepflow/data/repositories/ledger_repository.dart';
import 'package:keepflow/services/cloud_sync.dart';
import 'package:keepflow/services/reminders.dart';
import 'package:keepflow/state/bills_controller.dart';
import 'package:keepflow/state/ledger_controller.dart';
import 'package:keepflow/state/settings_controller.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

final _made = DateTime(2026, 1, 1);

Bill bill({
  String name = 'Internet',
  double amount = 2500,
  bool varies = false,
  BillEvery every = BillEvery.monthly,
  int everyN = 1,
  required DateTime starts,
  int? dueDay,
  int remindDays = 3,
  String id = 'b1',
  String account = 'a1',
}) => Bill(
  id: id,
  accountId: account,
  name: name,
  amount: amount,
  varies: varies,
  every: every,
  everyN: everyN,
  startsOn: starts,
  dueDay: dueDay,
  remindDays: remindDays,
  createdAt: _made,
  updatedAt: _made,
);

var _n = 0;

BillPayment pay(Bill b, DateTime period, {double? amount, DateTime? at, bool skip = false}) => BillPayment(
  id: 'p${_n++}',
  accountId: b.accountId,
  billId: b.id,
  kind: skip ? BillPaymentKind.skipped : BillPaymentKind.paid,
  period: period,
  amount: skip ? 0 : (amount ?? b.amount),
  occurredAt: at ?? period,
  createdBy: 'me',
  createdAt: _made,
  updatedAt: _made,
);

/// The cloud's REST API: without migration 0014 until [migrated].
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
    } else if (table.startsWith('bill') && !migrated) {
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

DateTime? nextAfter(Bill b, int paid, {DateTime? now}) {
  final payments = [for (var k = 0; k < paid; k++) pay(b, dueAt(b, k))];
  return BillState.of(b, payments, now: now ?? DateTime(2026, 1, 1)).nextDue;
}

void main() {
  group('next due dates', () {
    test('a monthly bill due on the 5th, marked paid, is next due on the 5th of the next month', () {
      final b = bill(starts: DateTime(2027, 1, 5));
      expect(nextAfter(b, 0), DateTime(2027, 1, 5));
      expect(nextAfter(b, 1), DateTime(2027, 2, 5));
      expect(nextAfter(b, 12), DateTime(2028, 1, 5));
    });

    test('weekly moves by seven days, across a clock change', () {
      final b = bill(every: BillEvery.weekly, starts: DateTime(2027, 3, 26));
      expect(
        [for (var k = 1; k <= 3; k++) nextAfter(b, k)],
        [DateTime(2027, 4, 2), DateTime(2027, 4, 9), DateTime(2027, 4, 16)],
      );
      expect(nextAfter(b, 52), DateTime(2028, 3, 24));
    });

    test('due on the 31st falls on the last day of shorter months and comes back to the 31st', () {
      final b = bill(starts: DateTime(2027, 1, 31));
      expect(
        [for (var k = 1; k <= 6; k++) nextAfter(b, k)],
        [
          DateTime(2027, 2, 28),
          DateTime(2027, 3, 31),
          DateTime(2027, 4, 30),
          DateTime(2027, 5, 31),
          DateTime(2027, 6, 30),
          DateTime(2027, 7, 31),
        ],
      );
      // Started in February but due on the last day of each month.
      final last = bill(starts: DateTime(2027, 2, 28), dueDay: 31);
      expect(nextAfter(last, 1), DateTime(2027, 3, 31));
      expect(nextAfter(bill(starts: DateTime(2027, 2, 28)), 1), DateTime(2027, 3, 28));
    });

    test('every 3 months and yearly roll forward, leap years included', () {
      final quarter = bill(everyN: 3, starts: DateTime(2027, 11, 30));
      expect(
        [for (var k = 1; k <= 4; k++) nextAfter(quarter, k)],
        [DateTime(2028, 2, 29), DateTime(2028, 5, 30), DateTime(2028, 8, 30), DateTime(2028, 11, 30)],
      );
      final yearly = bill(every: BillEvery.yearly, starts: DateTime(2028, 2, 29));
      expect(
        [for (var k = 1; k <= 4; k++) nextAfter(yearly, k)],
        [DateTime(2029, 2, 28), DateTime(2030, 2, 28), DateTime(2031, 2, 28), DateTime(2032, 2, 29)],
      );
      final monthly = bill(starts: DateTime(2028, 1, 30));
      expect(nextAfter(monthly, 1), DateTime(2028, 2, 29));
      expect(nextAfter(monthly, 2), DateTime(2028, 3, 30));
    });

    test('a bill that comes once is due once, then paid', () {
      final b = bill(every: BillEvery.once, starts: DateTime(2027, 6, 1));
      expect(nextAfter(b, 0), DateTime(2027, 6, 1));
      final s = BillState.of(b, [pay(b, DateTime(2027, 6, 1))], now: DateTime(2027, 6, 2));
      expect(s.nextDue, isNull);
      expect(s.status, BillStatus.paid);
      expect(s.payable, isFalse);
      expect(timesAYear(b), 0);
    });

    test('paying early or skipping settles that due day; undoing one in the middle makes it due again', () {
      final b = bill(starts: DateTime(2027, 1, 5));
      final now = DateTime(2027, 2, 1);
      final early = BillState.of(b, [pay(b, DateTime(2027, 1, 5)), pay(b, DateTime(2027, 2, 5), at: now)], now: now);
      expect(early.nextDue, DateTime(2027, 3, 5));
      expect(early.status, BillStatus.paid);
      final skipped = BillState.of(b, [pay(b, DateTime(2027, 1, 5), skip: true)], now: now);
      expect(skipped.nextDue, DateTime(2027, 2, 5));
      expect(skipped.status, BillStatus.due, reason: 'a skip is not a payment');
      final gap = BillState.of(b, [pay(b, DateTime(2027, 2, 5))], now: DateTime(2027, 2, 10));
      expect(gap.nextDue, DateTime(2027, 1, 5));
      expect(gap.overdueDays, [DateTime(2027, 1, 5)]);
    });
  });

  group('status and totals', () {
    test('an unpaid bill after its due day is overdue by N days, and each missed month counts', () {
      final b = bill(starts: DateTime(2027, 1, 5));
      final s = BillState.of(b, const [], now: DateTime(2027, 3, 8, 15));
      expect(s.status, BillStatus.overdue);
      expect(s.statusLabel, 'Overdue by 62 days');
      expect(s.overdueDays, [DateTime(2027, 1, 5), DateTime(2027, 2, 5), DateTime(2027, 3, 5)]);
      expect(s.overdueAmount, 7500);
      expect(BillState.of(b, const [], now: DateTime(2027, 1, 5)).statusLabel, 'Due today');
      expect(BillState.of(b, const [], now: DateTime(2027, 1, 4)).statusLabel, 'Due tomorrow');
      expect(BillState.of(b, const [], now: DateTime(2026, 12, 20)).statusLabel, 'Due in 16 days');
    });

    test('a paid bill shows Paid until its reminder comes near', () {
      final b = bill(starts: DateTime(2027, 1, 5), remindDays: 5);
      final paid = [pay(b, DateTime(2027, 1, 5))];
      expect(BillState.of(b, paid, now: DateTime(2027, 1, 20)).status, BillStatus.paid);
      expect(BillState.of(b, paid, now: DateTime(2027, 1, 31)).statusLabel, 'Due in 5 days');
    });

    test('monthly and yearly cost count each bill by how often it repeats', () {
      final bills = [
        bill(id: 'm', amount: 1200, starts: DateTime(2027, 1, 1)),
        bill(id: 'w', amount: 300, every: BillEvery.weekly, starts: DateTime(2027, 1, 1)),
        bill(id: 'q', amount: 9000, everyN: 3, starts: DateTime(2027, 1, 1)),
        bill(id: 'y', amount: 24000, every: BillEvery.yearly, starts: DateTime(2027, 1, 1)),
        bill(id: 'o', amount: 50000, every: BillEvery.once, starts: DateTime(2027, 1, 1)),
        bill(id: 'p', amount: 999, starts: DateTime(2027, 1, 1)).copyWith(pausedOn: DateTime(2027, 1, 2)),
        bill(id: 'e', amount: 999, starts: DateTime(2027, 1, 1)).copyWith(endedOn: DateTime(2027, 1, 2)),
      ];
      final book = BillsBook.of(bills, const [], now: DateTime(2027, 1, 1));
      // 1200 * 12 + 300 * 52 + 9000 * 4 + 24000 = 90000 a year.
      expect(book.perYear, closeTo(90000, 0.001));
      expect(book.perMonth, closeTo(7500, 0.001));
      expect(book.bill('q')!.perMonth, 3000);
    });

    test('a bill that varies expects the average of its last three payments', () {
      final b = bill(amount: 4000, varies: true, starts: DateTime(2027, 1, 10));
      expect(BillState.of(b, const [], now: DateTime(2027, 1, 1)).expected, 4000);
      final paid = [
        pay(b, DateTime(2027, 1, 10), amount: 9000),
        pay(b, DateTime(2027, 2, 10), amount: 3000),
        pay(b, DateTime(2027, 3, 10), amount: 4500),
        pay(b, DateTime(2027, 4, 10), amount: 6000),
      ];
      expect(BillState.of(b, paid, now: DateTime(2027, 4, 11)).expected, 4500);
      final cents = [pay(b, DateTime(2027, 1, 10), amount: 45.10), pay(b, DateTime(2027, 2, 10), amount: 52.35)];
      expect(BillState.of(b, cents, now: DateTime(2027, 2, 11)).expected, 48.73, reason: 'to the cent');
    });

    test('due this month, paid this month and overdue', () {
      final net = bill(id: 'net', amount: 2500, starts: DateTime(2027, 1, 5));
      final gas = bill(id: 'gas', amount: 1500, starts: DateTime(2027, 1, 25));
      final gym = bill(id: 'gym', amount: 400, every: BillEvery.weekly, starts: DateTime(2027, 1, 4));
      final now = DateTime(2027, 1, 12);
      final book = BillsBook.of(
        [net, gas, gym],
        [
          pay(net, DateTime(2027, 1, 5), amount: 2600, at: DateTime(2027, 1, 6)),
          pay(gym, DateTime(2027, 1, 4), at: DateTime(2026, 12, 30)),
        ],
        now: now,
      );
      expect(book.paidThisMonth, 2600);
      expect(book.overdue, 400, reason: 'the gym on the 11th');
      // Gas on the 25th, the gym on the 18th and 25th.
      expect(book.dueThisMonth, 1500 + 800);
      expect(book.bills.map((b) => b.bill.id), ['gym', 'gas', 'net']);
    });
  });

  group('changing a bill', () {
    test('a new day applies from the next period; past payments keep theirs', () {
      final b = bill(starts: DateTime(2027, 1, 5));
      final paid = [pay(b, DateTime(2027, 1, 5)), pay(b, DateTime(2027, 2, 5))];
      final s = BillState.of(b, paid, now: DateTime(2027, 2, 10));
      expect(s.rescheduled(every: BillEvery.monthly, everyN: 1, from: s.nextDue!, dueDay: 5), same(b));
      final moved = s
          .rescheduled(every: BillEvery.monthly, everyN: 1, from: DateTime(2027, 3, 20), dueDay: 20)
          .copyWith(amount: 3000);
      final after = BillState.of(moved, paid, now: DateTime(2027, 2, 10));
      expect(after.nextDue, DateTime(2027, 3, 20));
      expect(after.paid.map((p) => (p.period, p.amount)), [(DateTime(2027, 1, 5), 2500), (DateTime(2027, 2, 5), 2500)]);
      expect(after.expected, 3000);
      expect(nextAfter(moved, 1), DateTime(2027, 4, 20));

      // A weekly bill keeps its schedule when only its name changes.
      final w = bill(every: BillEvery.weekly, starts: DateTime(2027, 1, 1));
      final week = BillState.of(w, [pay(w, DateTime(2027, 1, 1))], now: DateTime(2027, 1, 2));
      expect(week.rescheduled(every: BillEvery.weekly, everyN: 1, from: DateTime(2027, 1, 8), dueDay: 8), same(w));
    });

    test('after a pause the bill starts again from today, without the months in between', () {
      final b = bill(starts: DateTime(2027, 1, 31)).copyWith(pausedOn: DateTime(2027, 2, 1));
      final paid = [pay(b, DateTime(2027, 1, 31))];
      final paused = BillState.of(b, paid, now: DateTime(2027, 5, 3));
      expect(paused.status, BillStatus.paused);
      expect(paused.overdueAmount, 0);
      final (back, skipped) = paused.restarted();
      expect(back.paused, isFalse);
      expect(skipped, isEmpty);
      expect(back.startsOn, DateTime(2027, 5, 31));
      expect(nextAfter(back, 1), DateTime(2027, 6, 30));
      expect(BillState.of(back, paid, now: DateTime(2027, 5, 3)).statusLabel, 'Due in 28 days');
    });

    test('what was unpaid before a pause is still owed after it; the paused months are skipped', () {
      final b = bill(starts: DateTime(2027, 1, 31)).copyWith(pausedOn: DateTime(2027, 2, 10));
      final (back, skipped) = BillState.of(b, const [], now: DateTime(2027, 4, 2)).restarted();
      expect(back.startsOn, DateTime(2027, 1, 31));
      expect(skipped, [DateTime(2027, 2, 28), DateTime(2027, 3, 31)]);
      final after = BillState.of(back, [for (final d in skipped) pay(back, d, skip: true)], now: DateTime(2027, 4, 2));
      expect((after.nextDue, after.overdueAmount), (DateTime(2027, 1, 31), 2500));
      expect(after.unpaid(until: DateTime(2027, 4, 30)), [DateTime(2027, 1, 31), DateTime(2027, 4, 30)]);
    });
  });

  test('reminders come the chosen days before, on the day and while overdue', () {
    final due = DateTime(2027, 1, 10);
    final times = Reminders.times(due, before: 5);
    expect(times.first, (DateTime(2027, 1, 5, 10), 5));
    expect(times[1], (DateTime(2027, 1, 10, 9), 0));
    expect(times.where((t) => t.$2 < 0).first, (DateTime(2027, 1, 11, 10), -1));
    expect(Reminders.times(due, before: 0).first, (DateTime(2027, 1, 10, 9), 0));
    expect(Reminders.times(due).first, (DateTime(2027, 1, 9, 10), 1), reason: 'others keep the day before');
    final s = BillState.of(bill(starts: due), const [], now: DateTime(2027, 1, 12));
    expect(billReminderText(s, -2), 'Overdue by 2 days: Internet, 2,500');
  });

  group('on the device', () {
    TestWidgetsFlutterBinding.ensureInitialized();
    HttpOverrides.global = null;
    sqfliteFfiInit();

    final today = dayOf(DateTime.now());
    late Directory dir;
    late LedgerRepository repo;
    late LedgerController ledger;
    late BillsController bills;
    late Account cash;

    setUp(() async {
      dir = await Directory.systemTemp.createTemp('cash_flow_bills');
      SharedPreferences.setMockInitialValues({});
      final settings = SettingsController(await SharedPreferences.getInstance());
      final db = await AppDatabase.openWith(databaseFactoryFfi, '${dir.path}/cash_flow.db');
      repo = LedgerRepository(db, Actor(settings.userId, 'Ali'));
      ledger = LedgerController(repo, settings);
      await ledger.load();
      cash = ledger.accounts.firstWhere((a) => a.name == 'Personal');
      await ledger.selectAccount(await ledger.createAccount('Home bills', type: AccountType.bills));
      bills = BillsController(ledger);
      await bills.load();
    });

    tearDown(() async {
      bills.dispose();
      await repo.db.close();
      await dir.delete(recursive: true);
    });

    test('Mark paid with Cash Out adds one line to that cash book, and undo takes it away', () async {
      final net = await bills.addBill(bill(starts: today.subtract(const Duration(days: 3)), account: bills.accountId));
      final due = (await billsDue(repo)).single;
      expect((due.due, due.before, due.say(-3)), (net.startsOn, 3, 'Overdue by 3 days: Internet, ${Fmt.money(2500)}'));
      expect(bills.cashBooks.map((a) => a.id), [cash.id]);

      final paid = await bills.pay(bill: net, period: net.startsOn, amount: 2500, at: today, cashBook: cash);
      final line = (await repo.entries(accountId: cash.id)).single;
      expect((line.type, line.amount, line.note, line.id), (EntryType.cashOut, 2500, 'Internet', paid.entryId));
      expect(await repo.entries(accountId: bills.accountId), isEmpty, reason: 'a bills account is no cash book');
      expect(bills.bill(net.id)!.nextDue, dueAt(net, 1));
      expect((await bills.lastCashBook(net.id))?.id, cash.id);
      expect(await billsDue(repo), isNotEmpty, reason: 'the next month is reminded in its turn');

      await bills.undo(paid);
      expect(await repo.entries(accountId: cash.id), isEmpty);
      expect(bills.bill(net.id)!.nextDue, net.startsOn);

      // Paid without Cash Out last time: the switch starts off next time.
      await bills.pay(bill: net, period: net.startsOn, amount: 2500, at: today);
      expect(await bills.lastCashBook(net.id), isNull);

      // Undo leaves the line in a cash book this person can only view.
      final again = await bills.pay(bill: net, period: dueAt(net, 1), amount: 2500, at: today, cashBook: cash);
      await repo.db.update('accounts', {'role': 'viewer'}, where: 'id = ?', whereArgs: [cash.id]);
      await ledger.reload();
      await bills.load();
      expect(bills.canTakeLine(again), isFalse);
      await bills.undo(again);
      expect((await repo.entries(accountId: cash.id)).single.amount, 2500);
      expect(bills.bill(net.id)!.nextDue, dueAt(net, 1));
    });

    test(
      'a database from before Bills and Subscriptions upgrades with nothing changed, and old backups restore',
      () async {
        await repo.addEntry(accountId: cash.id, type: EntryType.cashOut, amount: 120, note: 'Milk', occurredAt: today);
        final before = await repo.dump();
        // Back to version 7: without this phase's tables, or any later.
        for (final t in [...AppDatabase.billsTables, ...AppDatabase.groupTables, ...AppDatabase.rentTables, ...AppDatabase.feeTables, ...AppDatabase.staffTables, ...AppDatabase.projectTables, ...AppDatabase.invoiceTables, ...AppDatabase.groceryTables, ...AppDatabase.bookingTables, ...AppDatabase.clinicTables]) {
          before.remove(t);
          await repo.db.execute('DROP TABLE $t');
        }
        await repo.db.delete('sync_outbox');
        await repo.db.setVersion(7);
        await repo.db.close();

        final db = await AppDatabase.openWith(databaseFactoryFfi, '${dir.path}/cash_flow.db');
        repo = LedgerRepository(db, repo.actor);
        expect(await db.getVersion(), AppDatabase.version);
        expect((await repo.entries(accountId: cash.id)).single.note, 'Milk');
        expect(await db.query('bills'), isEmpty);
        expect(await db.query('sync_outbox'), isEmpty, reason: 'nothing new to upload for old data');

        await db.insert('bills', bill(starts: today, account: cash.id).toRow());
        expect([for (final r in await db.query('sync_outbox')) r['tbl']], ['bills']);
        await repo.restore(before);
        expect(await db.query('bills'), isEmpty);
        expect((await repo.entries(accountId: cash.id)).single.amount, 120);
      },
    );

    test('sync: bills wait for migration 0014 while their Cash Out lines upload, then they upload', () async {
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
            'id': '00000000-0000-4000-8000-000000000008',
            'aud': 'authenticated',
            'app_metadata': <String, Object>{},
            'user_metadata': <String, Object>{},
            'created_at': '2026-12-01T00:00:00Z',
          },
        }),
      );

      final gym = await bills.addBill(
        bill(name: 'Gym', amount: 4000, starts: today, dueDay: today.day, account: bills.accountId),
      );
      await bills.pay(bill: gym, period: today, amount: 4000, at: today, note: 'June', cashBook: cash);
      final sync = _Cloud(ledger, ledger.settings);
      await sync.start();
      expect(sync.status, SyncState.synced);
      expect(sync.error, isNull);
      expect(cloud.uploads['bills'], isNull);
      expect(cloud.uploads['entries']!.single['note'], 'Gym: June');

      cloud.migrated = true;
      sync.didChangeAppLifecycleState(AppLifecycleState.resumed);
      await sync.sync();
      expect(sync.status, SyncState.synced);
      expect(sync.error, isNull);
      expect(cloud.uploads['bills']!.single['starts_on'], dayCode(today));
      final paid = cloud.uploads['bill_payments']!.single;
      expect(
        (paid['amount'], paid['period'], paid['created_by']),
        (4000, dayCode(today), '00000000-0000-4000-8000-000000000008'),
      );
      expect(paid['entry_id'], cloud.uploads['entries']!.single['id']);
      expect(await repo.db.query('sync_outbox'), isEmpty);
      sync.dispose();
    });
  });
}
