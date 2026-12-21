import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart' show Color;
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:timezone/timezone.dart' as tz;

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
  static const _channelDescription = 'When someone you share an account with adds, edits or deletes an entry.';

  /// At startup, so pushes that arrive before anything else is shown land in the channel.
  static Future<void> prepare() => _init();

  /// Also the channel the notify-debts Edge Function pushes into.
  static const reminderChannelId = 'reminders';
  static const _reminderDescription = 'When money is due, and while it is overdue.';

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

  static const _reminders = NotificationDetails(
    android: AndroidNotificationDetails(
      reminderChannelId,
      'Reminders',
      channelDescription: _reminderDescription,
      importance: Importance.high,
      priority: Priority.high,
      color: Color(0xFF006B3C),
    ),
    web: WebNotificationDetails(),
  );

  static int _next = 1;

  static Future<void> show(String title, String body, {bool reminder = false}) async {
    if (!await _init()) return;
    try {
      await _plugin.show(
        id: _next++,
        title: title,
        body: body,
        notificationDetails: reminder ? _reminders : _changes,
      );
    } catch (_) {
      // No permission, or the browser cannot show them: nothing to do.
    }
  }

  /// Only the phone can set a reminder for later; a browser shows them while it is open.
  static bool get canSchedule => !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  /// Replaces every reminder set before with an id from [firstId] up; those below are [show]'s.
  static Future<void> schedule(List<(int, DateTime, String, String)> reminders, {required int firstId}) async {
    if (!canSchedule || !await _init()) return;
    try {
      for (final pending in await _plugin.pendingNotificationRequests()) {
        if (pending.id >= firstId) await _plugin.cancel(id: pending.id);
      }
      for (final (id, time, title, body) in reminders) {
        await _plugin.zonedSchedule(
          id: id,
          title: title,
          body: body,
          // An exact moment, so the zone it is written in does not matter.
          scheduledDate: tz.TZDateTime.from(time.toUtc(), tz.UTC),
          notificationDetails: _reminders,
          // Within a few minutes is close enough, and needs no permission the way exact alarms do.
          androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
        );
      }
    } catch (e) {
      debugPrint('Cash Flow: could not set reminders: $e');
    }
  }
}
