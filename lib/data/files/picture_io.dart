import 'dart:isolate';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:image/image.dart' as img;

import 'picture.dart';

/// The picture in [bytes], whatever its format, or null when this device cannot read it. The engine decodes it: it
/// turns it the right way up, and only the dots go on, so place data and the rest are left behind.
Future<Picture?> makePicture(Uint8List bytes, int side) async {
  ui.ImageDescriptor? found;
  ui.Codec? codec;
  ui.Image? image;
  try {
    found = await ui.ImageDescriptor.encoded(await ui.ImmutableBuffer.fromUint8List(bytes));
    final (w, h) = fitInside(found.width, found.height, side);
    codec = await found.instantiateCodec(targetWidth: w, targetHeight: h);
    image = (await codec.getNextFrame()).image;
    final (width, height) = (image.width, image.height);
    final dots = (await image.toByteData(format: ui.ImageByteFormat.rawStraightRgba))!.buffer.asUint8List();
    return await _encode(dots, width, height);
  } on Object {
    return null;
  } finally {
    image?.dispose();
    codec?.dispose();
    found?.dispose();
  }
}

Future<Picture> _encode(Uint8List dots, int width, int height) => Isolate.run(() {
  var clear = false;
  for (var i = 3; i < dots.length && !clear; i += 4) {
    clear = dots[i] != 255;
  }
  final picture = img.Image.fromBytes(width: width, height: height, bytes: dots.buffer, numChannels: 4);
  return (
    bytes: clear ? img.encodePng(picture) : img.encodeJpg(picture.convert(numChannels: 3), quality: 88),
    mime: clear ? 'image/png' : 'image/jpeg',
    width: width,
    height: height,
  );
});
