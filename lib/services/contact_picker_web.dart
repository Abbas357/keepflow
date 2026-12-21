import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'contact_picker.dart';

JSObject? get _contacts {
  final navigator = globalContext['navigator'];
  if (navigator == null || !navigator.isA<JSObject>()) return null;
  final contacts = (navigator as JSObject)['contacts'];
  return contacts != null && contacts.isA<JSObject>() ? contacts as JSObject : null;
}

/// The Contact Picker API: Chrome on Android, not desktop browsers.
bool get contactsSupported => _contacts != null;

Future<PickedContact?> pickContact({required bool email}) async {
  final contacts = _contacts;
  if (contacts == null) return null;
  try {
    final promise = contacts.callMethod<JSPromise<JSArray<JSObject>>>(
      'select'.toJS,
      ['name'.toJS, 'email'.toJS, 'tel'.toJS].toJS,
      {'multiple': false}.jsify(),
    );
    final people = (await promise.toDart).toDart;
    if (people.isEmpty) return null;
    String first(String field) {
      final values = people.first[field];
      if (values == null || !values.isA<JSArray>()) return '';
      final list = (values as JSArray<JSAny?>).toDart;
      return list.isEmpty ? '' : (list.first as JSString?)?.toDart.trim() ?? '';
    }

    return PickedContact(name: first('name'), phone: first('tel'), email: first('email').toLowerCase());
  } catch (_) {
    return null;
  }
}
