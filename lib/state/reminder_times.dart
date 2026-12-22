import 'dart:convert';

import '../data/models/models.dart';
import 'zones.dart';

/// What the parts of the day mean, in minutes from midnight.
class DayTimes {
  final int morning;
  final int afternoon;
  final int evening;

  const DayTimes({required this.morning, required this.afternoon, required this.evening});

  static const usual = DayTimes(morning: 8 * 60, afternoon: 13 * 60, evening: 18 * 60);
}

enum RepeatKind { daily, weekdays, weekly, monthly, yearly, days, weeks }

/// How a reminder repeats. Its text in the database: `daily`, `weekdays`, `weekly:1,4` (Monday is 1), `monthly:31`,
/// `yearly:2-29`, `days:3`, `weeks:2`.
class Repeat {
  final RepeatKind kind;

  /// For [RepeatKind.weekly], in order.
  final List<int> weekdays;

  /// For [RepeatKind.monthly] and [RepeatKind.yearly]. Kept apart from the time it rings next, so the 31st is the
  /// 31st again after a shorter month.
  final int month;
  final int day;

  /// For [RepeatKind.days] and [RepeatKind.weeks].
  final int every;

  const Repeat._(this.kind, {this.weekdays = const [], this.month = 0, this.day = 0, this.every = 1});

  static const daily = Repeat._(RepeatKind.daily);
  static const onWeekdays = Repeat._(RepeatKind.weekdays);
  static const maxEvery = 365;

  Repeat.weekly(Iterable<int> days) : this._(RepeatKind.weekly, weekdays: ({...days}.toList()..sort()));
  const Repeat.monthly(int day) : this._(RepeatKind.monthly, day: day);
  const Repeat.yearly(int month, int day) : this._(RepeatKind.yearly, month: month, day: day);
  const Repeat.everyDays(int n) : this._(RepeatKind.days, every: n);
  const Repeat.everyWeeks(int n) : this._(RepeatKind.weeks, every: n);

  /// Null for none, and for one this version does not know: that rings once.
  static Repeat? parse(String? text) {
    if (text == null) return null;
    final at = text.indexOf(':');
    final name = at < 0 ? text : text.substring(0, at);
    final rest = at < 0 ? '' : text.substring(at + 1);
    int? number(String s, int most) {
      final n = int.tryParse(s);
      return n == null || n < 1 || n > most ? null : n;
    }

    switch (name) {
      case 'daily':
        return daily;
      case 'weekdays':
        return onWeekdays;
      case 'weekly':
        final days = [for (final s in rest.split(',')) number(s, 7)];
        return days.contains(null) ? null : Repeat.weekly(days.nonNulls);
      case 'monthly':
        final d = number(rest, 31);
        return d == null ? null : Repeat.monthly(d);
      case 'yearly':
        final parts = rest.split('-');
        if (parts.length != 2) return null;
        final (m, d) = (number(parts[0], 12), number(parts[1], 31));
        return m == null || d == null ? null : Repeat.yearly(m, d);
      case 'days':
        final n = number(rest, maxEvery);
        return n == null ? null : Repeat.everyDays(n);
      case 'weeks':
        final n = number(rest, maxEvery);
        return n == null ? null : Repeat.everyWeeks(n);
    }
    return null;
  }

  String get text => switch (kind) {
    RepeatKind.daily => 'daily',
    RepeatKind.weekdays => 'weekdays',
    RepeatKind.weekly => 'weekly:${weekdays.join(',')}',
    RepeatKind.monthly => 'monthly:$day',
    RepeatKind.yearly => 'yearly:$month-$day',
    RepeatKind.days => 'days:$every',
    RepeatKind.weeks => 'weeks:$every',
  };

  /// The first time after [after] of a reminder set for [begin], at [minutes] from midnight on [clock]. Without them,
  /// at [begin]'s own time of day.
  DateTime next(DateTime begin, DateTime after, {int? minutes, ZoneClock clock = const ZoneClock.here()}) {
    if (after.isBefore(begin)) after = begin;
    final at = clock.read(begin);
    final time = minutes ?? at.hour * 60 + at.minute;
    DateTime on(int year, int month, int day) => clock.on(year, month, day, time);
    final from = clock.read(after);
    switch (kind) {
      case RepeatKind.daily || RepeatKind.days || RepeatKind.weeks:
        final step = switch (kind) {
          RepeatKind.days => every,
          RepeatKind.weeks => every * 7,
          _ => 1,
        };
        final gone = DateTime.utc(from.year, from.month, from.day).difference(DateTime.utc(at.year, at.month, at.day)).inDays;
        for (var k = gone ~/ step; ; k++) {
          final t = on(at.year, at.month, at.day + k * step);
          if (t.isAfter(after)) return t;
        }
      case RepeatKind.weekdays || RepeatKind.weekly:
        final days = kind == RepeatKind.weekdays
            ? const [1, 2, 3, 4, 5]
            : weekdays.isEmpty
            ? [at.weekday]
            : weekdays;
        for (var k = 0; ; k++) {
          final t = on(from.year, from.month, from.day + k);
          if (t.isAfter(after) && days.contains(clock.read(t).weekday)) return t;
        }
      case RepeatKind.monthly || RepeatKind.yearly:
        final step = kind == RepeatKind.yearly ? 12 : 1;
        for (var m = kind == RepeatKind.yearly ? month : from.month; ; m += step) {
          final last = DateTime.utc(from.year, m + 1, 0).day;
          final t = on(from.year, m, day < last ? day : last);
          if (t.isAfter(after)) return t;
        }
    }
  }

  /// [at], or the first time after it that the rule allows: "every Monday" set on a Tuesday starts on the Monday.
  DateTime first(DateTime at, {ZoneClock clock = const ZoneClock.here()}) {
    final day = clock.read(at).weekday;
    final fits = switch (kind) {
      RepeatKind.weekdays => day <= 5,
      RepeatKind.weekly => weekdays.isEmpty || weekdays.contains(day),
      _ => true,
    };
    return fits ? at : next(at, at, clock: clock);
  }
}

/// `09:05`, as a reminder keeps its time of day.
String clockText(int minutes) =>
    '${(minutes ~/ 60).toString().padLeft(2, '0')}:${(minutes % 60).toString().padLeft(2, '0')}';

int? _clockMinutes(String? text) {
  final parts = text?.split(':');
  if (parts == null || parts.length != 2) return null;
  final (h, m) = (int.tryParse(parts[0]), int.tryParse(parts[1]));
  return h == null || m == null || h < 0 || h > 23 || m < 0 || m > 59 ? null : h * 60 + m;
}

String dayText(DateTime d) =>
    '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

/// A reminder's time as a person sets it.
class ReminderTime {
  final DateTime at;
  final Repeat? repeat;

  /// The last day it may ring, as `2026-12-31`.
  final String? until;

  /// A repeat's time of day, in minutes, and the zone it is in; without them [at]'s time here.
  final int? minutes;
  final String? zone;

  const ReminderTime(this.at, {this.repeat, this.until, this.minutes, this.zone});
}

extension ReminderRings on Reminder {
  ZoneClock get zoneClock => Zones.clockOf(zone);

  /// Its repeat's time of day in minutes, on [zoneClock].
  int get minutes {
    final t = zoneClock.read(at);
    return _clockMinutes(clock) ?? t.hour * 60 + t.minute;
  }

  /// Its next time after [after] by its repeat; null when it has none left.
  DateTime? nextAfter(DateTime after) {
    final rule = Repeat.parse(repeat);
    if (rule == null) return null;
    final on = zoneClock;
    final t = rule.next(at, after, minutes: minutes, clock: on);
    final last = until;
    return last != null && dayText(on.read(t)).compareTo(last) > 0 ? null : t;
  }

  /// Every moment it rings after [now], in order: its snooze, and its own times without end.
  Iterable<DateTime> comingAfter(DateTime now) sync* {
    if (doneAt != null) return;
    DateTime? snooze = snoozedUntil;
    if (snooze != null && !snooze.isAfter(now)) snooze = null;
    DateTime? own = at.isAfter(now) ? at : nextAfter(now);
    while (snooze != null || own != null) {
      if (snooze != null && (own == null || !own.isBefore(snooze))) {
        yield snooze;
        if (own == snooze) own = nextAfter(own!);
        snooze = null;
      } else {
        yield own!;
        own = nextAfter(own);
      }
    }
  }

  /// How long a ring that no device showed is still worth showing.
  static const missedFor = Duration(days: 7);

  /// The last moment it rang, up to [now]; null when that is long past, or answered by a snooze still to come.
  DateTime? lastRing(DateTime now) {
    if (doneAt != null) return null;
    final snooze = snoozedUntil;
    var since = now.subtract(missedFor);
    final snoozed = snoozedAt;
    if (snooze != null && snooze.isAfter(now)) {
      if (snoozed == null) return null;
      if (snoozed.isAfter(since)) since = snoozed;
    }
    DateTime? last = snooze != null && snooze.isAfter(since) && !snooze.isAfter(now) ? snooze : null;
    for (
      DateTime? t = at.isAfter(since) ? at : nextAfter(since);
      t != null && !t.isAfter(now);
      t = nextAfter(t)
    ) {
      if (last == null || t.isAfter(last)) last = t;
    }
    return last;
  }
}

DateTime _at(DateTime day, int add, int minutes) => DateTime(day.year, day.month, day.day + add, 0, minutes);

/// "Later today" is worth offering only so long before the part of the day it means.
const _soon = Duration(minutes: 30);

/// The next part of today, or two hours on; null when that is no longer today.
DateTime? _laterToday(DateTime now, DayTimes times) {
  for (final m in [times.afternoon, times.evening]..sort()) {
    final t = _at(now, 0, m);
    if (t.difference(now) >= _soon) return t;
  }
  final minutes = now.hour * 60 + now.minute + 120;
  final t = _at(now, 0, (minutes + 4) ~/ 5 * 5);
  return t.day == now.day ? t : null;
}

/// The quick choices of the bell: (what it is called, when).
List<(String, DateTime)> quickTimes(DateTime now, DayTimes times, int weekStart) {
  final later = _laterToday(now, times);
  return [
    if (later != null) ('Later today', later),
    ('Tomorrow morning', _at(now, 1, times.morning)),
    ('Next week', _at(now, 7 - (now.weekday - weekStart + 7) % 7, times.morning)),
  ];
}

List<(String, DateTime)> snoozeTimes(DateTime now, DayTimes times) {
  final evening = _at(now, 0, times.evening);
  return [
    ('10 minutes', now.add(const Duration(minutes: 10))),
    ('1 hour', now.add(const Duration(hours: 1))),
    if (evening.isAfter(now)) ('This evening', evening),
    ('Tomorrow morning', _at(now, 1, times.morning)),
  ];
}

/// What a notice carries: enough to open its note, and for its buttons to work with the app closed. It never leaves
/// the device.
class RingData {
  final String reminderId;
  final String noteId;
  final String? blockId;
  final DateTime at;
  final String title;
  final String body;

  /// False on one for everyone where this person may only read: then it cannot be marked done.
  final bool canDone;

  /// How long until it rings again: its notice goes then, so the times missed do not pile up.
  final Duration? lasts;

  const RingData({
    required this.reminderId,
    required this.noteId,
    this.blockId,
    required this.at,
    required this.title,
    required this.body,
    this.canDone = true,
    this.lasts,
  });

  RingData later(DateTime t) => RingData(
    reminderId: reminderId,
    noteId: noteId,
    blockId: blockId,
    at: t,
    title: title,
    body: body,
    canDone: canDone,
  );

  /// Clear of the ids the notices of changes count up from 1.
  static const firstId = 700000;

  /// The same for the same ring wherever it is worked out, so a ring is never set or shown twice.
  int get id {
    var h = 7;
    for (final c in '$reminderId|${at.millisecondsSinceEpoch ~/ 1000}'.codeUnits) {
      h = (h * 31 + c) & 0x3fffffff;
    }
    return firstId + h;
  }

  String get key => '$reminderId|${toIso(at)}';

  /// Without [words] nothing of the note is in it: a browser may open a notice as an address that holds this.
  String toJson({bool words = true}) => jsonEncode({
    'r': reminderId,
    'n': noteId,
    'b': ?blockId,
    'at': toIso(at),
    if (words) ...{'t': title, 'p': body},
    if (!canDone) 'read': true,
    'for': ?lasts?.inMinutes,
  });

  static RingData? parse(String? json) {
    if (json == null) return null;
    try {
      final m = jsonDecode(json) as Map<String, dynamic>;
      return RingData(
        reminderId: m['r'] as String,
        noteId: m['n'] as String,
        blockId: m['b'] as String?,
        at: fromIso(m['at'] as String),
        title: m['t'] as String? ?? '',
        body: m['p'] as String? ?? '',
        canDone: m['read'] != true,
        lasts: m['for'] is int ? Duration(minutes: m['for'] as int) : null,
      );
    } on Object {
      return null;
    }
  }
}

/// A button pressed on a notice, kept until the app can act on it.
class ReminderPress {
  static const key = 'reminder_press:';

  static const done = 'done';
  static const snooze10 = 'snooze10';
  static const snooze60 = 'snooze60';

  final RingData ring;
  final String action;
  final DateTime when;

  const ReminderPress(this.ring, this.action, this.when);

  /// When a snooze rings again; null for Done.
  DateTime? get until => switch (action) {
    snooze10 => when.add(const Duration(minutes: 10)),
    snooze60 => when.add(const Duration(hours: 1)),
    _ => null,
  };

  String toJson() => jsonEncode({'ring': ring.toJson(), 'action': action, 'when': toIso(when)});

  static ReminderPress? parse(String json) {
    try {
      final m = jsonDecode(json) as Map<String, dynamic>;
      final ring = RingData.parse(m['ring'] as String);
      return ring == null ? null : ReminderPress(ring, m['action'] as String, fromIso(m['when'] as String));
    } on Object {
      return null;
    }
  }
}
