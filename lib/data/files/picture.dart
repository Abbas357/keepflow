import 'dart:typed_data';

export 'picture_io.dart' if (dart.library.js_interop) 'picture_web.dart';

/// A picture made ready to be stored: no bigger than asked, upright, and with nothing hidden in it.
typedef Picture = ({Uint8List bytes, String mime, int width, int height});

/// Width and height inside a square of [side], never bigger than they were.
(int, int) fitInside(int width, int height, int side) {
  final longest = width > height ? width : height;
  if (longest <= side) return (width, height);
  int part(int n) => (n * side / longest).round().clamp(1, side);
  return (part(width), part(height));
}
