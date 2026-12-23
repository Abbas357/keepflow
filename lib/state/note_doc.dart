import 'dart:convert';
import 'dart:math' as math;

import '../data/models/models.dart';
import 'marked_text.dart';
import 'positions.dart';
import 'versions.dart';

/// Why an edit was refused, in words for the person. Nothing is ever cut to fit.
class LimitProblem implements Exception {
  final String message;
  const LimitProblem(this.message);

  @override
  String toString() => message;
}

/// Where the cursor goes after an edit: a block, by its place in the note, and an offset in its text.
class Caret {
  final int block;
  final int offset;
  const Caret(this.block, this.offset);

  @override
  bool operator ==(Object other) => other is Caret && other.block == block && other.offset == offset;

  @override
  int get hashCode => Object.hash(block, offset);

  @override
  String toString() => 'Caret($block, $offset)';
}

class DocBlock {
  final String id;
  String kind;
  String text;
  String? marks;
  bool checked;
  int indent;
  double position;
  final String createdAt;

  /// The stamp of the change this copy holds (`updated_at` in the database); empty until it is first saved.
  String stamp;

  /// When this device last changed it.
  DateTime edited;

  /// Its words as the database had them at [stamp]: what a change made elsewhere meanwhile also began with.
  String kept;

  DocBlock({
    required this.id,
    this.kind = BlockKind.text,
    this.text = '',
    this.marks,
    this.checked = false,
    this.indent = 0,
    required this.position,
    required this.createdAt,
    this.stamp = '',
    DateTime? edited,
    String? kept,
  }) : edited = edited ?? DateTime.fromMillisecondsSinceEpoch(0),
       kept = kept ?? (stamp.isEmpty ? '' : text);

  bool get isItem => kind == BlockKind.check;

  /// A picture, a video or a file, whose words are its caption.
  bool get isAttached => BlockKind.attached(kind);

  /// An item, a bullet or a numbered line.
  bool get isListed => BlockKind.listed(kind);

  /// Its depth in a list; a line that is not in one is at the top.
  int get level => isListed ? indent : 0;

  /// Whether [b] can sit under this line in a list: items under items, bullets and numbered lines under those two.
  bool holds(DocBlock b) => isListed && b.isListed && isItem == b.isItem;

  MarkedText get marked => MarkedText.parse(text, marks);

  /// What it held, for an Undo that puts it back.
  DocBlock copy() => DocBlock(
    id: id,
    kind: kind,
    text: text,
    marks: marks,
    checked: checked,
    indent: indent,
    position: position,
    createdAt: createdAt,
    stamp: stamp,
    edited: edited,
    kept: kept,
  );

  factory DocBlock.of(Block b) => DocBlock(
    id: b.id,
    kind: b.kind,
    text: b.text,
    marks: b.marks,
    checked: b.checked,
    indent: b.indent,
    position: b.position,
    createdAt: b.createdAt,
    stamp: b.updatedAt,
  );

  void take(Block b) {
    kind = b.kind;
    text = b.text;
    marks = b.marks;
    checked = b.checked;
    indent = b.indent;
    position = b.position;
    stamp = b.updatedAt;
    kept = b.text;
  }

  Block toBlock(String accountId, String noteId) => Block(
    id: id,
    accountId: accountId,
    noteId: noteId,
    kind: kind,
    text: text,
    marks: marks,
    checked: checked,
    indent: indent,
    position: position,
    createdAt: createdAt,
    updatedAt: stamp,
  );

  Map<String, Object?> row(String accountId, String noteId) => {
    'id': id,
    'account_id': accountId,
    'note_id': noteId,
    'kind': kind,
    'text': text,
    'marks': marks,
    'checked': checked ? 1 : 0,
    'indent': indent,
    'position': position,
    'created_at': createdAt,
  };
}

/// What to write for one save of a note. Plain data, so an unsaved edit can wait in a journal.
class DocSave {
  final String noteId;
  final String accountId;
  final String? categoryId;

  /// Null when the title did not change.
  final String? title;

  /// The title or some text changed, so "Edited" moves.
  final bool words;

  /// Rows to write, without `updated_at`: the repository stamps them.
  final List<Map<String, Object?>> blocks;
  final List<String> removed;

  const DocSave({
    required this.noteId,
    required this.accountId,
    this.categoryId,
    this.title,
    this.words = false,
    this.blocks = const [],
    this.removed = const [],
  });

  String toJson() => jsonEncode({
    'note_id': noteId,
    'account_id': accountId,
    'category_id': categoryId,
    'title': title,
    'words': words,
    'blocks': blocks,
    'removed': removed,
  });

  factory DocSave.fromJson(String s) {
    final m = jsonDecode(s) as Map<String, dynamic>;
    return DocSave(
      noteId: m['note_id'] as String,
      accountId: m['account_id'] as String,
      categoryId: m['category_id'] as String?,
      title: m['title'] as String?,
      words: m['words'] as bool? ?? false,
      blocks: [for (final b in m['blocks'] as List) (b as Map).cast<String, Object?>()],
      removed: [for (final r in m['removed'] as List) r as String],
    );
  }

  /// [later] on top of this one, as one save.
  DocSave then(DocSave later) {
    final rows = {for (final b in blocks) b['id'] as String: b, for (final b in later.blocks) b['id'] as String: b};
    final gone = {...removed, ...later.removed};
    return DocSave(
      noteId: noteId,
      accountId: accountId,
      categoryId: later.categoryId,
      title: later.title ?? title,
      words: words || later.words,
      blocks: [
        for (final e in rows.entries)
          if (!later.removed.contains(e.key)) e.value,
      ],
      removed: [
        for (final id in gone)
          if (!later.blocks.any((b) => b['id'] == id)) id,
      ],
    );
  }
}

/// A line's words with their marks (or the title's, under [NoteDoc.titleFocus]) before and after a replace, for its
/// Undo.
class Swap {
  final String id;
  final MarkedText before;
  final MarkedText after;

  const Swap(this.id, this.before, this.after);
}

/// A line copied inside KeepFlow: its words with their marks, and its kind, depth and tick.
class DocLine {
  final MarkedText text;
  final String kind;
  final int indent;
  final bool checked;

  const DocLine(this.text, {this.kind = BlockKind.text, this.indent = 0, this.checked = false});

  /// Of a picture or a file only its caption: a copy of the line is no second file.
  factory DocLine.of(DocBlock b) =>
      DocLine(b.marked, kind: b.isAttached ? BlockKind.text : b.kind, indent: b.indent, checked: b.checked);
}

/// What a merge changed on screen.
class Merged {
  /// Blocks whose words or marks are new here, by id.
  final Set<String> texts;
  final bool order;
  final bool title;

  const Merged(this.texts, this.order, this.title);

  bool get any => texts.isNotEmpty || order || title;
}

/// One row of a note as it shows: a block, or the "Ticked" line that ends a list's open items.
class ViewRow {
  /// The block's index in [NoteDoc.blocks]; -1 on a "Ticked" line.
  final int block;
  final int depth;

  /// On a "Ticked" line: the id of the first item of its list, how many are ticked, and whether they are folded away.
  final String list;
  final int ticked;
  final bool folded;

  const ViewRow.block(this.block, this.depth) : list = '', ticked = 0, folded = false;
  const ViewRow.ticked(this.list, this.ticked, this.folded) : block = -1, depth = 0;

  bool get isBlock => block >= 0;

  @override
  bool operator ==(Object other) =>
      other is ViewRow &&
      other.block == block &&
      other.depth == depth &&
      other.list == list &&
      other.ticked == ticked &&
      other.folded == folded;

  @override
  int get hashCode => Object.hash(block, depth, list, ticked, folded);

  @override
  String toString() =>
      isBlock ? 'ViewRow($block, $depth)' : 'ViewRow.ticked($list, $ticked${folded ? ', folded' : ''})';
}

/// A note's title and lines at one moment, to tell what one step changed.
class DocState {
  final String title;
  final Map<String, DocBlock> blocks;

  const DocState(this.title, this.blocks);
}

/// One thing the person did, as the lines it changed: each as it was before and after, null where there was none.
class UndoStep {
  /// A run of typing in one line, which the next letters join.
  static const typing = 'typing';

  /// A shortcut typed at the start of a line, which Backspace there takes back.
  static const shortcut = 'shortcut';

  static const _run = Duration(seconds: 1);

  final Map<String, DocBlock?> before;
  final Map<String, DocBlock?> after;

  /// Null where the step left the title alone.
  final String? titleBefore;
  final String? titleAfter;
  final String tag;
  final DateTime at;

  const UndoStep(this.before, this.after, {this.titleBefore, this.titleAfter, this.tag = '', required this.at});

  /// The one line a run of typing is in, or [NoteDoc.titleFocus].
  String? get line =>
      titleAfter != null && after.isEmpty ? NoteDoc.titleFocus : (titleAfter == null && after.length == 1 ? after.keys.single : null);

  bool get _grows {
    final id = line;
    if (id == NoteDoc.titleFocus) return titleAfter!.length >= titleBefore!.length;
    return (after[id]?.text.length ?? 0) >= (before[id]?.text.length ?? 0);
  }

  /// Whether [next] goes on with this run of typing: the same line, the same way, with no pause.
  bool joins(UndoStep next) =>
      tag == typing &&
      next.tag == typing &&
      line != null &&
      line == next.line &&
      _grows == next._grows &&
      next.at.difference(at) <= _run;

  UndoStep joined(UndoStep next) => UndoStep(
    before,
    next.after,
    titleBefore: titleBefore,
    titleAfter: next.titleAfter,
    tag: tag,
    at: next.at,
  );
}

/// Where the cursor goes after a step was taken back or made again: a line, or the title at [titleAt].
class Undone {
  final Caret? caret;
  final int? titleAt;

  const Undone({this.caret, this.titleAt});
}

/// One person's steps in one sitting. A step whose lines were all changed since by someone else is passed over.
class UndoStack {
  static const most = 300;

  final _undo = <UndoStep>[];
  final _redo = <UndoStep>[];

  bool get canUndo => _undo.isNotEmpty;
  bool get canRedo => _redo.isNotEmpty;

  /// The last step, if nothing was taken back since.
  UndoStep? get last => _redo.isEmpty ? _undo.lastOrNull : null;

  void add(UndoStep step) {
    _redo.clear();
    final last = _undo.lastOrNull;
    if (last != null && last.joins(step)) {
      _undo[_undo.length - 1] = last.joined(step);
    } else {
      _undo.add(step);
      if (_undo.length > most) _undo.removeAt(0);
    }
  }

  Undone? undo(NoteDoc doc) => _move(doc, _undo, _redo, true);

  Undone? redo(NoteDoc doc) => _move(doc, _redo, _undo, false);

  static Undone? _move(NoteDoc doc, List<UndoStep> from, List<UndoStep> to, bool undo) {
    while (from.isNotEmpty) {
      final step = from.removeLast();
      final done = doc.apply(step, undo: undo);
      if (done == null) continue;
      to.add(step);
      return done;
    }
    return null;
  }

  /// [lines] show their links under other titles now ([shown]), and so do the steps that changed them.
  void retitle(Set<String> lines, MarkedText Function(MarkedText) shown) {
    for (final step in [..._undo, ..._redo]) {
      for (final b in [for (final id in lines) ...[step.before[id], step.after[id]]].nonNulls) {
        final now = shown(b.marked);
        b
          ..text = now.text
          ..marks = now.json;
      }
    }
  }

  void clear() {
    _undo.clear();
    _redo.clear();
  }
}

/// A note as it is being written: the title and the blocks in order, apart from any screen.
class NoteDoc {
  static const maxBlocks = 2000;
  static const maxChars = 10000;
  static const titleFocus = 'title';

  static const tooLong = LimitProblem('A line holds up to 10,000 characters. Press Enter to start a new one.');
  static const tooMany = LimitProblem('A note holds up to 2,000 lines. Start another note for the rest.');
  static const titleTooLong = LimitProblem('A title holds up to 10,000 characters.');
  static const tooDeep = LimitProblem('A list goes three levels deep, no further.');
  static const notUnder = LimitProblem(
    'Items go in under items, and bullets and numbers under bullets and numbers, one level at a time.',
  );

  /// Typed at the start of a line, each makes it an item.
  static const boxes = ['[] ', '[ ] '];

  /// Typed at the start of a line of text, each makes it the kind beside it and goes.
  static const shortcuts = [
    ('[] ', BlockKind.check),
    ('[ ] ', BlockKind.check),
    ('## ', BlockKind.h2),
    ('# ', BlockKind.h1),
    ('- ', BlockKind.bullet),
    ('* ', BlockKind.bullet),
    ('1. ', BlockKind.number),
  ];

  final String id;
  final String accountId;
  String? categoryId;
  final String Function() _newId;

  String title;
  final List<DocBlock> blocks;

  /// Whether the note is in the database yet. A new note is written only once it holds a word.
  bool exists;
  String noteStamp;

  /// The stamp of the note's row when the title shown here was written or taken in.
  String _titleStamp;

  final _dirty = <String>{};
  final _removed = <String, DateTime>{};
  bool _titleDirty = false;
  bool _words = false;
  DateTime _titleEdited = DateTime.fromMillisecondsSinceEpoch(0);
  final _pending = <String, Block>{};
  (String, String)? _pendingTitle;

  /// The words of each line in the save that is being written, until [saved] says they are in.
  final _sent = <String, String>{};

  NoteDoc._(this.id, this.accountId, this.categoryId, this.title, this.blocks, this.exists, this.noteStamp, this._newId)
    : _titleStamp = noteStamp;

  /// [list]: its first line is an item.
  factory NoteDoc.fresh({
    required String id,
    required String accountId,
    String? categoryId,
    bool list = false,
    required String Function() newId,
  }) => NoteDoc._(
    id,
    accountId,
    categoryId,
    '',
    [DocBlock(id: newId(), kind: list ? BlockKind.check : BlockKind.text, position: 1, createdAt: isoNow())],
    false,
    '',
    newId,
  );

  factory NoteDoc.load(Note note, Iterable<Block> rows, {required String Function() newId}) {
    final live = [
      for (final b in rows)
        if (b.deletedAt == null) DocBlock.of(b),
    ]..sort(_compare);
    if (live.isEmpty) live.add(DocBlock(id: newId(), position: 1, createdAt: isoNow()));
    return NoteDoc._(note.id, note.accountId, note.categoryId, note.title, live, true, note.updatedAt, newId);
  }

  static int _compare(DocBlock a, DocBlock b) {
    final c = a.position.compareTo(b.position);
    return c != 0 ? c : a.id.compareTo(b.id);
  }

  /// No words. A block of a kind this version does not know is never taken for empty.
  bool get isEmpty => title.trim().isEmpty && blocks.every((b) => BlockKind.wordsOnly(b.kind) && b.text.trim().isEmpty);
  bool get dirty => _titleDirty || _dirty.isNotEmpty || _removed.isNotEmpty;

  int indexOf(String blockId) => blocks.indexWhere((b) => b.id == blockId);

  /// Every block's text, a line each.
  String get body => blocks.map((b) => b.text).join('\n');

  void _touch(DocBlock b) {
    _mark(b);
    _words = true;
  }

  /// Changed, but not in its words: a tick, a move or a depth. Only the block's row is written, not the note's.
  void _mark(DocBlock b) {
    b.edited = DateTime.now();
    _dirty.add(b.id);
  }

  void setTitle(String text) {
    if (text.length > maxChars) throw titleTooLong;
    if (text == title) return;
    title = text;
    _titleDirty = true;
    _titleEdited = DateTime.now();
    _words = true;
  }

  /// Puts [by] in place of each of [found]: a block's id (or [titleFocus]) and a start and an end in its text, in
  /// order. The words put in take the marks of those they replace. All of them or, when a line would grow past its
  /// limit, none.
  List<Swap> replace(List<(String, int, int)> found, String by) {
    final spots = <String, List<(int, int)>>{};
    for (final (id, start, end) in found) {
      (spots[id] ??= []).add((start, end));
    }
    final swaps = <Swap>[];
    for (final MapEntry(key: id, value: at) in spots.entries) {
      final i = indexOf(id);
      if (id != titleFocus && i < 0) continue;
      final before = id == titleFocus ? MarkedText(title) : blocks[i].marked;
      final after = before.replaceAll(at, by);
      if (after.text.length > maxChars) throw id == titleFocus ? titleTooLong : tooLong;
      swaps.add(Swap(id, before, after));
    }
    for (final s in swaps) {
      _put(s.id, s.after);
    }
    return swaps;
  }

  /// Undo of [replace]. A line changed again since is left as it is now.
  void undoReplace(List<Swap> swaps) {
    for (final s in swaps) {
      final i = indexOf(s.id);
      final now = s.id == titleFocus ? MarkedText(title) : (i < 0 ? null : blocks[i].marked);
      if (now == s.after) _put(s.id, s.before);
    }
  }

  void _put(String id, MarkedText m) => id == titleFocus ? setTitle(m.text) : setMarked(indexOf(id), m);

  /// Block [i]'s words become [text]; its marks move with the letters they were on.
  void setText(int i, String text) => setMarked(i, blocks[i].marked.edit(text));

  void setMarked(int i, MarkedText m) {
    if (m.text.length > maxChars) throw tooLong;
    final b = blocks[i];
    final marks = m.json;
    if (b.text == m.text && b.marks == marks) return;
    b
      ..text = m.text
      ..marks = marks;
    _touch(b);
  }

  /// Line [i] as it was before a change that Undo takes back: its kind, words and marks.
  void restoreLine(int i, DocLine was) {
    final b = blocks[i];
    setMarked(i, was.text);
    if (b.isAttached) return;
    final checked = was.kind == BlockKind.check && was.checked;
    if (b.kind == was.kind && b.indent == was.indent && b.checked == checked) return;
    b
      ..kind = was.kind
      ..indent = BlockKind.listed(was.kind) ? was.indent : 0
      ..checked = checked;
    _touch(b);
    _fitDepths(i + 1);
  }

  /// Enter: the text after [offset] becomes a new block below, with the cursor at its start. Its marks go with it.
  Caret split(int i, int offset) {
    final m = blocks[i].marked;
    final (a, b) = m.split(m.letterOf(offset));
    return _lines(i, [a, b], 1, 0);
  }

  /// Backspace at the start of block [i]: it joins the one before, and the cursor sits where they meet.
  Caret? join(int i) {
    if (i <= 0 || i >= blocks.length) return null;
    return _join(i - 1, i);
  }

  /// Delete at the end of block [i]: the next one joins it.
  Caret? joinNext(int i) {
    if (i < 0 || i >= blocks.length - 1) return null;
    return _join(i, i + 1);
  }

  /// Block [from] joins block [into], the line shown above it, which need not be the one before it in order.
  Caret joinTo(int into, int from) => _join(into, from);

  /// Block [bi] joins block [ai]. A line keeps its id, so an empty one is the one that goes: a change made to
  /// the other line on another device still finds it.
  Caret _join(int ai, int bi) {
    final a = blocks[ai];
    final b = blocks[bi];
    final at = a.text.length;
    // A picture or a file is never joined to a line: an empty line beside it goes, and words stay where they are.
    if (a.isAttached || b.isAttached) {
      if (!b.isAttached && b.text.isEmpty) {
        _drop(bi);
        return Caret(ai > bi ? ai - 1 : ai, at);
      }
      if (!a.isAttached && a.text.isEmpty) {
        _drop(ai);
        return Caret(bi > ai ? bi - 1 : bi, 0);
      }
      return Caret(ai, at);
    }
    if (at + b.text.length > maxChars) throw tooLong;
    if (a.text.isEmpty && b.text.isNotEmpty) {
      _drop(ai);
      return Caret(bi > ai ? bi - 1 : bi, 0);
    }
    if (b.text.isNotEmpty) {
      final joined = a.marked + b.marked;
      a
        ..text = joined.text
        ..marks = joined.json;
      _touch(a);
    }
    _drop(bi);
    return Caret(ai > bi ? ai - 1 : ai, at);
  }

  Caret insert(int index, {String text = '', String kind = BlockKind.text, int indent = 0}) {
    if (blocks.length >= maxBlocks) throw tooMany;
    if (text.length > maxChars) throw tooLong;
    final at = index.clamp(0, blocks.length);
    final r = Positions.insert(at > 0 ? blocks[at - 1].position : null, _run(at), 1);
    final b = DocBlock(
      id: _newId(),
      kind: kind,
      indent: indent,
      text: text,
      position: r.fresh.single,
      createdAt: isoNow(),
    );
    _place(r.moved);
    blocks.insert(at, b);
    _touch(b);
    return Caret(at, text.length);
  }

  static const above = -1;
  static const below = 1 << 30;

  /// A picture, a video or a file at the cursor: line [i] at [offset]. It goes between lines, so a cursor inside a
  /// line cuts it there; an empty line stays, below it. [above] and [below] are the places around the whole line,
  /// whatever it holds. There is always a line after it to type in. Gives the index of the new block, whose id is [id].
  int insertAttached(int i, int offset, {required String id, required String kind}) {
    if (blocks.length + 2 > maxBlocks) throw tooMany;
    var at = i.clamp(0, blocks.length - 1);
    final b = blocks[at];
    if (offset == above) {
      // Its own place.
    } else if (offset == below || b.isAttached || offset >= b.text.length && b.text.isNotEmpty) {
      at++;
    } else if (offset > 0) {
      split(at, offset);
      at++;
    }
    final r = Positions.insert(at > 0 ? blocks[at - 1].position : null, _run(at), 1);
    final made = DocBlock(id: id, kind: kind, position: r.fresh.single, createdAt: isoNow());
    _place(r.moved);
    blocks.insert(at, made);
    _touch(made);
    if (at == blocks.length - 1) insert(blocks.length);
    _fitDepths(at + 1);
    return at;
  }

  /// A note always keeps one block to type in: the last one is emptied instead.
  void remove(int i) {
    if (blocks.length == 1) {
      blocks.single.isAttached ? removeWhere({blocks.single.id}) : setText(0, '');
      return;
    }
    _drop(i);
  }

  void move(int from, int to) {
    final b = blocks[from];
    final moves = Positions.moveTo([for (final x in blocks) (x.id, x.position)], b.id, to);
    _place(moves);
    blocks.sort(_compare);
  }

  /// [text] put in place of [start] to [end] of block [i], in one step: each of its lines is a block. It comes
  /// as plain words.
  Caret paste(int i, int start, int end, String text) {
    final old = blocks[i].marked;
    final lines = _split(text);
    final first = old.text.substring(0, start) + lines.first;
    final caretInLast = lines.length == 1 ? first.length : lines.last.length;
    final all = old.replace(old.letterOf(start), old.letterOf(end), text, on: const {}).lines();
    return _lines(i, all, all.length - 1, caretInLast);
  }

  /// A field's new text that holds line breaks (Enter, or a paste): each line is a block. [cursor] is the offset in
  /// [text].
  Caret splitLines(int i, String text, int cursor) =>
      splitMarked(i, blocks[i].marked.edit(text, cursor: cursor), cursor);

  /// As [splitLines], with the marks the field holds. [styles], one for each line, gives lines copied inside
  /// KeepFlow their own kind; a null keeps the kind of the line they come from.
  Caret splitMarked(int i, MarkedText m, int cursor, {List<DocLine?>? styles}) {
    final lines = m.lines();
    var offset = _normal(m.text.substring(0, cursor.clamp(0, m.text.length))).length;
    var line = 0;
    while (line < lines.length - 1 && offset > lines[line].text.length) {
      offset -= lines[line].text.length + 1;
      line++;
    }
    return _lines(i, lines, line, offset, styles);
  }

  static String _normal(String text) => text.replaceAll('\r\n', '\n').replaceAll('\r', '\n');

  static List<String> _split(String text) => _normal(text).split('\n');

  /// Block [i] becomes [lines], the cursor in the line at [line], at [offset]. Block [i] keeps the first line, or
  /// the last when the first is empty (Enter at the start of a line), so a line's id stays with its words; the
  /// others are new blocks above and below it. A new line takes the kind of block [i], or its own from [styles];
  /// one left empty by Enter on a heading is text.
  Caret _lines(int i, List<MarkedText> lines, int line, int offset, [List<DocLine?>? styles]) {
    // Enter in an empty list line steps out a level, and at the top turns it into text.
    final plainEnter = lines.length == 2 && lines.every((l) => l.text.isEmpty) && styles == null;
    if (blocks[i].isListed && blocks[i].text.isEmpty && plainEnter) {
      if (blocks[i].indent > 0) {
        indent(i, -1);
      } else {
        setKind(i, BlockKind.text);
      }
      return Caret(i, 0);
    }
    if (lines.any((l) => l.text.length > maxChars)) throw tooLong;
    if (blocks.length + lines.length - 1 > maxBlocks) throw tooMany;
    final start = i;
    final b = blocks[i];
    // What is typed after a caption is text under the picture, never above it.
    final keep = !b.isAttached && lines.first.text.isEmpty && lines.last.text.isNotEmpty ? lines.length - 1 : 0;
    final kind = b.isAttached ? BlockKind.text : b.kind;
    final depth = b.indent;
    DocLine? styleOf(int k) => styles == null || k >= styles.length ? null : styles[k];
    final m = lines[keep];
    final marks = m.json;
    if (b.text != m.text || b.marks != marks) {
      b
        ..text = m.text
        ..marks = marks;
      _touch(b);
    }
    if (styleOf(keep) case final s?) _style(b, s);
    final made = <DocBlock>[];
    List<DocBlock> make(Iterable<MarkedText> texts, List<double> at) => [
      for (final (k, l) in texts.indexed)
        DocBlock(
          id: _newId(),
          kind: BlockKind.heading(kind) && l.text.isEmpty ? BlockKind.text : kind,
          indent: depth,
          text: l.text,
          marks: l.json,
          position: at[k],
          createdAt: isoNow(),
        ),
    ];
    if (keep > 0) {
      final r = Positions.insert(i > 0 ? blocks[i - 1].position : null, _run(i), keep);
      _place(r.moved);
      final above = make(lines.take(keep), r.fresh);
      blocks.insertAll(i, above);
      made.addAll(above);
      i += keep;
    }
    if (keep < lines.length - 1) {
      final r = Positions.insert(b.position, _run(i + 1), lines.length - 1 - keep);
      _place(r.moved);
      final below = make(lines.skip(keep + 1), r.fresh);
      blocks.insertAll(i + 1, below);
      made.addAll(below);
    }
    for (final (k, n) in made.indexed) {
      final s = styleOf(k < keep ? k : k + 1);
      if (s != null) _style(n, s);
      _touch(n);
    }
    if (styles != null) _fitDepths(start);
    return Caret(start + line, offset);
  }

  void _style(DocBlock b, DocLine s) {
    if (b.isAttached) return;
    b
      ..kind = s.kind
      ..indent = BlockKind.listed(s.kind) ? s.indent : 0
      ..checked = s.kind == BlockKind.check && s.checked;
    _touch(b);
  }

  /// Lines pasted with their depth go at most one level under the list line above them.
  /// Lines from [from] on that sit further in than the line above allows come out to where they fit.
  void _fitDepths(int from) {
    for (var k = math.max(0, from); k < blocks.length; k++) {
      final b = blocks[k];
      if (!b.isListed) continue;
      final most = k > 0 && blocks[k - 1].holds(b) ? blocks[k - 1].indent + 1 : 0;
      final fit = math.max(0, math.min(b.indent, math.min(most, BlockKind.maxIndent)));
      if (fit != b.indent) {
        b.indent = fit;
        _mark(b);
      }
    }
  }

  List<(String, double)> _run(int from) => [for (final b in blocks.skip(from)) (b.id, b.position)];

  void _place(Map<String, double> moves) {
    for (final b in blocks) {
      final p = moves[b.id];
      if (p != null && p != b.position) {
        b.position = p;
        b.edited = DateTime.now();
        _dirty.add(b.id);
      }
    }
  }

  void _drop(int i) {
    final b = blocks.removeAt(i);
    _dirty.remove(b.id);
    _pending.remove(b.id);
    if (b.stamp.isNotEmpty) _removed[b.id] = DateTime.now();
    _words = true;
  }

  // ------------------------------------------------------------------ lists

  /// The end (not included) of list line [i]'s children: the list lines after it that are indented further.
  int childrenEnd(int i) {
    final b = blocks[i];
    var end = i + 1;
    if (!b.isListed) return end;
    while (end < blocks.length && b.holds(blocks[end]) && blocks[end].indent > b.indent) {
      end++;
    }
    return end;
  }

  /// The list lines line [i] sits under, the nearest first.
  List<int> parentsOf(int i) {
    final out = <int>[];
    if (!blocks[i].isListed) return out;
    var level = blocks[i].indent;
    for (var k = i - 1; k >= 0 && blocks[k].holds(blocks[i]) && level > 0; k--) {
      if (blocks[k].indent < level) {
        out.add(k);
        level = blocks[k].indent;
      }
    }
    return out;
  }

  /// Line [i] becomes [kind]. Only a list line has a depth, and only an item holds a tick. Lines from there on
  /// that no longer fit under the line above come out ([fit] false when more kinds change first).
  void setKind(int i, String kind, {bool fit = true}) {
    final b = blocks[i];
    if (b.kind == kind || b.isAttached) return;
    b.kind = kind;
    if (!BlockKind.listed(kind)) b.indent = 0;
    if (kind != BlockKind.check) b.checked = false;
    _touch(b);
    if (fit) _fitDepths(i);
  }

  /// Lines [lines] (indexes) become [kind], or text when every one is [kind] already. A kind this version does not
  /// know is left as it is.
  void toggleKind(Iterable<int> lines, String kind) {
    final known = [
      for (final k in lines)
        if (BlockKind.wordsOnly(blocks[k].kind)) k,
    ];
    final all = known.every((k) => blocks[k].kind == kind);
    for (final k in known) {
      setKind(k, all ? BlockKind.text : kind, fit: false);
    }
    if (known.isNotEmpty) _fitDepths(known.reduce(math.min));
  }

  void toggleItems(Iterable<int> lines) => toggleKind(lines, BlockKind.check);

  /// Every line of text, bullet and numbered line with words in it becomes an item.
  void everyLineToItem() {
    for (final (k, b) in blocks.indexed) {
      final plain = b.kind == BlockKind.text || b.kind == BlockKind.bullet || b.kind == BlockKind.number;
      if (plain && b.text.trim().isNotEmpty) setKind(k, BlockKind.check, fit: false);
    }
    _fitDepths(0);
  }

  void itemsToText() {
    for (final (k, b) in blocks.indexed) {
      if (b.isItem) setKind(k, BlockKind.text, fit: false);
    }
    _fitDepths(0);
  }

  /// [text] typed into line [i]: one of [shortcuts] just typed at the start of a line of text makes it that kind
  /// and goes. Gives how many letters went from the start. Not for a paste ([shortcut] false), whose "- " stays.
  int typed(int i, String text) => typedMarked(i, blocks[i].marked.edit(text));

  int typedMarked(int i, MarkedText m, {bool shortcut = true}) {
    final hit = shortcut ? shortcutIn(i, m.text) : null;
    if (hit != null) return applyShortcut(i, m, hit);
    setMarked(i, m);
    return 0;
  }

  /// The one of [shortcuts] that [text], line [i]'s new words, has just got at its start.
  (String, String)? shortcutIn(int i, String text) {
    final b = blocks[i];
    if (b.kind != BlockKind.text) return null;
    return shortcuts.where((s) => text.startsWith(s.$1) && !b.text.startsWith(s.$1)).firstOrNull;
  }

  /// Line [i] becomes the kind of [hit], and what was typed for it goes from [m]. Gives how many letters went.
  int applyShortcut(int i, MarkedText m, (String, String) hit) {
    setMarked(i, m.slice(hit.$1.length));
    setKind(i, hit.$2);
    return hit.$1.length;
  }

  /// Undo right after a shortcut: line [i] is text again, with what was typed back at its start.
  void untype(int i, String typed) {
    setMarked(i, MarkedText(typed) + blocks[i].marked);
    setKind(i, BlockKind.text);
  }

  /// Ticks or unticks item [i] (the other way from now when [to] is null) with its children. Unticking it
  /// unticks the items it sits under too. Each changes only its own row.
  void tick(int i, {bool? to}) {
    final b = blocks[i];
    if (!b.isItem) return;
    final v = to ?? !b.checked;
    for (var k = i; k < childrenEnd(i); k++) {
      _check(blocks[k], v);
    }
    if (!v) {
      for (final p in parentsOf(i)) {
        _check(blocks[p], false);
      }
    }
  }

  void _check(DocBlock b, bool v) {
    if (b.checked == v || !b.isItem) return;
    b.checked = v;
    _mark(b);
  }

  /// Every ticked item unticked. Gives their ids, for Undo.
  List<String> untickAll() {
    final ids = <String>[];
    for (final b in blocks) {
      if (b.isItem && b.checked) {
        ids.add(b.id);
        _check(b, false);
      }
    }
    return ids;
  }

  /// Undo of [untickAll]: those ticked again.
  void tickAgain(Iterable<String> ids) {
    final set = ids.toSet();
    for (final b in blocks) {
      if (set.contains(b.id)) _check(b, true);
    }
  }

  /// Tab (+1) and Shift+Tab (-1): item [i] and its children a level in or out. Throws [tooDeep] past three levels,
  /// and [notUnder] further in than one level below the line of its own list that shows above it in [mode].
  void indent(int i, int by, {String mode = CheckedMode.stay}) {
    final b = blocks[i];
    if (!b.isListed || by == 0) return;
    var from = i;
    var end = childrenEnd(i);
    if (by < 0) {
      if (b.indent == 0) return;
    } else {
      for (var k = i; k < end; k++) {
        if (blocks[k].indent + by > BlockKind.maxIndent) throw tooDeep;
      }
      var j = i - 1;
      while (j >= 0 && _apart(i, j, mode)) {
        j--;
      }
      final above = j >= 0 && blocks[j].holds(b) ? blocks[j].indent : -1;
      if (b.indent + by > above + 1) throw notUnder;
      // In under the line that shows above it, not under items that show elsewhere.
      if (j + 1 < i) {
        from = _moveRun(i, end, j + 1);
        end = from + (end - i);
      }
    }
    for (var k = from; k < end; k++) {
      blocks[k].indent = math.max(0, blocks[k].indent + by);
      _mark(blocks[k]);
    }
  }

  /// In Bottom and Hide modes, whether line [k] shows apart from line [i]: one is ticked and the other open.
  bool _apart(int i, int k, String mode) =>
      CheckedMode.known(mode) != CheckedMode.stay &&
      blocks[i].isItem &&
      blocks[k].isItem &&
      blocks[i].checked != blocks[k].checked;

  /// Alt+Up and Alt+Down: line [i] and its children go past the line above (or below), or past a whole item with
  /// its children when it sits at the same depth. Items that show apart in [mode] are passed over. Their depth stays
  /// where it fits. Gives line [i]'s new index, or null when it is at the edge.
  int? moveUnit(int i, {required bool up, String mode = CheckedMode.stay}) {
    final end = childrenEnd(i);
    final level = blocks[i].level;
    if (up) {
      var j = i - 1;
      while (j >= 0 && _apart(i, j, mode)) {
        j--;
      }
      if (j < 0) return null;
      while (j > 0 && (blocks[j].level > level || _apart(i, j, mode))) {
        j--;
      }
      return _moveRun(i, end, j);
    }
    var k = end;
    while (k < blocks.length && _apart(i, k, mode)) {
      k++;
    }
    if (k >= blocks.length) return null;
    final next = blocks[k].level >= level ? childrenEnd(k) : k + 1;
    return _moveRun(i, end, next);
  }

  /// Dragged: line [i] and its children go in before line [to] ([blocks.length] for the end), at [depth] if
  /// given, else at their own. Gives line [i]'s new index, or null when it stays where it is.
  int? moveUnitTo(int i, int to, {int? depth}) {
    final end = childrenEnd(i);
    if (to >= i && to <= end) return null;
    return _moveRun(i, end, to, depth: depth);
  }

  /// Blocks [from] to [end] (not included) go in before block [to], an index outside them, in one step. Only
  /// they get new positions, unless there is no room. An item's depth is made to fit under the line above it.
  int _moveRun(int from, int end, int to, {int? depth}) {
    final run = blocks.sublist(from, end);
    final rest = [...blocks.take(from), ...blocks.skip(end)];
    final at = to > from ? to - run.length : to;
    final r = Positions.insert(at > 0 ? rest[at - 1].position : null, [
      for (final b in rest.skip(at)) (b.id, b.position),
    ], run.length);
    for (final (k, b) in run.indexed) {
      b.position = r.fresh[k];
      _mark(b);
    }
    blocks
      ..clear()
      ..addAll([...rest.take(at), ...run, ...rest.skip(at)]);
    _place(r.moved);
    final head = run.first;
    if (head.isListed) {
      final above = at > 0 && blocks[at - 1].holds(head) ? blocks[at - 1].indent + 1 : 0;
      final want = math.min(depth ?? head.indent, math.min(above, BlockKind.maxIndent));
      final by = want - head.indent;
      if (by != 0) {
        for (final b in run) {
          if (!b.isListed) continue;
          b.indent = (b.indent + by).clamp(0, BlockKind.maxIndent);
          _mark(b);
        }
      }
    }
    return at;
  }

  /// Item [i] and its children out of the note. Gives copies of what went, for Undo.
  List<DocBlock> removeItem(int i) => removeWhere({for (var k = i; k < childrenEnd(i); k++) blocks[k].id});

  /// Every ticked item out of the note. Gives copies of what went, for Undo.
  List<DocBlock> removeTicked() => removeWhere({
    for (final b in blocks)
      if (b.isItem && b.checked) b.id,
  });

  /// The blocks of [ids] out of the note; it keeps one line to type in. Gives copies of what went, for Undo.
  List<DocBlock> removeWhere(Set<String> ids) {
    final gone = [
      for (final b in blocks)
        if (ids.contains(b.id)) b.copy(),
    ];
    if (gone.isEmpty) return gone;
    final list = blocks.firstWhere((b) => ids.contains(b.id)).isItem;
    for (var k = blocks.length - 1; k >= 0; k--) {
      if (ids.contains(blocks[k].id)) _drop(k);
    }
    if (blocks.isEmpty) {
      final b = DocBlock(
        id: _newId(),
        kind: list ? BlockKind.check : BlockKind.text,
        position: gone.last.position + 1,
        createdAt: isoNow(),
      );
      blocks.add(b);
      _touch(b);
    }
    return gone;
  }

  /// Undo of a removal: each comes back where it was, with what it held.
  void bringBack(List<DocBlock> gone) {
    // The empty line left when everything went goes again.
    if (blocks.length == 1 &&
        !blocks.single.isAttached &&
        blocks.single.text.isEmpty &&
        !gone.any((g) => g.id == blocks.single.id)) {
      _drop(0);
    }
    for (final g in gone) {
      if (indexOf(g.id) >= 0) continue;
      _removed.remove(g.id);
      final b = g.copy();
      blocks.add(b);
      _touch(b);
    }
    blocks.sort(_compare);
  }

  /// How many items are ticked, and how many there are.
  (int, int) get tally {
    var items = 0;
    var ticked = 0;
    for (final b in blocks) {
      if (!b.isItem) continue;
      items++;
      if (b.checked) ticked++;
    }
    return (ticked, items);
  }

  /// The rows to show. With [CheckedMode.stay] every block, in order, at its depth. With [CheckedMode.bottom] each
  /// list (a run of items) shows its open items, then a "Ticked" line and its ticked items, unless the list's id
  /// is in [folded]. With [CheckedMode.hide] the ticked items do not show. Only the showing moves: the order of
  /// the blocks stays as it is, so an item unticked is back where it was.
  List<ViewRow> view(String mode, {Set<String> folded = const {}}) {
    final rows = <ViewRow>[];
    final stay = CheckedMode.known(mode) == CheckedMode.stay;
    var i = 0;
    while (i < blocks.length) {
      if (!blocks[i].isItem) {
        rows.add(ViewRow.block(i, blocks[i].level.clamp(0, BlockKind.maxIndent)));
        i++;
        continue;
      }
      var end = i;
      while (end < blocks.length && blocks[end].isItem) {
        end++;
      }
      if (stay) {
        for (var k = i; k < end; k++) {
          rows.add(ViewRow.block(k, blocks[k].indent.clamp(0, BlockKind.maxIndent)));
        }
      } else {
        final ticked = [
          for (var k = i; k < end; k++)
            if (blocks[k].checked) k,
        ];
        _section(rows, [
          for (var k = i; k < end; k++)
            if (!blocks[k].checked) k,
        ]);
        if (mode == CheckedMode.bottom && ticked.isNotEmpty) {
          final list = blocks[i].id;
          final fold = folded.contains(list);
          rows.add(ViewRow.ticked(list, ticked.length, fold));
          if (!fold) _section(rows, ticked);
        }
      }
      i = end;
    }
    return rows;
  }

  /// Items lifted out of their list sit under those of their parents that came with them.
  void _section(List<ViewRow> rows, List<int> items) {
    final here = items.toSet();
    for (final k in items) {
      final depth = parentsOf(k).where(here.contains).length;
      rows.add(ViewRow.block(k, math.min(depth, BlockKind.maxIndent)));
    }
  }

  /// What to write now, or null if nothing is to be written. A note never saved that holds no word is not kept.
  /// The marks are cleared here: [unsaved] puts them back if the write fails.
  DocSave? takeSave() {
    final save = peekSave();
    if (save == null) return null;
    for (final b in save.blocks) {
      _sent[b['id'] as String] = b['text'] as String? ?? '';
    }
    _dirty.clear();
    _removed.clear();
    _titleDirty = false;
    _words = false;
    return save;
  }

  /// What [takeSave] would give, the marks left as they are: what waits in the journal meanwhile.
  DocSave? peekSave() {
    if (!dirty || !exists && isEmpty) return null;
    final rows = exists
        ? [
            for (final b in blocks)
              if (_dirty.contains(b.id)) b,
          ]
        : blocks;
    return DocSave(
      noteId: id,
      accountId: accountId,
      categoryId: categoryId,
      title: _titleDirty || !exists ? title : null,
      words: _words,
      blocks: [for (final b in rows) b.row(accountId, id)],
      removed: _removed.keys.toList(),
    );
  }

  void unsaved(DocSave s) {
    for (final b in s.blocks) {
      _dirty.add(b['id'] as String);
      _sent.remove(b['id']);
    }
    for (final id in s.removed) {
      _removed.putIfAbsent(id, DateTime.now);
    }
    if (s.title != null) _titleDirty = true;
    _words = _words || s.words;
  }

  /// After a save: the stamps the rows now carry in the database. [title]: the save held the title.
  void saved(Map<String, String> stamps, String noteStamp, {bool title = false}) {
    exists = true;
    this.noteStamp = noteStamp;
    if (title) _titleStamp = noteStamp;
    for (final b in blocks) {
      final stamp = stamps[b.id];
      if (stamp == null) continue;
      b.stamp = stamp;
      b.kept = _sent.remove(b.id) ?? b.kept;
    }
  }

  /// Whether stamp [a] is later than [b]; an empty stamp is the earliest.
  static bool _later(String a, String b) =>
      b.isEmpty ? a.isNotEmpty : a.isNotEmpty && DateTime.parse(a).isAfter(DateTime.parse(b));

  /// Takes in what sync brought. The block with the cursor ([focused], or [titleFocus]) is left alone until
  /// [leave]; a block changed here and there keeps the later change. Rows no later than the copy here (this
  /// device's own changes coming back) change nothing.
  Merged merge(Note? note, Iterable<Block> rows, {String? focused}) {
    final now = DateTime.now();
    final byId = {for (final b in blocks) b.id: b};
    final texts = <String>{};
    var order = false;
    for (final r in rows) {
      final local = byId[r.id];
      final theirs = DateTime.tryParse(r.updatedAt) ?? now;
      if (local == null) {
        if (r.deletedAt != null) continue;
        final gone = _removed[r.id];
        if (gone != null) {
          if (gone.isAfter(theirs)) continue;
          _removed.remove(r.id);
        }
        final b = DocBlock.of(r);
        blocks.add(b);
        byId[b.id] = b;
        order = true;
        continue;
      }
      if (!_later(r.updatedAt, local.stamp)) continue;
      // A tick on the line being typed in shows at once when its words are the same: the cursor cannot move.
      final same =
          r.deletedAt == null && r.text == local.text && r.position == local.position && !_dirty.contains(r.id);
      if (r.id == focused && !same) {
        _pending[r.id] = r;
        continue;
      }
      if (_dirty.contains(r.id) && local.edited.isAfter(theirs)) {
        _lose(r, local, mine: false);
        continue;
      }
      if (_dirty.remove(r.id)) _lose(r, local, mine: true);
      if (r.deletedAt != null) {
        blocks.remove(local);
        order = true;
        continue;
      }
      if (local.position != r.position) order = true;
      if (local.text != r.text || local.marks != r.marks || local.kind != r.kind) texts.add(r.id);
      local.take(r);
    }
    if (order) blocks.sort(_compare);
    if (blocks.isEmpty) {
      blocks.add(DocBlock(id: _newId(), position: 1, createdAt: isoNow()));
      order = true;
    }

    var titleChanged = false;
    if (note != null && _later(note.updatedAt, noteStamp)) {
      noteStamp = note.updatedAt;
      categoryId = note.categoryId;
      exists = true;
      if (note.title != title) {
        final theirs = DateTime.tryParse(note.updatedAt) ?? now;
        if (focused == titleFocus) {
          _pendingTitle = (note.title, note.updatedAt);
        } else if (!(_titleDirty && _titleEdited.isAfter(theirs))) {
          title = note.title;
          _titleStamp = note.updatedAt;
          _titleDirty = false;
          titleChanged = true;
        }
      }
    }
    return Merged(texts, order, titleChanged);
  }

  /// The ids of the notes its lines link to.
  Set<String> get linked => {
    for (final b in blocks)
      if (b.marks?.contains('"kind":"note"') ?? false) ...b.marked.noteLinks.map((m) => m.url!),
  };

  /// Links under the titles their notes have now ([shown]), but for the line being typed in. Nothing to save: the
  /// titles are read anew each time. Gives the lines that look different.
  Set<String> retitle(MarkedText Function(MarkedText) shown, {String? focused}) {
    final out = <String>{};
    for (final b in blocks) {
      if (b.id == focused || !(b.marks?.contains('"kind":"note"') ?? false)) continue;
      final now = shown(b.marked);
      if (now.text == b.text && now.json == b.marks) continue;
      if (b.kept == b.text) b.kept = now.text;
      b
        ..text = now.text
        ..marks = now.json;
      out.add(b.id);
    }
    return out;
  }

  /// The cursor left [focus]: a change sync brought meanwhile shows now, unless it was typed over since.
  Merged leave(String focus) {
    if (focus == titleFocus) {
      final p = _pendingTitle;
      _pendingTitle = null;
      if (p == null || _titleDirty || !_later(p.$2, _titleStamp)) return const Merged({}, false, false);
      title = p.$1;
      _titleStamp = p.$2;
      return const Merged({}, false, true);
    }
    final p = _pending.remove(focus);
    final i = indexOf(focus);
    if (p == null || i < 0) return const Merged({}, false, false);
    final local = blocks[i];
    // Typed over since, or saved since: what was typed here is the later change.
    if (_dirty.contains(focus) || !_later(p.updatedAt, local.stamp)) {
      _lose(p, local, mine: false);
      return const Merged({}, false, false);
    }
    if (p.deletedAt != null) {
      blocks.removeAt(i);
      if (blocks.isEmpty) blocks.add(DocBlock(id: _newId(), position: 1, createdAt: isoNow()));
      return const Merged({}, true, false);
    }
    final moved = local.position != p.position;
    final text = local.text != p.text || local.marks != p.marks || local.kind != p.kind;
    local.take(p);
    if (moved) blocks.sort(_compare);
    return Merged({if (text) focus}, moved, false);
  }
  // ------------------------------------------------------------------ words that lost

  final _lost = <(Block, bool)>[];

  /// The change from elsewhere each line's lost words were last kept against, by its stamp: once is enough.
  final _lostTo = <String, String>{};

  /// A line changed here and elsewhere at once: the words that do not show, so they can be kept (decision 12).
  /// Only words the loser wrote are lost: a tick or a move on the words both began with loses nothing.
  void _lose(Block theirs, DocBlock local, {required bool mine}) {
    if (theirs.text == local.text && theirs.deletedAt == null) return;
    final loser = mine ? local.toBlock(accountId, id) : theirs;
    if (loser.deletedAt != null || loser.text.isEmpty || loser.text == local.kept) return;
    if (_lostTo[theirs.id] == theirs.updatedAt) return;
    _lostTo[theirs.id] = theirs.updatedAt;
    _lost.add((loser, mine));
  }

  /// The lines whose words lost to a change from elsewhere since this was last asked, each with whether the words
  /// were this person's own.
  List<(Block, bool)> takeLost() {
    final out = [..._lost];
    _lost.clear();
    return out;
  }

  // ------------------------------------------------------------------ history

  /// The note becomes what a version says: its title and its lines, in their order. A line that is still here
  /// keeps its row, so its reminders and its file stay with it; the lines the version does not have go.
  void putBack(String title, List<VersionLine> lines) {
    if (lines.length > maxBlocks) throw tooMany;
    setTitle(title);
    final byId = {for (final b in blocks) b.id: b};
    final keep = <String>{};
    var position = 0.0;
    for (final l in lines) {
      position += 1;
      final id = l.id == null || keep.contains(l.id) ? _newId() : l.id!;
      keep.add(id);
      final indent = BlockKind.listed(l.kind) ? l.indent.clamp(0, BlockKind.maxIndent) : 0;
      final checked = l.kind == BlockKind.check && l.checked;
      final b = byId[id];
      if (b == null) {
        _removed.remove(id);
        final made = DocBlock(
          id: id,
          kind: l.kind,
          text: l.text,
          marks: l.marks,
          checked: checked,
          indent: indent,
          position: position,
          createdAt: isoNow(),
        );
        blocks.add(made);
        _touch(made);
        continue;
      }
      if (b.text != l.text || b.marks != l.marks || b.kind != l.kind) {
        b
          ..text = l.text
          ..marks = l.marks
          ..kind = l.kind;
        _touch(b);
      }
      if (b.checked != checked || b.indent != indent || b.position != position) {
        b
          ..checked = checked
          ..indent = indent
          ..position = position;
        _mark(b);
      }
    }
    for (var k = blocks.length - 1; k >= 0; k--) {
      if (!keep.contains(blocks[k].id)) _drop(k);
    }
    if (blocks.isEmpty) {
      final b = DocBlock(id: _newId(), position: 1, createdAt: isoNow());
      blocks.add(b);
      _touch(b);
    }
    blocks.sort(_compare);
  }

  // ------------------------------------------------------------------ undo

  DocState get state => DocState(title, {for (final b in blocks) b.id: b.copy()});

  static bool _sameLine(DocBlock a, DocBlock b) =>
      a.kind == b.kind &&
      a.text == b.text &&
      a.marks == b.marks &&
      a.checked == b.checked &&
      a.indent == b.indent &&
      a.position == b.position;

  /// What changed since [was], as one step; null when nothing did.
  UndoStep? since(DocState was, {String tag = '', DateTime? at}) {
    final before = <String, DocBlock?>{};
    final after = <String, DocBlock?>{};
    final now = {for (final b in blocks) b.id: b};
    for (final MapEntry(key: id, value: old) in was.blocks.entries) {
      final b = now[id];
      if (b != null && _sameLine(old, b)) continue;
      before[id] = old;
      after[id] = b?.copy();
    }
    for (final b in blocks) {
      if (was.blocks.containsKey(b.id)) continue;
      before[b.id] = null;
      after[b.id] = b.copy();
    }
    final titled = was.title != title;
    if (before.isEmpty && !titled) return null;
    return UndoStep(
      before,
      after,
      titleBefore: titled ? was.title : null,
      titleAfter: titled ? title : null,
      tag: tag,
      at: at ?? DateTime.now(),
    );
  }

  /// Takes [step] back ([undo]), or makes it again. Each part of a line changes only if it is still as the step
  /// left it, so a change that came from elsewhere meanwhile is never undone. Null when nothing could change.
  Undone? apply(UndoStep step, {required bool undo}) {
    final from = undo ? step.after : step.before;
    final to = undo ? step.before : step.after;
    var did = false;
    var shape = false;
    String? back;
    (String, String, String)? words;

    for (final MapEntry(key: id, value: t) in to.entries) {
      if (t == null || from[id] != null || indexOf(id) >= 0) continue;
      if (blocks.length >= maxBlocks) continue;
      _removed.remove(id);
      final b = t.copy();
      blocks.add(b);
      _touch(b);
      back = id;
      did = shape = true;
    }
    for (final MapEntry(key: id, value: t) in to.entries) {
      final e = from[id];
      final i = indexOf(id);
      if (t == null || e == null || i < 0) continue;
      final b = blocks[i];
      var changed = false;
      if ((e.text != t.text || e.marks != t.marks) && b.text == e.text && b.marks == e.marks) {
        if (e.text != t.text) words ??= (id, e.text, t.text);
        b
          ..text = t.text
          ..marks = t.marks;
        changed = true;
      }
      if (e.kind != t.kind && b.kind == e.kind) {
        b.kind = t.kind;
        changed = true;
      }
      if (changed) _touch(b);
      var moved = false;
      if (e.checked != t.checked && b.checked == e.checked) {
        b.checked = t.checked;
        moved = true;
      }
      if (e.indent != t.indent && b.indent == e.indent) {
        b.indent = t.indent;
        moved = true;
      }
      if (e.position != t.position && b.position == e.position) {
        b.position = t.position;
        moved = true;
      }
      if (moved) _mark(b);
      did = did || changed || moved;
    }
    for (final MapEntry(key: id, value: t) in to.entries) {
      final e = from[id];
      final i = indexOf(id);
      if (t != null || e == null || i < 0) continue;
      // Written in by someone else since: it stays.
      if (blocks[i].text != e.text || blocks[i].kind != e.kind) continue;
      _drop(i);
      did = shape = true;
    }
    if (blocks.isEmpty) {
      final b = DocBlock(id: _newId(), position: 1, createdAt: isoNow());
      blocks.add(b);
      _touch(b);
    }
    blocks.sort(_compare);

    int? titleAt;
    final titleFrom = undo ? step.titleAfter : step.titleBefore;
    final titleTo = undo ? step.titleBefore : step.titleAfter;
    if (titleTo != null && title == titleFrom) {
      titleAt = _cursorAfter(title, titleTo, false);
      setTitle(titleTo);
      did = true;
    }
    if (!did) return null;
    if (back != null) return Undone(caret: Caret(indexOf(back), 0));
    if (words case (final id, final was, final now)) {
      return Undone(caret: Caret(indexOf(id), _cursorAfter(was, now, shape)));
    }
    return Undone(titleAt: titleAt);
  }

  /// Where the cursor sits in [now], which was [was]: after the words that changed, or where they begin when a
  /// line came or went with them ([joint], the place two lines met).
  static int _cursorAfter(String was, String now, bool joint) {
    var start = 0;
    while (start < was.length && start < now.length && was.codeUnitAt(start) == now.codeUnitAt(start)) {
      start++;
    }
    var end = 0;
    while (end < was.length - start &&
        end < now.length - start &&
        was.codeUnitAt(was.length - 1 - end) == now.codeUnitAt(now.length - 1 - end)) {
      end++;
    }
    var at = joint ? start : now.length - end;
    // Never between the two halves of one letter.
    if (at > 0 && at < now.length && (now.codeUnitAt(at) & 0xFC00) == 0xDC00) at--;
    return at;
  }
}
