import 'dart:convert';
import 'dart:js_interop';

import 'package:flutter/foundation.dart';
import 'package:image_picker/image_picker.dart' show XFile;

import 'capture.dart';

/// web/sw.js puts what is shared into this cache, and opens the app at /?shared=1.
const _name = 'shared-into-keepflow';

@JS('caches')
external _Caches? get _caches;

extension type _Caches(JSObject _) implements JSObject {
  external JSPromise<_Cache> open(String name);
  external JSPromise<JSBoolean> has(String name);
  external JSPromise<JSBoolean> delete(String name);
}

extension type _Cache(JSObject _) implements JSObject {
  external JSPromise<_Response?> match(String address);
}

extension type _Response(JSObject _) implements JSObject {
  external JSPromise<JSArrayBuffer> arrayBuffer();
}

/// The address says it, on the web.
Future<String?> captureAsked() async => null;

void listenForCapture(void Function(String what) came) {}

Future<Shared?> takeShared() async {
  try {
    final all = _caches;
    if (all == null || !(await all.has(_name).toDart).toDart) return null;
    final cache = await all.open(_name).toDart;
    Future<Uint8List?> read(String what) async {
      final found = await cache.match(Uri.base.resolve('shared/$what').toString()).toDart;
      return found == null ? null : (await found.arrayBuffer().toDart).toDart.asUint8List();
    }

    final words = await read('words');
    if (words == null) return null;
    final m = jsonDecode(utf8.decode(words)) as Map<String, dynamic>;
    final files = <XFile>[];
    var lost = 0;
    for (final (i, f) in (m['files'] as List).indexed) {
      final bytes = await read('$i');
      if (bytes == null) {
        lost++;
      } else {
        files.add(XFile.fromData(bytes, name: (f as Map)['name'] as String, mimeType: f['type'] as String?));
      }
    }
    return Shared(
      subject: m['title'] as String? ?? '',
      text: m['text'] as String? ?? '',
      address: m['url'] as String? ?? '',
      files: files,
      lost: lost,
    );
  } on Object catch (e) {
    debugPrint('KeepFlow: what was shared could not be read (${e.runtimeType})');
    return null;
  }
}

Future<void> forgetShared() async {
  try {
    await _caches?.delete(_name).toDart;
  } on Object catch (e) {
    debugPrint('KeepFlow: what was shared was not cleared (${e.runtimeType})');
  }
}

Future<bool> backToSharer([String? message]) async => false;
