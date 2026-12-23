import 'dart:async';

import 'package:flutter/widgets.dart';

import '../data/models/models.dart';
import '../state/app_controller.dart';
import '../state/reminder_times.dart';
import '../state/settings_controller.dart';
import '../state/zones.dart';
import 'notice_port_io.dart' if (dart.library.js_interop) 'notice_port_web.dart';
import 'notifier.dart';

/// Rings the reminders. On Android the coming ones are set on the phone, which rings them with the app closed or
/// offline; on the web they show while the app is open. The whole set is worked out again whenever something changes,
/// so finishing, moving or deleting a thing takes its notices with it.
class Reminders with WidgetsBindingObserver {
  final AppController app;
  final SettingsController settings;

  Reminders(this.app, this.settings);

  /// Android holds at most 500 alarms for an app; the soonest are what matter.
  static const most = 200;

  /// After a long time away, one notice says how many there are instead of one for each.
  static const _manyMissed = 5;

  int _seen = -1;
  Timer? _soon;
  Timer? _next;

  void start() {
    unawaited(Zones.findHere());
    Notifier.onRing = _onRing;
    onWake(refresh);
    app.addListener(_onChange);
    WidgetsBinding.instance.addObserver(this);
    unawaited(Notifier.hearLaunch());
    _onChange();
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

  void _onRing(RingData ring, String? action) {
    if (action == null) {
      app.noticeOpened.value = (ring.noteId, ring.blockId);
    } else {
      unawaited(_act(ReminderPress(ring, action, DateTime.now())).then((_) => refresh()));
    }
  }

  Future<void> _act(ReminderPress press) async {
    if (press.until case final until?) {
      await app.snoozeReminder(press.ring.reminderId, until, rang: press.ring.at);
    } else if (press.action == ReminderPress.done) {
      await app.doneReminder(press.ring.reminderId, rang: press.ring.at, when: press.when);
    }
  }

  /// The rings that tell nothing now, as of the last look; null before the first.
  Set<String>? _quiet;

  bool _running = false;
  bool _again = false;

  Future<void> refresh() async {
    if (!Notifier.supported) return;
    if (_running) {
      _again = true;
      return;
    }
    _running = true;
    try {
      do {
        _again = false;
        await _refresh();
      } while (_again);
    } catch (e) {
      debugPrint('KeepFlow: could not update reminders (${e.runtimeType})');
    } finally {
      _running = false;
    }
  }

  Future<void> _refresh() async {
    // The device may have travelled.
    await Zones.findHere();
    final snoozed = <String>{};
    for (final MapEntry(:key, value: json) in (await settings.presses()).entries) {
      if (ReminderPress.parse(json) case final press?) {
        await _act(press);
        // The phone set this ring itself when the button was pressed.
        if (press.until case final until?) snoozed.add(press.ring.later(until).key);
      }
      // Only now: a press is never lost to an app closed half way.
      await settings.forgetPress(key);
    }
    final items = await app.reminders.active();
    final now = DateTime.now();

    // On this device: shown already, or handed to the phone to show.
    final said = settings.remindersSaid;
    final before = {...said};
    said.addAll(snoozed);
    final rang = {
      for (final i in items)
        if (i.reminder.lastRing(now) case final at?) ringOf(app, i, at).key: ringOf(app, i, at),
    };
    // Done, moved on or removed meanwhile, here or on another device: its notice goes.
    final over = [
      for (final key in said)
        if (!_timeOf(key).isAfter(now) && !rang.containsKey(key)) key,
    ];
    said.removeAll(over);
    // The app locked, or the note was made private, with its notice still up: that one says too much.
    final quiet = {
      for (final i in items)
        if (i.reminder.lastRing(now) case final at? when i.private || _locked(app)) ringOf(app, i, at).key,
    };
    final telling = [
      for (final key in quiet)
        if (said.contains(key) && !(_quiet ?? quiet).contains(key)) key,
    ];
    _quiet = quiet;
    await Notifier.clear([for (final key in [...over, ...telling]) _idOf(key)]);

    final missed = [
      for (final r in rang.values)
        if (!said.contains(r.key)) r,
    ];
    if (missed.length >= _manyMissed) {
      final shown = await Notifier.showRing(
        RingData(
          reminderId: 'many',
          noteId: '',
          at: now,
          title: '${missed.length} reminders are overdue',
          body: 'Tap to see them',
          canDone: false,
        ),
      );
      if (shown) said.addAll([for (final r in missed) r.key]);
    } else {
      for (final r in missed) {
        if (await Notifier.showRing(r)) said.add(r.key);
      }
    }

    if (Notifier.canSchedule) {
      final coming = plan(app, items, now);
      if (await Notifier.scheduleRings(coming)) {
        said.removeWhere((key) => _timeOf(key).isAfter(now));
        said.addAll([for (final r in coming) r.key]);
      }
    }
    if (said.length != before.length || !said.containsAll(before)) await settings.setRemindersSaid(said);

    DateTime? next;
    for (final i in items) {
      final at = i.reminder.comingAfter(now).firstOrNull;
      if (at != null && (next == null || at.isBefore(next))) next = at;
    }
    _next?.cancel();
    // An hour at most, so a clock set to another time or place is noticed.
    const hour = Duration(hours: 1);
    final wait = next?.difference(DateTime.now()) ?? hour;
    _next = Timer(wait > hour ? hour : (wait.isNegative ? Duration.zero : wait), refresh);
  }

  static DateTime _timeOf(String key) =>
      DateTime.tryParse(key.substring(key.indexOf('|') + 1))?.toLocal() ?? DateTime(2000);

  static int _idOf(String key) =>
      RingData(reminderId: key.substring(0, key.indexOf('|')), noteId: '', at: _timeOf(key), title: '', body: '').id;

  // The phone rings these with the app closed, and nobody knows then whether it would be locked.
  static bool _locked(AppController app) => Notifier.canSchedule ? app.lock.appOn : app.lock.lockedNow;

  /// While the app is locked a notice tells nothing, and one of a private note never tells which.
  static RingData ringOf(AppController app, ReminderItem i, DateTime at, {DateTime? next}) {
    final locked = _locked(app);
    final path = app.tree.path(app.nearest(i.place)).map((c) => c.name).join(' > ');
    return RingData(
      reminderId: i.reminder.id,
      noteId: i.reminder.noteId,
      blockId: i.reminder.blockId,
      at: at,
      title: locked ? 'A reminder' : (i.private ? 'A private note' : i.title),
      body: locked ? '' : (i.private ? path : i.under(path)),
      canDone: app.canChangeReminder(i.reminder),
      lasts: next?.difference(at),
    );
  }

  /// What the phone is to ring, in order. Each reminder's next time comes first, so a daily one never crowds out
  /// another; the times after that take the places left, for as long as the app is not opened.
  static List<RingData> plan(AppController app, List<ReminderItem> items, DateTime now, {int most = most}) {
    int soonest(RingData a, RingData b) => a.at.compareTo(b.at);
    final first = <RingData>[];
    final later = <RingData>[];
    for (final i in items) {
      final times = i.reminder.comingAfter(now).take(items.length > 20 ? 30 : 60).toList();
      if (times.isEmpty) continue;
      RingData ring(int k) => ringOf(app, i, times[k], next: k + 1 < times.length ? times[k + 1] : null);
      first.add(ring(0));
      later.addAll([for (var k = 1; k < times.length; k++) ring(k)]);
    }
    first.sort(soonest);
    later.sort(soonest);
    final kept = first.take(most).toList();
    return [...kept, ...later.take(most - kept.length)]..sort(soonest);
  }
}
