import 'dart:io';

import 'package:open_filex/open_filex.dart';
import 'package:url_launcher/url_launcher.dart';

/// Opens the file at [address] in the device's own app for it. False when it has none.
Future<bool> openOutside(Uri address, String mime) async {
  if (Platform.isAndroid || Platform.isIOS) {
    return (await OpenFilex.open(address.toFilePath(), type: mime)).type == ResultType.done;
  }
  return launchUrl(address);
}
