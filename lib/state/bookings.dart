import 'dart:math' as math;

import '../core/utils/formatters.dart';
import '../data/models/models.dart';
import '../data/repositories/booking_repository.dart';
import '../data/repositories/ledger_repository.dart';
import '../services/receipt.dart';
import '../services/reminders.dart';
import 'booking_paper.dart';
import 'dues.dart';

export 'booking_paper.dart';
export 'dues.dart';

int _cents(num v) => (v * 100).round();

double _money(int cents) => cents / 100;

/// Half-open: from is in it, to is not.
typedef Span = ({DateTime from, DateTime to});

/// A booking by whole days holds every day from its first to its last; a timed one holds its hours.
Span bookingSpan(DateTime starts, DateTime ends, {bool timed = false}) =>
    timed ? (from: starts, to: ends) : (from: dayOf(starts), to: dayAfter(dayOf(ends), 1));

bool overlaps(Span a, Span b) => a.from.isBefore(b.to) && b.from.isBefore(a.to);

/// How long a booking is, as it is charged: whole days counted on the calendar, hours rounded up.
typedef Length = ({int days, int hours});

Length bookingLength(DateTime starts, DateTime ends, {bool timed = false}) {
  if (!timed) {
    final days = math.max(1, daysBetween(starts, ends) + 1);
    return (days: days, hours: days * 24);
  }
  final hours = math.max(1, (ends.difference(starts).inMinutes / 60).ceil());
  return (days: (hours / 24).ceil(), hours: hours);
}

/// How long past its end something came back: nothing for a return on time.
Length lateLength(DateTime ends, DateTime back, {bool timed = false}) {
  if (!timed) {
    final days = math.max(0, daysBetween(ends, back));
    return (days: days, hours: days * 24);
  }
  final hours = math.max(0, (back.difference(ends).inMinutes / 60).ceil());
  return (days: (hours / 24).ceil(), hours: hours);
}

typedef LineDraft = ({String itemId, String name, int quantity, double rate, ChargeBy by});

/// Per day by the days, per hour by the hours, per booking once.
int lineCents(LineDraft l, Length length) => switch (l.by) {
  ChargeBy.day => _cents(l.quantity * l.rate * length.days),
  ChargeBy.hour => _cents(l.quantity * l.rate * length.hours),
  ChargeBy.booking => _cents(l.quantity * l.rate),
};

String lengthText(Length length, {required bool timed}) => timed && length.hours < 24
    ? '${length.hours} ${length.hours == 1 ? 'hour' : 'hours'}'
    : '${length.days} ${length.days == 1 ? 'day' : 'days'}${timed && length.hours % 24 != 0 ? ' (${length.hours} hours)' : ''}';

String _unitsText(ChargeBy by, Length length) => switch (by) {
  ChargeBy.day => '${length.days} ${length.days == 1 ? 'day' : 'days'}',
  ChargeBy.hour => '${length.hours} ${length.hours == 1 ? 'hour' : 'hours'}',
  ChargeBy.booking => '',
};

/// "100 x 20 a day x 2 days".
String lineHow(LineDraft l, Length length) {
  final units = _unitsText(l.by, length);
  return '${l.quantity} x ${Fmt.money(l.rate)} ${l.by.each}${units.isEmpty ? '' : ' x $units'}';
}

/// A booking's money in whole cents: the things for how long, then the charges, less the discount.
class BookingSums {
  final int things;
  final int charges;
  final int discount;

  const BookingSums._(this.things, this.charges, this.discount);

  factory BookingSums.of(Iterable<LineDraft> lines, Length length, {Iterable<double> charges = const [], double discount = 0}) {
    final things = lines.fold(0, (s, l) => s + lineCents(l, length));
    final extra = charges.fold(0, (s, c) => s + _cents(c));
    final off = math.min(math.max(_cents(discount), 0), things + extra);
    return BookingSums._(things, extra, off);
  }

  double get thingsAmount => _money(things);
  double get chargesAmount => _money(charges);
  double get discountAmount => _money(discount);
  double get total => _money(things + charges - discount);
}

/// The late charge for coming back at [back]: the extra days or hours at the booking's rates. A price per booking adds nothing.
double lateCharge(Iterable<LineDraft> lines, DateTime ends, DateTime back, {bool timed = false}) {
  final late = lateLength(ends, back, timed: timed);
  if (late.hours == 0) return 0;
  return _money(lines.fold(0, (s, l) => s + (l.by == ChargeBy.booking ? 0 : lineCents(l, late))));
}

/// Some of a thing held for a while by a booking.
typedef Hold = ({String bookingId, String itemId, int quantity, Span span});

/// The most of [itemId] held at one moment in [span], by every hold but those of [except].
int heldAt(Iterable<Hold> holds, String itemId, Span span, {String? except}) {
  final moves = <(DateTime, int)>[];
  for (final h in holds) {
    if (h.itemId != itemId || h.bookingId == except || !overlaps(h.span, span)) continue;
    moves
      ..add((h.span.from.isBefore(span.from) ? span.from : h.span.from, h.quantity))
      ..add((h.span.to.isAfter(span.to) ? span.to : h.span.to, -h.quantity));
  }
  // At the same moment one hire ends before the next starts.
  moves.sort((a, b) {
    final d = a.$1.compareTo(b.$1);
    return d != 0 ? d : a.$2.compareTo(b.$2);
  });
  var now = 0, most = 0;
  for (final (_, q) in moves) {
    now += q;
    if (now > most) most = now;
  }
  return most;
}

enum BookingStatus {
  booked('Booked'),
  out('Out'),
  returned('Returned'),
  cancelled('Cancelled');

  final String label;
  const BookingStatus(this.label);
}

class BookingState {
  final Booking booking;

  /// Null while the person has not reached this device yet.
  final Person? person;

  final List<BookingLine> lines;
  final List<BookingCharge> charges;
  final List<BookingPayment> payments;
  final DateTime now;

  /// More of a thing is booked during this booking than there is: by how many, and of what.
  final int overBy;
  final String overWhat;

  BookingState(
    this.booking,
    this.person,
    this.lines,
    this.charges,
    this.payments,
    this.now, {
    this.overBy = 0,
    this.overWhat = '',
  });

  String get id => booking.id;
  String get name => person?.name ?? 'Customer';
  DateTime get starts => booking.startsAt;
  DateTime get ends => booking.endsAt;
  bool get timed => booking.timed;

  List<LineDraft> get drafts => [
    for (final l in lines) (itemId: l.itemId, name: l.name, quantity: l.quantity, rate: l.rate, by: l.charge),
  ];

  late final Length length = bookingLength(starts, ends, timed: timed);

  late final BookingSums sums = BookingSums.of(drafts, length, charges: [for (final c in charges) c.amount], discount: booking.discount);

  double get total => sums.total;

  Span get span => bookingSpan(starts, ends, timed: timed);

  /// What it holds: nothing once cancelled, up to the return once back, and through today while out past its end.
  Span? get held {
    if (booking.cancelled) return null;
    final s = span;
    final back = booking.returnedAt;
    if (back == null) {
      final today = dayAfter(dayOf(now), 1);
      return booking.out && today.isAfter(s.to) ? (from: s.from, to: today) : s;
    }
    final cut = timed ? back : dayAfter(dayOf(back), 1);
    return cut.isAfter(s.from) ? (from: s.from, to: cut) : null;
  }

  BookingStatus get status {
    if (booking.cancelled) return BookingStatus.cancelled;
    if (booking.returned) return BookingStatus.returned;
    if (booking.out) return BookingStatus.out;
    return BookingStatus.booked;
  }

  bool get live => !booking.cancelled;

  /// Settled for good: given back, or cancelled.
  bool get closed => booking.returned || booking.cancelled;

  int _sum(BookingPayKind k) => payments.where((p) => p.kind == k).fold(0, (s, p) => s + _cents(p.amount));

  double get depositTaken => _money(_sum(BookingPayKind.deposit));
  double get depositBack => _money(_sum(BookingPayKind.depositBack));
  double get refunded => _money(_sum(BookingPayKind.refund));
  double get paymentsIn => _money(_sum(BookingPayKind.payment));

  int get _depositLeft => math.max(0, _sum(BookingPayKind.deposit) - _sum(BookingPayKind.depositBack));

  /// Held apart from income until the return.
  double get depositHeld => closed ? 0 : _money(_depositLeft);

  /// What of the deposit was not given back: income, once the booking is closed.
  double get depositKept => closed ? _money(_depositLeft) : 0;

  /// Asked for and not taken yet.
  double get depositDue => closed ? 0 : _money(math.max(0, _cents(booking.deposit) - _depositLeft));

  int get _paidCents => _sum(BookingPayKind.payment) - _sum(BookingPayKind.refund) + (closed ? _depositLeft : 0);

  /// Income on this booking: payments less what was given back, and the deposit kept.
  double get paid => _money(_paidCents);

  /// What it is worth: its total, or for a cancelled booking what was kept.
  double get value => booking.cancelled ? paid : total;

  double get balance => booking.cancelled ? 0 : _money(math.max(0, _cents(total) - _paidCents));

  bool get owing => balance >= 0.005;

  /// Paid past the total: it was changed after a payment, maybe on another device.
  double get overpaid => booking.cancelled ? 0 : _money(math.max(0, _paidCents - _cents(total)));

  /// Out and past its end.
  bool get late => status == BookingStatus.out && (timed ? now.isAfter(ends) : dayOf(now).isAfter(dayOf(ends)));

  int get lateDays => late ? math.max(1, lateLength(ends, now, timed: timed).days) : 0;

  bool get overbooked => overBy > 0;

  double lateChargeAt(DateTime back) => lateCharge(drafts, ends, back, timed: timed);

  double get lateCharged => _money(charges.where((c) => c.kind == ChargeKind.late).fold(0, (s, c) => s + _cents(c.amount)));
  double get damageCharged => _money(charges.where((c) => c.kind == ChargeKind.damage).fold(0, (s, c) => s + _cents(c.amount)));

  bool onDay(DateTime day) => live && overlaps(span, (from: dayOf(day), to: dayAfter(dayOf(day), 1)));

  /// The day the money counts as income: payments and refunds on their day, the deposit kept on the day it closed.
  List<(DateTime, int)> get income => [
    for (final p in payments)
      if (p.kind == BookingPayKind.payment)
        (p.occurredAt, _cents(p.amount))
      else if (p.kind == BookingPayKind.refund)
        (p.occurredAt, -_cents(p.amount)),
    if (closed && _depositLeft > 0) (booking.returnedAt ?? booking.cancelledAt!, _depositLeft),
  ];

  /// "100 chairs, Hall".
  String get things {
    final names = [for (final l in lines) l.quantity == 1 ? l.name : '${l.quantity} ${l.name}'];
    if (names.length <= 3) return names.join(', ');
    return '${names.take(2).join(', ')} and ${names.length - 2} more';
  }

  String get statusLabel {
    if (late) return 'Late by ${lateDays == 1 ? '1 day' : '$lateDays days'}';
    return status.label;
  }

  String get when => whenText(starts, ends, timed: timed);
}

String whenText(DateTime starts, DateTime ends, {bool timed = false}) {
  if (timed) {
    if (dayOf(starts) == dayOf(ends)) return '${Fmt.dayShort(starts)}, ${Fmt.time(starts)} to ${Fmt.time(ends)}';
    return '${Fmt.dayShort(starts)} ${Fmt.time(starts)} to ${Fmt.dayShort(ends)} ${Fmt.time(ends)}';
  }
  if (dayOf(starts) == dayOf(ends)) return Fmt.dayShort(starts);
  return '${Fmt.dayShort(starts)} to ${Fmt.dayShort(ends)}';
}

/// One payment as the customer made it: the payment and the deposit taken with it.
class BookingReceipt {
  final String id;
  final BookingState booking;
  final List<BookingPayment> rows;

  const BookingReceipt(this.id, this.booking, this.rows);

  BookingPayment get first => rows.first;
  DateTime get at => first.occurredAt;
  PayMethod get method => first.method;
  String get note => first.note;
  String? get entryId => rows.map((r) => r.entryId).whereType<String>().firstOrNull;

  double _of(BookingPayKind k) => _money(rows.where((r) => r.kind == k).fold(0, (s, r) => s + _cents(r.amount)));

  double get payment => _of(BookingPayKind.payment);
  double get deposit => _of(BookingPayKind.deposit);
  double get amount => _money(_cents(payment) + _cents(deposit));
}

class CustomerDue {
  final Person person;
  final List<BookingState> bookings;

  const CustomerDue(this.person, this.bookings);

  double get owed => _money(bookings.fold(0, (s, b) => s + _cents(b.balance)));

  /// The start of the oldest booking still owed.
  DateTime get since => bookings.map((b) => dayOf(b.starts)).reduce((a, b) => a.isBefore(b) ? a : b);
}

typedef MonthBookings = ({DateTime month, int count, double value, double received, double toCollect});

typedef ItemUse = ({BookingItem item, int bookings, int days, double earned});

class BookingBook {
  final List<BookingItem> items;

  /// By start, soonest first.
  final List<BookingState> bookings;

  final List<Person> people;
  final DateTime now;

  const BookingBook(this.items, this.bookings, this.people, this.now);

  static final empty = BookingBook(const [], const [], const [], DateTime(2000));

  DateTime get today => dayOf(now);

  BookingState? booking(String id) => bookings.where((b) => b.id == id).firstOrNull;

  BookingItem? item(String id) => items.where((i) => i.id == id).firstOrNull;

  Iterable<BookingState> get live => bookings.where((b) => b.live);

  List<Hold> get holds => holdsOf(bookings);

  static List<Hold> holdsOf(Iterable<BookingState> bookings) => [
    for (final b in bookings)
      if (b.held case final span?)
        for (final l in b.lines) (bookingId: b.id, itemId: l.itemId, quantity: l.quantity, span: span),
  ];

  /// How many of [itemId] are free for the whole of [span], leaving out [except] (the booking being changed).
  int free(String itemId, Span span, {String? except}) {
    final have = item(itemId)?.quantity ?? 0;
    return math.max(0, have - heldAt(holds, itemId, span, except: except));
  }

  double monthValue(DateTime month) {
    final m = monthOf(month), next = monthAfter(m, 1);
    return _money(
      bookings.where((b) => !b.starts.isBefore(m) && b.starts.isBefore(next)).fold(0, (s, b) => s + _cents(b.value)),
    );
  }

  double receivedIn(DateTime from, DateTime to) => _money(
    bookings.fold(
      0,
      (s, b) => s + b.income.where((e) => !e.$1.isBefore(from) && e.$1.isBefore(to)).fold(0, (t, e) => t + e.$2),
    ),
  );

  DateTime get _month => DateTime(today.year, today.month);

  double get valueThisMonth => monthValue(_month);

  double get receivedThisMonth => receivedIn(_month, monthAfter(_month, 1));

  double get toCollect => _money(live.fold(0, (s, b) => s + _cents(b.balance)));

  double get depositsHeld => _money(bookings.fold(0, (s, b) => s + _cents(b.depositHeld)));

  /// Booked to start today, or before and still not handed over.
  List<BookingState> get goingOut => [
    for (final b in bookings)
      if (b.status == BookingStatus.booked && !dayOf(b.starts).isAfter(today)) b,
  ];

  /// Out and due back today, or late.
  List<BookingState> get comingBack => [
    for (final b in bookings)
      if (b.status == BookingStatus.out && !dayOf(b.ends).isAfter(today)) b,
  ]..sort((a, b) => a.ends.compareTo(b.ends));

  /// Started or over, with money still to come.
  List<BookingState> get dueNow => [
    for (final b in bookings)
      if (b.owing && !dayOf(b.starts).isAfter(today)) b,
  ];

  /// Not started yet, soonest first.
  List<BookingState> get upcoming => [
    for (final b in bookings)
      if (b.status == BookingStatus.booked && dayOf(b.starts).isAfter(today)) b,
  ];

  List<BookingState> get overbooked => [for (final b in live) if (b.overbooked) b];

  List<BookingState> onDay(DateTime day) => [for (final b in bookings) if (b.onDay(day)) b];

  /// How many bookings are on each day of [month], by day of the month.
  Map<int, int> marks(DateTime month) {
    final m = monthOf(month), next = monthAfter(m, 1);
    final out = <int, int>{};
    for (final b in live) {
      final s = b.span;
      if (!overlaps(s, (from: m, to: next))) continue;
      for (var d = s.from.isBefore(m) ? m : dayOf(s.from); d.isBefore(s.to) && d.isBefore(next); d = dayAfter(d, 1)) {
        out[d.day] = (out[d.day] ?? 0) + 1;
      }
    }
    return out;
  }

  List<CustomerDue> get dues {
    final byPerson = <String, List<BookingState>>{};
    for (final b in live) {
      if (b.owing) (byPerson[b.booking.personId] ??= []).add(b);
    }
    return [
      for (final p in people)
        if (byPerson[p.id] case final list?) CustomerDue(p, list),
    ]..sort((a, b) {
      final d = a.since.compareTo(b.since);
      return d != 0 ? d : b.owed.compareTo(a.owed);
    });
  }

  List<BookingState> ofPerson(String personId) => [for (final b in bookings) if (b.booking.personId == personId) b];

  /// Bookings by the month they start; received by the day the money came.
  MonthBookings month(DateTime month) {
    final m = monthOf(month), next = monthAfter(m, 1);
    final made = bookings.where((b) => !b.starts.isBefore(m) && b.starts.isBefore(next));
    return (
      month: m,
      count: made.where((b) => b.live).length,
      value: monthValue(m),
      received: receivedIn(m, next),
      toCollect: _money(made.fold(0, (s, b) => s + _cents(b.balance))),
    );
  }

  /// Each thing in [from, to): the bookings that started then, the days on which any was out, and what its lines earned.
  List<ItemUse> use(DateTime from, DateTime to) {
    final period = (from: from, to: to);
    return [
      for (final item in items)
        () {
          var count = 0, earned = 0;
          final days = <DateTime>{};
          for (final b in live) {
            final mine = b.lines.where((l) => l.itemId == item.id).toList();
            if (mine.isEmpty) continue;
            final s = b.held ?? b.span;
            if (overlaps(s, period)) {
              for (var d = dayOf(s.from); d.isBefore(s.to); d = dayAfter(d, 1)) {
                if (!d.isBefore(from) && d.isBefore(to)) days.add(d);
              }
            }
            if (b.starts.isBefore(from) || !b.starts.isBefore(to)) continue;
            count++;
            for (final l in mine) {
              earned += lineCents((itemId: l.itemId, name: l.name, quantity: l.quantity, rate: l.rate, by: l.charge), b.length);
            }
          }
          return (item: item, bookings: count, days: days.length, earned: _money(earned));
        }(),
    ];
  }

  /// Deposits given back, and kept, in [from, to): (booking, back, kept, on).
  List<(BookingState, double, double, DateTime)> depositsSettled(DateTime from, DateTime to) => [
    for (final b in bookings)
      if (b.closed && b.depositTaken >= 0.005)
        if (b.booking.returnedAt ?? b.booking.cancelledAt case final on?)
          if (!on.isBefore(from) && on.isBefore(to)) (b, b.depositBack, b.depositKept, on),
  ];

  List<BookingReceipt> get receipts {
    final out = <BookingReceipt>[];
    for (final b in bookings) {
      final rows = <String, List<BookingPayment>>{};
      for (final p in b.payments) {
        if (p.kind == BookingPayKind.payment || p.kind == BookingPayKind.deposit) (rows[p.receiptId] ??= []).add(p);
      }
      for (final MapEntry(:key, :value) in rows.entries) {
        out.add(BookingReceipt(key, b, value..sort((x, y) => x.kind.index.compareTo(y.kind.index))));
      }
    }
    return out..sort((a, b) {
      final d = b.at.compareTo(a.at);
      return d != 0 ? d : b.first.createdAt.compareTo(a.first.createdAt);
    });
  }

  BookingReceipt? receipt(String id) => receipts.where((r) => r.id == id).firstOrNull;

  DateTime? get firstMonth {
    // An advance can come in months before the booking starts.
    final days = [for (final b in bookings) ...[b.starts, for (final p in b.payments) p.occurredAt]]..sort();
    return days.isEmpty ? null : monthOf(days.first);
  }

  static BookingBook of({
    required List<BookingItem> items,
    required List<Booking> bookings,
    required List<BookingLine> lines,
    required List<BookingCharge> charges,
    required List<BookingPayment> payments,
    required List<Person> people,
    DateTime? now,
  }) {
    final at = now ?? DateTime.now();
    final byId = {for (final p in people) p.id: p};
    final linesOf = <String, List<BookingLine>>{};
    for (final l in lines) {
      (linesOf[l.bookingId] ??= []).add(l);
    }
    final chargesOf = <String, List<BookingCharge>>{};
    for (final c in charges) {
      (chargesOf[c.bookingId] ??= []).add(c);
    }
    final paidOf = <String, List<BookingPayment>>{};
    for (final p in payments) {
      (paidOf[p.bookingId] ??= []).add(p);
    }
    BookingState state(Booking b, {int overBy = 0, String overWhat = ''}) => BookingState(
      b,
      byId[b.personId],
      (linesOf[b.id] ?? [])..sort((x, y) => x.sortOrder.compareTo(y.sortOrder)),
      (chargesOf[b.id] ?? [])..sort((x, y) {
        final k = x.kind.index.compareTo(y.kind.index);
        return k != 0 ? k : x.sortOrder.compareTo(y.sortOrder);
      }),
      (paidOf[b.id] ?? [])..sort((x, y) => x.occurredAt.compareTo(y.occurredAt)),
      at,
      overBy: overBy,
      overWhat: overWhat,
    );
    final plain = [for (final b in bookings) state(b)];
    // Two devices that each booked the last ones offline: both bookings stay, and both say by how many.
    final holds = holdsOf(plain);
    final have = {for (final i in items) i.id: i.quantity};
    final states = [
      for (final b in plain)
        () {
          final span = b.held;
          if (span == null || b.booking.returned) return b;
          var over = 0, what = '';
          for (final l in b.lines) {
            final quantity = have[l.itemId];
            if (quantity == null) continue;
            final extra = heldAt(holds, l.itemId, span) - quantity;
            if (extra > over) {
              over = extra;
              what = l.name;
            }
          }
          return over == 0 ? b : state(b.booking, overBy: over, overWhat: what);
        }(),
    ]..sort((a, b) {
      final d = a.starts.compareTo(b.starts);
      return d != 0 ? d : a.booking.createdAt.compareTo(b.booking.createdAt);
    });
    final names = [...people]..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    final things = [...items]..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    return BookingBook(things, states, names, at);
  }
}

/// A booking code for papers, the same on every device.
String bookingNumber(String id) {
  final code = id.replaceAll('-', '').toUpperCase();
  return 'B-${code.length > 6 ? code.substring(0, 6) : code}';
}

String _first(String name) => name.trim().split(RegExp(r'\s+')).first;

String bookingAskText(BookingState b, String business) {
  final from = business.trim().isEmpty ? '' : ' with ${business.trim()}';
  return 'Hello ${_first(b.name)}, a reminder about your booking$from for ${b.when}: '
      '${Fmt.money(b.balance)} is still to pay${b.booking.returned ? '' : ' before or on the day'}. Thank you.';
}

String bookingStartText(BookingState b) => 'Tomorrow: ${b.name}, ${b.things}${b.booking.place.trim().isEmpty ? '' : ' at ${b.booking.place.trim()}'}';

String bookingBackText(BookingState b, int days) {
  final what = '${b.things} from ${b.name}';
  if (days >= 0) return 'Due back today: $what';
  return 'Not back, ${-days} ${days == -1 ? 'day' : 'days'} late: $what';
}

String bookingOwedText(BookingState b) => 'Unpaid: ${b.name} owes ${Fmt.money(b.balance)} for the booking of ${Fmt.dayShort(b.starts)}';

BookingPaper bookingPaper(
  BookingState b, {
  required String issuer,
  List<String> issuerLines = const [],
  List<String> customerLines = const [],
  DateTime? date,
}) {
  final finalBill = b.booking.returned;
  return BookingPaper(
    issuer: issuer,
    issuerLines: issuerLines,
    finalBill: finalBill,
    number: bookingNumber(b.id),
    date: date ?? (finalBill ? b.booking.returnedAt! : b.booking.createdAt),
    customer: b.name,
    customerLines: [...customerLines, if (b.person?.phone case final phone? when phone.trim().isNotEmpty) phone],
    when: b.when,
    length: lengthText(b.length, timed: b.timed),
    place: b.booking.place,
    lines: [
      for (final d in b.drafts) (d.name, lineHow(d, b.length), _money(lineCents(d, b.length))),
    ],
    charges: [for (final c in b.charges) (c.label, c.amount)],
    discount: b.sums.discountAmount,
    total: b.total,
    paid: b.paid,
    balance: b.balance,
    depositTaken: b.depositTaken,
    depositBack: b.depositBack,
    depositKept: finalBill ? b.depositKept : 0,
    depositDue: b.depositDue,
    note: b.booking.note,
    status: b.statusLabel,
  );
}

MoneyReceipt bookingReceipt(BookingReceipt r, {required String issuer, List<String> issuerLines = const []}) {
  final b = r.booking;
  return MoneyReceipt(
    title: 'Payment receipt',
    number: receiptNumber(r.id),
    date: r.at,
    issuer: issuer,
    issuerLines: issuerLines,
    payer: b.name,
    payerPhone: b.person?.phone ?? '',
    about: 'Booking ${bookingNumber(b.id)}, ${b.when}',
    lines: [
      if (r.payment >= 0.005) ('Payment', r.payment),
      if (r.deposit >= 0.005) ('Security deposit, given back on return', r.deposit),
    ],
    amount: r.amount,
    outstanding: b.balance,
    outstandingFor: b.balance >= 0.005 ? 'this booking' : '',
    note: [r.method.label, if (r.note.trim().isNotEmpty) r.note.trim()].join(', '),
  );
}

/// The day before a booking, each day something is not back, and while money is owed after the return.
Future<List<DueItem>> bookingsDue(LedgerRepository repo) async {
  final accounts = {
    for (final a in await repo.accounts())
      if (a.type == AccountType.bookings && a.canEdit) a.id: a.name,
  };
  if (accounts.isEmpty) return const [];
  final store = BookingRepository(repo);
  final out = <DueItem>[];
  for (final MapEntry(key: id, value: name) in accounts.entries) {
    final book = await store.book(id);
    for (final b in book.bookings) {
      switch (b.status) {
        case BookingStatus.booked:
          if (dayOf(b.starts).isAfter(book.today)) {
            out.add(
              DueItem(
                key: 'bookings:start:${b.id}',
                due: dayAfter(dayOf(b.starts), -1),
                title: name,
                say: (_) => bookingStartText(b),
                nudge: true,
              ),
            );
          }
        case BookingStatus.out:
          out.add(DueItem(key: 'bookings:back:${b.id}', due: dayOf(b.ends), title: name, say: (days) => bookingBackText(b, days), before: 0));
        case BookingStatus.returned:
          if (b.owing) {
            out.add(
              DueItem(
                key: 'bookings:owed:${b.id}',
                due: dayOf(b.booking.returnedAt!),
                title: name,
                say: (_) => bookingOwedText(b),
                before: 0,
              ),
            );
          }
        case BookingStatus.cancelled:
          break;
      }
    }
  }
  return out;
}
