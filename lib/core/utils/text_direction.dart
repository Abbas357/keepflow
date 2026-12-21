import 'package:flutter/widgets.dart';

bool _rtl(int c) =>
    (c >= 0x0590 && c <= 0x08FF) ||
    (c >= 0xFB1D && c <= 0xFDFF) ||
    (c >= 0xFE70 && c <= 0xFEFF) ||
    (c >= 0x10800 && c <= 0x10FFF) ||
    (c >= 0x1E800 && c <= 0x1EFFF);

bool _ltr(int c) =>
    (c >= 0x41 && c <= 0x5A) ||
    (c >= 0x61 && c <= 0x7A) ||
    (c >= 0xC0 && c <= 0x024F && c != 0xD7 && c != 0xF7) ||
    (c >= 0x0370 && c <= 0x058F) ||
    (c >= 0x0900 && c <= 0x1FFF) ||
    (c >= 0x2C00 && c <= 0xFB1C);

/// The direction of [text] by its first letter that has one; [fallback] when it has none (empty, digits, signs).
TextDirection directionOf(String text, TextDirection fallback) {
  for (final c in text.runes) {
    if (_rtl(c)) return TextDirection.rtl;
    if (_ltr(c)) return TextDirection.ltr;
  }
  return fallback;
}
