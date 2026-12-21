import 'contact_picker_io.dart' if (dart.library.js_interop) 'contact_picker_web.dart' as platform;

class PickedContact {
  final String name;
  final String phone;
  final String email;

  const PickedContact({this.name = '', this.phone = '', this.email = ''});
}

/// The phone hands back only the person tapped, so the app never reads the address book and needs no contacts permission.
class ContactPicker {
  ContactPicker._();

  static bool get supported => platform.contactsSupported;

  /// Android lists people by number or by email address, not both at once.
  static Future<PickedContact?> pick({bool email = false}) => platform.pickContact(email: email);
}
