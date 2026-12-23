import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:image_picker/image_picker.dart' show XFile;
import 'package:path_provider/path_provider.dart';

/// A file the app made for the person, on its way to where they want it. It stands in the device's own folder for
/// passing things until it is saved or sent, so a big one is never held in memory.
class MadeFile {
  final String name;
  final String mime;
  int length = 0;

  /// Saved or sent once.
  bool taken = false;
  final File _file;
  RandomAccessFile? _open;

  MadeFile._(this.name, this.mime, this._file);

  static Future<Directory> _folder() async => Directory('${(await getTemporaryDirectory()).path}/keepflow_made');

  /// Takes the place of one made before.
  static Future<MadeFile> start(String name, String mime) async {
    await clear();
    final folder = await (await _folder()).create(recursive: true);
    final made = MadeFile._(name, mime, File('${folder.path}/$name'));
    made._open = await made._file.open(mode: FileMode.write);
    return made;
  }

  Future<void> write(Uint8List bytes) async {
    await _open!.writeFrom(bytes);
    length += bytes.length;
  }

  Future<void> close() async {
    await _open?.close();
    _open = null;
  }

  /// Notes are in it: it does not stay behind.
  static Future<void> clear() async {
    try {
      final folder = await _folder();
      if (await folder.exists()) await folder.delete(recursive: true);
    } on Object {
      // Another program may have it open; it goes the next time.
    }
  }

  /// A phone's picker takes a file only whole, from memory.
  static const _mostOnPhone = 100 * 1024 * 1024;

  static bool get _onPhone => Platform.isAndroid || Platform.isIOS;

  bool get canSave => !_onPhone || length <= _mostOnPhone;

  /// Asks where to, and puts a copy there. False when the person changed their mind.
  Future<bool> save() async {
    if (_onPhone) {
      return await FilePicker.saveFile(fileName: name, bytes: await _file.readAsBytes(), mimeType: mime) != null;
    }
    final to = await FilePicker.saveFile(fileName: name, bytes: Uint8List(0), mimeType: mime);
    if (to == null) return false;
    await _file.copy(to.toFilePath());
    return true;
  }

  Future<XFile> toSend() async => XFile(_file.path, mimeType: mime);

  Future<Uint8List> bytes() => _file.readAsBytes();
}
