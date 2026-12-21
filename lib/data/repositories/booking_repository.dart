import 'dart:math' as math;

import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:uuid/uuid.dart';

import '../../core/utils/formatters.dart';
import '../../state/bookings.dart';
import '../models/models.dart';
import 'ledger_repository.dart';

/// Refused: more of a thing than is free on those dates.
class BookingFull implements Exception {
  final String itemId;
  final String what;
  final int free;
  final int asked;

  const BookingFull(this.itemId, this.what, this.free, this.asked);

  String get message => free == 0
      ? 'No $what ${what.endsWith('s') ? 'are' : 'is'} free on those dates.'
      : 'Only $free of $what ${free == 1 ? 'is' : 'are'} free on those dates, not $asked.';

  @override
  String toString() => message;
}

/// Refused: a booking that is back or cancelled, or money that does not add up.
class BookingLocked implements Exception {
  final String message;
  const BookingLocked(this.message);

  @override
  String toString() => message;
}

typedef NewPerson = ({String name, String phone, String email});

/// Nothing here writes to `entries`, except the Cash In line a payment is asked to write.
class BookingRepository {
  final LedgerRepository ledger;

  BookingRepository(this.ledger);

  Database get db => ledger.db;

  /// The same on every device, so two changing one booking offline write the same rows: 'line:n', 'extra:n', 'late:0', 'damage:0'.
  static String partId(String bookingId, String part) => const Uuid().v5(Namespace.url.value, 'cashflow:booking:$bookingId:$part');

  static double cents(double v) => (v * 100).roundToDouble() / 100;

  static Map<String, Object?> get _gone {
    final now = isoNow();
    return {'deleted_at': now, 'updated_at': now};
  }

  static Future<List<Map<String, Object?>>> _rows(DatabaseExecutor ex, String table, String accountId, [String orderBy = 'created_at']) =>
      ex.query(table, where: 'deleted_at IS NULL AND account_id = ?', whereArgs: [accountId], orderBy: orderBy);

  Future<List<BookingItem>> items(String accountId) async => [
    for (final r in await _rows(db, 'booking_items', accountId, 'name COLLATE NOCASE')) BookingItem.fromRow(r),
  ];

  Future<List<Booking>> bookings(String accountId) async => [
    for (final r in await _rows(db, 'bookings', accountId, 'starts_at')) Booking.fromRow(r),
  ];

  Future<List<BookingLine>> lines(String accountId) async => [
    for (final r in await _rows(db, 'booking_lines', accountId, 'booking_id, sort_order')) BookingLine.fromRow(r),
  ];

  Future<List<BookingCharge>> charges(String accountId) async => [
    for (final r in await _rows(db, 'booking_charges', accountId, 'booking_id, sort_order')) BookingCharge.fromRow(r),
  ];

  Future<List<BookingPayment>> payments(String accountId) async => [
    for (final r in await _rows(db, 'booking_payments', accountId, 'occurred_at, created_at')) BookingPayment.fromRow(r),
  ];

  Future<BookingBook> book(String accountId, {DateTime? now}) => _book(db, accountId, now: now);

  static Future<BookingBook> _book(DatabaseExecutor ex, String accountId, {DateTime? now}) async => BookingBook.of(
    items: [for (final r in await _rows(ex, 'booking_items', accountId)) BookingItem.fromRow(r)],
    bookings: [for (final r in await _rows(ex, 'bookings', accountId)) Booking.fromRow(r)],
    lines: [for (final r in await _rows(ex, 'booking_lines', accountId)) BookingLine.fromRow(r)],
    charges: [for (final r in await _rows(ex, 'booking_charges', accountId)) BookingCharge.fromRow(r)],
    payments: [for (final r in await _rows(ex, 'booking_payments', accountId)) BookingPayment.fromRow(r)],
    people: [for (final r in await _rows(ex, 'people', accountId)) Person.fromRow(r)],
    now: now,
  );

  Future<BookingItem> saveItem({
    required String accountId,
    String? id,
    required String name,
    required ChargeBy by,
    required double rate,
    required int quantity,
    double deposit = 0,
  }) async {
    final now = DateTime.now();
    final item = BookingItem(
      id: id ?? LedgerRepository.newId(),
      accountId: accountId,
      name: name.trim(),
      charge: by,
      rate: cents(rate < 0 ? 0 : rate),
      quantity: quantity < 1 ? 1 : quantity,
      deposit: cents(deposit < 0 ? 0 : deposit),
      createdAt: now,
      updatedAt: now,
    );
    if (item.name.isEmpty) throw ArgumentError('A thing needs a name');
    if (id != null) {
      final book = await _book(db, accountId, now: now);
      final ahead = [for (final h in book.holds) if (h.itemId == id && h.span.to.isAfter(now)) h];
      final most = ahead.fold(0, (m, h) => math.max(m, heldAt(ahead, id, h.span)));
      if (item.quantity < most) {
        throw BookingLocked('$most of these are booked at one time, so you need at least $most. Change or cancel a booking first.');
      }
    }
    if (id == null) {
      await db.insert('booking_items', item.toRow());
    } else {
      final row = item.toRow()..remove('created_at');
      await db.update('booking_items', row, where: 'id = ? AND account_id = ?', whereArgs: [id, accountId]);
    }
    return item;
  }

  /// Refused while a booking that is not back yet has it; the lines of past bookings keep its name.
  Future<void> deleteItem(BookingItem item) => db.transaction((txn) async {
    final using = await txn.rawQuery(
      '''SELECT 1 FROM booking_lines l JOIN bookings b ON b.id = l.booking_id
         WHERE l.item_id = ? AND l.deleted_at IS NULL AND b.deleted_at IS NULL
           AND b.cancelled_at IS NULL AND b.returned_at IS NULL LIMIT 1''',
      [item.id],
    );
    if (using.isNotEmpty) throw const BookingLocked('A booking that is not back yet has this. Change or cancel it first.');
    await txn.update('booking_items', _gone, where: 'id = ? AND account_id = ?', whereArgs: [item.id, item.accountId]);
  });

  static Future<Booking?> _booking(DatabaseExecutor ex, String id) async {
    final rows = await ex.query('bookings', where: 'id = ? AND deleted_at IS NULL', whereArgs: [id]);
    return rows.isEmpty ? null : Booking.fromRow(rows.first);
  }

  /// A new booking, or [id] changed. Refused with [BookingFull] when more of a thing is asked for than is free.
  Future<Booking> save({
    required String accountId,
    String? id,
    String? personId,
    NewPerson? newPerson,
    required DateTime starts,
    required DateTime ends,
    bool timed = false,
    String place = '',
    required List<LineDraft> lines,
    List<(String, double)> extras = const [],
    double discount = 0,
    double deposit = 0,
    String note = '',
  }) => db.transaction((txn) async {
    final kept = [for (final l in lines) if (l.quantity >= 1) l];
    if (kept.isEmpty) throw ArgumentError('A booking needs at least one thing');
    final from = timed ? starts : dayOf(starts);
    final to = timed ? ends : dayOf(ends);
    if (to.isBefore(from)) throw ArgumentError('A booking ends after it starts');
    final old = id == null ? null : await _booking(txn, id);
    if (id != null && old == null) throw StateError('This booking is no longer here');
    if (old != null && old.cancelled) throw const BookingLocked('A cancelled booking cannot be changed.');
    if (old != null && old.returned) throw const BookingLocked('This booking is back, so it can no longer be changed.');

    final book = await _book(txn, accountId);
    final span = bookingSpan(from, to, timed: timed);
    final asked = <String, int>{};
    for (final l in kept) {
      asked[l.itemId] = (asked[l.itemId] ?? 0) + l.quantity;
    }
    for (final MapEntry(key: itemId, value: n) in asked.entries) {
      final item = book.item(itemId);
      if (item == null) throw StateError('A thing in this booking is no longer here');
      final free = book.free(itemId, span, except: id);
      if (n > free) throw BookingFull(itemId, item.name, free, n);
    }

    final now = DateTime.now();
    var person = personId;
    if (newPerson != null && newPerson.name.trim().isNotEmpty) {
      final p = Person(
        id: LedgerRepository.newId(),
        accountId: accountId,
        name: newPerson.name.trim(),
        phone: newPerson.phone.trim(),
        email: newPerson.email.trim().toLowerCase(),
        createdAt: now,
        updatedAt: now,
      );
      await txn.insert('people', p.toRow());
      person = p.id;
    }
    if (person == null) throw ArgumentError('A booking needs a customer');
    final booking = Booking(
      id: old?.id ?? LedgerRepository.newId(),
      accountId: accountId,
      personId: person,
      startsAt: from,
      endsAt: to,
      timed: timed,
      place: place.trim(),
      discount: cents(discount < 0 ? 0 : discount),
      deposit: cents(deposit < 0 ? 0 : deposit),
      note: note.trim(),
      outAt: old?.outAt,
      createdBy: old?.createdBy ?? ledger.actor.id,
      createdAt: old?.createdAt ?? now,
      updatedAt: now,
    );
    if (old == null) {
      await txn.insert('bookings', booking.toRow());
    } else {
      await txn.update('bookings', booking.toRow(), where: 'id = ?', whereArgs: [booking.id]);
    }

    final lineIds = <String>[];
    for (final (i, l) in kept.indexed) {
      final row = {
        ...BookingLine(
          id: partId(booking.id, 'line:$i'),
          accountId: accountId,
          bookingId: booking.id,
          itemId: l.itemId,
          name: l.name.trim().isEmpty ? book.item(l.itemId)!.name : l.name,
          quantity: l.quantity,
          rate: cents(l.rate < 0 ? 0 : l.rate),
          charge: l.by,
          sortOrder: i,
          createdAt: now,
          updatedAt: now,
        ).toRow(),
        'deleted_at': null,
      };
      lineIds.add(row['id'] as String);
      await _upsert(txn, 'booking_lines', row);
    }
    await _dropOthers(txn, 'booking_lines', booking.id, lineIds);

    final extraIds = <String>[];
    for (final (i, (what, amount)) in [for (final e in extras) if (cents(e.$2) >= 0.01) e].indexed) {
      final row = {
        ...BookingCharge(
          id: partId(booking.id, 'extra:$i'),
          accountId: accountId,
          bookingId: booking.id,
          what: what,
          amount: cents(amount),
          sortOrder: i,
          createdAt: now,
          updatedAt: now,
        ).toRow(),
        'deleted_at': null,
      };
      extraIds.add(row['id'] as String);
      await _upsert(txn, 'booking_charges', row);
    }
    await _dropOthers(txn, 'booking_charges', booking.id, extraIds, kind: ChargeKind.extra);
    return booking;
  });

  static Future<void> _upsert(DatabaseExecutor txn, String table, Map<String, Object?> row) async {
    final changed = await txn.update(table, {...row}..remove('created_at'), where: 'id = ?', whereArgs: [row['id']]);
    if (changed == 0) await txn.insert(table, row);
  }

  static Future<void> _dropOthers(DatabaseExecutor txn, String table, String bookingId, List<String> keep, {ChargeKind? kind}) =>
      txn.update(
        table,
        _gone,
        where:
            'booking_id = ? AND deleted_at IS NULL${kind == null ? '' : ' AND kind = ?'}'
            '${keep.isEmpty ? '' : ' AND id NOT IN (${List.filled(keep.length, '?').join(', ')})'}',
        whereArgs: [bookingId, ?kind?.name, ...keep],
      );

  Future<void> _charge(DatabaseExecutor txn, Booking b, ChargeKind kind, double amount, String what, DateTime now) async {
    final id = partId(b.id, '${kind.name}:0');
    if (cents(amount) < 0.01) {
      await txn.update('booking_charges', _gone, where: 'id = ? AND deleted_at IS NULL', whereArgs: [id]);
      return;
    }
    await _upsert(txn, 'booking_charges', {
      ...BookingCharge(
        id: id,
        accountId: b.accountId,
        bookingId: b.id,
        what: what,
        amount: cents(amount),
        kind: kind,
        createdAt: now,
        updatedAt: now,
      ).toRow(),
      'deleted_at': null,
    });
  }

  Future<BookingPayment> _pay(
    DatabaseExecutor txn,
    Booking b,
    BookingPayKind kind,
    double amount,
    DateTime at, {
    String? receiptId,
    PayMethod method = PayMethod.cash,
    String note = '',
    String? entryId,
  }) async {
    final now = DateTime.now();
    final p = BookingPayment(
      id: LedgerRepository.newId(),
      accountId: b.accountId,
      bookingId: b.id,
      receiptId: receiptId ?? LedgerRepository.newId(),
      amount: cents(amount),
      kind: kind,
      occurredAt: at,
      method: method,
      note: note.trim(),
      entryId: entryId,
      createdBy: ledger.actor.id,
      createdAt: now,
      updatedAt: now,
    );
    await txn.insert('booking_payments', p.toRow());
    return p;
  }

  Future<BookingState> _state(DatabaseExecutor txn, Booking b) async =>
      (await _book(txn, b.accountId)).booking(b.id) ?? (throw StateError('This booking is no longer here'));

  Future<void> handOver(Booking booking, DateTime at) => db.transaction((txn) async {
    final b = await _booking(txn, booking.id);
    if (b == null || b.cancelled || b.returned) throw const BookingLocked('This booking can no longer be handed over.');
    await txn.update('bookings', {'out_at': toIso(at), 'updated_at': isoNow()}, where: 'id = ?', whereArgs: [b.id]);
  });

  /// Back: the late and damage charges as given, and [depositBack] of the deposit given back. What is not given back is kept, as income.
  Future<void> returned(
    Booking booking, {
    required DateTime at,
    double late = 0,
    double damage = 0,
    String damageNote = '',
    double depositBack = 0,
    PayMethod method = PayMethod.cash,
  }) => db.transaction((txn) async {
    final b = await _booking(txn, booking.id);
    if (b == null || b.cancelled || b.returned) throw const BookingLocked('This booking can no longer be returned.');
    final s = await _state(txn, b);
    if (cents(depositBack) > cents(s.depositHeld)) {
      throw BookingLocked('Only ${Fmt.money(s.depositHeld)} of the deposit is held, so no more can be given back.');
    }
    final now = DateTime.now();
    await _charge(txn, b, ChargeKind.late, late, '', now);
    await _charge(txn, b, ChargeKind.damage, damage, damageNote, now);
    if (cents(depositBack) >= 0.01) await _pay(txn, b, BookingPayKind.depositBack, depositBack, at, method: method);
    await txn.update(
      'bookings',
      {'out_at': toIso(b.outAt ?? b.startsAt), 'returned_at': toIso(at), 'updated_at': isoNow()},
      where: 'id = ?',
      whereArgs: [b.id],
    );
  });

  /// Cancelled: its dates are free again. Of what was paid, [keep] stays as income and the rest is given back; the deposit goes back whole.
  /// Money given back comes out of the cash book its payments went into, as far as they went in, when that is one of [cashBooks].
  Future<void> cancel(
    Booking booking, {
    required DateTime at,
    double keep = 0,
    PayMethod method = PayMethod.cash,
    Set<String> cashBooks = const {},
  }) =>
      db.transaction((txn) async {
        final b = await _booking(txn, booking.id);
        if (b == null || b.cancelled) return;
        if (b.out || b.returned) throw const BookingLocked('This booking has been handed over: take it back instead.');
        final s = await _state(txn, b);
        final paid = cents(s.paymentsIn - s.refunded);
        if (keep < 0 || cents(keep) > paid) throw BookingLocked('${Fmt.money(paid)} was paid, so no more can be kept.');
        final back = cents(paid - cents(keep));
        if (back >= 0.01) {
          final lines = await txn.rawQuery(
            '''SELECT e.account_id, SUM(e.amount) AS amount, MAX(e.occurred_at) AS last FROM booking_payments p
               JOIN entries e ON e.id = p.entry_id AND e.deleted_at IS NULL
               WHERE p.booking_id = ? AND p.deleted_at IS NULL AND p.kind = 'payment'
               GROUP BY e.account_id ORDER BY last DESC LIMIT 1''',
            [b.id],
          );
          final book = lines.isEmpty ? null : lines.first['account_id'] as String;
          final out = book == null || !cashBooks.contains(book) ? 0.0 : math.min(back, cents((lines.first['amount'] as num).toDouble()));
          final entry = out < 0.01
              ? null
              : await ledger.addEntry(
                  accountId: book!,
                  type: EntryType.cashOut,
                  amount: out,
                  note: 'Booking ${bookingNumber(b.id)} cancelled: given back',
                  occurredAt: at,
                  txn: txn,
                );
          await _pay(txn, b, BookingPayKind.refund, back, at, method: method, entryId: entry?.id);
        }
        if (s.depositHeld >= 0.005) await _pay(txn, b, BookingPayKind.depositBack, s.depositHeld, at, method: method);
        await txn.update('bookings', {'cancelled_at': toIso(at), 'updated_at': isoNow()}, where: 'id = ?', whereArgs: [b.id]);
      });

  /// Money towards the booking and a deposit taken with it: one receipt, and one Cash In line for the payment alone.
  Future<String> receive({
    required Booking booking,
    required String customer,
    double payment = 0,
    double deposit = 0,
    required DateTime at,
    PayMethod method = PayMethod.cash,
    String note = '',
    String? cashBook,
  }) => db.transaction((txn) async {
    final b = await _booking(txn, booking.id);
    if (b == null || b.cancelled) throw const BookingLocked('This booking can no longer take a payment.');
    if (cents(payment) < 0.01 && cents(deposit) < 0.01) throw ArgumentError('Nothing to receive');
    if (cents(deposit) >= 0.01 && b.returned) throw const BookingLocked('This booking is back: a deposit is no longer taken.');
    final receiptId = LedgerRepository.newId();
    final entry = cashBook == null || cents(payment) < 0.01
        ? null
        : await ledger.addEntry(
            accountId: cashBook,
            type: EntryType.cashIn,
            amount: cents(payment),
            note: 'Booking ${bookingNumber(b.id)}: ${customer.trim()}${note.trim().isEmpty ? '' : ', ${note.trim()}'}',
            occurredAt: at,
            txn: txn,
          );
    if (cents(payment) >= 0.01) {
      await _pay(txn, b, BookingPayKind.payment, payment, at, receiptId: receiptId, method: method, note: note, entryId: entry?.id);
    }
    if (cents(deposit) >= 0.01) {
      await _pay(txn, b, BookingPayKind.deposit, deposit, at, receiptId: receiptId, method: method, note: note);
    }
    return receiptId;
  });

  /// Takes back every row of the receipt, and its Cash In line when it is in a cash book this person can change.
  Future<void> deleteReceipt(String accountId, String receiptId, {required Set<String> cashBooks}) => db.transaction((txn) async {
    final rows = await txn.query(
      'booking_payments',
      where: 'receipt_id = ? AND account_id = ? AND deleted_at IS NULL',
      whereArgs: [receiptId, accountId],
    );
    if (rows.isEmpty) return;
    final b = await _booking(txn, rows.first['booking_id'] as String);
    if (b != null && b.cancelled) throw const BookingLocked('This booking was cancelled and its money settled, so its payments stay.');
    if (b != null && b.returned && rows.any((r) => r['kind'] == BookingPayKind.deposit.code)) {
      throw const BookingLocked('The deposit on this receipt was settled when the booking closed, so it stays.');
    }
    await txn.update('booking_payments', _gone, where: 'receipt_id = ? AND account_id = ? AND deleted_at IS NULL', whereArgs: [receiptId, accountId]);
    final entryId = rows.map((r) => r['entry_id'] as String?).whereType<String>().firstOrNull;
    if (entryId == null) return;
    final line = await txn.query('entries', where: 'id = ? AND deleted_at IS NULL', whereArgs: [entryId]);
    if (line.isEmpty || !cashBooks.contains(line.first['account_id'])) return;
    await ledger.deleteEntry(Entry.fromRow(line.first), txn: txn);
  });

  Future<String?> lastCashBook(String accountId) async {
    final last = await db.rawQuery(
      '''SELECT e.account_id FROM booking_payments p LEFT JOIN entries e ON e.id = p.entry_id
         WHERE p.account_id = ? AND p.deleted_at IS NULL AND p.kind = 'payment' ORDER BY p.created_at DESC LIMIT 1''',
      [accountId],
    );
    return last.isEmpty ? null : last.first['account_id'] as String?;
  }

  /// Places used before, most used first.
  Future<List<String>> places(String accountId) async => [
    for (final r in await db.rawQuery(
      '''SELECT place, COUNT(*) AS n FROM bookings
         WHERE account_id = ? AND deleted_at IS NULL AND place != ''
         GROUP BY place ORDER BY n DESC, MAX(starts_at) DESC LIMIT 200''',
      [accountId],
    ))
      r['place'] as String,
  ];

  Future<List<String>> notes(String accountId) async => [
    for (final r in await db.rawQuery(
      '''SELECT note, COUNT(*) AS n FROM booking_payments
         WHERE account_id = ? AND deleted_at IS NULL AND note != ''
         GROUP BY note ORDER BY n DESC, MAX(occurred_at) DESC LIMIT 500''',
      [accountId],
    ))
      r['note'] as String,
  ];
}
