import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart' show DateFormat;
import 'package:provider/provider.dart';

import '../../core/category_icons.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/formatters.dart';
import '../../core/utils/text_direction.dart';
import '../../data/models/models.dart';
import '../../data/repositories/app_repository.dart';
import '../../data/repositories/note_repository.dart';
import '../../state/app_controller.dart';
import '../../state/category_tree.dart';
import '../../state/note_doc.dart';
import 'note_actions.dart';

/// One block's field. The field with the cursor goes with the cursor when lines split or join (see _carry), so
/// what is typed next never lands in another field: [id] is the block it shows now.
class _Field {
  String id;
  final TextEditingController text;
  final FocusNode focus;
  final GlobalKey key = GlobalKey();

  _Field(this.id, this.text, this.focus);

  void dispose() {
    text.dispose();
    focus.dispose();
  }
}

/// An open note: the title and the body as one sheet, saved by itself a moment after typing stops.
class NoteEditor extends StatefulWidget {
  final String noteId;

  /// Where a note that is not written yet goes; null to close an id that is not in the database.
  final Place? newIn;

  /// Beside a list, rather than a page of its own.
  final bool pane;
  final VoidCallback onClose;
  final ValueChanged<Place> onGo;

  const NoteEditor({
    super.key,
    required this.noteId,
    required this.onClose,
    required this.onGo,
    this.newIn,
    this.pane = false,
  });

  @override
  State<NoteEditor> createState() => _NoteEditorState();
}

class _NoteEditorState extends State<NoteEditor> {
  late final AppController _app = context.read<AppController>();
  late ScaffoldMessengerState _messenger;
  late final AppLifecycleListener _life;

  NoteDoc? _doc;
  Note? _note;
  bool _readOnly = true;
  bool _closing = false;
  bool _left = false;
  bool _disposed = false;

  /// Changed here since it opened: only then may leaving an empty note put it in the trash.
  bool _typed = false;

  /// Still on screen: false from the start of [dispose], where [mounted] is still true.
  bool get _alive => mounted && !_disposed;

  final _title = TextEditingController();
  late final FocusNode _titleFocus = FocusNode(onKeyEvent: _onTitleKey);
  final _fields = <String, _Field>{};
  final _bodyFocus = FocusNode(debugLabel: 'note body');
  final _scroll = ScrollController();

  /// The block or the title the cursor is in.
  String? _focused;

  /// Whole blocks selected, from the first to the second index as the person went.
  (int, int)? _blocks;

  Timer? _timer;
  Future<void>? _saving;
  DocSave? _inflight;
  int _arrivals = 0;
  DateTime? _edited;
  String? _lastProblem;

  @override
  void initState() {
    super.initState();
    _arrivals = _app.arrivals;
    _app.addListener(_onApp);
    _life = AppLifecycleListener(
      onStateChange: (s) {
        if (s != AppLifecycleState.resumed) unawaited(_save());
      },
    );
    _titleFocus.addListener(() => _focusChanged(NoteDoc.titleFocus, _titleFocus.hasFocus));
    unawaited(_load());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _messenger = ScaffoldMessenger.of(context);
  }

  @override
  void dispose() {
    _disposed = true;
    _app.removeListener(_onApp);
    _life.dispose();
    // Left without closing: by the path, the browser's back, or another note opened in its place.
    if (!_left) unawaited(_leave());
    _title.dispose();
    _titleFocus.dispose();
    _bodyFocus.dispose();
    _scroll.dispose();
    for (final f in _fields.values) {
      f.dispose();
    }
    super.dispose();
  }

  // ------------------------------------------------------------------ loading

  Future<void> _load() async {
    final note = await _app.notes.note(widget.noteId);
    if (!mounted) return;
    final NoteDoc doc;
    if (note == null || note.deletedAt != null) {
      final place = widget.newIn;
      if (!_app.isFresh(widget.noteId) || place == null || note != null) {
        _left = true;
        widget.onClose();
        return;
      }
      doc = NoteDoc.fresh(
        id: widget.noteId,
        accountId: place.accountId!,
        categoryId: place.categoryId,
        newId: AppRepository.newId,
      );
    } else {
      doc = NoteDoc.load(note, await _app.notes.blocks(note.id), newId: AppRepository.newId);
      if (!mounted) return;
    }
    _note = note;
    _edited = note?.editedAt;
    _readOnly = note?.trashedAt != null || !(_app.tree.account(doc.accountId)?.canEdit ?? false);
    _title.text = doc.title;
    setState(() => _doc = doc);
    _syncFields();
    if (!_readOnly) {
      if (note == null) {
        _focusAt(const Caret(0, 0));
      } else if (doc.title.isEmpty && doc.body.isEmpty) {
        _titleFocus.requestFocus();
      }
    }
  }

  _Field _field(DocBlock b) => _fields.putIfAbsent(b.id, () {
    late final _Field f;
    f = _Field(
      b.id,
      TextEditingController(text: b.text),
      FocusNode(debugLabel: 'block', onKeyEvent: (_, e) => _onBlockKey(f.id, e)),
    );
    f.focus.addListener(() => _focusChanged(f.id, f.focus.hasFocus));
    return f;
  });

  /// The field of block [from], which has the cursor, now shows the block the cursor is in after an edit.
  void _carry(String from, Caret c) {
    final doc = _doc!;
    final to = doc.blocks[c.block.clamp(0, doc.blocks.length - 1)].id;
    final f = _fields[from];
    if (from == to || f == null) return;
    _fields.remove(from);
    final old = _fields.remove(to);
    if (old != null) WidgetsBinding.instance.addPostFrameCallback((_) => old.dispose());
    f.id = to;
    _fields[to] = f;
    if (_focused == from) _focused = to;
    // The cursor left the block it was in: a change that came for it meanwhile shows now.
    if (doc.indexOf(from) >= 0) doc.leave(from);
  }

  /// After the blocks changed shape: a field for each, each showing its block's text.
  void _syncFields() {
    final doc = _doc;
    if (doc == null) return;
    final live = <String>{};
    for (final b in doc.blocks) {
      live.add(b.id);
      final f = _field(b);
      if (f.text.text != b.text) {
        final at = f.text.selection.baseOffset;
        f.text.value = TextEditingValue(
          text: b.text,
          selection: TextSelection.collapsed(offset: at < 0 ? b.text.length : math.min(at, b.text.length)),
        );
      }
    }
    final gone = [
      for (final id in _fields.keys)
        if (!live.contains(id)) id,
    ];
    for (final id in gone) {
      final f = _fields.remove(id)!;
      WidgetsBinding.instance.addPostFrameCallback((_) => f.dispose());
    }
    if (_alive) setState(() {});
  }

  void _focusAt(Caret c) {
    final doc = _doc;
    if (doc == null || doc.blocks.isEmpty) return;
    final b = doc.blocks[c.block.clamp(0, doc.blocks.length - 1)];
    final f = _field(b);
    f.text.selection = TextSelection.collapsed(offset: c.offset.clamp(0, f.text.text.length));
    _clearBlocks();
    // At once when the field is built, so the next key goes to it; shown once the lines are laid out.
    final now = f.focus.context != null;
    if (now) f.focus.requestFocus();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_alive || _fields[f.id] != f) return;
      if (!now) f.focus.requestFocus();
      final ctx = f.key.currentContext;
      if (ctx == null) return;
      Scrollable.ensureVisible(ctx, alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd);
      Scrollable.ensureVisible(ctx, alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtStart);
    });
  }

  // ------------------------------------------------------------------ typing

  void _tell(String message) {
    if (_lastProblem == message) return;
    _lastProblem = message;
    _messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
    Timer(const Duration(seconds: 4), () => _lastProblem = null);
  }

  void _onTitle(String text) {
    final doc = _doc!;
    // The title is one line: a line break typed or pasted in it is a space.
    final clean = text.replaceAll(RegExp(r'[\r\n]+'), ' ');
    try {
      doc.setTitle(clean);
      if (clean != text) {
        _title.value = TextEditingValue(text: clean, selection: TextSelection.collapsed(offset: clean.length));
      }
    } on LimitProblem catch (p) {
      _title.value = TextEditingValue(
        text: doc.title,
        selection: TextSelection.collapsed(offset: doc.title.length),
      );
      _tell(p.message);
    }
    _changed(structure: false);
  }

  void _onText(String id, String text) {
    final doc = _doc!;
    final i = doc.indexOf(id);
    final f = _fields[id];
    if (i < 0 || f == null) return;
    try {
      if (text.contains('\n') || text.contains('\r')) {
        final cursor = f.text.selection.baseOffset < 0 ? text.length : f.text.selection.baseOffset;
        final caret = doc.splitLines(i, text, cursor);
        _carry(id, caret);
        _syncFields();
        _focusAt(caret);
        _changed(structure: true);
        return;
      }
      doc.setText(i, text);
    } on LimitProblem catch (p) {
      final old = doc.blocks[i].text;
      f.text.value = TextEditingValue(
        text: old,
        selection: TextSelection.collapsed(offset: old.length),
      );
      _tell(p.message);
    }
    _changed(structure: false);
  }

  void _changed({required bool structure}) {
    _typed = true;
    _journal();
    _timer?.cancel();
    _timer = Timer(const Duration(milliseconds: 400), () => unawaited(_save()));
    if (structure && _alive) setState(() {});
  }

  /// What is typed and not written yet waits in the settings, which on the web are written at once: a tab
  /// closed in the middle of a word loses nothing (see AppController._replayDraft).
  void _journal() {
    final doc = _doc;
    if (doc == null || _readOnly) return;
    final now = doc.peekSave();
    final inflight = _inflight;
    final all = inflight == null ? now : (now == null ? inflight : inflight.then(now));
    unawaited(_app.settings.setNoteDraft(doc.id, all?.toJson()));
  }

  Future<void> _save() {
    _timer?.cancel();
    return _saving ??= _saveAll().whenComplete(() {
      _saving = null;
      // More to write (typed meanwhile, or the write failed): again in a moment, while the note is open.
      if (!_disposed && !_left && _doc?.peekSave() != null) {
        _timer = Timer(const Duration(milliseconds: 400), () => unawaited(_save()));
      }
    });
  }

  Future<void> _saveAll() async {
    while (true) {
      final doc = _doc;
      if (doc == null || _readOnly) return;
      final s = doc.takeSave();
      if (s == null) break;
      _inflight = s;
      try {
        final (stamps, stamp) = await _app.saveDoc(s);
        doc.saved(stamps, stamp, title: s.title != null);
        if (s.words) _edited = DateTime.now();
      } catch (e) {
        doc.unsaved(s);
        _inflight = null;
        _journal();
        // No words in the log: only what went wrong.
        debugPrint('KeepFlow: a note was not saved yet (${e.runtimeType})');
        if (_alive) _tell('Not saved yet. It is kept on this screen and tried again.');
        return;
      }
      _inflight = null;
    }
    _journal();
    if (_alive) setState(() {});
  }

  /// Everything written; an emptied note goes to the trash, where it can still be restored.
  Future<void> _leave() async {
    _left = true;
    _timer?.cancel();
    final doc = _doc;
    if (doc == null || _readOnly) return;
    await _save();
    final note = await _app.notes.note(doc.id);
    if (_typed && note != null && note.trashedAt == null && note.deletedAt == null && doc.isEmpty) {
      await _app.trashNote(note);
      _messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: const Text('Empty note deleted'),
            duration: const Duration(seconds: 6),
            action: SnackBarAction(label: 'Undo', onPressed: () => _app.untrashNote(note)),
          ),
        );
    }
  }

  Future<void> _close() async {
    if (_closing) return;
    _closing = true;
    await _leave();
    widget.onClose();
  }

  // ------------------------------------------------------------------ sync

  void _onApp() {
    if (_app.arrivals == _arrivals) return;
    _arrivals = _app.arrivals;
    unawaited(_takeArrivals());
  }

  Future<void> _takeArrivals() async {
    final doc = _doc;
    if (doc == null) return;
    final note = await _app.notes.note(doc.id);
    if (note == null || !mounted) return;
    if (note.deletedAt != null || (note.trashedAt != null && _note?.trashedAt == null)) {
      _left = true;
      _timer?.cancel();
      _messenger.showSnackBar(const SnackBar(content: Text('This note was deleted on another device')));
      widget.onClose();
      return;
    }
    final rows = await _app.notes.blocks(doc.id, removed: true);
    if (!mounted) return;
    final merged = doc.merge(note, rows, focused: _focused);
    _note = note;
    _edited = note.editedAt;
    _apply(merged);
  }

  void _apply(Merged m) {
    final doc = _doc!;
    if (m.title && !_titleFocus.hasFocus) _title.text = doc.title;
    if (m.order || m.texts.isNotEmpty) _syncFields();
    if (_alive) setState(() {});
  }

  void _focusChanged(String id, bool has) {
    if (_disposed) return;
    if (has) {
      _focused = id;
      if (_blocks != null) setState(() => _blocks = null);
      return;
    }
    if (_focused == id) _focused = null;
    final doc = _doc;
    if (doc == null) return;
    final m = doc.leave(id);
    if (m.any) {
      if (m.title) _title.text = doc.title;
      _syncFields();
    }
  }

  // ------------------------------------------------------------------ keys

  bool get _composing {
    final f = _focused == null ? null : _fields[_focused];
    return f != null && f.text.value.composing.isValid;
  }

  RenderEditable? _render(_Field f) {
    RenderEditable? found;
    void visit(Element e) {
      if (found != null) return;
      final r = e.renderObject;
      if (r is RenderEditable) {
        found = r;
        return;
      }
      e.visitChildElements(visit);
    }

    (f.key.currentContext as Element?)?.visitChildElements(visit);
    return found;
  }

  /// Whether the cursor is on the first (or last) line the field shows, wrapped lines counted.
  bool _onEdgeLine(_Field f, {required bool first}) {
    final r = _render(f);
    if (r == null) return true;
    final caret = r.getLocalRectForCaret(TextPosition(offset: f.text.selection.extentOffset));
    final edge = r.getLocalRectForCaret(TextPosition(offset: first ? 0 : f.text.text.length));
    return (caret.top - edge.top).abs() < r.preferredLineHeight / 2;
  }

  bool get _ctrl => HardwareKeyboard.instance.isControlPressed || HardwareKeyboard.instance.isMetaPressed;

  KeyEventResult _onTitleKey(FocusNode _, KeyEvent e) {
    if (e is! KeyDownEvent && e is! KeyRepeatEvent) return KeyEventResult.ignored;
    final key = e.logicalKey;
    final keys = HardwareKeyboard.instance;
    if (key == LogicalKeyboardKey.enter || key == LogicalKeyboardKey.numpadEnter) {
      _focusAt(const Caret(0, 0));
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowDown && !keys.isShiftPressed && !keys.isAltPressed) {
      final sel = _title.selection;
      if (sel.isCollapsed && sel.baseOffset == _title.text.length) {
        _focusAt(const Caret(0, 0));
        return KeyEventResult.handled;
      }
    }
    return KeyEventResult.ignored;
  }

  KeyEventResult _onBlockKey(String id, KeyEvent e) {
    if (e is! KeyDownEvent && e is! KeyRepeatEvent) return KeyEventResult.ignored;
    final doc = _doc;
    final f = _fields[id];
    if (doc == null || f == null || _composing) return KeyEventResult.ignored;
    final i = doc.indexOf(id);
    if (i < 0) return KeyEventResult.ignored;
    final keys = HardwareKeyboard.instance;
    final key = e.logicalKey;
    final sel = f.text.selection;
    final text = f.text.text;
    final collapsed = sel.isValid && sel.isCollapsed;
    final atStart = collapsed && sel.baseOffset == 0;
    final atEnd = collapsed && sel.baseOffset == text.length;
    final rtl = directionOf(text, Directionality.of(context)) == TextDirection.rtl;
    final plain = !keys.isShiftPressed && !keys.isAltPressed && !_ctrl;

    try {
      if (key == LogicalKeyboardKey.backspace && atStart && !_readOnly && !_ctrl) {
        if (i == 0) return text.isEmpty && doc.blocks.length > 1 ? _removeEmpty(id, i) : KeyEventResult.handled;
        final caret = doc.join(i)!;
        _carry(id, caret);
        _syncFields();
        _focusAt(caret);
        _changed(structure: true);
        return KeyEventResult.handled;
      }
      // Alt+Delete is the note's own key: it goes on to the trash, not to the next line.
      final join = !_ctrl && !keys.isAltPressed;
      if (key == LogicalKeyboardKey.delete && atEnd && !_readOnly && i < doc.blocks.length - 1 && join) {
        final caret = doc.joinNext(i)!;
        _carry(id, caret);
        _syncFields();
        _focusAt(caret);
        _changed(structure: true);
        return KeyEventResult.handled;
      }
    } on LimitProblem catch (p) {
      _tell(p.message);
      return KeyEventResult.handled;
    }

    if (key == LogicalKeyboardKey.arrowUp && !keys.isAltPressed && !_ctrl && _onEdgeLine(f, first: true)) {
      if (keys.isShiftPressed) {
        if (sel.extentOffset != 0) return KeyEventResult.ignored;
        _selectBlocks(i, math.max(0, i - 1));
        return KeyEventResult.handled;
      }
      if (i == 0) {
        _titleFocus.requestFocus();
        _title.selection = TextSelection.collapsed(offset: _title.text.length);
      } else {
        _focusAt(Caret(i - 1, doc.blocks[i - 1].text.length));
      }
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowDown && !keys.isAltPressed && !_ctrl && _onEdgeLine(f, first: false)) {
      if (keys.isShiftPressed) {
        if (sel.extentOffset != text.length) return KeyEventResult.ignored;
        _selectBlocks(i, math.min(doc.blocks.length - 1, i + 1));
        return KeyEventResult.handled;
      }
      if (i < doc.blocks.length - 1) _focusAt(Caret(i + 1, 0));
      return KeyEventResult.handled;
    }
    final back = rtl ? LogicalKeyboardKey.arrowRight : LogicalKeyboardKey.arrowLeft;
    final forward = rtl ? LogicalKeyboardKey.arrowLeft : LogicalKeyboardKey.arrowRight;
    if (key == back && plain && atStart && i > 0) {
      _focusAt(Caret(i - 1, doc.blocks[i - 1].text.length));
      return KeyEventResult.handled;
    }
    if (key == forward && plain && atEnd && i < doc.blocks.length - 1) {
      _focusAt(Caret(i + 1, 0));
      return KeyEventResult.handled;
    }
    // A second Ctrl+A, once the line is all selected, takes in every line.
    if (key == LogicalKeyboardKey.keyA && _ctrl && !keys.isShiftPressed) {
      if (text.isEmpty || (sel.start == 0 && sel.end == text.length)) {
        _selectBlocks(0, doc.blocks.length - 1);
        return KeyEventResult.handled;
      }
    }
    return KeyEventResult.ignored;
  }

  KeyEventResult _removeEmpty(String id, int i) {
    _doc!.remove(i);
    final caret = Caret(math.min(i, _doc!.blocks.length - 1), 0);
    _carry(id, caret);
    _syncFields();
    _focusAt(caret);
    _changed(structure: true);
    return KeyEventResult.handled;
  }

  void _selectBlocks(int anchor, int extent) {
    setState(() => _blocks = (anchor, extent));
    _bodyFocus.requestFocus();
  }

  void _clearBlocks() {
    if (_blocks != null && mounted) setState(() => _blocks = null);
  }

  (int, int) get _range {
    final (a, b) = _blocks!;
    return (math.min(a, b), math.max(a, b));
  }

  String get _selectedText {
    final (lo, hi) = _range;
    return [for (final b in _doc!.blocks.sublist(lo, hi + 1)) b.text].join('\n');
  }

  void _deleteBlocks() {
    final doc = _doc!;
    final (lo, hi) = _range;
    for (var k = hi; k >= lo; k--) {
      doc.remove(k);
    }
    _blocks = null;
    _syncFields();
    _focusAt(Caret(math.min(lo, doc.blocks.length - 1), 0));
    _changed(structure: true);
  }

  KeyEventResult _onBodyKey(FocusNode _, KeyEvent e) {
    if (_blocks == null || (e is! KeyDownEvent && e is! KeyRepeatEvent)) return KeyEventResult.ignored;
    final doc = _doc!;
    final keys = HardwareKeyboard.instance;
    final key = e.logicalKey;
    final (anchor, extent) = _blocks!;
    final last = doc.blocks.length - 1;
    if (keys.isShiftPressed && key == LogicalKeyboardKey.arrowUp) {
      setState(() => _blocks = (anchor, math.max(0, extent - 1)));
    } else if (keys.isShiftPressed && key == LogicalKeyboardKey.arrowDown) {
      setState(() => _blocks = (anchor, math.min(last, extent + 1)));
    } else if (_ctrl && key == LogicalKeyboardKey.keyA) {
      setState(() => _blocks = (0, last));
    } else if (_ctrl && (key == LogicalKeyboardKey.keyC || key == LogicalKeyboardKey.keyX)) {
      unawaited(Clipboard.setData(ClipboardData(text: _selectedText)));
      if (key == LogicalKeyboardKey.keyX && !_readOnly) _deleteBlocks();
    } else if ((key == LogicalKeyboardKey.backspace || key == LogicalKeyboardKey.delete) && !_readOnly) {
      _deleteBlocks();
    } else if (key == LogicalKeyboardKey.escape ||
        key == LogicalKeyboardKey.arrowUp ||
        key == LogicalKeyboardKey.arrowDown) {
      _focusAt(Caret(extent, 0));
    } else if (keys.isShiftPressed || keys.isAltPressed || keys.isControlPressed || keys.isMetaPressed) {
      return KeyEventResult.ignored;
    } else {
      _focusAt(Caret(extent, doc.blocks[extent].text.length));
      return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  /// Esc and the shortcuts of the note's actions, wherever the cursor is in it.
  KeyEventResult _onKey(FocusNode _, KeyEvent e) {
    if (e is! KeyDownEvent) return KeyEventResult.ignored;
    final key = e.logicalKey;
    if (key == LogicalKeyboardKey.escape) {
      if (_blocks != null) return KeyEventResult.ignored;
      unawaited(_close());
      return KeyEventResult.handled;
    }
    // A note begun here has no row yet: each action writes it first (see _written).
    if (!HardwareKeyboard.instance.isAltPressed || _ctrl || _readOnly) return KeyEventResult.ignored;
    final Future<void> Function()? action = switch (key) {
      LogicalKeyboardKey.keyP => _pin,
      LogicalKeyboardKey.keyC => _colour,
      LogicalKeyboardKey.keyM => _move,
      LogicalKeyboardKey.keyA => _archive,
      LogicalKeyboardKey.delete => _delete,
      _ => null,
    };
    if (action == null) return KeyEventResult.ignored;
    unawaited(action());
    return KeyEventResult.handled;
  }

  // ------------------------------------------------------------------ actions

  /// An action needs the note in the database: a new note is written first, if it holds a word.
  Future<Note?> _written({bool quiet = false}) async {
    await _save();
    final doc = _doc;
    final n = doc == null ? null : _note = await _app.notes.note(doc.id);
    if (n == null && !quiet) _tell('Write something first: an empty note is not kept.');
    return n;
  }

  /// After an action on the note's row: its place too, for the path above it.
  Future<void> _refresh() async {
    final n = await _app.notes.note(widget.noteId);
    if (!_alive || n == null) return;
    _doc?.categoryId = n.categoryId;
    setState(() => _note = n);
  }

  Future<void> _pin() async {
    final n = await _written();
    if (n == null) return;
    await _app.pinNote(n, !n.pinned);
    await _refresh();
  }

  Future<void> _colour() async {
    final n = await _written();
    if (n == null || !mounted) return;
    await colourNote(context, n);
    await _refresh();
  }

  Future<void> _move() async {
    final n = await _written();
    if (n == null || !mounted) return;
    await moveNote(context, n);
    await _refresh();
  }

  Future<void> _archive() async {
    final n = await _written();
    if (n == null || !mounted) return;
    _left = true;
    await archiveNote(context, n);
    widget.onClose();
  }

  Future<void> _delete() async {
    final n = await _written(quiet: true);
    if (!mounted) return;
    _left = true;
    if (n != null) await trashNote(context, n);
    widget.onClose();
  }

  Future<void> _restore() async {
    final n = _note;
    if (n == null) return;
    await _app.restoreNote(n);
    if (!mounted) return;
    final back = await _app.notes.note(n.id);
    _messenger.showSnackBar(SnackBar(content: Text('Restored to "${_app.tree.name(back?.place ?? n.place)}"')));
    _left = true;
    widget.onClose();
  }

  Future<void> _deleteForever() async {
    final n = _note;
    if (n == null) return;
    final ok = await _confirmForever();
    if (!ok || !mounted) return;
    await _app.deleteNoteForever(n);
    _left = true;
    widget.onClose();
  }

  Future<bool> _confirmForever() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete this note forever?'),
        content: const Text('It is gone from every device and cannot be brought back.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: AppTheme.errorColor, foregroundColor: Colors.white),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Delete forever'),
          ),
        ],
      ),
    );
    return ok ?? false;
  }

  /// Before the first word of a note begun on Home: which category it goes to.
  Future<void> _choosePlace() async {
    final doc = _doc;
    if (doc == null || doc.exists || !doc.isEmpty) return;
    final places = [
      for (final a in _app.tree.tops)
        if (a.canEdit) ...[
          Place.top(a.id),
          for (final c in _app.tree.under(Place.top(a.id))) Place.sub(c.accountId, c.id),
        ],
    ];
    final here = doc.categoryId == null ? Place.top(doc.accountId) : Place.sub(doc.accountId, doc.categoryId!);
    final to = await pickPlace(context, title: 'Put the note in', places: places, current: here);
    if (to == null || !mounted || doc.exists || !doc.isEmpty) return;
    final fresh = NoteDoc.fresh(
      id: doc.id,
      accountId: to.accountId!,
      categoryId: to.categoryId,
      newId: AppRepository.newId,
    );
    setState(() => _doc = fresh);
    _syncFields();
    _focusAt(const Caret(0, 0));
  }

  // ------------------------------------------------------------------ the screen

  @override
  Widget build(BuildContext context) {
    final doc = _doc;
    final scheme = Theme.of(context).colorScheme;
    final tone = context.tone;
    context.select<AppController, int>((a) => a.revision);
    final note = _note;
    final swatch = note?.color == null ? null : tone.swatch(note!.color);
    final background = swatch?.fill ?? scheme.surface;

    final body = doc == null
        ? const Center(child: CircularProgressIndicator())
        : Focus(
            onKeyEvent: _onKey,
            child: Column(
              children: [
                _bar(context, doc),
                Expanded(child: _sheet(context, doc, swatch)),
                _foot(context, doc),
              ],
            ),
          );

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (popped, _) {
        if (!popped) unawaited(_close());
      },
      child: Material(
        color: background,
        child: SafeArea(left: !widget.pane, right: true, child: body),
      ),
    );
  }

  Place _placeOf(NoteDoc doc) =>
      doc.categoryId == null ? Place.top(doc.accountId) : Place.sub(doc.accountId, doc.categoryId!);

  Widget _bar(BuildContext context, NoteDoc doc) {
    final t = Theme.of(context).textTheme;
    final muted = context.tone.muted;
    final note = _note;
    final place = _app.nearest(_placeOf(doc));
    final path = _app.tree.path(place);
    final choosing = widget.newIn != null && !doc.exists && doc.isEmpty && !_readOnly;
    final where = path.isEmpty
        ? const SizedBox.shrink()
        : choosing
        ? TextButton.icon(
            onPressed: _choosePlace,
            iconAlignment: IconAlignment.end,
            icon: const Icon(Icons.expand_more_rounded, size: 20),
            label: Text('In ${path.map((c) => c.name).join(' > ')}', overflow: TextOverflow.ellipsis),
            style: TextButton.styleFrom(foregroundColor: muted),
          )
        : _PathLink(
            path: path,
            onGo: (p) async {
              await _leave();
              widget.onGo(p);
            },
          );

    final trashed = note?.trashedAt != null;
    final actions = <Widget>[
      if (trashed && (_app.tree.account(doc.accountId)?.canEdit ?? false)) ...[
        TextButton.icon(onPressed: _restore, icon: const Icon(Icons.restore_rounded), label: const Text('Restore')),
        IconButton(
          tooltip: 'Delete forever',
          onPressed: _deleteForever,
          icon: const Icon(Icons.delete_forever_outlined),
        ),
      ] else if (!_readOnly) ...[
        if (note?.archivedAt == null)
          IconButton(
            tooltip: '${note?.pinned ?? false ? 'Unpin' : 'Pin'} (${NoteKeys.pin})',
            onPressed: _pin,
            icon: Icon(note?.pinned ?? false ? Icons.push_pin_rounded : Icons.push_pin_outlined),
          ),
        IconButton(
          tooltip: 'Colour (${NoteKeys.colour})',
          onPressed: _colour,
          icon: const Icon(Icons.palette_outlined),
        ),
        IconButton(
          tooltip: 'Move to (${NoteKeys.move})',
          onPressed: _move,
          icon: const Icon(Icons.drive_file_move_outline),
        ),
        IconButton(
          tooltip: '${note?.archivedAt == null ? 'Archive' : 'Unarchive'} (${NoteKeys.archive})',
          onPressed: _archive,
          icon: Icon(note?.archivedAt == null ? Icons.archive_outlined : Icons.unarchive_outlined),
        ),
        IconButton(
          tooltip: 'Delete (${NoteKeys.delete})',
          onPressed: _delete,
          icon: const Icon(Icons.delete_outline_rounded),
        ),
      ],
    ];

    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 4, 4, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              IconButton(
                tooltip: 'Close (${NoteKeys.close})',
                onPressed: _close,
                icon: Icon(widget.pane ? Icons.close_rounded : Icons.arrow_back_rounded),
              ),
              const Spacer(),
              ...actions,
            ],
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Align(alignment: AlignmentDirectional.centerStart, child: where),
          ),
          if (trashed)
            _Banner(
              text: 'In the trash: ${plural(_daysLeft(note!), 'day')} left. Restore it to change it.',
              style: t.bodySmall,
            )
          else if (note?.archivedAt != null)
            _Banner(text: 'Archived', style: t.bodySmall),
        ],
      ),
    );
  }

  int _daysLeft(Note n) => n.trashedAt == null ? 0 : NoteRepository.daysLeft(n.trashedAt!);

  Widget _sheet(BuildContext context, NoteDoc doc, Swatch? swatch) {
    final t = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    final ink = swatch?.ink ?? scheme.onSurface;
    final hint = swatch?.ink.withValues(alpha: 0.6) ?? context.tone.muted;
    final fallback = Directionality.of(context);
    final range = _blocks == null ? null : _range;
    final width = widget.pane ? double.infinity : 760.0;

    InputDecoration plain(String? hintText) => InputDecoration(
      isCollapsed: true,
      filled: false,
      border: InputBorder.none,
      enabledBorder: InputBorder.none,
      focusedBorder: InputBorder.none,
      disabledBorder: InputBorder.none,
      contentPadding: const EdgeInsets.symmetric(vertical: 4),
      hintText: hintText,
      hintStyle: TextStyle(color: hint),
    );

    final title = ValueListenableBuilder<TextEditingValue>(
      valueListenable: _title,
      builder: (context, v, _) => TextField(
        controller: _title,
        focusNode: _titleFocus,
        readOnly: _readOnly,
        maxLines: null,
        keyboardType: TextInputType.text,
        textInputAction: TextInputAction.next,
        textCapitalization: TextCapitalization.sentences,
        textDirection: directionOf(v.text, fallback),
        style: t.titleLarge?.copyWith(color: ink, fontWeight: FontWeight.w600),
        decoration: plain(_readOnly ? null : 'Title'),
        onChanged: _onTitle,
        onSubmitted: (_) => _focusAt(const Caret(0, 0)),
      ),
    );

    // Each line takes the direction of its first letter; an empty one keeps the one before it.
    var direction = directionOf(doc.title, fallback);
    final lines = <Widget>[];
    for (final (i, b) in doc.blocks.indexed) {
      final f = _field(b);
      direction = directionOf(b.text, direction);
      final inherited = direction;
      final chosen = range != null && i >= range.$1 && i <= range.$2;
      lines.add(
        KeyedSubtree(
          key: f.key,
          child: Container(
            decoration: chosen
                ? BoxDecoration(color: scheme.primary.withValues(alpha: 0.16), borderRadius: BorderRadius.circular(6))
                : null,
            child: ValueListenableBuilder<TextEditingValue>(
              valueListenable: f.text,
              builder: (context, v, _) => TextField(
                controller: f.text,
                focusNode: f.focus,
                readOnly: _readOnly,
                maxLines: null,
                keyboardType: TextInputType.multiline,
                textInputAction: TextInputAction.newline,
                textCapitalization: TextCapitalization.sentences,
                textDirection: directionOf(v.text, inherited),
                style: t.bodyLarge?.copyWith(color: ink, height: 1.45),
                decoration: plain(i == 0 && doc.blocks.length == 1 && !_readOnly ? 'Note' : null),
                onChanged: (text) => _onText(f.id, text),
                onTap: _clearBlocks,
              ),
            ),
          ),
        ),
      );
    }

    return Focus(
      focusNode: _bodyFocus,
      onKeyEvent: _onBodyKey,
      child: GestureDetector(
        behavior: HitTestBehavior.translucent,
        // A tap below the last line puts the cursor at its end.
        onTapUp: (d) {
          if (_readOnly) return;
          final last = _fields[doc.blocks.last.id];
          final box = last?.key.currentContext?.findRenderObject() as RenderBox?;
          if (box == null || !box.attached) return;
          if (d.globalPosition.dy > box.localToGlobal(Offset(0, box.size.height)).dy) {
            _focusAt(Caret(doc.blocks.length - 1, doc.blocks.last.text.length));
          }
        },
        child: Scrollbar(
          controller: _scroll,
          child: SingleChildScrollView(
            controller: _scroll,
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 48),
            child: Align(
              alignment: Alignment.topCenter,
              child: ConstrainedBox(
                constraints: BoxConstraints(maxWidth: width),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [title, const SizedBox(height: 8), ...lines],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _foot(BuildContext context, NoteDoc doc) {
    final t = Theme.of(context).textTheme;
    final muted = context.tone.muted;
    final edited = _edited;
    final account = _app.tree.account(doc.accountId);
    final note = _note;
    final shared = account?.sharedLook ?? false;
    final parts = [
      if (edited != null) 'Edited ${_when(edited)}',
      if (_readOnly && note?.trashedAt == null) 'Read only',
    ];
    if (parts.isEmpty && !(shared && note != null)) return const SizedBox(height: 8);
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 6, 20, 10),
      child: DefaultTextStyle.merge(
        style: t.labelMedium?.copyWith(color: muted),
        child: Wrap(
          alignment: WrapAlignment.end,
          spacing: 12,
          children: [
            for (final p in parts) Text(p),
            if (shared && note != null && note.createdBy.isNotEmpty)
              _WrittenBy(accountId: doc.accountId, userId: note.createdBy),
          ],
        ),
      ),
    );
  }

  static final _dayMonth = DateFormat('d MMM');

  static String _when(DateTime d) {
    final local = d.toLocal();
    final now = DateTime.now();
    if (local.year == now.year && local.month == now.month && local.day == now.day) return Fmt.time(local);
    return local.year == now.year ? _dayMonth.format(local) : Fmt.dayShort(local);
  }
}

class _Banner extends StatelessWidget {
  final String text;
  final TextStyle? style;

  const _Banner({required this.text, this.style});

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(12, 6, 12, 0),
    child: Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.primary.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Text(text, style: style),
    ),
  );
}

/// Where the note lives: each part opens that category.
class _PathLink extends StatelessWidget {
  final List<Crumb> path;
  final ValueChanged<Place> onGo;

  const _PathLink({required this.path, required this.onGo});

  @override
  Widget build(BuildContext context) {
    final muted = context.tone.muted;
    final t = Theme.of(context).textTheme;
    return Wrap(
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Icon(categoryIcon(path.last.icon), size: 16, color: muted),
        const SizedBox(width: 4),
        for (final (i, c) in path.indexed) ...[
          if (i > 0) Icon(Icons.chevron_right_rounded, size: 16, color: muted),
          InkWell(
            borderRadius: BorderRadius.circular(6),
            onTap: () => onGo(c.place),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
              child: Text(
                c.name,
                style: t.labelLarge?.copyWith(
                  color: muted,
                  decoration: TextDecoration.underline,
                  decorationColor: muted,
                ),
              ),
            ),
          ),
        ],
      ],
    );
  }
}

/// "Written by" and the name of who began the note, in a shared category.
class _WrittenBy extends StatefulWidget {
  final String accountId;
  final String userId;

  const _WrittenBy({required this.accountId, required this.userId});

  @override
  State<_WrittenBy> createState() => _WrittenByState();
}

class _WrittenByState extends State<_WrittenBy> {
  late final Future<List<AccountMember>> _members = context.read<AppController>().repo.members(widget.accountId);

  @override
  Widget build(BuildContext context) {
    final app = context.read<AppController>();
    final userId = widget.userId;
    return FutureBuilder<List<AccountMember>>(
      future: _members,
      builder: (context, snap) {
        if (userId == app.settings.userId) return const Text('Written by you');
        final who = snap.data?.where((m) => m.userId == userId).firstOrNull;
        return who == null ? const SizedBox.shrink() : Text('Written by ${who.label}');
      },
    );
  }
}
