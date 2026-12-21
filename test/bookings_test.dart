import 'dart:convert';
import 'dart:io';

import 'package:keepflow/core/utils/formatters.dart';
import 'package:keepflow/data/db/app_database.dart';
import 'package:keepflow/data/models/models.dart';
import 'package:keepflow/data/repositories/booking_repository.dart';
import 'package:keepflow/data/repositories/ledger_repository.dart';
import 'package:keepflow/services/booking_pdf.dart';
import 'package:keepflow/services/cloud_sync.dart';
import 'package:keepflow/state/booking_controller.dart';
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

BookingItem thing(String id, String name, {ChargeBy by = ChargeBy.day, required double rate, int quantity = 1, double deposit = 0}) =>
    BookingItem(
      id: id,
      accountId: 'a1',
      name: name,
      charge: by,
      rate: rate,
      quantity: quantity,
      deposit: deposit,
      createdAt: _made,
      updatedAt: _made,
    );

final _hall = thing('hall', 'Hall', by: ChargeBy.booking, rate: 50000);
final _chairs = thing('chairs', 'Chairs', rate: 20, quantity: 200);
final _generator = thing('gen', 'Generator', by: ChargeBy.hour, rate: 1500);

Booking booking(
  String id, {
  String person = 'p1',
  required DateTime from,
  DateTime? to,
  bool timed = false,
  double discount = 0,
  double deposit = 0,
  DateTime? out,
  DateTime? back,
  DateTime? cancelled,
  DateTime? made,
}) => Booking(
  id: id,
  accountId: 'a1',
  personId: person,
  startsAt: from,
  endsAt: to ?? from,
  timed: timed,
  discount: discount,
  deposit: deposit,
  outAt: out,
  returnedAt: back,
  cancelledAt: cancelled,
  createdBy: 'me',
  createdAt: made ?? _made,
  updatedAt: made ?? _made,
);

BookingLine line(String booking, BookingItem item, int quantity, {double? rate}) => BookingLine(
  id: 'l${_n++}',
  accountId: 'a1',
  bookingId: booking,
  itemId: item.id,
  name: item.name,
  quantity: quantity,
  rate: rate ?? item.rate,
  charge: item.charge,
  sortOrder: _n,
  createdAt: _made,
  updatedAt: _made,
);

BookingCharge charge(String booking, ChargeKind kind, double amount, {String what = ''}) => BookingCharge(
  id: 'c${_n++}',
  accountId: 'a1',
  bookingId: booking,
  what: what,
  amount: amount,
  kind: kind,
  createdAt: _made,
  updatedAt: _made,
);

BookingPayment pay(String booking, double amount, DateTime at, {BookingPayKind kind = BookingPayKind.payment}) => BookingPayment(
  id: 'x${_n++}',
  accountId: 'a1',
  bookingId: booking,
  receiptId: '0000000${_n++}-aaaa-4bbb-8ccc-dddddddddddd',
  amount: amount,
  kind: kind,
  occurredAt: at,
  createdBy: 'me',
  createdAt: at,
  updatedAt: at,
);

/// The cloud's REST API: without migration 0022 until [migrated].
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
    } else if (table.startsWith('booking') && !migrated) {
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

  final now = DateTime(2027, 1, 3, 12);
  DateTime jan(int day, [int hour = 0]) => DateTime(2027, 1, day, hour);

  BookingBook book(
    List<Booking> bookings, {
    List<BookingLine> lines = const [],
    List<BookingCharge> charges = const [],
    List<BookingPayment> payments = const [],
    DateTime? at,
  }) => BookingBook.of(
    items: [_hall, _chairs, _generator],
    bookings: bookings,
    lines: lines,
    charges: charges,
    payments: payments,
    people: [_ali, _sara],
    now: at ?? now,
  );

  test('a hall at 50,000 a booking and 100 chairs at 20 a day for 2 days is 54,000; 20,000 down leaves 34,000; hours round up', () {
    final b = book(
      [
        booking('b1', from: jan(5), to: jan(6)),
        booking('b2', from: jan(8, 10), to: DateTime(2027, 1, 8, 15, 30), timed: true, discount: 500),
      ],
      lines: [line('b1', _hall, 1), line('b1', _chairs, 100), line('b2', _generator, 1)],
      charges: [charge('b2', ChargeKind.extra, 1000, what: 'Delivery')],
      payments: [pay('b1', 20000, jan(2))],
    );
    final hall = b.booking('b1')!;
    expect((hall.length.days, hall.total, hall.paid, hall.balance), (2, 54000.0, 20000.0, 34000.0));
    expect(lineHow(hall.drafts[1], hall.length), '100 x ${Fmt.money(20)} a day x 2 days');
    final gen = b.booking('b2')!;
    expect(gen.length.hours, 6, reason: '5 hours 30 minutes is charged as 6');
    expect((gen.sums.thingsAmount, gen.sums.chargesAmount, gen.sums.discountAmount, gen.total), (9000.0, 1000.0, 500.0, 9500.0));
    expect((b.toCollect, b.valueThisMonth, b.receivedThisMonth), (43500.0, 63500.0, 20000.0));
  });

  test('with 200 chairs and 150 out on the 5th and 6th, only 50 are free on the 6th; a return or a cancellation frees them', () {
    final b = book([booking('b1', from: jan(5), to: jan(6))], lines: [line('b1', _chairs, 150)]);
    expect(b.free('chairs', bookingSpan(jan(6), jan(6))), 50);
    expect(b.free('chairs', bookingSpan(jan(4), jan(5))), 50);
    expect(b.free('chairs', bookingSpan(jan(7), jan(8))), 200, reason: 'the day after the last day is free');
    expect(b.free('chairs', bookingSpan(jan(6), jan(6)), except: 'b1'), 200, reason: 'a booking being changed does not count against itself');

    final hours = book(
      [booking('g1', from: jan(5, 9), to: jan(5, 13), timed: true)],
      lines: [line('g1', _generator, 1)],
    );
    expect(hours.free('gen', bookingSpan(jan(5, 13), jan(5, 18), timed: true)), 1, reason: 'one hire ends as the next starts');
    expect(hours.free('gen', bookingSpan(jan(5, 12), jan(5, 18), timed: true)), 0);

    final cancelled = book([booking('b1', from: jan(5), to: jan(6), cancelled: jan(2))], lines: [line('b1', _chairs, 150)]);
    expect(cancelled.free('chairs', bookingSpan(jan(6), jan(6))), 200);
    final early = book([booking('b1', from: jan(5), to: jan(6), out: jan(5), back: jan(5, 20))], lines: [line('b1', _chairs, 150)]);
    expect((early.free('chairs', bookingSpan(jan(5), jan(5))), early.free('chairs', bookingSpan(jan(6), jan(6)))), (50, 200));
  });

  test('two bookings made offline for the same last 50 chairs both stay, both overbooked by 50, until one is cancelled', () {
    final both = book(
      [
        booking('b1', from: jan(5), to: jan(6)),
        booking('b2', from: jan(6), made: jan(2, 10)),
        booking('b3', from: jan(6), made: jan(2, 11)),
      ],
      lines: [line('b1', _chairs, 150), line('b2', _chairs, 50), line('b3', _chairs, 50)],
    );
    expect([for (final id in ['b2', 'b3']) (both.booking(id)!.overBy, both.booking(id)!.overWhat)], [(50, 'Chairs'), (50, 'Chairs')]);
    expect(both.overbooked, hasLength(3), reason: 'every booking on that day says so');

    final fixed = book(
      [booking('b1', from: jan(5), to: jan(6)), booking('b2', from: jan(6)), booking('b3', from: jan(6), cancelled: jan(3))],
      lines: [line('b1', _chairs, 150), line('b2', _chairs, 50), line('b3', _chairs, 50)],
    );
    expect(fixed.overbooked, isEmpty);
  });

  test('chairs back a day late add 2,000 at the booking rate; a price per booking adds nothing; hours late by the hour', () {
    final b = book([booking('b1', from: jan(5), to: jan(6), out: jan(5))], lines: [line('b1', _hall, 1), line('b1', _chairs, 100)], at: jan(7, 9));
    final s = b.booking('b1')!;
    expect((s.late, s.lateDays, s.statusLabel), (true, 1, 'Late by 1 day'));
    expect(s.lateChargeAt(jan(7, 18)), 2000);
    expect(s.lateChargeAt(jan(6, 22)), 0, reason: 'back on its last day');
    expect(b.free(_chairs.id, bookingSpan(jan(7), jan(7))), 100, reason: 'still out, so not free on the late day');

    final returned = book(
      [booking('b1', from: jan(5), to: jan(6), out: jan(5), back: jan(7, 18))],
      lines: [line('b1', _hall, 1), line('b1', _chairs, 100)],
      charges: [charge('b1', ChargeKind.late, 2000)],
      at: jan(8),
    );
    expect((returned.booking('b1')!.total, returned.booking('b1')!.late), (56000.0, false));

    final g = book([booking('g1', from: jan(5, 9), to: jan(5, 13), timed: true, out: jan(5, 9))], lines: [line('g1', _generator, 1)]);
    expect(g.booking('g1')!.lateChargeAt(jan(5, 14, ).add(const Duration(minutes: 10))), 3000, reason: '1 hour 10 minutes late is 2 hours');
  });

  test('a deposit of 10,000 is held apart; 1,500 for damage gives 8,500 back, and only the 1,500 kept is income', () {
    final held = book(
      [booking('b1', from: jan(5), to: jan(6), deposit: 10000, out: jan(5))],
      lines: [line('b1', _chairs, 100)],
      payments: [pay('b1', 4000, jan(2)), pay('b1', 10000, jan(2), kind: BookingPayKind.deposit)],
    );
    final h = held.booking('b1')!;
    expect((h.depositHeld, h.depositDue, h.paid, h.balance), (10000.0, 0.0, 4000.0, 0.0));
    expect((held.depositsHeld, held.receivedThisMonth), (10000.0, 4000.0), reason: 'the deposit is never income while held');

    final back = book(
      [booking('b1', from: jan(5), to: jan(6), deposit: 10000, out: jan(5), back: jan(6, 18))],
      lines: [line('b1', _chairs, 100)],
      charges: [charge('b1', ChargeKind.damage, 1500, what: '3 chairs broken')],
      payments: [
        pay('b1', 4000, jan(2)),
        pay('b1', 10000, jan(2), kind: BookingPayKind.deposit),
        pay('b1', 8500, jan(6, 18), kind: BookingPayKind.depositBack),
      ],
      at: jan(8),
    );
    final r = back.booking('b1')!;
    expect((r.total, r.depositHeld, r.depositKept, r.paid, r.balance), (5500.0, 0.0, 1500.0, 5500.0, 0.0));
    expect((back.depositsHeld, back.receivedIn(jan(1), jan(31))), (0.0, 5500.0));
    expect(back.depositsSettled(jan(1), jan(31)).single.$2, 8500);
  });

  test('a booking cancelled with 5,000 of a 20,000 advance kept: 15,000 given back, 5,000 income, its dates free', () {
    final b = book(
      [booking('b1', from: jan(5), to: jan(6), cancelled: jan(3, 9))],
      lines: [line('b1', _hall, 1), line('b1', _chairs, 100)],
      payments: [pay('b1', 20000, jan(2)), pay('b1', 15000, jan(3, 9), kind: BookingPayKind.refund)],
    );
    final s = b.booking('b1')!;
    expect((s.status, s.paid, s.value, s.balance), (BookingStatus.cancelled, 5000.0, 5000.0, 0.0));
    expect((b.receivedThisMonth, b.toCollect, b.free('chairs', bookingSpan(jan(5), jan(6)))), (5000.0, 0.0, 200));
    expect(b.month(jan(1)).count, 0, reason: 'a cancelled booking is not counted as a booking');
  });

  test('the booking slip shows the dates, the things, the total, paid and balance; the final bill the deposit', () async {
    final b = book(
      [booking('b1', from: jan(5), to: jan(6), deposit: 5000)],
      lines: [line('b1', _hall, 1), line('b1', _chairs, 100)],
      payments: [pay('b1', 20000, jan(2))],
    );
    final paper = bookingPaper(b.booking('b1')!, issuer: 'Royal Hall');
    expect(paper.title, 'Booking slip');
    expect(
      paper.text,
      allOf([
        contains('When: ${Fmt.dayShort(jan(5))} to ${Fmt.dayShort(jan(6))} (2 days)'),
        contains('Hall, 1 x ${Fmt.money(50000)} a booking: ${Fmt.money(50000)}'),
        contains('Chairs, 100 x ${Fmt.money(20)} a day x 2 days: ${Fmt.money(4000)}'),
        contains('Total: ${Fmt.money(54000)}'),
        contains('Paid: ${Fmt.money(20000)}'),
        contains('Balance: ${Fmt.money(34000)}'),
        contains('Security deposit to pay: ${Fmt.money(5000)}'),
      ]),
    );
    final pdf = await BookingPdf.paper(paper);
    expect(String.fromCharCodes(pdf.take(5)), '%PDF-');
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
    late BookingController c;
    late BookingItem hall, chairs;

    setUp(() async {
      dir = await Directory.systemTemp.createTemp('cash_flow_bookings');
      SharedPreferences.setMockInitialValues({});
      final settings = SettingsController(await SharedPreferences.getInstance());
      final db = await AppDatabase.openWith(databaseFactoryFfi, '${dir.path}/cash_flow.db');
      repo = LedgerRepository(db, Actor(settings.userId, 'Ali'));
      ledger = LedgerController(repo, settings);
      await ledger.load();
      await ledger.selectAccount(await ledger.createAccount('Royal Hall', type: AccountType.bookings));
      c = BookingController(ledger);
      await c.load();
      hall = await c.saveItem(name: 'Hall', by: ChargeBy.booking, rate: 50000, quantity: 1, deposit: 10000);
      chairs = await c.saveItem(name: 'Chairs', by: ChargeBy.day, rate: 20, quantity: 200);
    });

    tearDown(() async {
      c.dispose();
      await repo.db.close();
      await dir.delete(recursive: true);
    });

    LineDraft of(BookingItem i, int quantity) => (itemId: i.id, name: i.name, quantity: quantity, rate: i.rate, by: i.charge);

    Future<Booking> make(DateTime from, DateTime to, List<LineDraft> lines, {String? personId, double deposit = 0}) => c.save(
      personId: personId,
      newPerson: personId == null ? (name: 'Ali Raza', phone: '0300 1234567', email: '') : null,
      starts: from,
      ends: to,
      lines: lines,
      deposit: deposit,
    );

    test('more than is free is refused with how many are free; payments with a Cash In line, the return and a cancellation', () async {
      final d5 = dayAfter(day, 5), d6 = dayAfter(day, 6);
      final big = await make(d5, d6, [of(hall, 1), of(chairs, 150)], deposit: 10000);
      await expectLater(
        make(d6, d6, [of(chairs, 100)], personId: big.personId),
        throwsA(isA<BookingFull>().having((e) => (e.free, e.asked), 'free', (50, 100))),
      );
      await c.save(id: big.id, personId: big.personId, starts: d5, ends: d6, lines: [of(hall, 1), of(chairs, 100)], deposit: 10000);
      expect(c.booking(big.id)!.total, 54000, reason: 'a change does not count against itself');
      expect(c.booking(big.id)!.lines, hasLength(2));

      final home = ledger.accounts.firstWhere((a) => a.name == 'Personal');
      final receipt = await c.receive(bookingId: big.id, payment: 20000, deposit: 10000, at: day, cashBook: home);
      var b = c.booking(big.id)!;
      expect((b.paid, b.balance, b.depositHeld, c.book.receipt(receipt)!.amount), (20000.0, 34000.0, 10000.0, 30000.0));
      final cashIn = (await repo.entries(accountId: home.id)).single;
      expect((cashIn.amount, cashIn.type), (20000.0, EntryType.cashIn), reason: 'the deposit is not written in the cash book');

      await c.handOver(b.booking, d5);
      await c.receive(bookingId: big.id, payment: 34000, at: d6);
      final back = dayAfter(d6, 1);
      await c.returned(c.booking(big.id)!.booking, at: back, late: c.booking(big.id)!.lateChargeAt(back), damage: 1500, depositBack: 8500);
      b = c.booking(big.id)!;
      expect((b.status, b.lateCharged, b.total, b.depositKept, b.paid, b.balance), (BookingStatus.returned, 2000.0, 57500.0, 1500.0, 55500.0, 2000.0));
      expect(bookingPaper(b, issuer: 'Royal Hall').title, 'Final bill');

      final small = await make(dayAfter(day, 10), dayAfter(day, 10), [of(chairs, 200)]);
      final r2 = await c.receive(bookingId: small.id, payment: 2000, at: day, cashBook: home);
      await expectLater(c.deleteReceipt(r2), completes);
      expect((await repo.entries(accountId: home.id)).length, 1, reason: 'taking a payment back takes its Cash In line too');
      final r3 = await c.receive(bookingId: small.id, payment: 4000, at: day, cashBook: home);
      await expectLater(c.saveItem(id: chairs.id, name: 'Chairs', by: ChargeBy.day, rate: 20, quantity: 150), throwsA(isA<BookingLocked>()));
      await c.cancel(c.booking(small.id)!.booking, at: day, keep: 1000);
      final s = c.booking(small.id)!;
      expect((s.status, s.refunded, s.paid), (BookingStatus.cancelled, 3000.0, 1000.0));
      final given = (await repo.entries(accountId: home.id)).where((e) => e.type == EntryType.cashOut).single;
      expect(given.amount, 3000, reason: 'what is given back comes out of the cash book it went into');
      await expectLater(c.deleteReceipt(r3), throwsA(isA<BookingLocked>()));
      expect(c.book.free(chairs.id, bookingSpan(dayAfter(day, 10), dayAfter(day, 10))), 200);
    });

    test('I am reminded the day before a booking, while something is not back, and while money is owed after the return', () async {
      final soon = await make(dayAfter(day, 3), dayAfter(day, 4), [of(chairs, 10)]);
      final out = await make(dayAfter(day, -3), dayAfter(day, -1), [of(hall, 1)], personId: soon.personId);
      await c.handOver(out, dayAfter(day, -3));
      var due = {for (final d in await bookingsDue(repo)) d.key: d};
      expect(due.keys.toSet(), {'bookings:start:${soon.id}', 'bookings:back:${out.id}'});
      final start = due['bookings:start:${soon.id}']!;
      expect((start.due, start.nudge, start.say(0)), (dayAfter(day, 2), true, 'Tomorrow: Ali Raza, 10 Chairs'));
      expect(due['bookings:back:${out.id}']!.say(-1), 'Not back, 1 day late: Hall from Ali Raza');

      await c.returned(c.booking(out.id)!.booking, at: day);
      due = {for (final d in await bookingsDue(repo)) d.key: d};
      final owed = due['bookings:owed:${out.id}']!;
      expect(owed.say(0), 'Unpaid: Ali Raza owes ${Fmt.money(50000)} for the booking of ${Fmt.dayShort(dayAfter(day, -3))}');
      await c.receive(bookingId: out.id, payment: 50000, at: day);
      expect((await bookingsDue(repo)).map((d) => d.key), ['bookings:start:${soon.id}']);
    });

    test('a database from before Bookings upgrades with nothing changed, and old backups restore', () async {
      final home = (await repo.accounts()).firstWhere((a) => a.name == 'Personal');
      await repo.addEntry(accountId: home.id, type: EntryType.cashOut, amount: 120, note: 'Milk', occurredAt: day);
      final before = await repo.dump();
      // Back to version 15: without this phase's tables.
      for (final t in [...AppDatabase.bookingTables, ...AppDatabase.clinicTables]) {
        before.remove(t);
        await repo.db.execute('DROP TABLE $t');
      }
      await repo.db.delete('sync_outbox');
      await repo.db.setVersion(15);
      await repo.db.close();

      final db = await AppDatabase.openWith(databaseFactoryFfi, '${dir.path}/cash_flow.db');
      repo = LedgerRepository(db, repo.actor);
      expect(await db.getVersion(), AppDatabase.version);
      expect((await repo.entries(accountId: home.id)).single.note, 'Milk');
      for (final t in [...AppDatabase.bookingTables, ...AppDatabase.clinicTables]) {
        expect(await db.query(t), isEmpty);
      }
      expect(await db.query('sync_outbox'), isEmpty, reason: 'nothing new to upload for old data');

      await BookingRepository(repo).saveItem(accountId: home.id, name: 'Tent', by: ChargeBy.day, rate: 3000, quantity: 4);
      expect([for (final r in await db.query('sync_outbox')) r['tbl']], ['booking_items']);
      await repo.restore(before);
      expect(await db.query('booking_items'), isEmpty);
      expect((await repo.entries(accountId: home.id)).single.amount, 120);
    });

    test('sync: bookings wait for migration 0022, then upload; the same last chairs booked on another device both show overbooked', () async {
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

      final d5 = dayAfter(day, 5), d6 = dayAfter(day, 6);
      final first = await make(d5, d6, [of(chairs, 150)]);
      final mine = await make(d6, d6, [of(chairs, 50)], personId: first.personId);
      await c.receive(bookingId: mine.id, payment: 1000, at: day);
      final sync = _Cloud(ledger, ledger.settings);
      await sync.start();
      expect((sync.status, sync.error), (SyncState.synced, null));
      expect(cloud.uploads['bookings'], isNull);
      expect(cloud.uploads['people']!.single['name'], 'Ali Raza');

      cloud.migrated = true;
      final stamp = DateTime.now().toUtc().toIso8601String();
      const theirs = '00000000-0000-4000-8000-0000000000aa';
      cloud.theirs['bookings'] = [
        {
          'id': theirs,
          'account_id': ledger.current!.id,
          'person_id': first.personId,
          'starts_at': d6.toUtc().toIso8601String(),
          'ends_at': d6.toUtc().toIso8601String(),
          'timed': 0,
          'place': '',
          'discount': 0,
          'deposit': 0,
          'note': '',
          'out_at': null,
          'returned_at': null,
          'cancelled_at': null,
          'created_by': '00000000-0000-4000-8000-000000000020',
          'created_at': stamp,
          'updated_at': stamp,
          'deleted_at': null,
        },
      ];
      cloud.theirs['booking_lines'] = [
        {
          'id': BookingRepository.partId(theirs, 'line:0'),
          'account_id': ledger.current!.id,
          'booking_id': theirs,
          'item_id': chairs.id,
          'name': 'Chairs',
          'quantity': 50,
          'rate': 20,
          'charge': 'day',
          'sort_order': 0,
          'created_at': stamp,
          'updated_at': stamp,
          'deleted_at': null,
        },
      ];
      sync.didChangeAppLifecycleState(AppLifecycleState.resumed);
      await sync.sync();
      expect((sync.status, sync.error), (SyncState.synced, null));
      expect(cloud.uploads['bookings'], hasLength(2));
      expect(cloud.uploads['booking_lines'], hasLength(2));
      expect(cloud.uploads['booking_items'], hasLength(2));
      final up = cloud.uploads['booking_payments']!.single;
      expect((up['amount'], up['kind'], up['created_by']), (1000, 'payment', '00000000-0000-4000-8000-000000000010'));
      expect(await repo.db.query('sync_outbox'), isEmpty);

      await c.load();
      expect((c.booking(mine.id)!.overBy, c.booking(theirs)!.overBy), (50, 50), reason: 'both stay, both marked');
      await c.cancel(c.booking(theirs)!.booking, at: day);
      expect(c.book.overbooked, isEmpty);
      sync.dispose();
    });
  });
}
