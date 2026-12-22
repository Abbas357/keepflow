import 'package:flutter/foundation.dart';
import 'package:timezone/data/latest_10y.dart' deferred as data;
import 'package:timezone/timezone.dart' as tz;

import '../core/utils/region_hints_io.dart' if (dart.library.js_interop) '../core/utils/region_hints_web.dart';

/// The clock of one place. A repeat is worked out on the clock of whoever set it, so one for everyone rings at the
/// same moment for all, and Monday stays their Monday.
class ZoneClock {
  final tz.Location? _zone;

  /// The device's own clock.
  const ZoneClock.here() : _zone = null;
  const ZoneClock(tz.Location this._zone);

  bool get isHere => _zone == null;

  DateTime on(int year, int month, int day, int minutes) {
    final z = _zone;
    if (z == null) return DateTime(year, month, day, 0, minutes);
    return DateTime.fromMillisecondsSinceEpoch(tz.TZDateTime(z, year, month, day, 0, minutes).millisecondsSinceEpoch);
  }

  /// [t] as this place's clock shows it: for its day and time, not to be compared with other moments.
  DateTime read(DateTime t) {
    final z = _zone;
    return z == null ? t.toLocal() : tz.TZDateTime.from(t, z);
  }
}

/// Time zones by name, as `Asia/Karachi`. Their rules are loaded only when a reminder comes from another zone.
class Zones {
  Zones._();

  /// The device's; null when it does not say.
  static String? here;
  static bool _loaded = false;

  static Future<void> findHere() async => here = (await regionHints()).zone ?? here;

  static bool _isHere(String? name) => name == null || name == here;

  /// Call before [clockOf] for these. Without the rules (offline, on the web's first use) the device's clock serves.
  static Future<void> ready(Iterable<String?> names) async {
    if (_loaded || names.every(_isHere)) return;
    try {
      await data.loadLibrary();
      data.initializeTimeZones();
      _loaded = true;
    } on Object catch (e) {
      debugPrint('KeepFlow: time zones were not loaded (${e.runtimeType})');
    }
  }

  static ZoneClock clockOf(String? name) {
    final zone = _isHere(name) || !_loaded ? null : tz.timeZoneDatabase.locations[_renamed[name] ?? name];
    return zone == null ? const ZoneClock.here() : ZoneClock(zone);
  }

  /// Old names that phones and browsers still give and the data no longer has.
  static const _renamed = {
    'Asia/Calcutta': 'Asia/Kolkata',
    'Asia/Katmandu': 'Asia/Kathmandu',
    'Asia/Saigon': 'Asia/Ho_Chi_Minh',
    'Asia/Rangoon': 'Asia/Yangon',
    'Europe/Kiev': 'Europe/Kyiv',
    'America/Buenos_Aires': 'America/Argentina/Buenos_Aires',
    'America/Godthab': 'America/Nuuk',
    'America/Indianapolis': 'America/Indiana/Indianapolis',
    'Atlantic/Faeroe': 'Atlantic/Faroe',
  };
}
