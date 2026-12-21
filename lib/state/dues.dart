import 'dart:math' as math;

import 'package:intl/intl.dart';

import '../core/utils/days.dart';
import '../core/utils/formatters.dart';
import 'debts.dart' show dueIn;

export '../core/utils/days.dart';
export 'debts.dart' show dueIn;

DateTime monthOf(DateTime d) => DateTime(d.year, d.month);

DateTime monthAfter(DateTime month, int n) => DateTime(month.year, month.month + n);

int monthSpan(DateTime from, DateTime to) => (to.year - from.year) * 12 + to.month - from.month;

DateTime dayInMonth(DateTime month, int day) {
  final last = DateTime(month.year, month.month + 1, 0).day;
  return DateTime(month.year, month.month, math.min(math.max(day, 1), last));
}

int _cents(num v) => (v * 100).round();

/// The most months looked at past the last one due: 50 years paid ahead.
const _most = 600;

class DuePlan {
  /// Its month is owed in full.
  final DateTime start;

  /// The whole month it falls in is owed, nothing after.
  final DateTime? end;

  /// 31 is the last day of a shorter month.
  final int dueDay;

  final double amount;

  /// For two from the same month, the later one in the list counts.
  final List<(DateTime, double)> changes;

  DuePlan({required DateTime start, DateTime? end, required this.dueDay, required this.amount, List<(DateTime, double)> changes = const []})
    : start = dayOf(start),
      end = end == null ? null : dayOf(end),
      changes = [for (final (m, a) in changes) (monthOf(m), a)]..sort((a, b) => a.$1.compareTo(b.$1));

  DateTime get firstMonth => monthOf(start);

  DateTime? get lastMonth {
    final e = end;
    if (e == null) return null;
    final m = monthOf(e);
    return m.isBefore(firstMonth) ? firstMonth : m;
  }

  bool covers(DateTime month) {
    final m = monthOf(month);
    final last = lastMonth;
    return !m.isBefore(firstMonth) && (last == null || !m.isAfter(last));
  }

  double amountIn(DateTime month) {
    if (!covers(month)) return 0;
    final m = monthOf(month);
    var v = amount;
    for (final (from, a) in changes) {
      if (from.isAfter(m)) break;
      v = a;
    }
    return v;
  }

  /// Its due day, or the start in the first month when that comes later.
  DateTime dueOnIn(DateTime month) {
    final d = dayInMonth(monthOf(month), dueDay);
    return monthOf(month) == firstMonth && start.isAfter(d) ? start : d;
  }
}

enum MonthMark {
  paid,

  part,

  late,

  due,

  upcoming,
}

class DueMonth {
  final DateTime month;
  final DateTime dueOn;
  final double amount;
  final double paid;

  const DueMonth(this.month, this.dueOn, this.amount, this.paid);

  double get left => math.max(0, _cents(amount) - _cents(paid)) / 100;
  bool get settled => left < 0.005;
  bool get partPaid => paid >= 0.005 && !settled;

  MonthMark mark(DateTime today) {
    if (settled) return MonthMark.paid;
    if (dueOn.isBefore(dayOf(today))) return MonthMark.late;
    if (partPaid) return MonthMark.part;
    return monthOf(today).isBefore(month) ? MonthMark.upcoming : MonthMark.due;
  }
}

enum DueStatus {
  paid,
  partPaid,
  notPaid,

  overdue,

  notStarted,

  settled,
}

/// Every payment pays off the oldest month still owed first; money beyond the months owed so far pays later months ahead.
class MonthlyDues {
  final DuePlan plan;

  final DateTime today;

  final List<DueMonth> months;

  final Map<String, List<(DateTime, double)>> covers;

  final double extra;

  const MonthlyDues._(this.plan, this.today, this.months, this.covers, this.extra);

  /// Payments pay off months in the order of their day, then the order given.
  factory MonthlyDues.of(DuePlan plan, List<(String, DateTime, double)> payments, {DateTime? now}) {
    final today = dayOf(now ?? DateTime.now());
    final first = plan.firstMonth;
    final last = plan.lastMonth;
    final through = last != null && last.isBefore(monthOf(today)) ? last : monthOf(today);
    final due = math.max(0, monthSpan(first, through) + 1);

    final owed = <int>[];
    final paid = <int>[];
    int owedAt(int k) {
      while (owed.length <= k) {
        owed.add(_cents(plan.amountIn(monthAfter(first, owed.length))));
        paid.add(0);
      }
      return owed[k];
    }

    final order = [for (final (i, p) in payments.indexed) (i, p)]
      ..sort((a, b) {
        final c = dayOf(a.$2.$2).compareTo(dayOf(b.$2.$2));
        return c != 0 ? c : a.$1.compareTo(b.$1);
      });
    final covers = <String, List<(DateTime, double)>>{};
    var extra = 0;
    var k = 0;
    for (final (_, (id, _, amount)) in order) {
      var left = _cents(amount);
      final cover = covers[id] = [];
      while (left > 0) {
        final m = monthAfter(first, k);
        if ((last != null && m.isAfter(last)) || k >= due + _most) {
          extra += left;
          break;
        }
        final room = owedAt(k) - paid[k];
        if (room <= 0) {
          k++;
          continue;
        }
        final take = math.min(room, left);
        paid[k] += take;
        left -= take;
        cover.add((m, take / 100));
      }
    }
    if (due > 0) owedAt(due - 1);
    return MonthlyDues._(
      plan,
      today,
      [
        for (var i = 0; i < owed.length; i++)
          if (i < due || paid[i] > 0)
            DueMonth(monthAfter(first, i), plan.dueOnIn(monthAfter(first, i)), owed[i] / 100, paid[i] / 100),
      ],
      covers,
      extra / 100,
    );
  }

  DateTime get thisMonth => monthOf(today);

  Iterable<DueMonth> get dueMonths => months.where((m) => !m.month.isAfter(thisMonth));

  DueMonth? month(DateTime m) {
    final key = monthOf(m);
    return months.where((d) => d.month == key).firstOrNull;
  }

  DueMonth? get current => plan.covers(thisMonth) ? month(thisMonth) : null;

  double get arrears => _sum(dueMonths.where((m) => m.month.isBefore(thisMonth)));

  double get owed => _sum(dueMonths);

  static double _sum(Iterable<DueMonth> list) => list.fold(0, (s, m) => s + _cents(m.left)) / 100;

  List<DueMonth> get unpaid => [for (final m in dueMonths) if (!m.settled) m];

  int get lateDays {
    final m = unpaid.firstOrNull;
    return m == null || !m.dueOn.isBefore(today) ? 0 : daysBetween(m.dueOn, today);
  }

  DueMonth? get next {
    for (final m in months) {
      if (!m.settled) return m;
    }
    final after = months.isEmpty ? plan.firstMonth : monthAfter(months.last.month, 1);
    if (!plan.covers(after)) return null;
    return DueMonth(after, plan.dueOnIn(after), plan.amountIn(after), 0);
  }

  Iterable<DueMonth> get open sync* {
    for (final m in months) {
      if (!m.settled) yield m;
    }
    var after = months.isEmpty ? plan.firstMonth : monthAfter(months.last.month, 1);
    for (var i = 0; i < _most && plan.covers(after); i++, after = monthAfter(after, 1)) {
      yield DueMonth(after, plan.dueOnIn(after), plan.amountIn(after), 0);
    }
  }

  DateTime? get paidUpTo {
    DateTime? out;
    for (final m in months) {
      if (!m.settled) break;
      out = m.month;
    }
    return out;
  }

  DueStatus get status {
    if (today.isBefore(plan.start)) return DueStatus.notStarted;
    if (lateDays > 0) return DueStatus.overdue;
    final c = current;
    if (c == null) return owed >= 0.005 ? DueStatus.notPaid : DueStatus.settled;
    if (c.settled) return DueStatus.paid;
    return c.partPaid ? DueStatus.partPaid : DueStatus.notPaid;
  }

  String get statusLabel => switch (status) {
    DueStatus.paid => 'Paid',
    DueStatus.partPaid => 'Part paid',
    DueStatus.notPaid => 'Not paid',
    DueStatus.overdue => dueIn(-lateDays),
    DueStatus.notStarted => 'Not started',
    DueStatus.settled => 'Settled',
  };
}

String monthsText(List<DateTime> months) {
  if (months.isEmpty) return '';
  final a = months.first, b = months.last;
  if (months.length == 1) return Fmt.month(a);
  final join = months.length == 2 ? 'and' : 'to';
  return a.year == b.year ? '${DateFormat('MMMM').format(a)} $join ${Fmt.month(b)}' : '${Fmt.month(a)} $join ${Fmt.month(b)}';
}
