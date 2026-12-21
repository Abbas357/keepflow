import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'scan_beep_io.dart' if (dart.library.js_interop) 'scan_beep_web.dart' as platform;

class ScanFeedback {
  ScanFeedback._();

  static void found() => _play(known: true);

  static void unknown() => _play(known: false);

  static void _play({required bool known}) {
    if (kIsWeb) {
      platform.beep(known: known);
      return;
    }
    if (known) {
      HapticFeedback.mediumImpact();
      SystemSound.play(SystemSoundType.click);
    } else {
      HapticFeedback.heavyImpact();
      SystemSound.play(SystemSoundType.alert);
    }
  }
}
