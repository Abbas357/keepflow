import 'fold_table.dart';

/// Text folded for comparing: no capitals, no accents, no vowel marks. [at] gives, for each code unit of [text] and
/// for its end, the place in the source it came from, so a match can be shown where it is.
class Folded {
  final String text;
  final List<int> at;

  const Folded(this.text, this.at);

  /// The part of the source behind [from] to [to] of [text], marks that follow its last letter included.
  (int, int) source(int from, int to) {
    // One letter can fold to two (ß to ss): half of it is all of it.
    while (to < at.length - 1 && at[to] <= at[to - 1]) {
      to++;
    }
    return (at[from], at[to]);
  }
}

/// The words of [text], a space before and after each: " milk to buy ". So a word that starts with "gro" is a
/// " gro" in it. Signs are gaps. A script written without spaces (Chinese, Thai) has each letter as a word.
Folded foldWords(String text) => _fold(text, words: true);

/// [text] as it is written, signs and spaces kept, only folded: for finding what is typed anywhere in a note.
Folded foldText(String text) => _fold(text, words: false);

enum _Kind { word, single, gap, mark }

final _plain = {for (var i = 0; i < foldFrom.length; i++) foldFrom.codeUnitAt(i): foldTo.codeUnitAt(i)};
const _two = {0x00DF: 'ss', 0x00E6: 'ae', 0x0153: 'oe', 0x00FE: 'th'};

/// Letters that some keyboards write as a letter and a sign over it: both ways read the same.
const _joined = {
  (0x0627, 0x0653): 0x0622,
  (0x0627, 0x0654): 0x0623,
  (0x0648, 0x0654): 0x0624,
  (0x0627, 0x0655): 0x0625,
  (0x064A, 0x0654): 0x0626,
  (0x06D5, 0x0654): 0x06C0,
  (0x06C1, 0x0654): 0x06C2,
  (0x06D2, 0x0654): 0x06D3,
};

/// Signs over and under letters that a person may leave out. The vowel signs of Hindi and its like are not here:
/// there they are part of the word.
bool _isMark(int c) =>
    (c >= 0x0300 && c <= 0x036F) ||
    (c >= 0x0483 && c <= 0x0487) ||
    (c >= 0x0591 && c <= 0x05C7 && c != 0x05BE && c != 0x05C0 && c != 0x05C3 && c != 0x05C6) ||
    (c >= 0x0610 && c <= 0x061A) ||
    c == 0x061C ||
    c == 0x0640 ||
    (c >= 0x064B && c <= 0x065F) ||
    c == 0x0670 ||
    (c >= 0x06D6 && c <= 0x06ED && c != 0x06DD && c != 0x06DE && c != 0x06E5 && c != 0x06E6 && c != 0x06E9) ||
    (c >= 0x08D3 && c <= 0x08FF && c != 0x08E2) ||
    (c >= 0x1AB0 && c <= 0x1AFF) ||
    (c >= 0x1DC0 && c <= 0x1DFF) ||
    (c >= 0x200B && c <= 0x200F) ||
    (c >= 0x202A && c <= 0x202E) ||
    (c >= 0x2060 && c <= 0x2069) ||
    (c >= 0x20D0 && c <= 0x20FF) ||
    (c >= 0xFE00 && c <= 0xFE0F) ||
    (c >= 0xFE20 && c <= 0xFE2F) ||
    c == 0xFEFF ||
    c == 0x00AD;

bool _isUnspaced(int c) =>
    (c >= 0x0E00 && c <= 0x0EFF) ||
    (c >= 0x1000 && c <= 0x109F) ||
    (c >= 0x1780 && c <= 0x17FF) ||
    (c >= 0x2E80 && c <= 0x2FDF) ||
    (c >= 0x3005 && c <= 0x3007) ||
    (c >= 0x3041 && c <= 0x30FF && c != 0x30FB) ||
    (c >= 0x31F0 && c <= 0x31FF) ||
    (c >= 0x3400 && c <= 0x9FFF) ||
    (c >= 0xF900 && c <= 0xFAFF) ||
    (c >= 0xFF66 && c <= 0xFF9F) ||
    (c >= 0x20000 && c <= 0x3FFFF);

final _letter = RegExp(r'^[\p{L}\p{N}\p{M}]$', unicode: true);
final _sign = RegExp(r'^\p{S}$', unicode: true);
final _kinds = <int, _Kind>{};

_Kind _kindOf(int c) => _kinds[c] ??= _isMark(c)
    ? _Kind.mark
    : _isUnspaced(c)
    ? _Kind.single
    : _letter.hasMatch(String.fromCharCode(c))
    ? _Kind.word
    // An emoji is a word of its own.
    : _sign.hasMatch(String.fromCharCode(c))
    ? _Kind.single
    : _Kind.gap;

Folded _fold(String s, {required bool words}) {
  final out = <int>[];
  final at = <int>[];
  const space = 0x20;
  void put(int unit, int from) {
    out.add(unit);
    at.add(from);
  }

  void gap(int from) {
    if (words && (out.isEmpty || out.last != space)) put(space, from);
  }

  void letter(int c, int from) {
    if (c > 0xFFFF) {
      put(0xD800 + ((c - 0x10000) >> 10), from);
      put(0xDC00 + ((c - 0x10000) & 0x3FF), from);
    } else {
      put(c, from);
    }
  }

  gap(0);
  final n = s.length;
  for (var i = 0; i < n; i++) {
    final from = i;
    var c = s.codeUnitAt(i);
    if (c < 0x80) {
      if (c >= 0x41 && c <= 0x5A) {
        put(c + 32, i);
      } else if ((c >= 0x61 && c <= 0x7A) || (c >= 0x30 && c <= 0x39)) {
        put(c, i);
      } else if (words) {
        gap(i);
      } else {
        put(c, i);
      }
      continue;
    }
    if (c >= 0xD800 && c <= 0xDBFF && i + 1 < n) {
      final low = s.codeUnitAt(i + 1);
      if (low >= 0xDC00 && low <= 0xDFFF) {
        c = 0x10000 + ((c - 0xD800) << 10) + (low - 0xDC00);
        i++;
      }
    }
    // Lowered letter by letter; the one capital that lowers to two characters is this one.
    if (c == 0x0130) c = 0x69;
    final low = String.fromCharCode(c).toLowerCase();
    if (low.runes.length == 1) c = low.runes.first;
    switch (_kindOf(c)) {
      case _Kind.mark:
        final joined = out.isEmpty ? null : _joined[(out.last, c)];
        if (joined != null) out.last = joined;
      case _Kind.gap:
        words ? gap(from) : letter(c == 0xA0 ? space : c, from);
      case _Kind.single:
        gap(from);
        letter(c, from);
        gap(i + 1);
      case _Kind.word:
        final two = _two[c];
        if (two != null) {
          for (final u in two.codeUnits) {
            put(u, from);
          }
        } else {
          letter(_plain[c] ?? c, from);
        }
    }
  }
  gap(n);
  at.add(n);
  return Folded(String.fromCharCodes(out), at);
}
