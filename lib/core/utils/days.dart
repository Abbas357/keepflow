import 'dart:math' as math;

DateTime dayOf(DateTime d) => DateTime(d.year, d.month, d.day);

DateTime dayAfter(DateTime d, int days) => DateTime(d.year, d.month, d.day + days);

/// By the calendar, not by 24 hours: a day with a clock change is 23 or 25 hours long.
int daysBetween(DateTime from, DateTime to) => (dayOf(to).difference(dayOf(from)).inHours / 24).round();

DateTime addMonths(DateTime d, int months) {
  final first = DateTime(d.year, d.month + months);
  final last = DateTime(first.year, first.month + 1, 0).day;
  return DateTime(first.year, first.month, math.min(d.day, last));
}
