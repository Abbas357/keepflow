import 'dart:ui' show DartPluginRegistrant;

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart' show Color;
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:timezone/timezone.dart' as tz;

import '../state/reminder_times.dart';
import 'notice_port_io.dart' if (dart.library.js_interop) 'notice_port_web.dart';

/// A button of a notice on Android, which works with the app closed. The press is kept for the app to act on, and a
/// snooze is set on the phone at once.
@pragma('vm:entry-point')
Future<void> onReminderButton(NotificationResponse response) async {
  final ring = RingData.parse(response.payload);
  final action = response.actionId;
  if (ring == null || action == null) return;
  DartPluginRegistrant.ensureInitialized();
  final press = ReminderPress(ring, action, DateTime.now());
  final prefs = await SharedPreferences.getInstance();
  await prefs.setString('${ReminderPress.key}${press.when.microsecondsSinceEpoch}', press.toJson());
  if (press.until case final until?) await Notifier.setRing(ring.later(until));
  wakeApp();
}

class Notifier {
  Notifier._();

  static final _plugin = FlutterLocalNotificationsPlugin();
  static Future<bool>? _ready;

  static bool get supported => kIsWeb || defaultTargetPlatform == TargetPlatform.android;

  static Future<bool> _init() => _ready ??= () async {
    if (!supported) return false;
    try {
      final ok = await _plugin.initialize(
        settings: const InitializationSettings(
          android: AndroidInitializationSettings('@drawable/ic_notification'),
          web: WebInitializationSettings(),
        ),
        onDidReceiveNotificationResponse: _heard,
        onDidReceiveBackgroundNotificationResponse: onReminderButton,
      );
      // The channel Firebase pushes arrive in too (AndroidManifest.xml).
      await _plugin
          .resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>()
          ?.createNotificationChannel(
            const AndroidNotificationChannel(
              channelId,
              'Changes by others',
              description: _channelDescription,
              importance: Importance.high,
            ),
          );
      await _plugin
          .resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>()
          ?.createNotificationChannel(
            const AndroidNotificationChannel(
              reminderChannelId,
              'Reminders',
              description: _reminderDescription,
              importance: Importance.high,
            ),
          );
      return ok ?? false;
    } catch (_) {
      return false;
    }
  }();

  /// On the web the browser only shows its question after a tap, so call this from one.
  static Future<bool> requestPermission() async {
    if (!await _init()) return false;
    try {
      if (kIsWeb) {
        return await _plugin
                .resolvePlatformSpecificImplementation<WebFlutterLocalNotificationsPlugin>()
                ?.requestNotificationsPermission() ??
            false;
      }
      return await _plugin
              .resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>()
              ?.requestNotificationsPermission() ??
          false;
    } catch (_) {
      return false;
    }
  }

  static const channelId = 'shared_changes';
  static const _channelDescription = 'When someone you share a category with makes changes in it.';

  /// At startup, so pushes that arrive before anything else is shown land in the channel.
  static Future<void> prepare() => _init();

  static const reminderChannelId = 'reminders';
  static const _reminderDescription = 'Reminders you set in KeepFlow.';

  static const _changes = NotificationDetails(
    android: AndroidNotificationDetails(
      channelId,
      'Changes by others',
      channelDescription: _channelDescription,
      importance: Importance.high,
      priority: Priority.high,
      color: Color(0xFF006B3C),
    ),
    web: WebNotificationDetails(),
  );

  static NotificationDetails _reminder(RingData ring) {
    final buttons = [
      if (ring.canDone) (ReminderPress.done, 'Done'),
      if (ring.noteId.isNotEmpty) ...[
        (ReminderPress.snooze10, 'Snooze 10 min'),
        (ReminderPress.snooze60, 'Snooze 1 hour'),
      ],
    ];
    return NotificationDetails(
      android: AndroidNotificationDetails(
        reminderChannelId,
        'Reminders',
        channelDescription: _reminderDescription,
        importance: Importance.high,
        priority: Priority.high,
        category: AndroidNotificationCategory.reminder,
        color: const Color(0xFF006B3C),
        timeoutAfter: ring.lasts?.inMilliseconds,
        actions: [for (final (id, label) in buttons) AndroidNotificationAction(id, label)],
      ),
      web: WebNotificationDetails(
        actions: [for (final (id, label) in buttons) WebNotificationAction(action: id, title: label)],
        requireInteraction: true,
      ),
    );
  }

  static int _next = 1;

  static Future<void> show(String title, String body) async {
    if (!await _init()) return;
    try {
      await _plugin.show(
        id: _next++,
        title: title,
        body: body,
        notificationDetails: _changes,
      );
    } catch (_) {
      // No permission, or the browser cannot show them: nothing to do.
    }
  }

  /// Hears a tap on a reminder's notice, or (on the web) one of its buttons. What came before anyone listened waits.
  static set onRing(void Function(RingData ring, String? action)? hear) {
    _onRing = hear;
    final waited = _unheard;
    if (hear == null || waited == null) return;
    _unheard = null;
    hear(waited.$1, waited.$2);
  }

  static void Function(RingData ring, String? action)? _onRing;
  static (RingData, String?)? _unheard;

  static void _heard(NotificationResponse r) {
    final ring = RingData.parse(r.payload);
    if (ring == null) return;
    final hear = _onRing;
    hear == null ? _unheard = (ring, r.actionId) : hear(ring, r.actionId);
  }

  /// The tap that started the app, if one did.
  static Future<void> hearLaunch() async {
    if (!await _init()) return;
    try {
      final launch = await _plugin.getNotificationAppLaunchDetails();
      final response = launch?.notificationResponse;
      if (launch!.didNotificationLaunchApp && response != null) _heard(response);
    } catch (_) {
      // The app opens on its first screen.
    }
  }

  static Future<bool> showRing(RingData ring) async {
    if (!await _init()) return false;
    try {
      await _plugin.show(
        id: ring.id,
        title: ring.title,
        body: ring.body,
        notificationDetails: _reminder(ring),
        payload: ring.toJson(words: !kIsWeb),
      );
      return true;
    } catch (_) {
      return false;
    }
  }

  /// Takes a notice off the screen, or one still to come off the phone.
  static Future<void> clear(Iterable<int> ids) async {
    if (ids.isEmpty || !await _init()) return;
    try {
      for (final id in ids) {
        await _plugin.cancel(id: id);
      }
    } catch (_) {
      // It is gone already.
    }
  }

  /// Only the phone can set a reminder for later; a browser shows them while it is open.
  static bool get canSchedule => !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  /// The rings the phone holds are made these: what is there already is left alone. False when it would not take them.
  static Future<bool> scheduleRings(List<RingData> rings) async {
    if (!canSchedule || !await _init()) return false;
    try {
      final wanted = {for (final r in rings) r.id: r};
      final now = DateTime.now();
      for (final p in await _plugin.pendingNotificationRequests()) {
        if (p.id < RingData.firstId) continue;
        final had = RingData.parse(p.payload);
        if (wanted[p.id]?.toJson() == p.payload) {
          wanted.remove(p.id);
        } else if (wanted.containsKey(p.id) || had == null || had.at.isAfter(now)) {
          // One whose time has come is about to ring: the phone may run a few minutes late.
          await _plugin.cancel(id: p.id);
        }
      }
      for (final r in wanted.values) {
        await setRing(r);
      }
      return true;
    } catch (e) {
      debugPrint('KeepFlow: could not set reminders (${e.runtimeType})');
      return false;
    }
  }

  static Future<void> setRing(RingData r) => _plugin.zonedSchedule(
    id: r.id,
    title: r.title,
    body: r.body,
    payload: r.toJson(),
    // An exact moment, so the zone it is written in does not matter.
    scheduledDate: tz.TZDateTime.from(r.at.toUtc(), tz.UTC),
    notificationDetails: _reminder(r),
    // Within a few minutes is close enough, and needs no permission the way exact alarms do.
    androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
  );
}
