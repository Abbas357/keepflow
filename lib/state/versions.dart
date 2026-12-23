import 'dart:convert';
import 'dart:typed_data';

import '../data/models/models.dart';

/// Why a version was kept. A reason this app does not know reads as an edit.
abstract final class VersionReason {
  static const edit = 'edit';
  static const restore = 'restore';
  static const conflict = 'conflict';
  static const import = 'import';

  static String known(String? reason) =>
      reason == restore || reason == conflict || reason == import ? reason! : edit;
}

/// One line of a note as a version holds it. [id] is the block it was, so putting a version back keeps the line's
/// reminders and its file; [file] is the id of a picture's, a video's or a file's row in `note_files`.
class VersionLine {
  final String? id;
  final String kind;
  final String text;
  final String? marks;
  final bool checked;
  final int indent;
  final String? file;

  const VersionLine({
    this.id,
    this.kind = BlockKind.text,
    this.text = '',
    this.marks,
    this.checked = false,
    this.indent = 0,
    this.file,
  });

  factory VersionLine.of(Block b, {String? file}) => VersionLine(
    id: b.id,
    kind: b.kind,
    text: b.text,
    marks: b.marks,
    checked: b.checked,
    indent: b.indent,
    file: file,
  );

  bool get isAttached => BlockKind.attached(kind);

  VersionLine withText((String, String?) words) =>
      VersionLine(id: id, kind: kind, text: words.$1, marks: words.$2, checked: checked, indent: indent, file: file);

  VersionLine withFile(String? file) =>
      VersionLine(id: id, kind: kind, text: text, marks: marks, checked: checked, indent: indent, file: file);

  /// The same line of a note that was written anew, under its ids there.
  VersionLine moved(String? id, String? file) =>
      VersionLine(id: id, kind: kind, text: text, marks: marks, checked: checked, indent: indent, file: file);

  /// As a block of [noteId], to show it or write it out; [position] is its place among the lines.
  Block toBlock(String accountId, String noteId, int position) => Block(
    id: id ?? 'line-$position',
    accountId: accountId,
    noteId: noteId,
    kind: kind,
    text: text,
    marks: marks,
    checked: checked,
    indent: indent,
    position: position.toDouble(),
    createdAt: '',
    updatedAt: '',
  );

  Map<String, Object?> _json() => {
    'id': ?id,
    'kind': kind,
    'text': text,
    'marks': ?marks,
    if (checked) 'checked': true,
    if (indent != 0) 'indent': indent,
    'file': ?file,
  };

  static String encode(Iterable<VersionLine> lines) => jsonEncode([for (final l in lines) l._json()]);

  /// What [content] holds. Lines that cannot be read are left out; a kind this app does not know is kept.
  static List<VersionLine> decode(String content) {
    if (content.isEmpty) return const [];
    final Object? parsed;
    try {
      parsed = jsonDecode(content);
    } on FormatException {
      return const [];
    }
    if (parsed is! List) return const [];
    return [
      for (final l in parsed)
        if (l is Map)
          VersionLine(
            id: l['id'] is String ? l['id'] as String : null,
            kind: l['kind'] is String ? l['kind'] as String : BlockKind.text,
            text: l['text'] is String ? l['text'] as String : '',
            marks: l['marks'] is String ? l['marks'] as String : null,
            checked: l['checked'] == true || l['checked'] == 1,
            indent: l['indent'] is num ? (l['indent'] as num).toInt().clamp(0, BlockKind.maxIndent) : 0,
            file: l['file'] is String ? l['file'] as String : null,
          ),
    ];
  }
}

/// What a note said before a change: when it was kept, by whom, and why.
class NoteVersion {
  final String id;
  final String accountId;
  final String noteId;
  final DateTime madeAt;

  /// Whose change it was kept before, or whose words lost; empty where the device could not know.
  final String madeBy;
  final String reason;
  final String title;
  final List<VersionLine> lines;

  const NoteVersion({
    required this.id,
    required this.accountId,
    required this.noteId,
    required this.madeAt,
    this.madeBy = '',
    this.reason = VersionReason.edit,
    this.title = '',
    this.lines = const [],
  });

  NoteVersion withLines(List<VersionLine> lines) => NoteVersion(
    id: id,
    accountId: accountId,
    noteId: noteId,
    madeAt: madeAt,
    madeBy: madeBy,
    reason: reason,
    title: title,
    lines: lines,
  );

  bool get isConflict => reason == VersionReason.conflict;

  /// [content]: the lines, read apart from the row where it is long.
  factory NoteVersion.fromRow(Map<String, Object?> r, {String? content}) => NoteVersion(
    id: r['id'] as String,
    accountId: r['account_id'] as String,
    noteId: r['note_id'] as String,
    madeAt: fromIso(r['made_at'] as String),
    madeBy: r['made_by'] as String? ?? '',
    reason: VersionReason.known(r['reason'] as String?),
    title: r['title'] as String? ?? '',
    lines: VersionLine.decode(content ?? r['content'] as String? ?? ''),
  );
}

/// How long versions are kept (decision 16): all of the last day, one a day for a month, one a week for a year,
/// and never more than [most] for a note.
abstract final class Keeping {
  static const most = 50;
  static const all = Duration(days: 1);
  static const daily = Duration(days: 30);
  static const weekly = Duration(days: 365);

  /// While one person keeps writing in a note, a version is kept this far apart at most.
  static const apart = Duration(minutes: 10);

  /// The ids of [versions] that go: each is (id, when it was made, whether it holds a conflict). Days and weeks are
  /// counted in UTC, so every device thins the same ones, and of each day or week the latest stays. A conflict is
  /// counted apart, so the words that lost are not thinned out by the edits of the same day.
  static Set<String> thin(Iterable<(String, DateTime, bool)> versions, DateTime now) {
    final sorted = [...versions]..sort((a, b) {
      final c = b.$2.compareTo(a.$2);
      return c != 0 ? c : a.$1.compareTo(b.$1);
    });
    final gone = <String>{};
    final seen = <(int, bool, bool)>{};
    var kept = 0;
    for (final (id, at, conflict) in sorted) {
      final age = now.difference(at);
      final day = at.toUtc().millisecondsSinceEpoch ~/ Duration.millisecondsPerDay;
      final stays =
          age <= all ||
          age <= daily && seen.add((day, false, conflict)) ||
          // Weeks from Monday: day 0 of the count was a Thursday.
          age > daily && age <= weekly && seen.add(((day + 3) ~/ 7, true, conflict));
      if (stays && kept < most) {
        kept++;
      } else {
        gone.add(id);
      }
    }
    return gone;
  }
}

// ------------------------------------------------------------------ what changed

/// How a line, or a run of words in one, differs between a version and the note now.
enum Change { same, added, removed, changed }

/// A run of words of a line: in both, only in the note now ([Change.added]), or only in the version.
class WordRun {
  final String text;
  final Change change;
  const WordRun(this.text, this.change);

  @override
  bool operator ==(Object other) => other is WordRun && other.text == text && other.change == change;

  @override
  int get hashCode => Object.hash(text, change);

  @override
  String toString() => '${change.name}:$text';
}

/// One line of the comparison. [was] is the version's line and [now] the note's: an added line has no [was], a
/// removed one no [now]. [words] are the runs of a line whose words changed, in reading order. [since] says what
/// else differs now, in a few words: a tick, the kind of line, its depth or its style.
class LineChange {
  final Change change;
  final VersionLine? was;
  final VersionLine? now;
  final List<WordRun> words;
  final String since;

  const LineChange(this.change, {this.was, this.now, this.words = const [], this.since = ''});
}

/// Lists longer than this are not compared letter by letter: the whole of each side shows as changed.
const _mostCells = 4000000;

/// The pairs (i, j) of a longest run of items [a] and [b] have in common, in order.
List<(int, int)> _common(int n, int m, bool Function(int i, int j) same) {
  var start = 0;
  while (start < n && start < m && same(start, start)) {
    start++;
  }
  var endA = n;
  var endB = m;
  while (endA > start && endB > start && same(endA - 1, endB - 1)) {
    endA--;
    endB--;
  }
  final rows = endA - start;
  final cols = endB - start;
  final middle = <(int, int)>[];
  if (rows > 0 && cols > 0 && rows * cols <= _mostCells) {
    final width = cols + 1;
    final table = Uint16List((rows + 1) * width);
    for (var i = rows - 1; i >= 0; i--) {
      for (var j = cols - 1; j >= 0; j--) {
        final down = table[(i + 1) * width + j];
        final right = table[i * width + j + 1];
        table[i * width + j] = same(start + i, start + j)
            ? table[(i + 1) * width + j + 1] + 1
            : (down >= right ? down : right);
      }
    }
    var i = 0;
    var j = 0;
    while (i < rows && j < cols) {
      if (same(start + i, start + j)) {
        middle.add((start + i, start + j));
        i++;
        j++;
      } else if (table[(i + 1) * width + j] >= table[i * width + j + 1]) {
        i++;
      } else {
        j++;
      }
    }
  }
  return [
    for (var k = 0; k < start; k++) (k, k),
    ...middle,
    for (var k = 0; k < n - endA; k++) (endA + k, endB + k),
  ];
}

/// Words, the gaps between them and the signs around them, each a piece of [text]: joined they are [text] again.
/// A word is letters with their marks and figures, in any script, so a full stop after a word is not part of it.
List<String> _pieces(String text) => [
  for (final m in _piece.allMatches(text)) m.group(0)!,
];

final _word = RegExp(r'[\p{L}\p{N}]', unicode: true);
final _piece = RegExp(r'\s+|[\p{L}\p{M}\p{N}]+|.', unicode: true, dotAll: true);

/// The words of [was] and [now] side by side: what both hold, what only the version held, what only the note
/// holds now. Runs next to each other of one kind are one run.
List<WordRun> wordChanges(String was, String now) {
  final a = _pieces(was);
  final b = _pieces(now);
  final out = <WordRun>[];
  void put(String text, Change c) {
    if (text.isEmpty) return;
    if (out.isNotEmpty && out.last.change == c) {
      out[out.length - 1] = WordRun(out.last.text + text, c);
    } else {
      out.add(WordRun(text, c));
    }
  }

  var i = 0;
  var j = 0;
  for (final (x, y) in [..._common(a.length, b.length, (i, j) => a[i] == b[j]), (a.length, b.length)]) {
    put(a.sublist(i, x).join(), Change.removed);
    put(b.sublist(j, y).join(), Change.added);
    if (x < a.length) put(a[x], Change.same);
    i = x + 1;
    j = y + 1;
  }
  return out;
}

bool _alike(VersionLine a, VersionLine b) {
  if (a.id != null && b.id != null) return a.id == b.id;
  return a.kind == b.kind && a.text == b.text;
}

/// Whether two lines that are not the same block read as one line changed: they share a word.
bool _related(VersionLine a, VersionLine b) {
  if (a.id != null && b.id != null || a.isAttached || b.isAttached) return false;
  final words = {
    for (final w in _pieces(a.text))
      if (_word.hasMatch(w)) w,
  };
  return _pieces(b.text).any(words.contains);
}

/// The lines of a version beside the note as it is now, in reading order: lines in both, lines added since, lines
/// removed since, and lines whose words changed, with the words that did.
List<LineChange> lineChanges(List<VersionLine> was, List<VersionLine> now) {
  final out = <LineChange>[];
  void between(int i, int x, int j, int y) {
    // A line that left and a line that came in its place, which share words, are one line changed.
    while (i < x && j < y && _related(was[i], now[j])) {
      out.add(_changed(was[i++], now[j++]));
    }
    for (; i < x; i++) {
      out.add(LineChange(Change.removed, was: was[i]));
    }
    for (; j < y; j++) {
      out.add(LineChange(Change.added, now: now[j]));
    }
  }

  var i = 0;
  var j = 0;
  for (final (x, y) in _common(was.length, now.length, (i, j) => _alike(was[i], now[j]))) {
    between(i, x, j, y);
    out.add(_changed(was[x], now[y]));
    i = x + 1;
    j = y + 1;
  }
  between(i, was.length, j, now.length);
  return out;
}

LineChange _changed(VersionLine was, VersionLine now) {
  final since = was.kind != now.kind
      ? 'another kind of line now'
      : was.checked != now.checked
      ? (now.checked ? 'ticked since' : 'unticked since')
      : was.indent != now.indent
      ? (now.indent > was.indent ? 'further in now' : 'further out now')
      : was.marks != now.marks && was.text == now.text
      ? 'styled differently now'
      : '';
  if (was.text == now.text) {
    return LineChange(since.isEmpty ? Change.same : Change.changed, was: was, now: now, since: since);
  }
  return LineChange(Change.changed, was: was, now: now, words: wordChanges(was.text, now.text), since: since);
}
