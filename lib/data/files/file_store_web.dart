import 'dart:async';
import 'dart:js_interop';
import 'dart:typed_data';

import 'file_store.dart';

@JS('indexedDB')
external _Factory get _indexedDb;

@JS('URL.createObjectURL')
external String _createUrl(_Blob blob);
@JS('URL.revokeObjectURL')
external void _revokeUrl(String url);

@JS('navigator.storage')
external _StorageManager? get _storage;

extension type _StorageManager(JSObject _) implements JSObject {
  external JSPromise<JSBoolean> persist();
}

extension type _Factory(JSObject _) implements JSObject {
  external _Request open(String name, int version);
}

extension type _Request(JSObject _) implements JSObject {
  external JSAny? get result;
  external _Error? get error;
  external set onsuccess(JSFunction f);
  external set onerror(JSFunction f);
  external set onupgradeneeded(JSFunction f);
}

extension type _Error(JSObject _) implements JSObject {
  external String get name;
}

extension type _Db(JSObject _) implements JSObject {
  external _Store createObjectStore(String name);
  external _Transaction transaction(JSArray<JSString> stores, String mode);
}

extension type _Transaction(JSObject _) implements JSObject {
  external _Store objectStore(String name);
  external _Error? get error;
  external set oncomplete(JSFunction f);
  external set onabort(JSFunction f);
  external set onerror(JSFunction f);
}

extension type _Store(JSObject _) implements JSObject {
  external _Request put(JSAny value, String key);
  external _Request get(String key);
  external _Request delete(String key);
  external _Request clear();
  external _Request openCursor();
}

extension type _Cursor(JSObject _) implements JSObject {
  external String get key;
  external _Blob get value;
  @JS('continue')
  external void next();
}

@JS('Blob')
extension type _Blob._(JSObject _) implements JSObject {
  external factory _Blob(JSArray<JSAny> parts);
  external int get size;
  external _Blob slice(int from, int to, String type);
  external JSPromise<JSArrayBuffer> arrayBuffer();
}

/// The browser's own database (IndexedDB), each file a Blob: the one storage for files of this size that every
/// browser Flutter runs in has. It keeps them on disk, so a video plays from there without being read whole.
Future<FileStore> openFileStore() async {
  final open = _indexedDb.open('keepflow-files', 1);
  open.onupgradeneeded = (() {
    final db = _Db(open.result! as JSObject);
    db.createObjectStore(_files);
    db.createObjectStore(_small);
  }).toJS;
  return _BrowserFileStore(_Db(await _done(open) as JSObject));
}

const _files = 'files';
const _small = 'small';

Future<JSAny?> _done(_Request r) {
  final done = Completer<JSAny?>();
  r.onsuccess = (() => done.complete(r.result)).toJS;
  r.onerror = (() => done.completeError(StateError(r.error?.name ?? 'IndexedDB'))).toJS;
  return done.future;
}

class _BrowserFileStore extends FileStore {
  final _Db _db;

  _BrowserFileStore(this._db);

  /// Through once the transaction is: a full disk shows only then.
  Future<void> _change(void Function(_Store files, _Store small) work) {
    final done = Completer<void>();
    final t = _db.transaction([_files.toJS, _small.toJS].toJS, 'readwrite');
    t.oncomplete = (() => done.complete()).toJS;
    void failed() {
      if (!done.isCompleted) done.completeError(StateError(t.error?.name ?? 'IndexedDB'));
    }

    t.onabort = failed.toJS;
    t.onerror = failed.toJS;
    work(t.objectStore(_files), t.objectStore(_small));
    return done.future;
  }

  Future<_Blob?> _blob(String id, {bool small = false}) async {
    final store = small ? _small : _files;
    final found = await _done(_db.transaction([store.toJS].toJS, 'readonly').objectStore(store).get(id));
    return found == null ? null : _Blob._(found as JSObject);
  }

  @override
  Future<Map<String, int>> kept() {
    final out = <String, int>{};
    final done = Completer<Map<String, int>>();
    final r = _db.transaction([_files.toJS].toJS, 'readonly').objectStore(_files).openCursor();
    r.onsuccess = (() {
      final at = r.result;
      if (at == null) {
        done.complete(out);
        return;
      }
      final cursor = _Cursor(at as JSObject);
      out[cursor.key] = cursor.value.size;
      cursor.next();
    }).toJS;
    r.onerror = (() => done.completeError(StateError(r.error?.name ?? 'IndexedDB'))).toJS;
    return done.future;
  }

  @override
  Future<void> write(String id, Uint8List bytes, {bool small = false}) {
    final blob = _Blob([bytes.toJS].toJS);
    return _change((files, smalls) => (small ? smalls : files).put(blob, id));
  }

  @override
  Future<Uint8List?> read(String id, {bool small = false, int from = 0, int? to}) async {
    final blob = await _blob(id, small: small);
    if (blob == null) return null;
    final part = from == 0 && to == null ? blob : blob.slice(from, to ?? blob.size, '');
    return (await part.arrayBuffer().toDart).toDart.asUint8List();
  }

  @override
  Future<void> delete(Iterable<String> ids) => _change((files, small) {
    for (final id in ids) {
      files.delete(id);
      small.delete(id);
    }
  });

  @override
  Future<void> clear() => _change((files, small) {
    files.clear();
    small.clear();
  });

  @override
  Future<Uri?> address(String id, {required String name, required String mime}) async {
    final blob = await _blob(id);
    return blob == null ? null : Uri.parse(_createUrl(blob.slice(0, blob.size, mime)));
  }

  @override
  void release(Uri address) => _revokeUrl('$address');

  @override
  Future<void> askToStay() async {
    try {
      await _storage?.persist().toDart;
    } on Object {
      // Kept as long as the browser likes.
    }
  }
}
