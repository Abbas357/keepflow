import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'contact_picker.dart';

const _channel = MethodChannel('com.finance.cash_flow/contacts');

bool get contactsSupported => defaultTargetPlatform == TargetPlatform.android;

Future<PickedContact?> pickContact({required bool email}) async {
  if (!contactsSupported) return null;
  try {
    final picked = await _channel.invokeMapMethod<String, String?>('pick', {'kind': email ? 'email' : 'phone'});
    if (picked == null) return null;
    final value = (picked['value'] ?? '').trim();
    return PickedContact(
      name: (picked['name'] ?? '').trim(),
      phone: email ? '' : value,
      email: email ? value.toLowerCase() : '',
    );
  } on PlatformException {
    return null;
  } on MissingPluginException {
    return null;
  }
}
