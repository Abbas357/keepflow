import 'models.dart';

double _num(Object? v) => (v as num? ?? 0).toDouble();

DateTime? _at(Object? v) => v == null ? null : fromIso(v as String);

String? _iso(DateTime? d) => d == null ? null : toIso(d);

// A whole-day booking keeps its calendar days as midnight UTC, so they read the same in every time zone.
String _when(DateTime d, bool timed) => timed ? toIso(d) : DateTime.utc(d.year, d.month, d.day).toIso8601String();

DateTime _whenOf(String s, bool timed) {
  if (timed) return fromIso(s);
  final u = DateTime.parse(s).toUtc();
  return DateTime(u.year, u.month, u.day);
}

enum ChargeBy {
  day('Per day', 'a day', 'days'),
  hour('Per hour', 'an hour', 'hours'),
  booking('Per booking', 'a booking', 'bookings');

  final String label;

  /// "20 a day".
  final String each;

  final String plural;

  const ChargeBy(this.label, this.each, this.plural);

  static ChargeBy parse(String? v) => values.where((c) => c.name == v).firstOrNull ?? day;
}

class BookingItem {
  final String id;
  final String accountId;
  final String name;
  final ChargeBy charge;
  final double rate;

  /// How many there are: 1 hall, 200 chairs.
  final int quantity;

  /// Asked for once per booking that has this thing.
  final double deposit;

  final DateTime createdAt;
  final DateTime updatedAt;

  const BookingItem({
    required this.id,
    required this.accountId,
    required this.name,
    this.charge = ChargeBy.day,
    required this.rate,
    this.quantity = 1,
    this.deposit = 0,
    required this.createdAt,
    required this.updatedAt,
  });

  factory BookingItem.fromRow(Map<String, Object?> r) => BookingItem(
    id: r['id'] as String,
    accountId: r['account_id'] as String,
    name: r['name'] as String,
    charge: ChargeBy.parse(r['charge'] as String?),
    rate: _num(r['rate']),
    quantity: (r['quantity'] as num?)?.toInt() ?? 1,
    deposit: _num(r['deposit']),
    createdAt: fromIso(r['created_at'] as String),
    updatedAt: fromIso(r['updated_at'] as String),
  );

  Map<String, Object?> toRow() => {
    'id': id,
    'account_id': accountId,
    'name': name.trim(),
    'charge': charge.name,
    'rate': rate,
    'quantity': quantity < 1 ? 1 : quantity,
    'deposit': deposit,
    'created_at': toIso(createdAt),
    'updated_at': toIso(updatedAt),
  };
}

class Booking {
  final String id;
  final String accountId;
  final String personId;
  final DateTime startsAt;

  /// For a booking by whole days, the start of its last day.
  final DateTime endsAt;

  /// The hours count: false for a booking by whole days.
  final bool timed;

  final String place;
  final double discount;

  /// The security deposit asked for.
  final double deposit;

  final String note;

  /// Handed over.
  final DateTime? outAt;

  final DateTime? returnedAt;
  final DateTime? cancelledAt;
  final String createdBy;
  final DateTime createdAt;
  final DateTime updatedAt;

  const Booking({
    required this.id,
    required this.accountId,
    required this.personId,
    required this.startsAt,
    required this.endsAt,
    this.timed = false,
    this.place = '',
    this.discount = 0,
    this.deposit = 0,
    this.note = '',
    this.outAt,
    this.returnedAt,
    this.cancelledAt,
    required this.createdBy,
    required this.createdAt,
    required this.updatedAt,
  });

  bool get out => outAt != null;
  bool get returned => returnedAt != null;
  bool get cancelled => cancelledAt != null;

  factory Booking.fromRow(Map<String, Object?> r) => Booking(
    id: r['id'] as String,
    accountId: r['account_id'] as String,
    personId: r['person_id'] as String,
    startsAt: _whenOf(r['starts_at'] as String, (r['timed'] as num? ?? 0) != 0),
    endsAt: _whenOf(r['ends_at'] as String, (r['timed'] as num? ?? 0) != 0),
    timed: (r['timed'] as num? ?? 0) != 0,
    place: r['place'] as String? ?? '',
    discount: _num(r['discount']),
    deposit: _num(r['deposit']),
    note: r['note'] as String? ?? '',
    outAt: _at(r['out_at']),
    returnedAt: _at(r['returned_at']),
    cancelledAt: _at(r['cancelled_at']),
    createdBy: r['created_by'] as String? ?? '',
    createdAt: fromIso(r['created_at'] as String),
    updatedAt: fromIso(r['updated_at'] as String),
  );

  Map<String, Object?> toRow() => {
    'id': id,
    'account_id': accountId,
    'person_id': personId,
    'starts_at': _when(startsAt, timed),
    'ends_at': _when(endsAt, timed),
    'timed': timed ? 1 : 0,
    'place': place.trim(),
    'discount': discount,
    'deposit': deposit,
    'note': note.trim(),
    'out_at': _iso(outAt),
    'returned_at': _iso(returnedAt),
    'cancelled_at': _iso(cancelledAt),
    'created_by': createdBy,
    'created_at': toIso(createdAt),
    'updated_at': toIso(updatedAt),
  };
}

class BookingLine {
  final String id;
  final String accountId;
  final String bookingId;
  final String itemId;

  /// The thing's name when booked, in case it is renamed or removed later.
  final String name;

  final int quantity;
  final double rate;
  final ChargeBy charge;
  final int sortOrder;
  final DateTime createdAt;
  final DateTime updatedAt;

  const BookingLine({
    required this.id,
    required this.accountId,
    required this.bookingId,
    required this.itemId,
    this.name = '',
    required this.quantity,
    required this.rate,
    this.charge = ChargeBy.day,
    this.sortOrder = 0,
    required this.createdAt,
    required this.updatedAt,
  });

  factory BookingLine.fromRow(Map<String, Object?> r) => BookingLine(
    id: r['id'] as String,
    accountId: r['account_id'] as String,
    bookingId: r['booking_id'] as String,
    itemId: r['item_id'] as String,
    name: r['name'] as String? ?? '',
    quantity: (r['quantity'] as num?)?.toInt() ?? 1,
    rate: _num(r['rate']),
    charge: ChargeBy.parse(r['charge'] as String?),
    sortOrder: (r['sort_order'] as num?)?.toInt() ?? 0,
    createdAt: fromIso(r['created_at'] as String),
    updatedAt: fromIso(r['updated_at'] as String),
  );

  Map<String, Object?> toRow() => {
    'id': id,
    'account_id': accountId,
    'booking_id': bookingId,
    'item_id': itemId,
    'name': name.trim(),
    'quantity': quantity,
    'rate': rate,
    'charge': charge.name,
    'sort_order': sortOrder,
    'created_at': toIso(createdAt),
    'updated_at': toIso(updatedAt),
  };
}

enum ChargeKind {
  extra('Extra'),
  late('Late return'),
  damage('Damage or missing');

  final String label;
  const ChargeKind(this.label);

  static ChargeKind parse(String? v) => values.where((k) => k.name == v).firstOrNull ?? extra;
}

class BookingCharge {
  final String id;
  final String accountId;
  final String bookingId;
  final String what;
  final double amount;
  final ChargeKind kind;
  final int sortOrder;
  final DateTime createdAt;
  final DateTime updatedAt;

  const BookingCharge({
    required this.id,
    required this.accountId,
    required this.bookingId,
    this.what = '',
    required this.amount,
    this.kind = ChargeKind.extra,
    this.sortOrder = 0,
    required this.createdAt,
    required this.updatedAt,
  });

  String get label => what.trim().isEmpty ? kind.label : (kind == ChargeKind.extra ? what.trim() : '${kind.label}: ${what.trim()}');

  factory BookingCharge.fromRow(Map<String, Object?> r) => BookingCharge(
    id: r['id'] as String,
    accountId: r['account_id'] as String,
    bookingId: r['booking_id'] as String,
    what: r['what'] as String? ?? '',
    amount: _num(r['amount']),
    kind: ChargeKind.parse(r['kind'] as String?),
    sortOrder: (r['sort_order'] as num?)?.toInt() ?? 0,
    createdAt: fromIso(r['created_at'] as String),
    updatedAt: fromIso(r['updated_at'] as String),
  );

  Map<String, Object?> toRow() => {
    'id': id,
    'account_id': accountId,
    'booking_id': bookingId,
    'what': what.trim(),
    'amount': amount,
    'kind': kind.name,
    'sort_order': sortOrder,
    'created_at': toIso(createdAt),
    'updated_at': toIso(updatedAt),
  };
}

enum BookingPayKind {
  payment('Payment'),

  /// Held apart from income until the return.
  deposit('Security deposit'),
  depositBack('Deposit given back'),

  /// Given back on a cancelled booking.
  refund('Given back');

  final String label;
  const BookingPayKind(this.label);

  String get code => this == depositBack ? 'deposit_back' : name;

  static BookingPayKind parse(String? v) => values.where((k) => k.code == v).firstOrNull ?? payment;
}

class BookingPayment {
  final String id;
  final String accountId;
  final String bookingId;

  /// The same for a payment and the deposit taken with it.
  final String receiptId;

  final double amount;
  final BookingPayKind kind;
  final DateTime occurredAt;
  final PayMethod method;
  final String note;
  final String? entryId;
  final String createdBy;
  final DateTime createdAt;
  final DateTime updatedAt;

  const BookingPayment({
    required this.id,
    required this.accountId,
    required this.bookingId,
    required this.receiptId,
    required this.amount,
    this.kind = BookingPayKind.payment,
    required this.occurredAt,
    this.method = PayMethod.cash,
    this.note = '',
    this.entryId,
    required this.createdBy,
    required this.createdAt,
    required this.updatedAt,
  });

  factory BookingPayment.fromRow(Map<String, Object?> r) => BookingPayment(
    id: r['id'] as String,
    accountId: r['account_id'] as String,
    bookingId: r['booking_id'] as String,
    receiptId: r['receipt_id'] as String,
    amount: _num(r['amount']),
    kind: BookingPayKind.parse(r['kind'] as String?),
    occurredAt: fromIso(r['occurred_at'] as String),
    method: PayMethod.parse(r['method'] as String?),
    note: r['note'] as String? ?? '',
    entryId: r['entry_id'] as String?,
    createdBy: r['created_by'] as String? ?? '',
    createdAt: fromIso(r['created_at'] as String),
    updatedAt: fromIso(r['updated_at'] as String),
  );

  Map<String, Object?> toRow() => {
    'id': id,
    'account_id': accountId,
    'booking_id': bookingId,
    'receipt_id': receiptId,
    'amount': amount,
    'kind': kind.code,
    'occurred_at': toIso(occurredAt),
    'method': method.name,
    'note': note.trim(),
    'entry_id': entryId,
    'created_by': createdBy,
    'created_at': toIso(createdAt),
    'updated_at': toIso(updatedAt),
  };
}
