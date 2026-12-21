import 'dart:convert';

import '../data/models/models.dart';
import 'positions.dart';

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
  }) : edited = edited ?? DateTime.fromMillisecondsSinceEpoch(0);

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
  }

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

/// What a merge changed on screen.
class Merged {
  /// Blocks whose text is new here, by id.
  final Set<String> texts;
  final bool order;
  final bool title;

  const Merged(this.texts, this.order, this.title);

  bool get any => texts.isNotEmpty || order || title;
}

/// A note as it is being written: the title and the blocks in order, apart from any screen.
class NoteDoc {
  static const maxBlocks = 2000;
  static const maxChars = 10000;
  static const titleFocus = 'title';

  static const tooLong = LimitProblem('A line holds up to 10,000 characters. Press Enter to start a new one.');
  static const tooMany = LimitProblem('A note holds up to 2,000 lines. Start another note for the rest.');
  static const titleTooLong = LimitProblem('A title holds up to 10,000 characters.');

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

  NoteDoc._(
    this.id,
    this.accountId,
    this.categoryId,
    this.title,
    this.blocks,
    this.exists,
    this.noteStamp,
    this._newId,
  ) : _titleStamp = noteStamp;

  factory NoteDoc.fresh({
    required String id,
    required String accountId,
    String? categoryId,
    required String Function() newId,
  }) => NoteDoc._(
    id,
    accountId,
    categoryId,
    '',
    [DocBlock(id: newId(), position: 1, createdAt: isoNow())],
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
  bool get isEmpty =>
      title.trim().isEmpty && blocks.every((b) => b.kind == BlockKind.text && b.text.trim().isEmpty);
  bool get dirty => _titleDirty || _dirty.isNotEmpty || _removed.isNotEmpty;

  int indexOf(String blockId) => blocks.indexWhere((b) => b.id == blockId);

  /// Every block's text, a line each.
  String get body => blocks.map((b) => b.text).join('\n');

  void _touch(DocBlock b) {
    b.edited = DateTime.now();
    _dirty.add(b.id);
    _words = true;
  }

  void setTitle(String text) {
    if (text.length > maxChars) throw titleTooLong;
    if (text == title) return;
    title = text;
    _titleDirty = true;
    _titleEdited = DateTime.now();
    _words = true;
  }

  void setText(int i, String text) {
    if (text.length > maxChars) throw tooLong;
    final b = blocks[i];
    if (b.text == text) return;
    b.text = text;
    _touch(b);
  }

  /// Enter: the text after [offset] becomes a new block below, with the cursor at its start.
  Caret split(int i, int offset) {
    final text = blocks[i].text;
    return _lines(i, [text.substring(0, offset), text.substring(offset)], 1, 0);
  }

  /// Backspace at the start of block [i]: it joins the one before, and the cursor sits where they meet.
  Caret? join(int i) {
    if (i <= 0 || i >= blocks.length) return null;
    return _join(i - 1);
  }

  /// Delete at the end of block [i]: the next one joins it.
  Caret? joinNext(int i) {
    if (i < 0 || i >= blocks.length - 1) return null;
    return _join(i);
  }

  /// Block [i + 1] joins block [i]. A line keeps its id, so an empty one is the one that goes: a change made to
  /// the other line on another device still finds it.
  Caret _join(int i) {
    final a = blocks[i];
    final b = blocks[i + 1];
    final at = a.text.length;
    if (at + b.text.length > maxChars) throw tooLong;
    if (a.text.isEmpty && b.text.isNotEmpty) {
      _drop(i);
      return Caret(i, 0);
    }
    if (b.text.isNotEmpty) {
      a.text += b.text;
      _touch(a);
    }
    _drop(i + 1);
    return Caret(i, at);
  }

  Caret insert(int index, {String text = ''}) {
    if (blocks.length >= maxBlocks) throw tooMany;
    if (text.length > maxChars) throw tooLong;
    final at = index.clamp(0, blocks.length);
    final r = Positions.insert(at > 0 ? blocks[at - 1].position : null, _run(at), 1);
    final b = DocBlock(id: _newId(), text: text, position: r.fresh.single, createdAt: isoNow());
    _place(r.moved);
    blocks.insert(at, b);
    _touch(b);
    return Caret(at, text.length);
  }

  /// A note always keeps one block to type in: the last one is emptied instead.
  void remove(int i) {
    if (blocks.length == 1) {
      setText(0, '');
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

  /// [text] put in place of [start] to [end] of block [i], in one step: each of its lines is a block.
  Caret paste(int i, int start, int end, String text) {
    final old = blocks[i].text;
    final lines = _split(text);
    final first = old.substring(0, start) + lines.first;
    final caretInLast = lines.length == 1 ? first.length : lines.last.length;
    final all = [first, ...lines.skip(1)];
    all[all.length - 1] += old.substring(end);
    return _lines(i, all, all.length - 1, caretInLast);
  }

  /// A field's new text that holds line breaks (Enter, or a paste): each line is a block. [cursor] is the offset in
  /// [text].
  Caret splitLines(int i, String text, int cursor) {
    final lines = _split(text);
    var offset = _normal(text.substring(0, cursor.clamp(0, text.length))).length;
    var line = 0;
    while (line < lines.length - 1 && offset > lines[line].length) {
      offset -= lines[line].length + 1;
      line++;
    }
    return _lines(i, lines, line, offset);
  }

  static String _normal(String text) => text.replaceAll('\r\n', '\n').replaceAll('\r', '\n');

  static List<String> _split(String text) => _normal(text).split('\n');

  /// Block [i] becomes [lines], the cursor in the line at [line], at [offset]. Block [i] keeps the first line, or
  /// the last when the first is empty (Enter at the start of a line), so a line's id stays with its words; the
  /// others are new blocks above and below it.
  Caret _lines(int i, List<String> lines, int line, int offset) {
    if (lines.any((l) => l.length > maxChars)) throw tooLong;
    if (blocks.length + lines.length - 1 > maxBlocks) throw tooMany;
    final start = i;
    final keep = lines.first.isEmpty && lines.last.isNotEmpty ? lines.length - 1 : 0;
    final b = blocks[i];
    if (b.text != lines[keep]) {
      b.text = lines[keep];
      _touch(b);
    }
    List<DocBlock> make(Iterable<String> texts, List<double> at) => [
      for (final (k, line) in texts.indexed)
        DocBlock(id: _newId(), kind: b.kind, indent: b.indent, text: line, position: at[k], createdAt: isoNow()),
    ];
    if (keep > 0) {
      final r = Positions.insert(i > 0 ? blocks[i - 1].position : null, _run(i), keep);
      _place(r.moved);
      final made = make(lines.take(keep), r.fresh);
      blocks.insertAll(i, made);
      made.forEach(_touch);
      i += keep;
    }
    if (keep < lines.length - 1) {
      final r = Positions.insert(b.position, _run(i + 1), lines.length - 1 - keep);
      _place(r.moved);
      final made = make(lines.skip(keep + 1), r.fresh);
      blocks.insertAll(i + 1, made);
      made.forEach(_touch);
    }
    return Caret(start + line, offset);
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

  /// What to write now, or null if nothing is to be written. A note never saved that holds no word is not kept.
  /// The marks are cleared here: [unsaved] puts them back if the write fails.
  DocSave? takeSave() {
    final save = peekSave();
    if (save == null) return null;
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
      b.stamp = stamps[b.id] ?? b.stamp;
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
      if (r.id == focused) {
        _pending[r.id] = r;
        continue;
      }
      if (_dirty.contains(r.id) && local.edited.isAfter(theirs)) continue;
      _dirty.remove(r.id);
      if (r.deletedAt != null) {
        blocks.remove(local);
        order = true;
        continue;
      }
      if (local.position != r.position) order = true;
      if (local.text != r.text) texts.add(r.id);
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
    if (_dirty.contains(focus) || !_later(p.updatedAt, local.stamp)) return const Merged({}, false, false);
    if (p.deletedAt != null) {
      blocks.removeAt(i);
      if (blocks.isEmpty) blocks.add(DocBlock(id: _newId(), position: 1, createdAt: isoNow()));
      return const Merged({}, true, false);
    }
    final moved = local.position != p.position;
    final text = local.text != p.text;
    local.take(p);
    if (moved) blocks.sort(_compare);
    return Merged({if (text) focus}, moved, false);
  }
}
