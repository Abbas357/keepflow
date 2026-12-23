import 'dart:js_interop';

@JS('document')
external _Document get _document;

extension type _Document(JSObject _) implements JSObject {
  external _Element get body;
  external _Element createElement(String tag);
}

extension type _Element(JSObject _) implements JSObject {
  external _Style get style;
  external void append(_Element child);
  external void remove();
}

extension type _Style(JSObject _) implements JSObject {
  external set cssText(String v);
}

/// A browser has no such mark for a page.
Future<void> secureWindow(bool on) async {}

_Element? _curtain;

/// A page drawn over the app. A tab that is hidden draws nothing, so without it the last picture of the app would
/// show for a moment when the person comes back, before the lock does.
void curtain(bool on, int color) {
  if (!on) {
    _curtain?.remove();
    _curtain = null;
    return;
  }
  if (_curtain != null) return;
  final c = _document.createElement('div');
  c.style.cssText =
      'position:fixed;inset:0;z-index:2147483647;background:#${(color & 0xffffff).toRadixString(16).padLeft(6, '0')}';
  _document.body.append(c);
  _curtain = c;
}
