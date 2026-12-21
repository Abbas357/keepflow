import 'dart:async';

import 'package:flutter/widgets.dart';

import '../core/utils/days.dart';
import '../data/repositories/app_repository.dart';
import '../state/app_controller.dart';
import '../state/settings_controller.dart';
import 'notifier.dart';

class DueItem {
  /// Stays the same while the thing stays due, such as `note:<note id>`.
  final String key;
  final DateTime due;

  final String title;

  final String Function(int days) say;

  /// A nudge comes once on its day and is never overdue.
  final bool nudge;

  final int before;

  const DueItem({
    required this.key,
    required this.due,
    required this.title,
    required this.say,
    this.nudge = false,
    this.before = 1,
  });
}

typedef DueSource = Future<List<DueItem>> Function(AppRepository repo);

typedef PlannedReminder = (int, DateTime, String, String);

/// The whole set is rebuilt whenever something changes, so finishing a thing takes its reminders with it.
class Reminders with WidgetsBindingObserver {
  final AppController app;
  final SettingsController settings;
  final List<DueSource> sources;

  Reminders(this.app, this.settings, this.sources);

  /// Clear of the ids `Notifier.show` counts up from 1.
  static const firstId = 700000;

  /// Phones cap how many can wait at once; the soonest are what matter.
  static const most = 48;

  static final late = [1, 2, 3, 4, 5, 6, 7, 10, 14, 21, 30, for (var d = 60; d <= 720; d += 30) d];

  int _seen = -1;
  String? _lastPlan;
  Timer? _soon;
  Timer? _hourly;

  void start() {
    app.addListener(_onChange);
    WidgetsBinding.instance.addObserver(this);
    // A page left open over midnight still says what became due.
    _hourly = Timer.periodic(const Duration(hours: 1), (_) => refresh());
    _onChange();
  }

  void dispose() {
    app.removeListener(_onChange);
    WidgetsBinding.instance.removeObserver(this);
    _soon?.cancel();
    _hourly?.cancel();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) refresh();
  }

  void _onChange() {
    if (app.loading || _seen == app.revision) return;
    _seen = app.revision;
    // A run of writes (a sync) rebuilds the reminders once.
    _soon?.cancel();
    _soon = Timer(const Duration(seconds: 2), refresh);
  }

  Future<void> refresh() async {
    if (!Notifier.supported) return;
    try {
      final items = <DueItem>[];
      for (final source in sources) {
        items.addAll(await source(app.repo));
      }
      final now = DateTime.now();
      if (Notifier.canSchedule) {
        final planned = plan(items, now);
        final signature = planned.map((p) => '${p.$1}|${p.$2.toIso8601String()}|${p.$4}').join('\n');
        if (signature == _lastPlan) return;
        _lastPlan = signature;
        await Notifier.schedule(planned, firstId: firstId);
      } else {
        await _sayNow(items, now);
      }
    } catch (e) {
      debugPrint('KeepFlow: could not update reminders: $e');
    }
  }

  Future<void> _sayNow(List<DueItem> items, DateTime now) async {
    final today = '${now.year}-${now.month}-${now.day}';
    final said = {for (final s in settings.remindersSaid) if (s.endsWith('|$today')) s};
    final before = said.length;
    for (final item in items) {
      final left = daysBetween(now, item.due);
      if ((item.nudge ? left != 0 : left > item.before) || !said.add('${item.key}|$today')) continue;
      await Notifier.show(item.title, item.say(left), reminder: true);
    }
    if (said.length != before || settings.remindersSaid.length != said.length) {
      await settings.setRemindersSaid(said);
    }
  }

  /// The day before unless told, three times on the day, daily for the first week overdue, then less often. A nudge comes once, at 10:00.
  static List<(DateTime, int)> times(DateTime due, {bool nudge = false, int before = 1}) {
    if (nudge) return [(DateTime(due.year, due.month, due.day, 10), 0)];
    DateTime at(int offset, int hour) => DateTime(due.year, due.month, due.day + offset, hour);
    return [
      if (before > 0) (at(-before, 10), before),
      (at(0, 9), 0),
      (at(0, 13), 0),
      (at(0, 18), 0),
      for (final d in late) (at(d, 10), -d),
    ];
  }

  /// What is due comes first; nudges take the places left.
  static List<PlannedReminder> plan(List<DueItem> items, DateTime now) {
    int soonest((DateTime, DueItem, int) a, (DateTime, DueItem, int) b) => a.$1.compareTo(b.$1);
    final all = <(DateTime, DueItem, int)>[
      for (final item in items)
        for (final (time, days) in times(item.due, nudge: item.nudge, before: item.before))
          if (time.isAfter(now)) (time, item, days),
    ]..sort(soonest);
    final firm = all.where((r) => !r.$2.nudge).take(most).toList();
    final kept = [...firm, ...all.where((r) => r.$2.nudge).take(most - firm.length)]..sort(soonest);
    return [
      for (final (i, (time, item, days)) in kept.indexed) (firstId + i, time, item.title, item.say(days)),
    ];
  }
}
