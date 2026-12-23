import 'package:flutter/widgets.dart' show StringCharacters;

import '../data/models/models.dart';

/// What a note holds, counted: its title is counted among its words.
class NoteCounts {
  final int words;
  final int letters;
  final int items;
  final int ticked;
  final int pictures;
  final int files;

  const NoteCounts({
    this.words = 0,
    this.letters = 0,
    this.items = 0,
    this.ticked = 0,
    this.pictures = 0,
    this.files = 0,
  });

  static final _word = RegExp(r'\S+');

  factory NoteCounts.of(String title, List<Block> blocks, Iterable<NoteFile> files) {
    var (words, letters) = (0, 0);
    for (final text in [title, for (final b in blocks) b.text]) {
      for (final w in _word.allMatches(text)) {
        words++;
        letters += w[0]!.characters.length;
      }
    }
    final items = blocks.where((b) => b.kind == BlockKind.check);
    final pictures = files.where((f) => f.isPicture).length;
    return NoteCounts(
      words: words,
      letters: letters,
      items: items.length,
      ticked: items.where((b) => b.checked).length,
      pictures: pictures,
      files: files.length - pictures,
    );
  }
}
