import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

const _channel = MethodChannel('com.finance.keepflow/screen');

/// Android keeps the app's window out of the app switcher and out of screenshots while [on]. An iPhone has no such
/// mark: there the app covers itself (`LockGate`).
Future<void> secureWindow(bool on) async {
  if (defaultTargetPlatform != TargetPlatform.android) return;
  try {
    await _channel.invokeMethod<void>('secure', on);
  } on Object catch (e) {
    debugPrint('KeepFlow: the window was not marked secure (${e.runtimeType})');
  }
}

/// Only a browser needs one: elsewhere the app draws its own cover in time.
void curtain(bool on, int color) {}
