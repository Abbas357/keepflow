import 'dart:async';

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class Push {
  static bool _available = false;

  static bool get available => _available;

  static Future<void> initialize() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
    try {
      await Firebase.initializeApp();
      _available = true;
    } catch (error) {
      if (kDebugMode) debugPrint('Push notifications are off: $error');
    }
  }

  final SupabaseClient _client;

  Push(this._client);

  final _subscriptions = <StreamSubscription<Object?>>[];
  String? _token;

  bool get active => _subscriptions.isNotEmpty;

  Future<void> start({
    required void Function(String title, String body, String? accountId) onArrived,
    required void Function(String accountId) onOpened,
  }) async {
    if (!_available || active) return;
    final messaging = FirebaseMessaging.instance;
    try {
      // Android 13 and later ask once. Refused, the bell still counts.
      await messaging.requestPermission();
      _subscriptions
        // ignore: deprecated_member_use
        ..add(messaging.onTokenRefresh.listen(_register))
        ..add(
          FirebaseMessaging.onMessage.listen((m) {
            final n = m.notification;
            if (n != null) onArrived(n.title ?? '', n.body ?? '', m.data['account_id'] as String?);
          }),
        )
        ..add(
          FirebaseMessaging.onMessageOpenedApp.listen((m) {
            final id = m.data['account_id'];
            if (id is String) onOpened(id);
          }),
        );

      // ignore: deprecated_member_use
      final token = await messaging.getToken();
      if (token != null) await _register(token);

      final opening = await messaging.getInitialMessage();
      final id = opening?.data['account_id'];
      if (id is String) onOpened(id);
    } catch (error) {
      if (kDebugMode) debugPrint('Push registration failed: $error');
    }
  }

  Future<void> stop() async {
    for (final s in _subscriptions) {
      unawaited(s.cancel());
    }
    _subscriptions.clear();
    final token = _token;
    _token = null;
    if (!_available || token == null) return;
    try {
      await _client.rpc('unregister_push_device', params: {'p_token': token});
      // ignore: deprecated_member_use
      await FirebaseMessaging.instance.deleteToken();
    } catch (_) {
      // Offline: the server forgets the token once Firebase drops it.
    }
  }

  Future<void> _register(String token) async {
    _token = token;
    try {
      await _client.rpc('register_push_device', params: {'p_token': token, 'p_platform': 'android'});
      if (kDebugMode) debugPrint('This phone will receive push notifications.');
    } catch (error) {
      if (kDebugMode) debugPrint('Push registration failed: $error');
    }
  }
}
