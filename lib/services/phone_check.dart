import 'package:flutter/foundation.dart';
import 'package:local_auth/local_auth.dart';

/// [missing]: the phone has no screen lock set up, so it cannot ask.
enum PhoneAnswer { passed, refused, missing }

/// The phone's own check: fingerprint, face or screen lock. KeepFlow hears only whether it was passed.
abstract final class PhoneCheck {
  static Future<PhoneAnswer> ask(String reason) async {
    final phone = LocalAuthentication();
    try {
      if (!await phone.isDeviceSupported()) return PhoneAnswer.missing;
      return await phone.authenticate(localizedReason: reason) ? PhoneAnswer.passed : PhoneAnswer.refused;
    } on LocalAuthException catch (e) {
      return e.code == LocalAuthExceptionCode.noCredentialsSet ? PhoneAnswer.missing : PhoneAnswer.refused;
    } on Object catch (e) {
      debugPrint('KeepFlow: the phone could not ask who it is (${e.runtimeType})');
      return PhoneAnswer.refused;
    }
  }
}
