import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';

import 'settings_controller.dart';

/// "after 5 minutes away", as the settings say it.
String afterWords(int minutes) => switch (minutes) {
  0 => 'at once',
  1 => 'after 1 minute away',
  _ => 'after $minutes minutes away',
};

/// Guards the screen: whether KeepFlow is locked, and whether private notes are open. It asks for the phone's own
/// check on Android and iOS, and for a PIN of its own elsewhere. It is no encryption: notes are stored as ever.
class AppLock extends ChangeNotifier {
  final SettingsController settings;

  /// The phone checks who it is itself; anywhere else the app has a PIN.
  final bool byPhone;
  final DateTime Function() _now;

  AppLock(this.settings, {bool? byPhone, DateTime Function()? now})
    : byPhone =
          byPhone ??
          (!kIsWeb && (defaultTargetPlatform == TargetPlatform.android || defaultTargetPlatform == TargetPlatform.iOS)),
      _now = now ?? DateTime.now;

  /// How long away from the app before it asks again, in minutes.
  static const minutes = [0, 1, 5, 15];
  static const pinMin = 4;
  static const pinMax = 8;

  /// It asks at every start: nobody has been checked yet.
  late bool _locked = settings.lockApp;
  bool _open = false;
  DateTime? _leftAt;
  int _checks = 0;
  int _errands = 0;

  /// Left for an errand: a phone may hand over what was picked before it says that the app is back.
  bool _onErrand = false;

  /// The pages and sheets that show a private note's words now. What stands over them closes with private notes.
  final telling = <Object>{};

  bool get appOn => settings.lockApp;
  int get after => settings.lockAfter;
  bool get hasPin => settings.pinHash != null;

  /// The check is there to be asked for. A phone's own may still be missing: only the phone knows.
  bool get ready => byPhone || hasPin;

  /// Never without a check to pass: a PIN removed in another tab leaves nothing to ask for.
  bool get locked => _locked && appOn && ready;

  /// Private notes may be read.
  bool get open => _open;

  /// There is something to hide from the app switcher.
  bool get guards => appOn || _open;

  /// Someone is being asked at this moment.
  bool get checking => _checks > 0;

  bool get _awayTooLong {
    final left = _leftAt;
    if (left == null) return false;
    final away = _now().difference(left);
    // A clock set back tells nothing, so it counts as long.
    return away.isNegative || away >= Duration(minutes: _onErrand ? max(after, errandMinutes) : after);
  }

  /// Locked, or it will be the moment the person comes back: what a notice that rings now may say.
  bool get lockedNow => locked || appOn && _awayTooLong;

  /// How long the camera, a picker or the share sheet may take when KeepFlow itself opened it.
  static const errandMinutes = 2;

  /// Runs [run], which has the phone show something of its own for KeepFlow: that is not leaving the app at once.
  Future<T> errand<T>(Future<T> Function() run) async {
    _errands++;
    try {
      return await run();
    } finally {
      _errands--;
    }
  }

  /// Another tab may have turned the lock on or off, or changed the PIN, since this one read them. Turned on there, it
  /// locks here too.
  Future<void> readAgain() async {
    final (was, pin) = (appOn, settings.pinHash);
    await settings.readAgain();
    if (was == appOn && pin == settings.pinHash) return;
    if (!was && appOn) {
      _locked = true;
      _open = false;
    }
    notifyListeners();
  }

  /// The app is no longer on screen.
  void leave() {
    if (_leftAt != null) return;
    _leftAt = _now();
    _onErrand = _errands > 0;
  }

  /// The app is on screen again: it locks, and private notes close, after too long away.
  void back() {
    final late = _awayTooLong;
    _leftAt = null;
    _onErrand = false;
    if (late) lockNow();
  }

  void lockNow() {
    if (_open || appOn && !_locked) {
      _open = false;
      _locked = appOn;
      notifyListeners();
    }
  }

  /// Runs a check. While it is on the phone may show a screen of its own, which is not leaving the app: whoever
  /// passes was here all the time.
  Future<bool> check(Future<bool> Function() ask) async {
    _checks++;
    try {
      final passed = await ask();
      if (passed) {
        _leftAt = null;
        if (_locked) {
          _locked = false;
          notifyListeners();
        }
      }
      return passed;
    } finally {
      _checks--;
    }
  }

  /// After a check was passed.
  void openPrivate() {
    if (_open) return;
    _open = true;
    notifyListeners();
  }

  Future<void> setAppOn(bool on) async {
    _locked = false;
    await settings.setLockApp(on);
    notifyListeners();
  }

  Future<void> setAfter(int minutes) async {
    await settings.setLockAfter(minutes);
    notifyListeners();
  }

  // ---------------------------------------------------------------- the PIN

  static const _rounds = 20000;

  static final _digits = RegExp('^[0-9]{$pinMin,$pinMax}\$');

  static bool fits(String pin) => _digits.hasMatch(pin);

  /// PBKDF2 with SHA-256, one block of it: slow on purpose, so a copied hash is slow to guess at.
  static Uint8List _derive(String pin, List<int> salt, int rounds) {
    final mac = Hmac(sha256, utf8.encode(pin));
    var last = mac.convert([...salt, 0, 0, 0, 1]).bytes;
    final out = Uint8List.fromList(last);
    for (var i = 1; i < rounds; i++) {
      last = mac.convert(last).bytes;
      for (var k = 0; k < out.length; k++) {
        out[k] ^= last[k];
      }
    }
    return out;
  }

  /// What is kept of a PIN: how it was made, a salt, and the hash.
  static String hashOf(String pin, {List<int>? salt, int rounds = _rounds}) {
    final random = Random.secure();
    final s = salt ?? [for (var i = 0; i < 16; i++) random.nextInt(256)];
    return ['pbkdf2-sha256', '$rounds', base64Encode(s), base64Encode(_derive(pin, s, rounds))].join(r'$');
  }

  static bool matches(String pin, String kept) {
    final parts = kept.split(r'$');
    final rounds = parts.length == 4 ? int.tryParse(parts[1]) : null;
    return rounds != null && hashOf(pin, salt: base64Decode(parts[2]), rounds: rounds) == kept;
  }

  Future<void> setPin(String pin) async {
    if (!fits(pin)) throw ArgumentError('a PIN is $pinMin to $pinMax digits');
    await settings.setPin(hashOf(pin));
    notifyListeners();
  }

  /// The PIN and all it guarded go: the app no longer locks, and private notes close.
  Future<void> removePin() async {
    _open = _locked = false;
    await settings.setLockApp(false);
    await settings.setPin(null);
    notifyListeners();
  }

  /// How long the [wrong]th wrong try in a row makes the person wait.
  static Duration waitAfter(int wrong) => wrong < 5
      ? Duration.zero
      : const [
          Duration(seconds: 30),
          Duration(minutes: 1),
          Duration(minutes: 5),
          Duration(minutes: 15),
          Duration(hours: 1),
        ][min(wrong - 5, 4)];

  /// How long until the next try, zero when it may be now.
  Duration get wait {
    final until = settings.pinWaitUntil;
    if (until == null) return Duration.zero;
    final left = until.difference(_now());
    return left.isNegative ? Duration.zero : left;
  }

  /// A right PIN starts the count of wrong ones again. Each try is counted before it is looked at, so closing the
  /// app in the middle of one saves nobody a wait.
  Future<bool> tryPin(String pin) async {
    // Another tab may have counted tries of its own.
    await readAgain();
    final kept = settings.pinHash;
    if (kept == null) return false;
    final wrong = settings.pinWrong;
    final longest = waitAfter(wrong);
    if (wait > longest) await settings.setPinTries(wrong, _now().add(longest));
    if (wait > Duration.zero) return false;
    final next = waitAfter(wrong + 1);
    await settings.setPinTries(wrong + 1, next == Duration.zero ? null : _now().add(next));
    if (!matches(pin, kept)) return false;
    await settings.setPinTries(0, null);
    return true;
  }
}
