// Builds every icon from assets/brand/app_icon.png, which is assets/brand/logo.svg drawn at 512 px:
// `dart run tool/make_icons.dart`, then `dart run flutter_launcher_icons`. The web icons are made here only.
import 'dart:io';

import 'package:image/image.dart';

const src = 'assets/brand/app_icon.png';
const out = 'assets/brand';

/// What sits behind the sheet where a platform needs a filled square.
final white = ColorRgba8(0xFF, 0xFF, 0xFF, 255);

void main() {
  final icon = decodePng(File(src).readAsBytesSync())!;
  final size = icon.width;

  // iOS rejects transparency and rounds the corners itself, so the sheet goes on a white square.
  final square = Image(width: size, height: size, numChannels: 4)..clear(white);
  _centre(square, icon, 0.82);
  _save(square, 'app_icon_square.png');

  final bg = white;
  stdout.writeln('adaptive background: #${_hex(bg)}');

  // Launchers and browsers crop these to circles and squircles: the sheet stays inside the safe zone.
  final fg = Image(width: size, height: size, numChannels: 4);
  _centre(fg, icon, 0.60);
  _save(fg, 'app_icon_adaptive_fg.png');

  final safe = Image(width: size, height: size, numChannels: 4)..clear(bg);
  compositeImage(safe, fg);
  _save(safe, 'app_icon_maskable.png');

  // macOS: Apple's grid leaves about 10% clear around a rounded square of 824.
  final mac = Image(width: 1024, height: 1024, numChannels: 4);
  fillRect(mac, x1: 100, y1: 100, x2: 923, y2: 923, color: white, radius: 185);
  _centre(mac, icon, 0.66);
  _save(mac, 'app_icon_macos.png');

  // Placed exactly where the app's startup screen (lib/boot.dart) draws them, so the two look like one screen. 1 dp = 4 px here.
  _save(
    _splash(icon, bg: ColorRgba8(0xF4, 0xF6, 0xF5, 255), track: ColorRgba8(0xDC, 0xE5, 0xE0, 255)),
    '../../android/app/src/main/res/drawable-nodpi/splash_logo.png',
  );
  _save(
    _splash(icon, bg: ColorRgba8(0x0F, 0x14, 0x12, 255), track: ColorRgba8(0x26, 0x30, 0x2B, 255)),
    '../../android/app/src/main/res/drawable-night-nodpi/splash_logo.png',
  );

  // A tab's icon is tiny: the sheet's own height, square, with no margin above or below.
  final tight = copyCrop(icon, x: 52, y: 48, width: 416, height: 416);
  _write(copyResize(tight, width: 32, height: 32, interpolation: Interpolation.average), 'web/favicon.png');
  _write(copyResize(square, width: 180, height: 180, interpolation: Interpolation.cubic), 'web/icons/apple-touch-icon.png');
  for (final s in [192, 512]) {
    _write(copyResize(icon, width: s, height: s, interpolation: Interpolation.cubic), 'web/icons/Icon-$s.png');
    _write(copyResize(safe, width: s, height: s, interpolation: Interpolation.cubic), 'web/icons/Icon-maskable-$s.png');
  }
}

/// Draws [im] scaled to [share] of [canvas]'s width, in the middle.
void _centre(Image canvas, Image im, double share) {
  final s = (canvas.width * share).round();
  final at = (canvas.width - s) ~/ 2;
  compositeImage(canvas, copyResize(im, width: s, height: s, interpolation: Interpolation.cubic), dstX: at, dstY: at);
}

Image _splash(Image icon, {required Color bg, required Color track}) {
  const dp = 4;
  const canvas = 288 * dp;
  const centre = canvas ~/ 2;
  final out = Image(width: canvas, height: canvas, numChannels: 4)..clear(bg);
  const iconSize = 96 * dp;
  compositeImage(
    out,
    copyResize(icon, width: iconSize, height: iconSize, interpolation: Interpolation.cubic),
    dstX: centre - iconSize ~/ 2,
    dstY: centre - 16 * dp - iconSize ~/ 2,
  );
  fillRect(
    out,
    x1: centre - 70 * dp,
    y1: centre + 60 * dp,
    x2: centre + 70 * dp,
    y2: centre + 64 * dp,
    color: track,
    radius: 2 * dp,
  );
  return out;
}

String _hex(Color c) =>
    [c.r, c.g, c.b].map((v) => v.toInt().toRadixString(16).padLeft(2, '0')).join().toUpperCase();

void _save(Image image, String name) => _write(image, '$out/$name');

void _write(Image image, String path) {
  File(path).writeAsBytesSync(encodePng(image));
  stdout.writeln('wrote $path (${image.width}x${image.height})');
}
