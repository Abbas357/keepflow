import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart' show XFile;

import 'capture.dart';

/// Capture.kt, on Android. Nothing shares into the app anywhere else.
const _channel = MethodChannel('com.finance.keepflow/capture');

bool get _here => !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

Future<T?> _ask<T>(String method, [Object? with_]) async {
  if (!_here) return null;
  try {
    return await _channel.invokeMethod<T>(method, with_);
  } on Object catch (e) {
    debugPrint('KeepFlow: $method was not answered (${e.runtimeType})');
    return null;
  }
}

/// What the app was opened for: 'share', 'note' or 'list'; null when it was only opened.
Future<String?> captureAsked() => _ask<String>('asked');

/// The same, when it is asked while the app runs.
void listenForCapture(void Function(String what) came) {
  if (!_here) return;
  _channel.setMethodCallHandler((call) async {
    if (call.method == 'came') came(call.arguments as String);
  });
}

/// What was shared last. Null when there is nothing.
Future<Shared?> takeShared() async {
  final m = await _ask<Map<Object?, Object?>>('take');
  if (m == null) return null;
  return Shared(
    subject: m['subject'] as String? ?? '',
    text: m['text'] as String? ?? '',
    files: [
      for (final f in m['files'] as List? ?? const [])
        XFile((f as Map)['path'] as String, mimeType: f['mime'] as String?),
    ],
    lost: m['lost'] as int? ?? 0,
  );
}

/// The sheet is closed: the copies made for it go.
Future<void> forgetShared() async => _ask<void>('forget');

/// Back to the app that shared, saying [message] there. False where there is no such app to go back to.
Future<bool> backToSharer([String? message]) async => await _ask<bool>('back', message) ?? false;
