import 'dart:async';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:sqflite_common_ffi/sqflite_ffi.dart' show DatabaseFactory;
import 'package:sqflite_common_ffi_web/sqflite_ffi_web.dart';

Future<(DatabaseFactory, String)> openFactory(String name) async =>
    (databaseFactoryFfiWeb, name);

/// Waits until the browser holds what was written so far. A commit answers before that, and a page closed in between
/// loses it: a second or more after thousands of rows.
Future<void> onDisk() async {
  try {
    // A read waits for the writes begun before it. What was written during one follows in a second, just after.
    await _read();
    await Future<void>.delayed(const Duration(milliseconds: 50));
    await _read();
  } catch (_) {
    // Nothing to wait for that can be waited for.
  }
}

/// Where sqflite_common_ffi_web keeps the file.
const _name = 'sqflite_databases';

Future<void> _read() async {
  final idb = globalContext['indexedDB']! as JSObject;
  final db = await _answer(idb.callMethod<JSObject>('open'.toJS, _name.toJS)) as JSObject;
  try {
    final stores = db['objectStoreNames']! as JSObject;
    final tx = db.callMethod<JSObject>('transaction'.toJS, stores, 'readonly'.toJS);
    await _answer(tx.callMethod<JSObject>('objectStore'.toJS, 'files'.toJS).callMethod<JSObject>('count'.toJS));
  } finally {
    db.callMethod<JSAny?>('close'.toJS);
  }
}

Future<JSAny?> _answer(JSObject request) {
  final done = Completer<JSAny?>();
  request['onsuccess'] = (() => done.complete(request['result'])).toJS;
  request['onerror'] = (() => done.completeError(StateError('IndexedDB'))).toJS;
  return done.future;
}
