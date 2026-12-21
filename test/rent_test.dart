import 'dart:convert';
import 'dart:io';

import 'package:keepflow/core/utils/formatters.dart';
import 'package:keepflow/data/db/app_database.dart';
import 'package:keepflow/data/models/models.dart';
import 'package:keepflow/data/repositories/ledger_repository.dart';
import 'package:keepflow/services/cloud_sync.dart';
import 'package:keepflow/services/receipt_pdf.dart';
import 'package:keepflow/state/ledger_controller.dart';
import 'package:keepflow/state/rent_controller.dart';
import 'package:keepflow/state/settings_controller.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

final _made = DateTime(2026, 1, 1);

Tenancy tenancy({
  double rent = 25000,
  int dueDay = 10,
  required DateTime start,
  DateTime? end,
  double advance = 0,
  String id = 't1',
}) => Tenancy(
  id: id,
  accountId: 'a1',
  unitId: 'u1',
  personId: 'p1',
  rent: rent,
  dueDay: dueDay,
  advance: advance,
  startOn: start,
  endOn: end,
  createdAt: _made,
  updatedAt: _made,
);

var _n = 0;

RentPayment paid(double amount, DateTime at, {String? id}) => RentPayment(
  id: id ?? '0000000${_n++}-aaaa-4bbb-8ccc-dddddddddddd',
  accountId: 'a1',
  tenancyId: 't1',
  amount: amount,
  occurredAt: at,
  createdBy: 'me',
  createdAt: at,
  updatedAt: at,
);

RentChange raise(double amount, DateTime from) => RentChange(
  id: 'c${_n++}',
  accountId: 'a1',
  tenancyId: 't1',
  amount: amount,
  fromMonth: from,
  createdAt: _made,
  updatedAt: _made,
);

final _ali = Person(id: 'p1', accountId: 'a1', name: 'Ali Raza', phone: '0300 1234567', createdAt: _made, updatedAt: _made);

TenancyState state(Tenancy t, {List<RentPayment> payments = const [], List<RentChange> changes = const [], required DateTime now}) =>
    TenancyState.of(t, _ali, changes, payments, now: now);

List<(DateTime, double)> months(MonthlyDues d) => [for (final m in d.months) (m.month, m.paid)];

/// The cloud's REST API: without migration 0016 until [migrated].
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
    } else if (table.startsWith('rent_') && !migrated) {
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

  group('dues by month', () {
    test('a tenant who started 3 months ago and paid twice shows one month of arrears', () {
      final t = state(
        tenancy(start: DateTime(2027, 1, 10)),
        payments: [paid(25000, DateTime(2027, 1, 10)), paid(25000, DateTime(2027, 2, 12))],
        now: DateTime(2027, 4, 12),
      );
      expect(t.dues.months.map((m) => m.month), [for (var m = 1; m <= 4; m++) DateTime(2027, m)]);
      expect(t.dues.arrears, 25000, reason: 'March');
      expect(t.dues.owed, 50000, reason: 'March and April');
      expect(t.dues.current!.left, 25000);
      expect(t.dues.status, DueStatus.overdue);
      expect(t.dues.statusLabel, 'Overdue by 33 days', reason: 'since 10 March');
      expect(t.toCollect, 50000);

      // Before April's due day, April is not paid yet but only March is late.
      final early = state(t.tenancy, payments: t.payments, now: DateTime(2027, 4, 5));
      expect((early.dues.arrears, early.dues.lateDays), (25000, 26));
    });

    test('this month: paid, part paid, not paid and overdue by N days', () {
      final t = tenancy(start: DateTime(2027, 1, 10));
      final jan = [paid(25000, DateTime(2027, 1, 9))];
      DueStatus on(List<RentPayment> p, DateTime now) => state(t, payments: p, now: now).dues.status;
      expect(on(jan, DateTime(2027, 1, 20)), DueStatus.paid);
      expect(on(const [], DateTime(2027, 1, 10)), DueStatus.notPaid, reason: 'due today is not late yet');
      expect(state(t, now: DateTime(2027, 1, 14)).dues.statusLabel, 'Overdue by 4 days');
      expect(on([paid(10000, DateTime(2027, 1, 9))], DateTime(2027, 1, 10)), DueStatus.partPaid);
      expect(on(jan, DateTime(2027, 2, 3)), DueStatus.notPaid, reason: 'February is due on the 10th');
      expect(on(const [], DateTime(2026, 12, 30)), DueStatus.notStarted);
    });

    test('the first month is due on the start day when the due day has passed; the 31st is the last day', () {
      final late = state(tenancy(start: DateTime(2027, 1, 20), dueDay: 5), now: DateTime(2027, 2, 6));
      expect(late.dues.months.map((m) => m.dueOn), [DateTime(2027, 1, 20), DateTime(2027, 2, 5)]);
      final last = state(tenancy(start: DateTime(2027, 1, 31), dueDay: 31), now: DateTime(2027, 4, 30));
      expect(last.dues.months.map((m) => m.dueOn), [
        DateTime(2027, 1, 31),
        DateTime(2027, 2, 28),
        DateTime(2027, 3, 31),
        DateTime(2027, 4, 30),
      ]);
    });
  });

  group('part payments', () {
    test('a payment larger than one month covers the oldest unpaid month first, then the next', () {
      final p1 = paid(40000, DateTime(2027, 3, 15));
      final p2 = paid(20000, DateTime(2027, 3, 20));
      final t = state(tenancy(start: DateTime(2027, 1, 10)), payments: [p1, p2], now: DateTime(2027, 3, 25));
      expect(months(t.dues), [(DateTime(2027, 1), 25000), (DateTime(2027, 2), 25000), (DateTime(2027, 3), 10000)]);
      expect(t.dues.covers[p1.id], [(DateTime(2027, 1), 25000.0), (DateTime(2027, 2), 15000.0)]);
      expect(t.dues.covers[p2.id], [(DateTime(2027, 2), 10000.0), (DateTime(2027, 3), 10000.0)]);
      expect(t.dues.owed, 15000);
      expect(t.dues.arrears, 0);
      expect(t.dues.status, DueStatus.overdue, reason: 'March was due on the 10th');
    });

    test('part payments add up to the cent, and money ahead pays the next months', () {
      final t = state(
        tenancy(rent: 100, start: DateTime(2027, 1, 1), dueDay: 1),
        payments: [for (var i = 0; i < 3; i++) paid(33.33, DateTime(2027, 1, 2)), paid(0.01, DateTime(2027, 1, 3))],
        now: DateTime(2027, 1, 5),
      );
      expect(t.dues.current!.settled, isTrue);
      expect(t.dues.owed, 0);
      final ahead = state(
        tenancy(start: DateTime(2027, 1, 10)),
        payments: [paid(80000, DateTime(2027, 1, 5))],
        now: DateTime(2027, 1, 20),
      );
      expect(months(ahead.dues), [
        (DateTime(2027, 1), 25000),
        (DateTime(2027, 2), 25000),
        (DateTime(2027, 3), 25000),
        (DateTime(2027, 4), 5000),
      ]);
      expect(ahead.dues.paidUpTo, DateTime(2027, 3));
      expect(ahead.dues.next!.month, DateTime(2027, 4));
      expect(ahead.dues.next!.left, 20000);
      expect(ahead.toCollect, 20000, reason: 'nothing owed now: the next month');
      expect(ahead.dues.status, DueStatus.paid);
    });
  });

  test('a rent raised from next month leaves this month and earlier at the old amount', () {
    final t = tenancy(start: DateTime(2027, 1, 10));
    final s = state(
      t,
      changes: [raise(28000, DateTime(2027, 5))],
      payments: [for (var m = 1; m <= 6; m++) paid(25000, DateTime(2027, m, 10))],
      now: DateTime(2027, 6, 12),
    );
    expect([for (final m in s.dues.months) m.amount], [25000, 25000, 25000, 25000, 28000, 28000]);
    expect(s.dues.owed, 6000, reason: 'May and June are short by 3,000 each');
    expect(s.dues.unpaid.map((m) => (m.month, m.left)), [(DateTime(2027, 6), 6000)], reason: 'June paid off May first');
    expect(state(t, changes: s.changes, now: DateTime(2027, 4, 1)).rentNow, 25000);
    expect(state(t, changes: s.changes, now: DateTime(2027, 4, 1)).nextChange!.amount, 28000);
    // A second raise later on, and one made from the same month later wins.
    final again = state(
      t,
      changes: [raise(28000, DateTime(2027, 5)), raise(30000, DateTime(2028, 1)), raise(32000, DateTime(2028, 1))],
      now: DateTime(2028, 2, 1),
    );
    expect([again.plan.amountIn(DateTime(2027, 12)), again.plan.amountIn(DateTime(2028, 1))], [28000, 32000]);
  });

  test('a tenant who leaves stops owing from the month after; their history stays', () {
    final payments = [paid(25000, DateTime(2027, 1, 10)), paid(25000, DateTime(2027, 2, 10))];
    final left = state(
      tenancy(start: DateTime(2027, 1, 10), end: DateTime(2027, 3, 3)),
      payments: payments,
      now: DateTime(2027, 7, 1),
    );
    expect(left.left, isTrue);
    expect(left.dues.months.map((m) => m.month), [DateTime(2027, 1), DateTime(2027, 2), DateTime(2027, 3)]);
    expect(left.dues.owed, 25000, reason: 'the month they left is owed in full');
    expect(left.dues.current, isNull);
    expect(left.payments, hasLength(2));
    expect(left.dues.next!.month, DateTime(2027, 3));

    final paidUp = state(left.tenancy, payments: [...payments, paid(25000, DateTime(2027, 3, 3))], now: DateTime(2027, 7, 1));
    expect(paidUp.dues.status, DueStatus.settled);
    expect(paidUp.dues.next, isNull, reason: 'nothing more to remind about');
    expect(paidUp.plan.amountIn(DateTime(2027, 4)), 0);

    // A unit takes a new tenant; the one who left still owes and counts in arrears.
    final next = TenancyState.of(
      tenancy(id: 't2', start: DateTime(2027, 4, 1), dueDay: 1, rent: 27000),
      null,
      const [],
      const [],
      now: DateTime(2027, 7, 1),
    );
    final book = RentBook.of(
      units: [RentUnit(id: 'u1', accountId: 'a1', name: 'Flat 2', createdAt: _made, updatedAt: _made)],
      tenancies: [left.tenancy, next.tenancy],
      people: [_ali],
      changes: const [],
      payments: payments,
      costs: const [],
      now: DateTime(2027, 7, 1),
    );
    final unit = book.units.single;
    expect((unit.tenant!.id, unit.others.single.id), ('t2', 't1'));
    expect(book.arrears, 25000 + 27000 * 3, reason: 'March of the one who left, April to June of the new one');
    expect(book.expected, 27000);
  });

  test('the month view of the account: expected, collected, outstanding and arrears', () {
    final now = DateTime(2027, 3, 15);
    final a = tenancy(id: 'a', start: DateTime(2027, 1, 1), dueDay: 5, rent: 20000);
    final b = tenancy(id: 'b', start: DateTime(2027, 2, 1), dueDay: 20, rent: 30000);
    RentPayment pay(String t, double amount, DateTime at) => RentPayment(
      id: 'x${_n++}',
      accountId: 'a1',
      tenancyId: t,
      amount: amount,
      occurredAt: at,
      createdBy: 'me',
      createdAt: at,
      updatedAt: at,
    );
    final book = RentBook.of(
      units: [
        RentUnit(id: 'u1', accountId: 'a1', name: 'Flat 1', createdAt: _made, updatedAt: _made),
        RentUnit(id: 'u2', accountId: 'a1', name: 'Shop', createdAt: _made, updatedAt: _made),
        RentUnit(id: 'u3', accountId: 'a1', name: 'Flat 3', createdAt: _made, updatedAt: _made),
      ],
      tenancies: [a, b.copyWith(unitId: 'u2')],
      people: const [],
      changes: const [],
      payments: [
        pay('a', 40000, DateTime(2027, 2, 2)),
        pay('a', 10000, DateTime(2027, 3, 6)),
        pay('b', 30000, DateTime(2027, 3, 1)),
        pay('b', 12000, DateTime(2027, 3, 14)),
      ],
      costs: const [],
      now: now,
    );
    expect(book.expected, 50000);
    expect(book.collected, 52000, reason: 'paid in March, whatever month it was for');
    expect(book.outstanding, 10000 + 18000);
    expect(book.arrears, 0);
    expect(book.units.last.empty, isTrue);
    expect(book.counts, {DueStatus.overdue: 1, DueStatus.partPaid: 1});
  });

  test('the receipt shows the tenant, unit, month, amount and what is still outstanding', () async {
    final p1 = paid(30000, DateTime(2027, 2, 11), id: '1a2b3c4d-0000-4000-8000-000000000001');
    final p2 = paid(30000, DateTime(2027, 3, 12), id: '5e6f7a8b-0000-4000-8000-000000000002');
    final t = state(tenancy(start: DateTime(2027, 2, 10)), payments: [p1, p2], now: DateTime(2027, 6, 1));
    final unit = UnitState(
      RentUnit(id: 'u1', accountId: 'a1', name: 'Flat 2', address: '12 Mall Road', createdAt: _made, updatedAt: _made),
      t,
      const [],
      const [],
    );
    final r = rentReceipt(t, p2, unit: unit, issuer: 'Mall Road Flats', issuerLines: ['Abbas Khan']);
    expect((r.payer, r.about, r.number, r.amount), ('Ali Raza', 'Flat 2, 12 Mall Road', 'R-5E6F7A8B', 30000));
    expect(r.lines, [('Rent for March 2027 (rest)', 20000.0), ('Rent for April 2027 (part)', 10000.0)]);
    expect((r.outstanding, r.paidUpTo), (0, 'March 2027'), reason: 'as it stood on 12 March');
    final first = rentReceipt(t, p1, unit: unit, issuer: 'Mall Road Flats');
    expect(first.lines, [('Rent for February 2027', 25000.0), ('Rent for March 2027 (part)', 5000.0)]);
    expect((first.outstanding, first.paidUpTo), (0, 'February 2027'));
    expect(first.text, contains('Still outstanding: Nothing, paid up to February 2027'));
    final part = state(tenancy(start: DateTime(2027, 1, 10)), payments: [p1], now: DateTime(2027, 6, 1));
    final short = rentReceipt(part, p1, unit: unit, issuer: 'Mall Road Flats');
    expect(short.lines, [('Rent for January 2027', 25000.0), ('Rent for February 2027 (part)', 5000.0)]);
    expect((short.outstanding, short.outstandingFor), (20000, 'February 2027'));
    expect(short.text, contains('Still outstanding: Rs 20,000 for February 2027'));
    expect(r.text, contains('Received from Ali Raza'));
    expect(r.text, contains('Rent for March 2027 (rest): Rs 20,000'));
    final pdf = await ReceiptPdf.build(r);
    expect(String.fromCharCodes(pdf.take(5)), '%PDF-');
  });

  test('reminders and the message to the tenant', () {
    final t = state(tenancy(start: DateTime(2027, 1, 10)), payments: [paid(10000, DateTime(2027, 1, 10))], now: DateTime(2027, 2, 14));
    expect(rentReminderText(t, 'Flat 2', -35), 'Overdue by 35 days: Ali Raza owes Rs 40,000 rent, Flat 2');
    expect(rentAskText(t, 'Flat 2'), contains('overdue: Rs 40,000 for January and February 2027'));
    final upcoming = state(tenancy(start: DateTime(2027, 1, 10)), payments: [paid(25000, DateTime(2027, 1, 10))], now: DateTime(2027, 2, 7));
    expect(rentReminderText(upcoming, 'Flat 2', 3), 'Due in 3 days: rent of Rs 25,000 from Ali Raza, Flat 2');
    expect(rentAskText(upcoming, 'Flat 2'), contains('Rs 25,000 for February 2027, is due on 10 February'));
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
    late RentController rent;

    setUp(() async {
      dir = await Directory.systemTemp.createTemp('cash_flow_rent');
      SharedPreferences.setMockInitialValues({});
      final settings = SettingsController(await SharedPreferences.getInstance());
      final db = await AppDatabase.openWith(databaseFactoryFfi, '${dir.path}/cash_flow.db');
      repo = LedgerRepository(db, Actor(settings.userId, 'Ali'));
      ledger = LedgerController(repo, settings);
      await ledger.load();
      await ledger.selectAccount(await ledger.createAccount('Flats', type: AccountType.rent));
      rent = RentController(ledger);
      await rent.load();
    });

    tearDown(() async {
      rent.dispose();
      await repo.db.close();
      await dir.delete(recursive: true);
    });

    test('a tenant added with a new unit, collected from, raised, then leaving; and the reminder', () async {
      final start = DateTime(today.year, today.month - 2);
      final t = await rent.addTenancy(
        newUnit: (name: 'Flat 2', address: '12 Mall Road'),
        newPerson: (name: 'Sara Ahmed', phone: '0321 7654321'),
        rent: 20000,
        dueDay: 1,
        startOn: start,
      );
      final unit = rent.book.units.single;
      expect((unit.unit.name, unit.tenant?.name), ('Flat 2', 'Sara Ahmed'));
      expect(rent.book.unit(unit.unit.id)!.tenant!.dues.unpaid.length, 3);

      await rent.collect(t, amount: 30000, at: today);
      final s = rent.tenancy(t.id)!;
      expect(s.dues.owed, 30000);
      expect(s.dues.covers[s.payments.single.id], [(start, 20000.0), (DateTime(start.year, start.month + 1), 10000.0)]);

      final due = (await rentDue(repo)).single;
      expect(due.key, 'rent:${t.id}:${dayCode(DateTime(start.year, start.month + 1))}');
      expect(due.due, DateTime(start.year, start.month + 1, 1));
      expect(due.say(-5), 'Overdue by 5 days: Sara Ahmed owes ${Fmt.money(30000)} rent, Flat 2');

      await rent.changeRent(t, amount: 22000, fromMonth: DateTime(today.year, today.month + 1));
      expect(rent.tenancy(t.id)!.nextChange!.amount, 22000);
      expect(rent.tenancy(t.id)!.dues.owed, 30000, reason: 'earlier months keep the old amount');

      await rent.leave(t, endOn: today, advanceBack: 'kept', keptForRent: 30000);
      final left = rent.tenancy(t.id)!;
      expect((left.dues.owed, left.payments.length, left.payments.last.note), (0, 2, 'From the advance'));
      expect(await rentDue(repo), isEmpty, reason: 'nothing left to remind once settled');
      expect(rent.book.unit(unit.unit.id)!.tenant?.id, t.id, reason: 'the tenant stays until the day they leave');

      await rent.stay(left.tenancy);
      final back = rent.tenancy(t.id)!;
      expect((back.tenancy.endOn, back.tenancy.advanceBack, back.payments.length, back.dues.owed), (null, '', 1, 30000),
          reason: 'the advance is held again, so the rent paid from it is owed again');
    });

    test('a database from before Rent and Tenants upgrades with nothing changed, and old backups restore', () async {
      final home = (await repo.accounts()).firstWhere((a) => a.name == 'Personal');
      await repo.addEntry(accountId: home.id, type: EntryType.cashOut, amount: 120, note: 'Milk', occurredAt: today);
      final before = await repo.dump();
      // Back to version 9: without this phase's tables, or any later.
      for (final t in [...AppDatabase.rentTables, ...AppDatabase.feeTables, ...AppDatabase.staffTables, ...AppDatabase.projectTables, ...AppDatabase.invoiceTables, ...AppDatabase.groceryTables, ...AppDatabase.bookingTables, ...AppDatabase.clinicTables]) {
        before.remove(t);
        await repo.db.execute('DROP TABLE $t');
      }
      await repo.db.delete('sync_outbox');
      await repo.db.setVersion(9);
      await repo.db.close();

      final db = await AppDatabase.openWith(databaseFactoryFfi, '${dir.path}/cash_flow.db');
      repo = LedgerRepository(db, repo.actor);
      expect(await db.getVersion(), AppDatabase.version);
      expect((await repo.entries(accountId: home.id)).single.note, 'Milk');
      for (final t in AppDatabase.rentTables) {
        expect(await db.query(t), isEmpty);
      }
      expect(await db.query('sync_outbox'), isEmpty, reason: 'nothing new to upload for old data');

      await db.insert('rent_units', {
        'id': LedgerRepository.newId(),
        'account_id': home.id,
        'name': 'Shop 3',
        'created_at': isoNow(),
        'updated_at': isoNow(),
      });
      expect([for (final r in await db.query('sync_outbox')) r['tbl']], ['rent_units']);
      await repo.restore(before);
      expect(await db.query('rent_units'), isEmpty);
      expect((await repo.entries(accountId: home.id)).single.amount, 120);
    });

    test('sync: rent waits for migration 0016, then units, tenants and payments upload', () async {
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

      final t = await rent.addTenancy(
        newUnit: (name: 'Flat 1', address: ''),
        newPerson: (name: 'Ali Raza', phone: ''),
        rent: 25000,
        dueDay: 5,
        startOn: today,
      );
      await rent.collect(t, amount: 25000, at: today, note: 'Cash');
      await rent.addCost(rent.book.units.single.unit, what: 'Paint', amount: 4000, at: today);
      final sync = _Cloud(ledger, ledger.settings);
      await sync.start();
      expect(sync.status, SyncState.synced);
      expect(sync.error, isNull);
      expect(cloud.uploads['rent_units'], isNull);
      expect(cloud.uploads['people']!.single['name'], 'Ali Raza');

      cloud.migrated = true;
      sync.didChangeAppLifecycleState(AppLifecycleState.resumed);
      await sync.sync();
      expect(sync.status, SyncState.synced);
      expect(sync.error, isNull);
      expect(cloud.uploads['rent_units']!.single['name'], 'Flat 1');
      expect(cloud.uploads['rent_tenancies']!.single['start_on'], dayCode(today));
      final paid = cloud.uploads['rent_payments']!.single;
      expect((paid['amount'], paid['note'], paid['created_by']), (25000, 'Cash', '00000000-0000-4000-8000-000000000010'));
      expect(cloud.uploads['rent_costs']!.single['created_by'], '00000000-0000-4000-8000-000000000010');
      expect(await repo.db.query('sync_outbox'), isEmpty);
      sync.dispose();
    });
  });
}
