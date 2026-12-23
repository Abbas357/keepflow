import 'dart:math' as math;

import '../../data/models/models.dart';
import '../marked_text.dart';
import '../note_doc.dart';

/// A picture, a video or a file on its way in. Its bytes stay in the file it comes from until its note is written.
class IncomingFile {
  /// Its path in the zip.
  final String at;
  final String kind;
  final String name;
  final String mime;
  final int bytes;
  final int? width;
  final int? height;
  final int? durationMs;

  const IncomingFile({
    required this.at,
    required this.kind,
    required this.name,
    required this.mime,
    this.bytes = 0,
    this.width,
    this.height,
    this.durationMs,
  });
}

class IncomingLine {
  final String kind;
  final String text;
  final String? marks;
  final bool checked;
  final int indent;
  final IncomingFile? file;

  /// What a reminder calls it; empty when nothing does.
  final String key;

  const IncomingLine(
    this.text, {
    this.kind = BlockKind.text,
    this.marks,
    this.checked = false,
    this.indent = 0,
    this.file,
    this.key = '',
  });

  IncomingLine.marked(MarkedText m, {this.kind = BlockKind.text, this.checked = false, this.indent = 0})
    : text = m.text,
      marks = m.json,
      file = null,
      key = '';

  IncomingLine withMarks(String? marks) => IncomingLine(
    text,
    kind: kind,
    marks: marks,
    checked: checked,
    indent: indent,
    file: file,
    key: key,
  );

  IncomingLine _with({String? text, String? marks, int? indent}) => IncomingLine(
    text ?? this.text,
    kind: kind,
    marks: text == null ? this.marks : marks,
    checked: checked,
    indent: indent ?? this.indent,
    file: file,
    key: key,
  );
}

/// A note as a file has it, before it has a place here.
class IncomingNote {
  /// What tells it apart in the file, the same each time the file is read.
  final String key;
  final String title;
  final String? color;
  final bool pinned;
  final DateTime? createdAt;
  final DateTime? editedAt;
  final DateTime? archivedAt;
  final bool trashed;
  final bool private;
  final bool template;
  final String checkedMode;
  final List<IncomingLine> lines;

  /// Reminders as `keepflow.json` has them.
  final List<Map<String, Object?>> reminders;

  /// The category it goes into, by its key; empty for the place picked, or for the top category [top].
  final String? category;
  final String? top;

  const IncomingNote({
    required this.key,
    this.title = '',
    this.color,
    this.pinned = false,
    this.createdAt,
    this.editedAt,
    this.archivedAt,
    this.trashed = false,
    this.private = false,
    this.template = false,
    this.checkedMode = CheckedMode.stay,
    this.lines = const [],
    this.reminders = const [],
    this.category,
    this.top,
  });

  IncomingNote _part(String key, String title, List<IncomingLine> lines, {bool first = false}) => IncomingNote(
    key: key,
    title: title,
    color: color,
    pinned: pinned,
    createdAt: createdAt,
    editedAt: editedAt,
    archivedAt: archivedAt,
    trashed: trashed,
    private: private,
    template: template,
    checkedMode: checkedMode,
    lines: lines,
    reminders: [
      for (final r in reminders)
        if (lines.any((l) => l.key == r['line']) || first && !this.lines.any((l) => l.key == r['line'])) r,
    ],
    category: category,
    top: top,
  );

  bool get isList => lines.any((l) => l.kind == BlockKind.check);

  Iterable<IncomingFile> get files => lines.map((l) => l.file).nonNulls;

  /// Within what a note and a line may hold here: a line that is too long becomes several, and what is past the last
  /// line a note may have goes on in another note, so nothing is cut off.
  List<IncomingNote> fitted() {
    final cut = <IncomingLine>[];
    var name = title;
    if (title.length > NoteDoc.maxChars) {
      final pieces = _pieces(MarkedText(title));
      name = pieces.first.text;
      cut.addAll([for (final p in pieces.skip(1)) IncomingLine(p.text)]);
    }
    for (final l in lines) {
      if (l.text.length <= NoteDoc.maxChars) {
        cut.add(l);
        continue;
      }
      final pieces = _pieces(MarkedText.parse(l.text, l.marks));
      cut
        ..add(l._with(text: pieces.first.text, marks: pieces.first.json))
        ..addAll([for (final p in pieces.skip(1)) IncomingLine.marked(p)]);
    }
    if (cut.length <= NoteDoc.maxBlocks) return [_part(key, name, cut, first: true)];
    return [
      for (var i = 0, n = 1; i < cut.length; i += NoteDoc.maxBlocks, n++)
        _part(
          n == 1 ? key : '$key part $n',
          n == 1 ? name : '$name ($n)'.trim(),
          cut.sublist(i, math.min(cut.length, i + NoteDoc.maxBlocks)),
          first: n == 1,
        ),
    ];
  }

  static List<MarkedText> _pieces(MarkedText m) {
    final out = <MarkedText>[];
    var from = 0;
    while (from < m.length) {
      var to = math.min(m.length, m.letterOf(m.utf16(from) + NoteDoc.maxChars));
      // One letter can be longer than a line: it is cut as the plain text it is.
      if (to <= from) to = from + 1;
      out.add(m.slice(from, to));
      from = to;
    }
    return out;
  }
}

/// Lines from elsewhere, brought out to where they fit: at most one level under the line above, and only under their
/// own kind, as `NoteDoc` has them.
List<IncomingLine> fitDepths(List<IncomingLine> lines) {
  final out = <IncomingLine>[];
  for (final l in lines) {
    if (!BlockKind.listed(l.kind)) {
      out.add(l.indent == 0 ? l : l._with(indent: 0));
      continue;
    }
    final up = out.lastOrNull;
    final under =
        up != null && BlockKind.listed(up.kind) && (up.kind == BlockKind.check) == (l.kind == BlockKind.check);
    final fit = math.min(l.indent, math.min(under ? up.indent + 1 : 0, BlockKind.maxIndent));
    out.add(fit == l.indent ? l : l._with(indent: fit));
  }
  return out;
}

/// A category on its way in. [parent] is the key of the one it sits in; empty for one directly in the place picked,
/// or in the top category [top].
class IncomingCategory {
  final String key;
  final String? top;
  final String? parent;
  final String name;
  final String? icon;
  final String? color;

  const IncomingCategory({required this.key, this.top, this.parent, required this.name, this.icon, this.color});
}

/// A top category of a KeepFlow export.
class IncomingTop {
  final String key;
  final String name;
  final String? icon;
  final String? color;

  const IncomingTop({required this.key, required this.name, this.icon, this.color});
}

/// Everything a file would bring, before any of it is written.
class Incoming {
  /// None where the person picks the place.
  final List<IncomingTop> tops;

  /// Each after the one it sits in.
  final List<IncomingCategory> categories;
  final List<IncomingNote> notes;

  /// Notes in more than one label's place.
  final int severalLabels;

  /// What does not come in, in words, and how many.
  final Map<String, int> skipped;

  /// From KeepFlow itself: pictures come in byte for byte, not made ready again.
  bool get exact => tops.isNotEmpty;

  const Incoming({
    this.tops = const [],
    this.categories = const [],
    this.notes = const [],
    this.severalLabels = 0,
    this.skipped = const {},
  });
}
