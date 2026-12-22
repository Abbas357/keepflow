import 'package:intl/intl.dart';

import 'days.dart';

class Fmt {
  Fmt._();

  static final _day = DateFormat('EEE, d MMM yyyy');
  static final _dayShort = DateFormat('d MMM yyyy');
  static final _time = DateFormat('hh:mm a');
  static final _stamp = DateFormat('d MMM yyyy, hh:mm a');

  static String day(DateTime d) => _day.format(d);
  static String dayShort(DateTime d) => _dayShort.format(d);
  static String time(DateTime d) => _time.format(d);
  static String stamp(DateTime d) => _stamp.format(d);

  /// "3.4 MB": 1,024 of each to the next, as the 50 MB limit counts.
  static String size(int bytes) {
    if (bytes < 1024) return '$bytes B';
    final kb = bytes / 1024;
    if (kb < 1000) return '${kb.round()} KB';
    final mb = kb / 1024;
    if (mb < 1000) return '${mb < 10 ? mb.toStringAsFixed(1) : mb.round()} MB';
    return '${(mb / 1024).toStringAsFixed(1)} GB';
  }

  /// "0:07", "12:30", "1:02:05".
  static String length(int ms) {
    final s = (ms / 1000).round();
    final two = (s % 60).toString().padLeft(2, '0');
    return s < 3600 ? '${s ~/ 60}:$two' : '${s ~/ 3600}:${(s ~/ 60 % 60).toString().padLeft(2, '0')}:$two';
  }

  static final _dayMonth = DateFormat('d MMM');

  /// The time today, the day this year, else the day and year: short enough for the foot of a card.
  static String when(DateTime d) {
    final local = d.toLocal();
    final now = DateTime.now();
    if (local.year == now.year && local.month == now.month && local.day == now.day) return time(local);
    return local.year == now.year ? _dayMonth.format(local) : dayShort(local);
  }

  static final _dayNear = DateFormat('EEE, d MMM');

  /// A moment to come or just gone, as a person would say it: "Tomorrow, 08:00 AM", "Thu, 24 Dec, 09:00 AM".
  /// [short] leaves out the weekday, for a card.
  static String due(DateTime d, {DateTime? now, bool short = false}) {
    final today = now ?? DateTime.now();
    final day = switch (daysBetween(today, d)) {
      0 => 'Today',
      1 => 'Tomorrow',
      -1 => 'Yesterday',
      _ => d.year == today.year ? (short ? _dayMonth : _dayNear).format(d) : dayShort(d),
    };
    return '$day, ${time(d)}';
  }

  static String relativeDay(DateTime d) {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final that = DateTime(d.year, d.month, d.day);
    final diff = today.difference(that).inDays;
    if (diff == 0) return 'Today';
    if (diff == 1) return 'Yesterday';
    return day(d);
  }
}
