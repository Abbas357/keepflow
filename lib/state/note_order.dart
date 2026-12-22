import 'package:flutter/widgets.dart' show StringCharacters;

/// How a list of notes is ordered. Pinned notes come first in every order of a category.
enum NoteSort {
  hand('By hand'),
  edited('Last edited'),
  created('Date created'),
  title('Title'),

  /// The Archive's own: the latest put away first.
  archived('Last archived');

  final String label;

  const NoteSort(this.label);

  /// The orders a category offers, and the Archive's: a hand order means nothing across categories.
  static const forPlace = [hand, edited, created, title];
  static const forArchive = [archived, edited, created, title];
  static const forAll = [edited, created, title];

  /// A name this version does not know reads as [fallback].
  static NoteSort parse(String? name, NoteSort fallback) => values.where((s) => s.name == name).firstOrNull ?? fallback;
}

/// How the tiles of a place are ordered: by hand (the same on every device below Home) or by name.
enum TileSort {
  hand('By hand'),
  name('By name');

  final String label;

  const TileSort(this.label);

  static TileSort parse(String? name) => name == TileSort.name.name ? TileSort.name : hand;
}

/// Sorts words as a person reads them: capitals ignored, and runs of figures by their number, so "Note 2" comes
/// before "Note 10". Arabic and Urdu figures count as figures. Compared as plain text, by code point.
String naturalKey(String words) {
  final folded = words.characters.take(_keep).toString().trim().toLowerCase();
  final out = StringBuffer();
  final run = StringBuffer();
  void flush() {
    if (run.isEmpty) return;
    var digits = run.toString().replaceFirst(_leadingZeros, '');
    if (digits.isEmpty) digits = '0';
    // The count of figures first: a shorter number is a smaller one.
    out
      ..write(digits.length.clamp(1, 99).toString().padLeft(2, '0'))
      ..write(digits);
    run.clear();
  }

  for (final code in folded.runes) {
    final digit = _digit(code);
    if (digit != null) {
      run.writeCharCode(0x30 + digit);
    } else {
      flush();
      out.writeCharCode(code);
    }
  }
  flush();
  return out.toString();
}

const _keep = 200;
final _leadingZeros = RegExp('^0+');

int? _digit(int code) => switch (code) {
  >= 0x30 && <= 0x39 => code - 0x30,
  // Arabic-Indic and the Persian and Urdu forms.
  >= 0x660 && <= 0x669 => code - 0x660,
  >= 0x6F0 && <= 0x6F9 => code - 0x6F0,
  _ => null,
};

/// The key a note sorts by in title order: titled notes first by their title, then the untitled by their first
/// line, then those with no words at all.
String titleKey(String title, String firstLine) {
  if (title.trim().isNotEmpty) return '0${naturalKey(title)}';
  if (firstLine.trim().isNotEmpty) return '1${naturalKey(firstLine)}';
  return '2';
}

/// Two names in [naturalKey] order, ties by [tie].
int compareNatural(String a, String b, [String tieA = '', String tieB = '']) {
  final c = naturalKey(a).compareTo(naturalKey(b));
  return c != 0 ? c : tieA.compareTo(tieB);
}
