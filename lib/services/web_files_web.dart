import 'dart:js_interop';
import 'dart:ui' show Offset;

import 'package:image_picker/image_picker.dart' show XFile;

@JS('addEventListener')
external void _listen(String type, JSFunction f, bool capture);
@JS('removeEventListener')
external void _unlisten(String type, JSFunction f, bool capture);
@JS('URL.createObjectURL')
external String _createUrl(_File file);
@JS('document')
external _Document get _document;

extension type _Document(JSObject _) implements JSObject {
  external _Element get documentElement;
  external JSObject? get fullscreenElement;
  external JSPromise<JSAny?>? exitFullscreen();
}

extension type _Element(JSObject _) implements JSObject {
  external JSPromise<JSAny?>? requestFullscreen();
}

extension type _File(JSObject _) implements JSObject {
  external String get name;
  external String get type;
  external int get size;
}

extension type _FileList(JSObject _) implements JSObject {
  external int get length;
  external _File item(int i);
}

extension type _Transfer(JSObject _) implements JSObject {
  external _FileList get files;
  external JSArray<JSString> get types;
  external set dropEffect(String v);
  external String getData(String type);
}

extension type _Event(JSObject _) implements JSObject {
  external _Transfer? get clipboardData;
  external _Transfer? get dataTransfer;
  external double get clientX;
  external double get clientY;
  external void preventDefault();
  external void stopPropagation();
}

/// Files pasted or dropped on the page while a note is open.
class WebFiles {
  final void Function(List<XFile> files) onPaste;
  final void Function(List<XFile> files, Offset at) onDrop;
  final void Function(Offset? at) onOver;

  late final _pasted = _onPaste.toJS;
  late final _over = _onOver.toJS;
  late final _left = _onLeave.toJS;
  late final _dropped = _onDrop.toJS;

  WebFiles({required this.onPaste, required this.onDrop, required this.onOver}) {
    _listen('paste', _pasted, true);
    _listen('dragover', _over, true);
    _listen('dragleave', _left, true);
    _listen('drop', _dropped, true);
  }

  void close() {
    _unlisten('paste', _pasted, true);
    _unlisten('dragover', _over, true);
    _unlisten('dragleave', _left, true);
    _unlisten('drop', _dropped, true);
  }

  static List<XFile> _files(_Transfer from) => [
    for (var i = 0; i < from.files.length; i++)
      if (from.files.item(i) case final f)
        XFile(_createUrl(f), name: f.name, mimeType: f.type.isEmpty ? null : f.type, length: f.size),
  ];

  void _onPaste(_Event e) {
    final from = e.clipboardData;
    // Words copied from an office app come with a picture of themselves: the words are what was meant.
    if (from == null || from.files.length == 0 || from.getData('text/plain').isNotEmpty) return;
    e.preventDefault();
    e.stopPropagation();
    onPaste(_files(from));
  }

  static bool _hasFiles(_Event e) => e.dataTransfer?.types.toDart.any((t) => t.toDart == 'Files') ?? false;

  void _onOver(_Event e) {
    if (!_hasFiles(e)) return;
    // Without this the browser would leave the app and open the file.
    e.preventDefault();
    e.dataTransfer!.dropEffect = 'copy';
    onOver(Offset(e.clientX, e.clientY));
  }

  void _onLeave(_Event e) => onOver(null);

  void _onDrop(_Event e) {
    if (!_hasFiles(e)) return;
    e.preventDefault();
    onDrop(_files(e.dataTransfer!), Offset(e.clientX, e.clientY));
  }
}

/// The whole screen for a video, and back. A browser that has none (an iPhone's) leaves the page as it is.
void fullScreenPage(bool on) {
  try {
    if (on) {
      _document.documentElement.requestFullscreen()?.toDart.ignore();
    } else if (_document.fullscreenElement != null) {
      _document.exitFullscreen()?.toDart.ignore();
    }
  } on Object {
    // As it is.
  }
}
