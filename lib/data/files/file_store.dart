import 'dart:typed_data';

import 'file_store_io.dart' if (dart.library.js_interop) 'file_store_web.dart';

/// The bytes of pictures, videos and files on this device, each a file of its own, by the id of its row in
/// `note_files`. A picture has a small copy beside it for cards.
abstract class FileStore {
  static Future<FileStore> open() => openFileStore();

  /// Ids of the files here, with their sizes. Small copies are not counted.
  Future<Map<String, int>> kept();

  /// Throws, with nothing left behind, when there is no room.
  Future<void> write(String id, Uint8List bytes, {bool small = false});

  /// Null when it is not here. With [from] and [to] only that part.
  Future<Uint8List?> read(String id, {bool small = false, int from = 0, int? to});

  /// With their small copies.
  Future<void> delete(Iterable<String> ids);

  Future<void> clear();

  /// Where a player or another app finds [id], under [name]: a file on phones and desktops, an address of the page's
  /// own on the web, to be given back to [release]. Null when it is not here.
  Future<Uri?> address(String id, {required String name, required String mime});

  void release(Uri address);

  /// Asks the browser not to clear what is kept here when it runs short of room. Nothing to ask elsewhere.
  Future<void> askToStay() async {}
}
