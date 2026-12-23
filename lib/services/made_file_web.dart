import 'dart:js_interop';
import 'dart:typed_data';

import 'package:image_picker/image_picker.dart' show XFile;

@JS('Blob')
extension type _Blob._(JSObject _) implements JSObject {
  external factory _Blob(JSArray<JSAny> parts, [_Type type]);
  external JSPromise<JSArrayBuffer> arrayBuffer();
}

extension type _Type._(JSObject _) implements JSObject {
  external factory _Type({String type});
}

@JS('URL.createObjectURL')
external String _createUrl(_Blob blob);
@JS('URL.revokeObjectURL')
external void _revokeUrl(String url);
@JS('document')
external _Document get _document;

extension type _Document(JSObject _) implements JSObject {
  external _Anchor createElement(String tag);
  external _Body get body;
}

extension type _Body(JSObject _) implements JSObject {
  external void appendChild(JSObject child);
}

extension type _Anchor(JSObject _) implements JSObject {
  external set href(String v);
  external set download(String v);
  external void click();
  external void remove();
}

/// A file the app made for the person, on its way to where they want it. The browser holds its parts, on its disk
/// when they are many, so a big one is never in the page's memory.
class MadeFile {
  final String name;
  final String mime;
  int length = 0;

  /// Saved or sent once.
  bool taken = false;
  final _parts = <JSAny>[];
  _Blob? _whole;
  String? _url;

  static MadeFile? _last;

  MadeFile._(this.name, this.mime);

  static Future<MadeFile> start(String name, String mime) async {
    await clear();
    return _last = MadeFile._(name, mime);
  }

  Future<void> write(Uint8List bytes) async {
    _parts.add(_Blob([bytes.toJS].toJS));
    length += bytes.length;
  }

  Future<void> close() async {
    _whole = _Blob(_parts.toJS, _Type(type: mime));
    _parts.clear();
  }

  static Future<void> clear() async {
    if (_last?._url case final url?) _revokeUrl(url);
    _last?._parts.clear();
    _last?._whole = null;
    _last = null;
  }

  bool get canSave => true;

  String get _address => _url ??= _createUrl(_whole!);

  /// The browser downloads it.
  Future<bool> save() async {
    final link = _document.createElement('a')
      ..href = _address
      ..download = name;
    _document.body.appendChild(link);
    link
      ..click()
      ..remove();
    return true;
  }

  Future<XFile> toSend() async => XFile(_address, name: name, mimeType: mime, length: length);

  Future<Uint8List> bytes() async => (await _whole!.arrayBuffer().toDart).toDart.asUint8List();
}
