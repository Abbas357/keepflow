DateTime dayOf(DateTime d) => DateTime(d.year, d.month, d.day);

/// By the calendar, not by 24 hours: a day with a clock change is 23 or 25 hours long.
int daysBetween(DateTime from, DateTime to) => (dayOf(to).difference(dayOf(from)).inHours / 24).round();
