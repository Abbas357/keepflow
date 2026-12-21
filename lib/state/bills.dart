import 'dart:math' as math;

import '../core/utils/days.dart';
import '../core/utils/formatters.dart';
import '../data/models/models.dart';
import '../data/repositories/bills_repository.dart';
import '../data/repositories/ledger_repository.dart';
import '../services/reminders.dart';
import 'debts.dart' show dueIn;

export '../core/utils/days.dart';
export 'debts.dart' show dueIn;

/// The most due days looked at for one bill: a weekly bill for 40 years.
const _most = 2100;

double _cents(double v) => (v * 100).round() / 100;

DateTime _inMonth(int year, int month, int day) {
  final first = DateTime(year, month);
  final last = DateTime(first.year, first.month + 1, 0).day;
  return DateTime(first.year, first.month, math.min(day, last));
}

/// Counted from the start each time, never from the day before, so the 31st is back on the 31st after a shorter month.
DateTime dueAt(Bill bill, int k) {
  final s = dayOf(bill.startsOn);
  if (k == 0) return s;
  return switch (bill.every) {
    BillEvery.weekly => dayAfter(s, 7 * k),
    BillEvery.monthly => _inMonth(s.year, s.month + k * bill.everyN, bill.dueDay),
    BillEvery.yearly => _inMonth(s.year + k, s.month, bill.dueDay),
    BillEvery.once => s,
  };
}

/// A bill that comes once is no repeating cost.
double timesAYear(Bill bill) => switch (bill.every) {
  BillEvery.weekly => 52,
  BillEvery.monthly => 12 / bill.everyN,
  BillEvery.yearly => 1,
  BillEvery.once => 0,
};

enum BillStatus { overdue, dueToday, due, paid, paused, ended }

enum DayMark { paid, skipped, overdue, due }

class BillState {
  final Bill bill;

  final List<BillPayment> payments;

  final DateTime today;

  /// The first due day neither paid nor skipped; null once a bill that comes once is settled.
  final DateTime? nextDue;
  final int _next;
  final Set<String> _settled;

  const BillState._(this.bill, this.payments, this.today, this.nextDue, this._next, this._settled);

  factory BillState.of(Bill bill, List<BillPayment> payments, {DateTime? now}) {
    final settled = {for (final p in payments) dayCode(p.period)};
    DateTime? next;
    var k = 0;
    for (; k < _most; k++) {
      final d = dueAt(bill, k);
      if (!settled.contains(dayCode(d))) {
        next = d;
        break;
      }
      if (bill.every == BillEvery.once) break;
    }
    return BillState._(bill, payments, dayOf(now ?? DateTime.now()), next, k, settled);
  }

  bool isSettled(DateTime day) => _settled.contains(dayCode(day));

  bool get payable => bill.active && nextDue != null;

  int? get daysLeft => nextDue == null ? null : daysBetween(today, nextDue!);

  Iterable<BillPayment> get paid => payments.where((p) => !p.skipped);

  BillPayment? get lastPaid => paid.lastOrNull;

  DateTime? get lastSettled =>
      payments.isEmpty ? null : payments.map((p) => p.period).reduce((a, b) => a.isAfter(b) ? a : b);

  /// For a bill that varies, the average of its last three payments.
  double get expected {
    if (!bill.varies) return bill.amount;
    final last = paid.toList().reversed.take(3).toList();
    if (last.isEmpty) return bill.amount;
    return _cents(last.fold(0.0, (s, p) => s + p.amount) / last.length);
  }

  /// Nothing while paused or ended.
  double get perYear => bill.active ? expected * timesAYear(bill) : 0;
  double get perMonth => _cents(perYear / 12);

  double get paidTotal => paid.fold(0, (s, p) => s + p.amount);

  List<DateTime> unpaid({required DateTime until}) {
    if (!payable) return const [];
    final out = <DateTime>[];
    for (var k = _next; k < _next + _most; k++) {
      final d = dueAt(bill, k);
      if (d.isAfter(until)) break;
      if (!isSettled(d)) out.add(d);
      if (bill.every == BillEvery.once) break;
    }
    return out;
  }

  List<DateTime> get overdueDays => unpaid(until: dayAfter(today, -1));

  double get overdueAmount => overdueDays.length * expected;

  bool get _paidUp {
    if (_next == 0) return false;
    final before = dayCode(dueAt(bill, _next - 1));
    return paid.any((p) => dayCode(p.period) == before);
  }

  /// A paid bill shows Paid until its reminder comes near.
  int get _soon => math.max(bill.remindDays, 3);

  BillStatus get status {
    if (bill.ended) return BillStatus.ended;
    if (bill.paused) return BillStatus.paused;
    final days = daysLeft;
    if (days == null) return BillStatus.paid;
    if (days < 0) return BillStatus.overdue;
    if (days == 0) return BillStatus.dueToday;
    if (_paidUp && days > _soon) return BillStatus.paid;
    return BillStatus.due;
  }

  String get statusLabel => switch (status) {
    BillStatus.overdue || BillStatus.dueToday || BillStatus.due => dueIn(daysLeft!),
    BillStatus.paid => 'Paid',
    BillStatus.paused => 'Paused',
    BillStatus.ended => 'Ended',
  };

  List<(DateTime, DayMark, double)> marks(DateTime from, DateTime to) {
    final out = <(DateTime, DayMark, double)>[
      for (final p in payments)
        if (!p.period.isBefore(from) && !p.period.isAfter(to))
          (p.period, p.skipped ? DayMark.skipped : DayMark.paid, p.amount),
    ];
    for (final d in unpaid(until: to)) {
      if (!d.isBefore(from)) out.add((d, d.isBefore(today) ? DayMark.overdue : DayMark.due, expected));
    }
    return out;
  }

  double paidIn(DateTime from, DateTime to) =>
      paid.where((p) => !p.occurredAt.isBefore(from) && p.occurredAt.isBefore(to)).fold(0, (s, p) => s + p.amount);

  /// Due days while it was stopped are not owed; those left unpaid before it stopped stay owed.
  (Bill, List<DateTime>) restarted() {
    final b = bill.copyWith(resume: true, reopen: true);
    if (bill.every == BillEvery.once) return (b, const []);
    final stops = [?bill.pausedOn, ?bill.endedOn]..sort();
    final stop = stops.isEmpty ? today : dayOf(stops.first);
    final owed = nextDue != null && nextDue!.isBefore(stop);
    final skip = <DateTime>[];
    for (var k = _next; k < _next + _most; k++) {
      final d = dueAt(bill, k);
      if (isSettled(d)) continue;
      if (!d.isBefore(today)) return (owed ? b : b.copyWith(startsOn: d), skip);
      if (owed && !d.isBefore(stop)) skip.add(d);
    }
    return (b, skip);
  }

  /// Every payment stays as it was. The day of the month counts only for bills by the month or year.
  Bill rescheduled({required BillEvery every, required int everyN, required DateTime from, required int dueDay}) {
    final n = every == BillEvery.monthly ? everyN : 1;
    final byDay = every == BillEvery.monthly || every == BillEvery.yearly;
    final same =
        every == bill.every &&
        n == bill.everyN &&
        (!byDay || dueDay == bill.dueDay) &&
        (nextDue ?? bill.startsOn).isAtSameMomentAs(dayOf(from));
    if (same) return bill;
    return bill.copyWith(every: every, everyN: n, startsOn: dayOf(from), dueDay: byDay ? dueDay : dayOf(from).day);
  }
}

enum BillLineKind {
  overdue('Overdue'),
  due('Due'),
  paid('Paid');

  final String label;
  const BillLineKind(this.label);
}

typedef BillLine = ({BillState bill, DateTime day, BillLineKind kind, double amount});

class BillsBook {
  final List<BillState> bills;
  final DateTime today;

  const BillsBook(this.bills, this.today);

  static final empty = BillsBook(const [], DateTime(2000));

  Iterable<BillState> get current => bills.where((b) => b.bill.active);
  Iterable<BillState> get paused => bills.where((b) => b.bill.paused && !b.bill.ended);
  Iterable<BillState> get ended => bills.where((b) => b.bill.ended);
  Iterable<BillState> get payable => bills.where((b) => b.payable);

  BillState? bill(String id) => bills.where((b) => b.bill.id == id).firstOrNull;

  DateTime get _monthStart => DateTime(today.year, today.month);
  DateTime get _monthEnd => DateTime(today.year, today.month + 1, 0);

  double get overdue => bills.fold(0, (s, b) => s + b.overdueAmount);

  double get dueThisMonth =>
      bills.fold(0, (s, b) => s + b.unpaid(until: _monthEnd).where((d) => !d.isBefore(today)).length * b.expected);

  double get paidThisMonth => bills.fold(0, (s, b) => s + b.paidIn(_monthStart, DateTime(today.year, today.month + 1)));

  /// Line by line, the same days and amounts as [overdue], [dueThisMonth] and [paidThisMonth], by day.
  List<BillLine> get monthLines {
    final next = DateTime(today.year, today.month + 1);
    return [
      for (final b in bills) ...[
        for (final d in b.overdueDays) (bill: b, day: d, kind: BillLineKind.overdue, amount: b.expected),
        for (final d in b.unpaid(until: _monthEnd))
          if (!d.isBefore(today)) (bill: b, day: d, kind: BillLineKind.due, amount: b.expected),
        for (final p in b.paid)
          if (!p.occurredAt.isBefore(_monthStart) && p.occurredAt.isBefore(next))
            (bill: b, day: dayOf(p.occurredAt), kind: BillLineKind.paid, amount: p.amount),
      ],
    ]..sort((a, b) => a.day.compareTo(b.day));
  }

  double get perYear => bills.fold(0, (s, b) => s + b.perYear);
  double get perMonth => _cents(perYear / 12);

  List<(String, double)> get perMonthByCategory {
    final out = <String, double>{};
    for (final b in bills) {
      if (b.perMonth > 0) out[b.bill.category] = (out[b.bill.category] ?? 0) + b.perMonth;
    }
    return [for (final e in out.entries) (e.key, e.value)]..sort((a, b) => b.$2.compareTo(a.$2));
  }

  List<(BillState, DateTime, DayMark, double)> marks(DateTime from, DateTime to) => [
    for (final b in bills)
      for (final (day, mark, amount) in b.marks(from, to)) (b, day, mark, amount),
  ]..sort((a, b) => a.$2.compareTo(b.$2));

  static BillsBook of(List<Bill> bills, List<BillPayment> payments, {DateTime? now}) {
    final byBill = <(String, String), List<BillPayment>>{};
    for (final p in payments) {
      (byBill[(p.accountId, p.billId)] ??= []).add(p);
    }
    final all = [for (final b in bills) BillState.of(b, byBill[(b.accountId, b.id)] ?? const [], now: now)];
    int byName(BillState a, BillState b) => a.bill.name.toLowerCase().compareTo(b.bill.name.toLowerCase());
    final due = all.where((b) => b.payable).toList()
      ..sort((a, b) {
        final c = a.nextDue!.compareTo(b.nextDue!);
        return c != 0 ? c : byName(a, b);
      });
    final settled = all.where((b) => b.bill.active && !b.payable).toList()..sort(byName);
    final paused = all.where((b) => b.bill.paused && !b.bill.ended).toList()..sort(byName);
    final ended = all.where((b) => b.bill.ended).toList()..sort((a, b) => b.bill.endedOn!.compareTo(a.bill.endedOn!));
    return BillsBook([...due, ...settled, ...paused, ...ended], dayOf(now ?? DateTime.now()));
  }
}

String billAmountText(BillState s) {
  final v = s.expected;
  if (!s.bill.varies) return Fmt.money(v);
  return v < 0.005 ? '' : 'about ${Fmt.money(v)}';
}

String billReminderText(BillState s, int days) {
  final amount = billAmountText(s);
  return '${dueIn(days)}: ${s.bill.name}${amount.isEmpty ? '' : ', $amount'}';
}

Future<List<DueItem>> billsDue(LedgerRepository repo) async {
  final accounts = {
    for (final a in await repo.accounts())
      if (a.type == AccountType.bills && a.canEdit) a.id: a.name,
  };
  if (accounts.isEmpty) return const [];
  final bills = BillsRepository(repo);
  final mine = [
    for (final b in await bills.bills())
      if (accounts.containsKey(b.accountId) && b.active) b,
  ];
  if (mine.isEmpty) return const [];
  final book = BillsBook.of(mine, await bills.payments());
  return [
    for (final s in book.payable)
      DueItem(
        key: 'bill:${s.bill.id}:${dayCode(s.nextDue!)}',
        due: s.nextDue!,
        title: accounts[s.bill.accountId]!,
        say: (days) => billReminderText(s, days),
        before: s.bill.remindDays,
      ),
  ];
}
