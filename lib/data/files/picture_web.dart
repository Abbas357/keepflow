import 'dart:async';
import 'dart:js_interop';
import 'dart:typed_data';

import 'picture.dart';

@JS('URL.createObjectURL')
external String _createUrl(_Blob blob);
@JS('URL.revokeObjectURL')
external void _revokeUrl(String url);
@JS('document.createElement')
external JSObject _element(String tag);

@JS('Blob')
extension type _Blob._(JSObject _) implements JSObject {
  external factory _Blob(JSArray<JSAny> parts);
  external JSPromise<JSArrayBuffer> arrayBuffer();
}

extension type _Image(JSObject _) implements JSObject {
  external set src(String url);
  external int get naturalWidth;
  external int get naturalHeight;
  external JSPromise<JSAny?> decode();
}

extension type _Canvas(JSObject _) implements JSObject {
  external set width(int v);
  external set height(int v);
  external _Context getContext(String kind);
  external void toBlob(JSFunction done, String mime, double quality);
}

extension type _Context(JSObject _) implements JSObject {
  external set imageSmoothingQuality(String v);
  external void drawImage(_Image image, int x, int y, int width, int height);
  external _Dots getImageData(int x, int y, int width, int height);
}

extension type _Dots(JSObject _) implements JSObject {
  external JSUint8ClampedArray get data;
}

/// The picture in [bytes], or null when this browser cannot read it. The browser decodes it upright and draws it on
/// a canvas, so only its dots go on: place data and the rest are left behind.
Future<Picture?> makePicture(Uint8List bytes, int side) async {
  final url = _createUrl(_Blob([bytes.toJS].toJS));
  try {
    final image = _Image(_element('img'))..src = url;
    await image.decode().toDart;
    if (image.naturalWidth == 0 || image.naturalHeight == 0) return null;
    final (w, h) = fitInside(image.naturalWidth, image.naturalHeight, side);
    final canvas = _Canvas(_element('canvas'))
      ..width = w
      ..height = h;
    final on = canvas.getContext('2d')
      ..imageSmoothingQuality = 'high'
      ..drawImage(image, 0, 0, w, h);
    final dots = on.getImageData(0, 0, w, h).data.toDart;
    var clear = false;
    for (var i = 3; i < dots.length && !clear; i += 4) {
      clear = dots[i] != 255;
    }
    final mime = clear ? 'image/png' : 'image/jpeg';
    final done = Completer<_Blob?>();
    canvas.toBlob(((_Blob? b) => done.complete(b)).toJS, mime, 0.88);
    final blob = await done.future;
    if (blob == null) return null;
    final out = (await blob.arrayBuffer().toDart).toDart.asUint8List();
    return (bytes: out, mime: mime, width: w, height: h);
  } on Object {
    return null;
  } finally {
    _revokeUrl(url);
  }
}
