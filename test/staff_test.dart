import 'dart:convert';
import 'dart:io';

import 'package:keepflow/core/utils/formatters.dart';
import 'package:keepflow/data/db/app_database.dart';
import 'package:keepflow/data/models/models.dart';
import 'package:keepflow/data/repositories/ledger_repository.dart';
import 'package:keepflow/services/cloud_sync.dart';
import 'package:keepflow/services/receipt_pdf.dart';
import 'package:keepflow/state/ledger_controller.dart';
import 'package:keepflow/state/settings_controller.dart';
import 'package:keepflow/state/staff_controller.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/intl.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

final _made = DateTime(2026, 1, 1);
var _n = 0;

StaffMember employee({double salary = 30000, bool daily = false, required DateTime joined, DateTime? payFrom, DateTime? left}) =>
    StaffMember(
  id: '0000000${_n++}-aaaa-4bbb-8ccc-dddddddddddd',
  accountId: 'a1',
  personId: 'p1',
  role: 'Cashier',
  per: daily ? StaffMember.perDay : StaffMember.monthly,
  salary: salary,
  joinedOn: joined,
  payFrom: payFrom,
  leftOn: left,
  createdAt: _made,
  updatedAt: _made,
);

StaffAdjustment adjust(StaffKind kind, DateTime month, {double amount = 0, double days = 0, double? perMonth, String reason = '', DateTime? at}) =>
    StaffAdjustment(
      id: 'x${_n++}',
      accountId: 'a1',
      memberId: 'm',
      kind: kind,
      kindCode: kind.name,
      month: month,
      amount: amount,
      days: days,
      perMonth: perMonth,
      reason: reason,
      occurredAt: at ?? month,
      createdBy: 'me',
      createdAt: _made,
      updatedAt: _made,
    );

StaffPayment payment(DateTime month, double amount, DateTime at) => StaffPayment(
  id: 'p${_n++}',
  accountId: 'a1',
  memberId: 'm',
  month: month,
  amount: amount,
  occurredAt: at,
  createdBy: 'me',
  createdAt: at,
  updatedAt: at,
);

StaffChange raise(DateTime from, double salary) =>
    StaffChange(id: 'c${_n++}', accountId: 'a1', memberId: 'm', salary: salary, fromMonth: from, createdAt: _made, updatedAt: _made);

final ali = Person(id: 'p1', accountId: 'a1', name: 'Ali Raza', phone: '0300 1234567', createdAt: _made, updatedAt: _made);

StaffState state(
  StaffMember m, {
  List<StaffChange> changes = const [],
  List<StaffAdjustment> adjustments = const [],
  List<StaffPayment> payments = const [],
  int payDay = 0,
  required DateTime now,
}) => StaffState.of(
  m,
  ali,
  changes: changes,
  adjustments: adjustments,
  payments: payments,
  settings: StaffSettings(accountId: 'a1', payDay: payDay),
  now: now,
);

/// The cloud's REST API: without migration 0018 until [migrated].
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
    } else if (table.startsWith('staff_') && !migrated) {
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

  final march = DateTime(2027, 3), april = DateTime(2027, 4), may = DateTime(2027, 5), june = DateTime(2027, 6);

  test('a salary of 30,000 with an advance of 5,000 and a bonus of 2,000 is 27,000 payable', () {
    final s = state(
      employee(joined: DateTime(2025, 6, 1), payFrom: march),
      adjustments: [
        adjust(StaffKind.advance, march, amount: 5000, at: DateTime(2027, 3, 10)),
        adjust(StaffKind.bonus, march, amount: 2000, reason: 'Eid'),
      ],
      now: DateTime(2027, 3, 20),
    );
    final mo = s.at(march)!;
    expect((mo.base, mo.bonus, mo.advance, mo.due), (30000, 2000, 5000, 27000));
    expect(s.toPayIn(march), 27000);
    expect(s.statusLabelIn(march), 'Not paid');
    expect(s.advanceOutIn(march), 0, reason: 'taken off this month');
    expect(s.at(DateTime(2027, 2)), isNull, reason: 'worked there before, but pay is counted from March');
    expect(s.months.length, 1);
  });

  test('an advance of 12,000 spread over 3 months takes 4,000 off each of the next three', () {
    final s = state(
      employee(joined: DateTime(2027, 3, 1)),
      adjustments: [adjust(StaffKind.advance, march, amount: 12000, perMonth: 4000, at: DateTime(2027, 3, 2))],
      now: DateTime(2027, 6, 10),
    );
    expect([for (final m in [march, april, may, june]) s.at(m)!.advance], [4000, 4000, 4000, 0]);
    expect([for (final m in [march, april, may]) s.at(m)!.earned], [26000, 26000, 26000]);
    expect([for (final m in [DateTime(2027, 2), march, april, may]) s.advanceOutIn(m)], [0, 8000, 4000, 0]);
    expect(advanceLabel(s.at(april)!.advances.single), 'Advance of ${Fmt.money(12000)}, 2 of 3');

    // 10,000 at 4,000 a month: the last month takes what is left.
    final odd = state(
      employee(joined: DateTime(2027, 3, 1)),
      adjustments: [adjust(StaffKind.advance, march, amount: 10000, perMonth: 4000)],
      now: DateTime(2027, 6, 10),
    );
    expect([for (final m in [march, april, may]) odd.at(m)!.advance], [4000, 4000, 2000]);

    // Leaving in April: what is still owed comes off the last month, and is shown as owed by them.
    final leaving = state(
      employee(joined: DateTime(2027, 3, 1), left: DateTime(2027, 4, 30)),
      adjustments: [adjust(StaffKind.advance, march, amount: 40000, perMonth: 4000)],
      payments: [payment(march, 26000, DateTime(2027, 3, 31))],
      now: DateTime(2027, 6, 10),
    );
    expect(leaving.at(april)!.advance, 36000);
    expect(leaving.balanceIn(june), -6000);
    expect(leaving.statusLabelIn(june), 'Owes ${Fmt.money(6000)}');
    expect(leaving.listedIn(june), true, reason: 'what is still owed either way is shown');
  });

  test('paying 20,000 of 27,000 leaves 7,000 payable, carried into next month', () {
    final m = employee(joined: DateTime(2027, 3, 1));
    final adjustments = [
      adjust(StaffKind.advance, march, amount: 5000),
      adjust(StaffKind.bonus, march, amount: 2000),
    ];
    final s = state(m, adjustments: adjustments, payments: [payment(march, 20000, DateTime(2027, 3, 31))], now: DateTime(2027, 4, 2));
    expect((s.at(march)!.paid, s.at(march)!.left, s.statusIn(march)), (20000, 7000, DueStatus.partPaid));
    final next = s.at(april)!;
    expect((next.carried, next.due), (7000, 37000));
    expect(payLines(next).last, ('Still owed from March 2027', 7000.0));
    expect(s.owed, 37000);

    // The rest paid for March later: April is back to its own salary.
    final settled = state(
      m,
      adjustments: adjustments,
      payments: [payment(march, 20000, DateTime(2027, 3, 31)), payment(march, 7000, DateTime(2027, 4, 3))],
      now: DateTime(2027, 4, 5),
    );
    expect((settled.statusIn(march), settled.at(april)!.due), (DueStatus.paid, 30000));

    // Paid more than owed: it comes off the next month.
    final ahead = state(m, payments: [payment(march, 35000, DateTime(2027, 3, 31))], now: DateTime(2027, 4, 2));
    expect((ahead.at(april)!.carried, ahead.at(april)!.due), (-5000, 25000));
  });

  test('someone who joined mid-month is paid for the days from joining, and days absent cut pay', () {
    final april16 = state(employee(joined: DateTime(2027, 4, 16)), now: DateTime(2027, 4, 20));
    expect((april16.at(april)!.days, april16.at(april)!.base), (15, 15000));
    expect(baseLabel(april16.at(april)!), 'Salary for 15 of 30 days');
    expect(april16.at(march), isNull, reason: 'nothing before joining');

    final march17 = state(employee(joined: DateTime(2027, 3, 17)), now: DateTime(2027, 5, 1));
    expect([for (final m in [march, april]) march17.at(m)!.base], [14516.13, 30000]);

    final absent = state(
      employee(joined: DateTime(2027, 3, 1)),
      adjustments: [adjust(StaffKind.absence, march, days: 2), adjust(StaffKind.deduction, march, amount: 500, reason: 'Late')],
      now: DateTime(2027, 3, 31),
    );
    expect((absent.at(march)!.absent, absent.at(march)!.due), (1935.48, 27564.52));

    // Daily wages: paid for the days worked, at the rate of that month.
    final daily = state(
      employee(salary: 1200, daily: true, joined: DateTime(2027, 3, 10)),
      changes: [raise(april, 1500)],
      adjustments: [adjust(StaffKind.days, march, days: 12), adjust(StaffKind.days, march, days: 10), adjust(StaffKind.days, april, days: 4)],
      now: DateTime(2027, 4, 10),
    );
    expect([for (final m in [march, april]) daily.at(m)!.base], [26400, 6000]);
    expect(baseLabel(daily.at(march)!), '22 days at ${Fmt.money(1200)}');

    // Leaving on the 10th of a 30-day month.
    final gone = state(employee(joined: DateTime(2027, 4, 1), left: DateTime(2027, 4, 10)), now: DateTime(2027, 5, 2));
    expect((gone.at(april)!.base, gone.left, gone.statusLabelIn(may)), (10000, true, 'Not paid, 2 days late'));
  });

  test('a raise from next month leaves this month at the old salary', () {
    final s = state(employee(joined: DateTime(2027, 2, 1)), changes: [raise(april, 35000)], now: DateTime(2027, 3, 15));
    expect((s.salaryNow, s.at(march)!.earned), (30000, 30000));
    expect(s.nextRaise, (april, 35000.0));
    expect(s.at(april)!.earned, 35000);
    expect(s.at(DateTime(2027, 2))!.rate, 30000, reason: 'earlier months keep the old amount');
  });

  test('pay day, the list and the month totals', () {
    final now = DateTime(2027, 4, 3);
    final a = employee(joined: DateTime(2027, 3, 1));
    final b = employee(salary: 20000, joined: DateTime(2027, 3, 1));
    final c = employee(salary: 15000, joined: DateTime(2027, 5, 1));
    final people = [
      Person(id: 'pa', accountId: 'a1', name: 'Ali', createdAt: _made, updatedAt: _made),
      Person(id: 'pb', accountId: 'a1', name: 'Bilal', createdAt: _made, updatedAt: _made),
      Person(id: 'pc', accountId: 'a1', name: 'Chand', createdAt: _made, updatedAt: _made),
    ];
    StaffMember of(StaffMember m, String p) => StaffMember(
      id: m.id,
      accountId: 'a1',
      personId: p,
      salary: m.salary,
      joinedOn: m.joinedOn,
      createdAt: _made,
      updatedAt: _made,
    );
    final members = [of(a, 'pa'), of(b, 'pb'), of(c, 'pc')];
    StaffAdjustment forA(StaffAdjustment x) => StaffAdjustment(
      id: x.id,
      accountId: 'a1',
      memberId: a.id,
      kind: x.kind,
      kindCode: x.kindCode,
      month: x.month,
      amount: x.amount,
      perMonth: x.perMonth,
      occurredAt: x.occurredAt,
      createdBy: 'me',
      createdAt: _made,
      updatedAt: _made,
    );
    final book = StaffBook.of(
      settings: const StaffSettings(accountId: 'a1', payDay: 5),
      members: members,
      people: people,
      adjustments: [forA(adjust(StaffKind.advance, april, amount: 9000, perMonth: 3000, at: DateTime(2027, 3, 28)))],
      payments: [
        StaffPayment(
          id: 'pay1',
          accountId: 'a1',
          memberId: b.id,
          month: march,
          amount: 20000,
          occurredAt: DateTime(2027, 4, 1),
          createdBy: 'me',
          createdAt: _made,
          updatedAt: _made,
        ),
      ],
      now: now,
    );
    expect(book.payMonth, march, reason: "March's pay is due on 5 April");
    expect([for (final s in book.list(march)) (s.name, s.statusLabelIn(march))], [('Ali', 'Not paid'), ('Bilal', 'Paid')]);
    expect([for (final s in book.toPay(march)) s.name], ['Ali']);
    final t = book.totals(march);
    expect((t.payable, t.paid, t.left, t.advances), (50000, 20000, 30000, 9000));
    expect([for (final s in book.list(april)) s.name], ['Ali', 'Bilal', 'Chand'], reason: 'Chand joins later');
    expect(book.list(april).last.statusLabelIn(april), 'Joins 1 May');
    expect(book.totals(april).advances, 6000);
    expect(StaffBook.of(members: members, people: people, now: DateTime(2027, 4, 6)).payMonth, april);
  });

  test('the salary slip shows the salary, each addition and deduction, and the net paid', () async {
    final s = state(
      employee(joined: DateTime(2027, 3, 1)),
      adjustments: [
        adjust(StaffKind.advance, march, amount: 5000, reason: 'Rent'),
        adjust(StaffKind.bonus, march, amount: 2000, reason: 'Eid'),
        adjust(StaffKind.deduction, march, amount: 500, reason: 'Broken glass'),
      ],
      payments: [payment(march, 20000, DateTime(2027, 3, 31))],
      now: DateTime(2027, 4, 2),
    );
    final slip = salarySlip(s, march, issuer: 'Raza Traders')!;
    expect(slip.lines, [
      ('Salary', 30000.0),
      ('Bonus: Eid', 2000.0),
      ('Deduction: Broken glass', -500.0),
      ('Advance: Rent', -5000.0),
    ]);
    expect((slip.net, slip.amount, slip.outstanding), (('Net payable', 26500.0), 20000.0, 6500.0));
    expect(slip.outstandingLabel, 'Still owed, carried to April 2027');
    expect(slip.text, contains('Paid to Ali Raza'));
    expect(slip.text, contains('Bonus: Eid: +${Fmt.money(2000)}'));
    expect(slip.text, contains('Net paid: ${Fmt.money(20000)}'));
    expect(slip.about, 'March 2027, Cashier');
    final pdf = await ReceiptPdf.build(slip);
    expect(String.fromCharCodes(pdf.take(5)), '%PDF-');
  });

  group('on the device', () {
    TestWidgetsFlutterBinding.ensureInitialized();
    HttpOverrides.global = null;
    sqfliteFfiInit();

    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final thisMonth = DateTime(today.year, today.month);
    late Directory dir;
    late LedgerRepository repo;
    late LedgerController ledger;
    late StaffController staff;

    setUp(() async {
      dir = await Directory.systemTemp.createTemp('cash_flow_staff');
      SharedPreferences.setMockInitialValues({});
      final settings = SettingsController(await SharedPreferences.getInstance());
      final db = await AppDatabase.openWith(databaseFactoryFfi, '${dir.path}/cash_flow.db');
      repo = LedgerRepository(db, Actor(settings.userId, 'Ali'));
      ledger = LedgerController(repo, settings);
      await ledger.load();
      await ledger.selectAccount(await ledger.createAccount('Raza Traders', type: AccountType.staff));
      staff = StaffController(ledger);
      await staff.load();
    });

    tearDown(() async {
      staff.dispose();
      await repo.db.close();
      await dir.delete(recursive: true);
    });

    test('an advance and a salary paid as Cash Out in a cash book, then taken back', () async {
      final cash = (await repo.accounts()).firstWhere((a) => a.name == 'Personal');
      expect([for (final a in staff.cashBooks) a.name], ['Personal']);
      final m = await staff.addMember(name: 'Ali Raza', phone: '0300 1234567', role: 'Cashier', salary: 30000, joinedOn: DateTime(today.year, today.month - 2, 1));
      final s = staff.member(m.id)!;
      final advance = await staff.addAdjustment(s, kind: StaffKind.advance, month: thisMonth, amount: 5000, at: today, cashBook: cash);
      await staff.addAdjustment(staff.member(m.id)!, kind: StaffKind.bonus, month: thisMonth, amount: 2000, reason: 'Eid', at: today);
      expect(staff.member(m.id)!.at(thisMonth)!.left, 27000 + 60000, reason: 'two earlier months not paid');
      final paid = await staff.pay([(member: m, name: 'Ali Raza', month: thisMonth, amount: 20000)], at: today, cashBook: cash);
      expect(staff.member(m.id)!.toPayIn(thisMonth), 67000);
      expect(await staff.lastCashBook(), isNotNull);

      final lines = await repo.entries(accountId: cash.id);
      expect([for (final e in lines) (e.type, e.amount, e.note)], [
        (EntryType.cashOut, 5000.0, 'Advance: Ali Raza'),
        (EntryType.cashOut, 20000.0, 'Salary: Ali Raza, ${Fmt.month(thisMonth)}'),
      ]);
      expect(staff.canTakeLine(paid.single.entryId), true);
      await staff.deletePayment(paid.single);
      await staff.deleteAdjustment(advance);
      expect(await repo.entries(accountId: cash.id), isEmpty, reason: 'undoing removes the lines');
      expect(staff.member(m.id)!.toPayIn(thisMonth), 92000);

      await staff.changeSalary(m, salary: 35000, fromMonth: DateTime(today.year, today.month + 1));
      expect(staff.member(m.id)!.nextRaise, (DateTime(today.year, today.month + 1), 35000.0));
      await staff.setPayDay(5);
      expect(staff.book.settings.payDay, 5);
      await staff.leave(m, today);
      expect(staff.member(m.id)!.lastMonth, thisMonth);
    });

    test('the pay day reminder says what is still to pay', () async {
      final m = await staff.addMember(name: 'Ali Raza', salary: 30000, joinedOn: DateTime(today.year, today.month, 1));
      await staff.addAdjustment(staff.member(m.id)!, kind: StaffKind.advance, month: thisMonth, amount: 5000, at: today);
      final due = await staffDue(repo);
      final next = DateTime(today.year, today.month + 1);
      expect([for (final d in due) (d.due, d.nudge, d.say(0))], [
        (DateTime(today.year, today.month + 1, 0), true, "Pay day: Ali Raza's salary for ${DateFormat('MMMM').format(today)}, ${Fmt.money(25000)} to pay"),
        (DateTime(next.year, next.month + 1, 0), true, "Pay day: Ali Raza's salary for ${DateFormat('MMMM').format(next)}, ${Fmt.money(55000)} to pay"),
      ]);
    });

    test('a database from before Staff and Salary upgrades with nothing changed, and old backups restore', () async {
      final home = (await repo.accounts()).firstWhere((a) => a.name == 'Personal');
      await repo.addEntry(accountId: home.id, type: EntryType.cashOut, amount: 120, note: 'Milk', occurredAt: today);
      final before = await repo.dump();
      // Back to version 11: without this phase's tables, or any later.
      for (final t in [...AppDatabase.staffTables, ...AppDatabase.projectTables, ...AppDatabase.invoiceTables, ...AppDatabase.groceryTables, ...AppDatabase.bookingTables, ...AppDatabase.clinicTables]) {
        before.remove(t);
        await repo.db.execute('DROP TABLE $t');
      }
      await repo.db.delete('sync_outbox');
      await repo.db.setVersion(11);
      await repo.db.close();

      final db = await AppDatabase.openWith(databaseFactoryFfi, '${dir.path}/cash_flow.db');
      repo = LedgerRepository(db, repo.actor);
      expect(await db.getVersion(), AppDatabase.version);
      expect((await repo.entries(accountId: home.id)).single.note, 'Milk');
      for (final t in AppDatabase.staffTables) {
        expect(await db.query(t), isEmpty);
      }
      expect(await db.query('sync_outbox'), isEmpty, reason: 'nothing new to upload for old data');

      await db.insert('staff_settings', {
        'id': home.id,
        'account_id': home.id,
        'pay_day': 5,
        'created_at': isoNow(),
        'updated_at': isoNow(),
      });
      expect([for (final r in await db.query('sync_outbox')) r['tbl']], ['staff_settings']);
      await repo.restore(before);
      expect(await db.query('staff_settings'), isEmpty);
      expect((await repo.entries(accountId: home.id)).single.amount, 120);
    });

    test('sync: staff wait for migration 0018, then employees, advances and payments upload', () async {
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

      final m = await staff.addMember(name: 'Ali Raza', role: 'Cashier', salary: 30000, joinedOn: today);
      await staff.addAdjustment(staff.member(m.id)!, kind: StaffKind.advance, month: thisMonth, amount: 12000, perMonth: 4000, at: today);
      await staff.pay([(member: m, name: 'Ali Raza', month: thisMonth, amount: 1000)], at: today);
      final sync = _Cloud(ledger, ledger.settings);
      await sync.start();
      expect(sync.status, SyncState.synced);
      expect(sync.error, isNull);
      expect(cloud.uploads['staff_members'], isNull);
      expect(cloud.uploads['people']!.single['name'], 'Ali Raza');

      cloud.migrated = true;
      sync.didChangeAppLifecycleState(AppLifecycleState.resumed);
      await sync.sync();
      expect(sync.status, SyncState.synced);
      expect(sync.error, isNull);
      expect((cloud.uploads['staff_members']!.single['role'], cloud.uploads['staff_members']!.single['per']), ('Cashier', 'month'));
      final advance = cloud.uploads['staff_adjustments']!.single;
      expect((advance['kind'], advance['amount'], advance['per_month'], advance['month']), ('advance', 12000, 4000, dayCode(thisMonth)));
      expect(advance['created_by'], '00000000-0000-4000-8000-000000000010');
      expect(cloud.uploads['staff_payments']!.single['month'], dayCode(thisMonth));
      expect(await repo.db.query('sync_outbox'), isEmpty);
      sync.dispose();
    });
  });
}
