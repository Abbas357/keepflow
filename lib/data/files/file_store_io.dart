import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'file_store.dart';

/// Left out of Android's own backup (res/xml/backup_rules.xml), which has no room for them.
const folderName = 'note_files';

Future<FileStore> openFileStore() async {
  final store = FolderFileStore(Directory(p.join((await getApplicationSupportDirectory()).path, folderName)));
  await store.forgetCopies().catchError((_) {});
  return store;
}

class FolderFileStore extends FileStore {
  final Directory root;

  FolderFileStore(this.root);

  Directory get _small => Directory(p.join(root.path, 'small'));

  /// Copies under their own names, for other apps to open.
  Directory get _named => Directory(p.join(root.path, 'open'));

  File _file(String id, {bool small = false}) => File(p.join((small ? _small : root).path, id));

  static const _half = '.part';

  @override
  Future<Map<String, int>> kept() async {
    if (!await root.exists()) return {};
    return {
      await for (final f in root.list())
        if (f is File && !f.path.endsWith(_half)) p.basename(f.path): await f.length(),
    };
  }

  @override
  Future<void> write(String id, Uint8List bytes, {bool small = false}) async {
    final f = _file(id, small: small);
    await f.parent.create(recursive: true);
    // Under another name until it is whole: a write cut off halfway is never taken for the file.
    final half = File('${f.path}$_half');
    try {
      await half.writeAsBytes(bytes, flush: true);
      await half.rename(f.path);
    } catch (_) {
      if (await half.exists()) await half.delete();
      rethrow;
    }
  }

  @override
  Future<Uint8List?> read(String id, {bool small = false, int from = 0, int? to}) async {
    final f = _file(id, small: small);
    if (!await f.exists()) return null;
    if (from == 0 && to == null) return f.readAsBytes();
    final open = await f.open();
    try {
      final end = to ?? await open.length();
      await open.setPosition(from);
      return await open.read(end - from);
    } finally {
      await open.close();
    }
  }

  @override
  Future<void> delete(Iterable<String> ids) async {
    for (final id in ids) {
      for (final f in [_file(id), _file(id, small: true)]) {
        if (await f.exists()) await f.delete();
      }
      final named = Directory(p.join(_named.path, id));
      if (await named.exists()) await named.delete(recursive: true);
    }
  }

  @override
  Future<void> clear() async {
    if (await root.exists()) await root.delete(recursive: true);
  }

  @override
  Future<Uri?> address(String id, {required String name, required String mime}) async {
    final f = _file(id);
    if (!await f.exists()) return null;
    final copy = File(p.join(_named.path, id, name));
    if (!await copy.exists() || await copy.length() != await f.length()) {
      await copy.parent.create(recursive: true);
      await f.copy(copy.path);
    }
    return copy.uri;
  }

  @override
  void release(Uri address) {}

  /// The copies made for other apps last until the next start.
  Future<void> forgetCopies() async {
    if (await _named.exists()) await _named.delete(recursive: true);
  }
}
