import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart' show DateFormat;
import 'package:provider/provider.dart';

import '../../core/category_icons.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/formatters.dart';
import '../../core/utils/platform.dart';
import '../../core/utils/responsive.dart';
import '../../core/utils/text_direction.dart';
import '../../data/models/models.dart';
import '../../data/repositories/app_repository.dart';
import '../../data/repositories/note_repository.dart';
import '../../state/app_controller.dart';
import '../../state/category_tree.dart';
import '../../state/note_doc.dart';
import '../../state/search.dart';
import '../widgets/marked_text.dart';
import 'find_bar.dart';
import 'note_actions.dart';

/// One block's field. The field with the cursor goes with the cursor when lines split or join (see _carry), so
/// what is typed next never lands in another field: [id] is the block it shows now.
class _Field {
  String id;
  final NoteText text;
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

  /// The search it was opened from: it opens at the first match, every match marked.
  final SearchQuery? find;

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
    this.find,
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

  final _marks = FindMarks();
  late final _title = NoteText(_marks);
  final _titleKey = GlobalKey();
  late final FocusNode _titleFocus = FocusNode(onKeyEvent: _onTitleKey);
  final _fields = <String, _Field>{};
  final _bodyFocus = FocusNode(debugLabel: 'note body');
  final _scroll = ScrollController();

  /// The block or the title the cursor is in.
  String? _focused;

  /// Whole blocks selected, from the first to the second as the person went: places in the order they show. A
  /// change to which lines show ends it, so it never points at other lines.
  (int, int)? _picked;
  List<String> _pickedOver = const [];

  (int, int)? get _blocks {
    final p = _picked;
    if (p == null || _doc == null) return null;
    final ids = _shownIds();
    return ids.isNotEmpty && listEquals(ids, _pickedOver) ? p : null;
  }

  set _blocks((int, int)? p) {
    _picked = p;
    _pickedOver = p == null ? const [] : _shownIds();
  }

  /// The block the cursor was in last, for the buttons under the note.
  String? _last;

  /// Lists whose ticked items are folded away, by the id of their first item.
  final _folded = <String>{};

  /// Where a dragged item would go: above or below the line of this block.
  (String, bool)? _dropAt;
  final _sheetKey = GlobalKey();

  bool _finding = false;
  bool _replacing = false;

  /// What the search box asked for, until something is typed in the find bar.
  SearchQuery? _findQuery;
  int _at = 0;
  final _findText = TextEditingController();
  final _byText = TextEditingController();
  late final _findFocus = FocusNode(onKeyEvent: _onFindKey);

  /// The note as a whole, for its keys while no box in it has the cursor.
  final _noteFocus = FocusNode(skipTraversal: true);
  final _byFocus = FocusNode();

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
    _app.findAsked.addListener(_askFind);
    _life = AppLifecycleListener(
      onStateChange: (s) {
        if (s != AppLifecycleState.resumed) unawaited(_save());
      },
    );
    _titleFocus.addListener(() => _focusChanged(NoteDoc.titleFocus, _titleFocus.hasFocus));
    unawaited(_load());
  }

  @override
  void didUpdateWidget(NoteEditor old) {
    super.didUpdateWidget(old);
    // Opened again from the results, by another search.
    if (widget.find != old.find && _doc != null) _findFromSearch();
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
    _app.findAsked.removeListener(_askFind);
    _app.closedForTicks(_tickFromCard);
    _life.dispose();
    // Left without closing: by the path, the browser's back, or another note opened in its place.
    if (!_left) unawaited(_leave());
    _title.dispose();
    _findText.dispose();
    _byText.dispose();
    _findFocus.dispose();
    _noteFocus.dispose();
    _byFocus.dispose();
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
        list: _app.startsAsList(widget.noteId),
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
    _findFromSearch();
    if (!_readOnly) {
      _app.openForTicks(doc.id, _tickFromCard);
      if (note == null) {
        _focusFirst();
      } else if (doc.title.isEmpty && doc.body.isEmpty) {
        _titleFocus.requestFocus();
      }
    }
  }

  _Field _field(DocBlock b) => _fields.putIfAbsent(b.id, () {
    late final _Field f;
    f = _Field(
      b.id,
      NoteText(_marks, text: b.text),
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
        _title.value = TextEditingValue(
          text: clean,
          selection: TextSelection.collapsed(offset: clean.length),
        );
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
      final cut = doc.typed(i, text);
      if (cut > 0) {
        final at = f.text.selection.baseOffset - cut;
        f.text.value = TextEditingValue(
          text: doc.blocks[i].text,
          selection: TextSelection.collapsed(offset: at.clamp(0, doc.blocks[i].text.length)),
        );
        _changed(structure: true);
        return;
      }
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
    if ((structure || _finding) && _alive) setState(() {});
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
    final place = _cursorPlace;
    final merged = doc.merge(note, rows, focused: _focused);
    _note = note;
    _edited = note.editedAt;
    _apply(merged);
    _keepCursorShown(place);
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
      if (id != NoteDoc.titleFocus && _last != id) setState(() => _last = id);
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

  RenderEditable? _render(GlobalKey key) {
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

    (key.currentContext as Element?)?.visitChildElements(visit);
    return found;
  }

  /// Whether the cursor is on the first (or last) line the field shows, wrapped lines counted.
  bool _onEdgeLine(_Field f, {required bool first}) {
    final r = _render(f.key);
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
      _focusFirst();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowDown && !keys.isShiftPressed && !keys.isAltPressed) {
      final sel = _title.selection;
      if (sel.isCollapsed && sel.baseOffset == _title.text.length) {
        _focusFirst();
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
    final item = doc.blocks[i].isItem;
    // Lines are reached in the order they show, which is not their order when ticked items go to the bottom.
    final shown = _shown();
    final at = shown.indexOf(i);
    final before = at > 0 ? shown[at - 1] : null;
    final after = at >= 0 && at < shown.length - 1 ? shown[at + 1] : null;

    if (!_readOnly) {
      if (key == LogicalKeyboardKey.keyC && _ctrl && keys.isShiftPressed) {
        _toggleItems([i]);
        return KeyEventResult.handled;
      }
      if ((key == LogicalKeyboardKey.enter || key == LogicalKeyboardKey.numpadEnter) && _ctrl) {
        if (item) _tick(i);
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.tab && item && !_ctrl && !keys.isAltPressed) {
        _indent(i, keys.isShiftPressed ? -1 : 1);
        return KeyEventResult.handled;
      }
      final vertical = key == LogicalKeyboardKey.arrowUp || key == LogicalKeyboardKey.arrowDown;
      if (vertical && keys.isAltPressed && !_ctrl && !keys.isShiftPressed) {
        _moveLine(i, up: key == LogicalKeyboardKey.arrowUp);
        return KeyEventResult.handled;
      }
    }

    try {
      if (key == LogicalKeyboardKey.backspace && atStart && !_readOnly && !_ctrl) {
        // An item turns into text first; the next Backspace joins it to the line above.
        if (item) {
          doc.setKind(i, BlockKind.text);
          _changed(structure: true);
          return KeyEventResult.handled;
        }
        if (before == null) return text.isEmpty && after != null ? _removeEmpty(id, i, after) : KeyEventResult.handled;
        final caret = doc.joinTo(before, i);
        _carry(id, caret);
        _syncFields();
        _focusAt(caret);
        _changed(structure: true);
        return KeyEventResult.handled;
      }
      // Alt+Delete is the note's own key: it goes on to the trash, not to the next line.
      final join = !_ctrl && !keys.isAltPressed;
      if (key == LogicalKeyboardKey.delete && atEnd && !_readOnly && after != null && join) {
        final caret = doc.joinTo(i, after);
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
        _selectBlocks(at, math.max(0, at - 1));
        return KeyEventResult.handled;
      }
      if (before == null) {
        _titleFocus.requestFocus();
        _title.selection = TextSelection.collapsed(offset: _title.text.length);
      } else {
        _focusAt(Caret(before, doc.blocks[before].text.length));
      }
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowDown && !keys.isAltPressed && !_ctrl && _onEdgeLine(f, first: false)) {
      if (keys.isShiftPressed) {
        if (sel.extentOffset != text.length) return KeyEventResult.ignored;
        _selectBlocks(at, math.min(shown.length - 1, at + 1));
        return KeyEventResult.handled;
      }
      if (after != null) _focusAt(Caret(after, 0));
      return KeyEventResult.handled;
    }
    final back = rtl ? LogicalKeyboardKey.arrowRight : LogicalKeyboardKey.arrowLeft;
    final forward = rtl ? LogicalKeyboardKey.arrowLeft : LogicalKeyboardKey.arrowRight;
    if (key == back && plain && atStart && before != null) {
      _focusAt(Caret(before, doc.blocks[before].text.length));
      return KeyEventResult.handled;
    }
    if (key == forward && plain && atEnd && after != null) {
      _focusAt(Caret(after, 0));
      return KeyEventResult.handled;
    }
    // A second Ctrl+A, once the line is all selected, takes in every line.
    if (key == LogicalKeyboardKey.keyA && _ctrl && !keys.isShiftPressed) {
      if (text.isEmpty || (sel.start == 0 && sel.end == text.length)) {
        _selectBlocks(0, shown.length - 1);
        return KeyEventResult.handled;
      }
    }
    return KeyEventResult.ignored;
  }

  /// Backspace in the first line shown, when it is empty: it goes, and the cursor goes to the line after it.
  KeyEventResult _removeEmpty(String id, int i, int after) {
    final doc = _doc!;
    final next = doc.blocks[after].id;
    doc.remove(i);
    final caret = Caret(math.max(0, doc.indexOf(next)), 0);
    _carry(id, caret);
    _syncFields();
    _focusAt(caret);
    _changed(structure: true);
    return KeyEventResult.handled;
  }

  void _selectBlocks(int anchor, int extent) {
    if (anchor < 0) return;
    setState(() => _blocks = (anchor, extent));
    _bodyFocus.requestFocus();
  }

  void _clearBlocks() {
    if (_blocks != null && mounted) setState(() => _blocks = null);
  }

  /// The selected places in the order lines show.
  (int, int) get _range {
    final (a, b) = _blocks!;
    final last = _shown().length - 1;
    return (math.min(a, b).clamp(0, last), math.max(a, b).clamp(0, last));
  }

  /// The selected blocks, by index, in the order they show.
  List<int> get _selected {
    final shown = _shown();
    final (lo, hi) = _range;
    return shown.sublist(lo, hi + 1);
  }

  String _textOf(Iterable<int> lines) => [for (final k in lines) _doc!.blocks[k].text].join('\n');

  /// The selected blocks with the children of the items among them, which go with them, in their order.
  List<int> get _selectedWithChildren {
    final doc = _doc!;
    final all = <int>{};
    for (final k in _selected) {
      for (var c = k; c < doc.childrenEnd(k); c++) {
        all.add(c);
      }
    }
    return all.toList()..sort();
  }

  void _deleteBlocks() {
    final doc = _doc!;
    final shownBefore = _shown();
    final (lo, _) = _range;
    final keep = lo > 0 ? doc.blocks[shownBefore[lo - 1]].id : null;
    final gone = doc.removeWhere({for (final k in _selectedWithChildren) doc.blocks[k].id});
    _blocks = null;
    _syncFields();
    final shown = _shown();
    final at = keep == null ? 0 : shown.indexOf(doc.indexOf(keep)) + 1;
    if (shown.isNotEmpty) _focusAt(Caret(shown[at.clamp(0, shown.length - 1)], 0));
    _changed(structure: true);
    _undoable(gone.length == 1 ? 'Line deleted' : '${plural(gone.length, 'line')} deleted', (d) => d.bringBack(gone));
  }

  KeyEventResult _onBodyKey(FocusNode _, KeyEvent e) {
    if (_blocks == null || (e is! KeyDownEvent && e is! KeyRepeatEvent)) return KeyEventResult.ignored;
    final doc = _doc!;
    final keys = HardwareKeyboard.instance;
    final key = e.logicalKey;
    final (anchor, extent) = _blocks!;
    final shown = _shown();
    final last = shown.length - 1;
    final here = shown[extent.clamp(0, last)];
    if (keys.isShiftPressed && key == LogicalKeyboardKey.arrowUp) {
      setState(() => _blocks = (anchor, math.max(0, extent - 1)));
    } else if (keys.isShiftPressed && key == LogicalKeyboardKey.arrowDown) {
      setState(() => _blocks = (anchor, math.min(last, extent + 1)));
    } else if (_ctrl && keys.isShiftPressed && key == LogicalKeyboardKey.keyC) {
      if (!_readOnly) _toggleItems(_selected);
    } else if (_ctrl && key == LogicalKeyboardKey.keyA) {
      setState(() => _blocks = (0, last));
    } else if (_ctrl && key == LogicalKeyboardKey.keyC) {
      unawaited(Clipboard.setData(ClipboardData(text: _textOf(_selected))));
    } else if (_ctrl && key == LogicalKeyboardKey.keyX) {
      unawaited(Clipboard.setData(ClipboardData(text: _textOf(_readOnly ? _selected : _selectedWithChildren))));
      if (!_readOnly) _deleteBlocks();
    } else if ((key == LogicalKeyboardKey.backspace || key == LogicalKeyboardKey.delete) && !_readOnly) {
      _deleteBlocks();
    } else if (key == LogicalKeyboardKey.escape ||
        key == LogicalKeyboardKey.arrowUp ||
        key == LogicalKeyboardKey.arrowDown) {
      _focusAt(Caret(here, 0));
    } else if (keys.isShiftPressed || keys.isAltPressed || keys.isControlPressed || keys.isMetaPressed) {
      return KeyEventResult.ignored;
    } else {
      _focusAt(Caret(here, doc.blocks[here].text.length));
      return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  // ------------------------------------------------------------------ lists

  String get _noteMode => CheckedMode.known(_note?.checkedMode);

  /// How ticked items show now: while something is looked for, none are hidden or folded away.
  String get _mode => _finding && _noteMode == CheckedMode.hide ? CheckedMode.bottom : _noteMode;

  List<ViewRow> _rows() => _doc!.view(_mode, folded: _finding ? const {} : _folded);

  /// The blocks that show, by index, in the order they show.
  List<int> _shown() => [
    for (final r in _rows())
      if (r.isBlock) r.block,
  ];

  List<String> _shownIds() => [for (final k in _shown()) _doc!.blocks[k].id];

  /// The cursor in the first line that shows, or in a new one when none does.
  void _focusFirst() {
    final shown = _shown();
    shown.isEmpty ? _newLastLine() : _focusAt(Caret(shown.first, 0));
  }

  /// What the buttons under the note act on: the selected lines, else the line the cursor was in last.
  List<int> get _target {
    final doc = _doc;
    if (doc == null) return const [];
    if (_blocks != null) return _selected;
    final i = _last == null ? -1 : doc.indexOf(_last!);
    return i < 0 ? const [] : [i];
  }

  /// After a change to what shows: the cursor never stays in a line that is no longer there.
  void _keepCursorShown(int place) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final doc = _doc;
      final id = _focused;
      if (!_alive || doc == null || id == null || id == NoteDoc.titleFocus) return;
      final shown = _shown();
      if (shown.contains(doc.indexOf(id))) return;
      if (shown.isEmpty) {
        _bodyFocus.requestFocus();
        return;
      }
      _focusAt(Caret(shown[place.clamp(0, shown.length - 1)], 0));
    });
  }

  int get _cursorPlace {
    final doc = _doc;
    final id = _focused;
    if (doc == null || id == null) return 0;
    return math.max(0, _shown().indexOf(doc.indexOf(id)));
  }

  void _tick(int i) {
    final place = _cursorPlace;
    _doc!.tick(i);
    _changed(structure: true);
    _keepCursorShown(place);
  }

  /// An item ticked on this note's card while the note is open.
  void _tickFromCard(String blockId) {
    final i = _doc?.indexOf(blockId) ?? -1;
    if (i < 0 || !_alive || _readOnly) return;
    _tick(i);
    unawaited(_save());
  }

  void _toggleItems(List<int> lines) {
    if (lines.isEmpty) return;
    _doc!.toggleItems(lines);
    _changed(structure: true);
    _refocus(lines.first);
  }

  void _indent(int i, int by) {
    try {
      _doc!.indent(i, by, mode: _mode);
    } on LimitProblem catch (p) {
      _tell(p.message);
      return;
    }
    _changed(structure: true);
  }

  void _moveLine(int i, {required bool up}) {
    final doc = _doc!;
    final id = doc.blocks[i].id;
    final to = doc.moveUnit(i, up: up, mode: _mode);
    if (to == null) return;
    _changed(structure: true);
    _refocus(doc.indexOf(id));
  }

  /// The cursor back in line [i] after a button under the note was used, where it was in it.
  void _refocus(int i) {
    final doc = _doc!;
    if (i < 0 || i >= doc.blocks.length || _blocks != null) return;
    final f = _fields[doc.blocks[i].id];
    final at = f?.text.selection.baseOffset ?? -1;
    _focusAt(Caret(i, at < 0 ? doc.blocks[i].text.length : at));
  }

  void _fold(String list) {
    final place = _cursorPlace;
    setState(() => _folded.contains(list) ? _folded.remove(list) : _folded.add(list));
    _keepCursorShown(place);
  }

  /// Item [i] and its children out of the note, with Undo.
  void _removeItem(int i) {
    final doc = _doc!;
    final gone = doc.removeItem(i);
    _syncFields();
    _changed(structure: true);
    _undoable(gone.length == 1 ? 'Item removed' : '${plural(gone.length, 'item')} removed', (d) => d.bringBack(gone));
  }

  /// A change to many lines at once, which Undo takes back; after the note is closed, on the note as it is then.
  void _undoable(String message, void Function(NoteDoc doc) undo) {
    _messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(message),
          duration: const Duration(seconds: 6),
          action: SnackBarAction(label: 'Undo', onPressed: () => unawaited(_undo(undo))),
        ),
      );
  }

  Future<void> _undo(void Function(NoteDoc doc) undo) async {
    final doc = _doc;
    if (doc == null || _readOnly) return;
    if (!_alive) return _app.changeNote(doc.id, undo);
    undo(doc);
    if (_title.text != doc.title) _title.text = doc.title;
    _syncFields();
    _changed(structure: true);
  }

  Future<void> _setMode(String mode) async {
    final n = await _written();
    if (n == null || !mounted) return;
    final place = _cursorPlace;
    await _app.setCheckedMode(n, mode);
    await _refresh();
    _keepCursorShown(place);
  }

  void _untickAll() {
    final doc = _doc!;
    final ids = doc.untickAll();
    if (ids.isEmpty) return _tell('No item is ticked.');
    _changed(structure: true);
    _undoable('${plural(ids.length, 'item')} unticked', (d) => d.tickAgain(ids));
  }

  void _deleteTicked() {
    final doc = _doc!;
    final place = _cursorPlace;
    final gone = doc.removeTicked();
    if (gone.isEmpty) return _tell('No item is ticked.');
    _syncFields();
    _changed(structure: true);
    _keepCursorShown(place);
    _undoable('${plural(gone.length, 'ticked item')} deleted', (d) => d.bringBack(gone));
  }

  void _everyLine(bool items) {
    final doc = _doc!;
    items ? doc.everyLineToItem() : doc.itemsToText();
    _changed(structure: true);
  }

  // ------------------------------------------------------------------ finding

  /// Every match in the note, in the order it shows: a block's id (or the title's), a start and an end.
  List<(String, int, int)> _found() {
    final doc = _doc;
    if (!_finding || doc == null) return const [];
    return [
      for (final (a, b) in _title.ranges) (NoteDoc.titleFocus, a, b),
      for (final id in _shownIds())
        for (final (a, b) in _fields[id]?.text.ranges ?? const <(int, int)>[]) (id, a, b),
    ];
  }

  /// Marks what [query] finds, or, without one, what is typed in the find bar, and goes to the first match.
  void _find([SearchQuery? query]) {
    final what = _findText.text;
    _findQuery = query;
    _marks.find = query != null ? query.ranges : (text) => findIn(text, what);
    setState(() {
      _finding = true;
      _at = 0;
    });
    _showMatch();
  }

  void _findFromSearch() {
    final q = widget.find;
    if (q == null || q.want.isEmpty) return;
    _findText.text = q.raw.trim();
    // Replacing is for one text, and this may be several words.
    _replacing = false;
    _find(q);
  }

  void _askFind({bool replace = false}) {
    if (_doc == null || !_alive) return;
    final field = _focused == NoteDoc.titleFocus ? _title : _fields[_focused]?.text;
    final sel = field?.selection;
    final chosen = field == null || sel == null || !sel.isValid || sel.isCollapsed ? '' : sel.textInside(field.text);
    _clearBlocks();
    if (chosen.trim().isNotEmpty) _findText.text = chosen;
    if (!_finding || chosen.trim().isNotEmpty) _find();
    if (chosen.trim().isNotEmpty) {
      final id = _focused;
      final start = sel!.start;
      _at = math.max(0, _found().indexWhere((m) => m.$1 == id && m.$2 == start));
    }
    if (replace && !_replacing) _toggleReplace();
    _findFocus.requestFocus();
    _findText.selection = TextSelection(baseOffset: 0, extentOffset: _findText.text.length);
  }

  /// The cursor goes to the match the person was at, if they were typing in the bar.
  void _closeFind() {
    final found = _found();
    final here = found.isEmpty ? null : found[_at.clamp(0, found.length - 1)];
    final typing = _findFocus.hasFocus || _byFocus.hasFocus;
    final place = _cursorPlace;
    _marks
      ..find = null
      ..now = null;
    setState(() {
      _finding = _replacing = false;
      _findQuery = null;
    });
    if (typing && here != null && !_readOnly) {
      final (id, start, end) = here;
      final field = id == NoteDoc.titleFocus ? _title : _fields[id]?.text;
      if (id == NoteDoc.titleFocus) {
        _titleFocus.requestFocus();
      } else if (_shownIds().contains(id)) {
        _focusAt(Caret(_doc!.indexOf(id), start));
      } else {
        _bodyFocus.requestFocus();
        return;
      }
      field?.selection = TextSelection(baseOffset: start, extentOffset: end);
      return;
    }
    // Esc closes the note next, so the keys stay with it.
    if (typing) _bodyFocus.requestFocus();
    _keepCursorShown(place);
  }

  void _step(int by) {
    final n = _found().length;
    if (n == 0) return;
    setState(() => _at = (_at.clamp(0, n - 1) + by) % n);
    _showMatch();
  }

  /// Scrolls to the match the person is at, wherever it is in its line.
  void _showMatch() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_alive) return;
      final found = _found();
      if (found.isEmpty) return;
      final (id, start, _) = found[_at.clamp(0, found.length - 1)];
      final key = id == NoteDoc.titleFocus ? _titleKey : _fields[id]?.key;
      final r = key == null ? null : _render(key);
      if (r == null || !r.hasSize) return;
      final still = MediaQuery.disableAnimationsOf(context);
      r.showOnScreen(
        rect: r.getLocalRectForCaret(TextPosition(offset: start)).inflate(64),
        duration: still ? Duration.zero : const Duration(milliseconds: 160),
      );
    });
  }

  KeyEventResult _onFindKey(FocusNode _, KeyEvent e) {
    if (e is! KeyDownEvent && e is! KeyRepeatEvent) return KeyEventResult.ignored;
    if (_findText.value.composing.isValid) return KeyEventResult.ignored;
    if (e.logicalKey != LogicalKeyboardKey.enter && e.logicalKey != LogicalKeyboardKey.numpadEnter) {
      return KeyEventResult.ignored;
    }
    _step(HardwareKeyboard.instance.isShiftPressed ? -1 : 1);
    return KeyEventResult.handled;
  }

  /// Replacing is for text as typed: a search of several words becomes the one the person is at.
  void _toggleReplace() {
    if (!_replacing && _findQuery != null) {
      final found = _found();
      final (id, start, end) = found.isEmpty ? ('', 0, 0) : found[_at.clamp(0, found.length - 1)];
      final text = id == NoteDoc.titleFocus ? _title.text : _fields[id]?.text.text ?? '';
      if (end > 0) _findText.text = text.substring(start, end);
      _find();
      _at = math.max(0, _found().indexWhere((m) => m.$1 == id && m.$2 == start));
    }
    setState(() => _replacing = !_replacing);
  }

  bool _replace(List<(String, int, int)> what, String message) {
    final List<Swap> swaps;
    try {
      swaps = _doc!.replace(what, _byText.text);
    } on LimitProblem catch (p) {
      _tell(p.message);
      return false;
    }
    if (_title.text != _doc!.title) _title.text = _doc!.title;
    _syncFields();
    _changed(structure: true);
    _undoable(message, (d) => d.undoReplace(swaps));
    return true;
  }

  void _replaceOne() {
    final found = _found();
    if (found.isEmpty) return;
    final at = _at.clamp(0, found.length - 1);
    final (id, start, _) = found[at];
    if (!_replace([found[at]], 'Replaced')) return;
    // On to the next one, past any match inside the words just put in.
    final end = start + _byText.text.length;
    final next = _found().indexed.where((m) => m.$1 >= at && !(m.$2.$1 == id && m.$2.$2 < end)).firstOrNull;
    setState(() => _at = next?.$1 ?? 0);
    _showMatch();
  }

  void _replaceAll() {
    final found = _found();
    if (found.isEmpty) return;
    if (_replace(found, '${plural(found.length, 'match', 'matches')} replaced')) setState(() => _at = 0);
  }

  // ------------------------------------------------------------------ dragging

  bool _canDrop(String dragged, int onto) {
    final doc = _doc!;
    final from = doc.indexOf(dragged);
    return from >= 0 && (onto < from || onto >= doc.childrenEnd(from));
  }

  void _overDrop(String onto, Offset at) {
    final box = _fields[onto]?.key.currentContext?.findRenderObject() as RenderBox?;
    if (box == null || !box.attached) return;
    final below = box.globalToLocal(at).dy > box.size.height / 2;
    if (_dropAt != (onto, below)) setState(() => _dropAt = (onto, below));
  }

  /// A dragged item goes in above or below the line it was let go on, as a sibling of the item there, or as the
  /// first child of a parent it was let go under.
  void _drop(String dragged) {
    final doc = _doc!;
    final drop = _dropAt;
    setState(() => _dropAt = null);
    if (drop == null) return;
    final (onto, below) = drop;
    final k = doc.indexOf(onto);
    final from = doc.indexOf(dragged);
    if (k < 0 || from < 0) return;
    final b = doc.blocks[k];
    final to = below ? k + 1 : k;
    final depth = !b.isItem
        ? 0
        : below && doc.childrenEnd(k) > k + 1
        ? b.indent + 1
        : b.indent;
    if (doc.moveUnitTo(from, to, depth: depth) == null) return;
    _changed(structure: true);
  }

  /// While dragging near the top or the bottom of the note, it scrolls.
  void _dragScroll(Offset at) {
    final box = _sheetKey.currentContext?.findRenderObject() as RenderBox?;
    if (box == null || !_scroll.hasClients) return;
    final y = box.globalToLocal(at).dy;
    const edge = 56.0;
    final p = _scroll.position;
    final by = y < edge ? -(edge - y) / 3 : (y > box.size.height - edge ? (y - box.size.height + edge) / 3 : 0.0);
    if (by != 0) _scroll.jumpTo((p.pixels + by).clamp(p.minScrollExtent, p.maxScrollExtent));
  }

  /// Esc and the shortcuts of the note's actions, wherever the cursor is in it.
  KeyEventResult _onKey(FocusNode _, KeyEvent e) {
    if (e is! KeyDownEvent) return KeyEventResult.ignored;
    final key = e.logicalKey;
    if (key == LogicalKeyboardKey.escape) {
      if (_blocks != null) return KeyEventResult.ignored;
      _finding ? _closeFind() : unawaited(_close());
      return KeyEventResult.handled;
    }
    if (_ctrl && !_readOnly && key == LogicalKeyboardKey.keyH && !HardwareKeyboard.instance.isShiftPressed) {
      _askFind(replace: true);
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
      list: doc.blocks.first.isItem,
      newId: AppRepository.newId,
    );
    setState(() => _doc = fresh);
    _syncFields();
    _focusFirst();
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
    final found = _found();
    final at = found.isEmpty ? 0 : _at.clamp(0, found.length - 1);
    final here = found.isEmpty ? null : found[at];
    final field = here == null ? null : (here.$1 == NoteDoc.titleFocus ? _title : _fields[here.$1]?.text);
    _marks.now = field == null ? null : (field, here!.$2);

    final body = doc == null
        ? const Center(child: CircularProgressIndicator())
        : Focus(
            focusNode: _noteFocus,
            onKeyEvent: _onKey,
            child: Column(
              children: [
                _bar(context, doc),
                if (_finding)
                  FindBar(
                    find: _findText,
                    findFocus: _findFocus,
                    by: _byText,
                    byFocus: _byFocus,
                    count: found.length,
                    at: at,
                    replacing: _replacing,
                    onReplacing: _readOnly ? null : _toggleReplace,
                    onText: _find,
                    onStep: _step,
                    onReplace: _replaceOne,
                    onReplaceAll: _replaceAll,
                    onClose: _closeFind,
                    onLeave: _noteFocus.requestFocus,
                  ),
                Expanded(child: _sheet(context, doc, swatch)),
                if (!_readOnly) _tools(context, doc),
                _foot(context, doc),
              ],
            ),
          );

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (popped, _) {
        if (popped) return;
        // Back from a search result goes back to the results.
        _finding && _findQuery == null ? _closeFind() : unawaited(_close());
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
    final find = IconButton(
      tooltip: 'Find in note (Ctrl+F)',
      onPressed: _askFind,
      icon: const Icon(Icons.find_in_page_outlined),
    );
    // A phone has no room for every button.
    final narrow = context.isPhone && !_readOnly;
    final actions = <Widget>[
      if (!narrow) find,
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
        if (!narrow)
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
        if (narrow)
          PopupMenuButton<VoidCallback>(
            tooltip: 'More',
            onSelected: (act) => act(),
            itemBuilder: (_) => [
              for (final (act, icon, label) in <(VoidCallback, IconData, String)>[
                (_askFind, Icons.find_in_page_outlined, 'Find in note'),
                (() => _askFind(replace: true), Icons.find_replace_rounded, 'Replace'),
                (() => unawaited(_move()), Icons.drive_file_move_outline, 'Move to'),
              ])
                PopupMenuItem(
                  value: act,
                  child: ListTile(leading: Icon(icon), title: Text(label)),
                ),
            ],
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
        key: _titleKey,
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
        onSubmitted: (_) => _focusFirst(),
      ),
    );

    // Each line takes the direction of its first letter; an empty one keeps the one before it.
    var direction = directionOf(doc.title, fallback);
    final touch = context.isPhone || !isDesktopLike;
    final rows = _rows();
    final shownCount = rows.where((r) => r.isBlock).length;
    final lines = <Widget>[];
    var place = 0;
    for (final r in rows) {
      if (!r.isBlock) {
        lines.add(
          _TickedLine(
            key: ValueKey('ticked ${r.list}'),
            count: r.ticked,
            folded: r.folded,
            color: hint,
            onTap: () => _fold(r.list),
          ),
        );
        continue;
      }
      final i = r.block;
      final b = doc.blocks[i];
      final f = _field(b);
      direction = directionOf(b.text, direction);
      final inherited = direction;
      final chosen = range != null && place >= range.$1 && place <= range.$2;
      place++;
      final ticked = b.isItem && b.checked;
      final style = t.bodyLarge?.copyWith(
        color: ticked ? ink.withValues(alpha: 0.55) : ink,
        height: 1.45,
        decoration: ticked ? TextDecoration.lineThrough : null,
        decorationColor: ink.withValues(alpha: 0.55),
      );
      // The field keeps its key wherever the line is, so turning a line into an item never takes the cursor away.
      final field = KeyedSubtree(
        key: f.key,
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
            style: style,
            decoration: plain(
              shownCount == 1 && doc.blocks.length == 1 && !_readOnly ? (b.isItem ? 'List item' : 'Note') : null,
            ),
            onChanged: (text) => _onText(f.id, text),
            onTap: _clearBlocks,
          ),
        ),
      );
      final line = _Line(
        key: ValueKey(b.id),
        id: b.id,
        item: b.isItem,
        checked: b.checked,
        depth: r.depth,
        readOnly: _readOnly,
        touch: touch,
        focus: f.focus,
        ink: swatch?.ink ?? scheme.primary,
        muted: hint,
        field: field,
        onTick: () => _tick(doc.indexOf(b.id)),
        onRemove: () => _removeItem(doc.indexOf(b.id)),
        onDragUpdate: _dragScroll,
        onDragEnd: () => setState(() => _dropAt = null),
      );
      final drop = _dropAt;
      lines.add(
        DragTarget<String>(
          key: ValueKey('drop ${b.id}'),
          onWillAcceptWithDetails: (d) => !_readOnly && _canDrop(d.data, doc.indexOf(b.id)),
          onMove: (d) => _overDrop(b.id, d.offset),
          onLeave: (_) {
            if (_dropAt?.$1 == b.id) setState(() => _dropAt = null);
          },
          onAcceptWithDetails: (d) => _drop(d.data),
          builder: (context, _, _) => Container(
            decoration: BoxDecoration(
              color: chosen ? scheme.primary.withValues(alpha: 0.16) : null,
              borderRadius: chosen ? BorderRadius.circular(6) : null,
              border: drop?.$1 == b.id
                  ? Border(
                      top: drop!.$2 ? BorderSide.none : BorderSide(color: scheme.primary, width: 2),
                      bottom: drop.$2 ? BorderSide(color: scheme.primary, width: 2) : BorderSide.none,
                    )
                  : null,
            ),
            child: line,
          ),
        ),
      );
    }
    final hidden = _mode == CheckedMode.hide ? doc.tally.$1 : 0;
    if (hidden > 0) {
      lines.add(
        Padding(
          padding: const EdgeInsets.only(top: 10),
          child: Text('${plural(hidden, 'ticked item')} hidden', style: t.labelLarge?.copyWith(color: hint)),
        ),
      );
    }

    return Focus(
      focusNode: _bodyFocus,
      onKeyEvent: _onBodyKey,
      child: GestureDetector(
        behavior: HitTestBehavior.translucent,
        // A tap below the last line puts the cursor at its end; with no line showing, it starts a new one.
        onTapUp: (d) {
          if (_readOnly) return;
          final shown = _shown();
          if (shown.isEmpty) return _newLastLine();
          final last = doc.blocks[shown.last];
          final box = _fields[last.id]?.key.currentContext?.findRenderObject() as RenderBox?;
          if (box == null || !box.attached) return;
          if (d.globalPosition.dy > box.localToGlobal(Offset(0, box.size.height)).dy) {
            _focusAt(Caret(shown.last, last.text.length));
          }
        },
        child: Scrollbar(
          key: _sheetKey,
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

  /// Every line is hidden: a new one to type in, an item if the note ends with a list.
  void _newLastLine() {
    final doc = _doc!;
    final last = doc.blocks.last;
    try {
      final caret = doc.insert(
        doc.blocks.length,
        kind: last.isItem ? BlockKind.check : BlockKind.text,
        indent: last.isItem ? last.indent : 0,
      );
      _syncFields();
      _focusAt(caret);
      _changed(structure: true);
    } on LimitProblem catch (p) {
      _tell(p.message);
    }
  }

  /// The buttons under the note: items, depth, order, and the list's own menu.
  Widget _tools(BuildContext context, NoteDoc doc) {
    final target = _target;
    final one = target.length == 1 ? target.single : null;
    final item = one != null && doc.blocks[one].isItem;
    final mode = _noteMode;
    final (ticked, items) = doc.tally;
    final phone = context.isPhone;
    IconButton button(String tip, IconData icon, VoidCallback? onPressed) => IconButton(
      tooltip: tip,
      icon: Icon(icon),
      visualDensity: phone ? VisualDensity.standard : VisualDensity.compact,
      onPressed: onPressed,
    );
    PopupMenuItem<void Function()> act(void Function() run, bool on, IconData icon, String label) => PopupMenuItem(
      value: run,
      enabled: on,
      child: ListTile(enabled: on, leading: Icon(icon), title: Text(label)),
    );
    return TextFieldTapRegion(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8),
        child: Row(
          children: [
            button(
              'Checkbox (Ctrl+Shift+C)',
              Icons.check_box_outlined,
              target.isEmpty ? null : () => _toggleItems(target),
            ),
            button('Indent (Tab)', Icons.format_indent_increase_rounded, item ? () => _indent(one, 1) : null),
            button('Outdent (Shift+Tab)', Icons.format_indent_decrease_rounded, item ? () => _indent(one, -1) : null),
            button('Move up (Alt+Up)', Icons.arrow_upward_rounded, one == null ? null : () => _moveLine(one, up: true)),
            button(
              'Move down (Alt+Down)',
              Icons.arrow_downward_rounded,
              one == null ? null : () => _moveLine(one, up: false),
            ),
            const Spacer(),
            PopupMenuButton<void Function()>(
              tooltip: 'List options',
              icon: const Icon(Icons.checklist_rounded),
              onSelected: (act) => act(),
              itemBuilder: (context) => [
                const PopupMenuItem(enabled: false, height: 32, child: Text('Ticked items')),
                for (final (m, label) in [
                  (CheckedMode.stay, 'Stay in place'),
                  (CheckedMode.bottom, 'Move to the bottom'),
                  (CheckedMode.hide, 'Hide'),
                ])
                  CheckedPopupMenuItem(value: () => unawaited(_setMode(m)), checked: mode == m, child: Text(label)),
                const PopupMenuDivider(),
                act(_untickAll, ticked > 0, Icons.remove_done_rounded, 'Untick all'),
                act(_deleteTicked, ticked > 0, Icons.delete_sweep_outlined, 'Delete ticked'),
                const PopupMenuDivider(),
                act(
                  () => _everyLine(true),
                  doc.blocks.any((b) => b.kind == BlockKind.text && b.text.trim().isNotEmpty),
                  Icons.playlist_add_check_rounded,
                  'Turn every line into an item',
                ),
                act(() => _everyLine(false), items > 0, Icons.notes_rounded, 'Turn items into text'),
              ],
            ),
          ],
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

/// One line of the note: its field, and for an item its handle, its box and a button that removes it.
class _Line extends StatefulWidget {
  final String id;
  final bool item;
  final bool checked;
  final int depth;
  final bool readOnly;
  final bool touch;
  final FocusNode focus;

  /// The box's colour when ticked, and the colour of the handle and the empty box.
  final Color ink;
  final Color muted;
  final Widget field;
  final VoidCallback onTick;
  final VoidCallback onRemove;
  final ValueChanged<Offset> onDragUpdate;
  final VoidCallback onDragEnd;

  const _Line({
    super.key,
    required this.id,
    required this.item,
    required this.checked,
    required this.depth,
    required this.readOnly,
    required this.touch,
    required this.focus,
    required this.ink,
    required this.muted,
    required this.field,
    required this.onTick,
    required this.onRemove,
    required this.onDragUpdate,
    required this.onDragEnd,
  });

  static const step = 28.0;

  @override
  State<_Line> createState() => _LineState();
}

class _LineState extends State<_Line> {
  bool _hovering = false;
  bool _dragging = false;

  @override
  Widget build(BuildContext context) {
    final w = widget;
    if (!w.item) return w.field;
    final scheme = Theme.of(context).colorScheme;
    final handle = Draggable<String>(
      data: w.id,
      dragAnchorStrategy: pointerDragAnchorStrategy,
      onDragStarted: () => setState(() => _dragging = true),
      onDragUpdate: (d) => w.onDragUpdate(d.globalPosition),
      onDragEnd: (_) => _ended(),
      onDraggableCanceled: (_, _) => _ended(),
      feedback: Material(
        elevation: 6,
        color: scheme.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(10),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: Icon(Icons.drag_indicator_rounded, size: 20, color: w.muted),
        ),
      ),
      child: MouseRegion(
        cursor: SystemMouseCursors.grab,
        child: Tooltip(
          message: 'Drag to move',
          child: SizedBox(width: 22, height: 31, child: Icon(Icons.drag_indicator_rounded, size: 18, color: w.muted)),
        ),
      ),
    );
    return MouseRegion(
      onEnter: (_) => setState(() => _hovering = true),
      onExit: (_) => setState(() => _hovering = false),
      child: Opacity(
        opacity: _dragging ? 0.4 : 1,
        child: Padding(
          padding: EdgeInsetsDirectional.only(start: w.depth * _Line.step),
          child: ListenableBuilder(
            listenable: w.focus,
            builder: (context, field) {
              final near = _hovering || w.focus.hasFocus;
              return Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (!w.readOnly) Opacity(opacity: w.touch || near ? 1 : 0, child: handle),
                  SizedBox(
                    width: 32,
                    height: 31,
                    child: Checkbox(
                      value: w.checked,
                      onChanged: w.readOnly ? null : (_) => w.onTick(),
                      visualDensity: VisualDensity.compact,
                      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      activeColor: w.ink,
                      side: BorderSide(color: w.muted, width: 2),
                      semanticLabel: 'Tick',
                    ),
                  ),
                  const SizedBox(width: 6),
                  Expanded(child: field!),
                  if (!w.readOnly)
                    Visibility(
                      visible: near,
                      maintainSize: true,
                      maintainAnimation: true,
                      maintainState: true,
                      child: IconButton(
                        tooltip: 'Remove item',
                        visualDensity: VisualDensity.compact,
                        icon: Icon(Icons.close_rounded, size: 18, color: w.muted),
                        onPressed: w.onRemove,
                      ),
                    ),
                ],
              );
            },
            child: w.field,
          ),
        ),
      ),
    );
  }

  void _ended() {
    if (mounted) setState(() => _dragging = false);
    widget.onDragEnd();
  }
}

/// The line above a list's ticked items when they go to the bottom: a tap folds them away or shows them.
class _TickedLine extends StatelessWidget {
  final int count;
  final bool folded;
  final Color color;
  final VoidCallback onTap;

  const _TickedLine({super.key, required this.count, required this.folded, required this.color, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.only(top: 6, bottom: 2),
      child: DecoratedBox(
        decoration: BoxDecoration(
          border: Border(top: BorderSide(color: color.withValues(alpha: 0.3))),
        ),
        child: Align(
          alignment: AlignmentDirectional.centerStart,
          child: Tooltip(
            message: folded ? 'Show ticked items' : 'Fold ticked items',
            child: InkWell(
              borderRadius: BorderRadius.circular(8),
              onTap: onTap,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(2, 8, 10, 6),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(folded ? Icons.chevron_right_rounded : Icons.expand_more_rounded, size: 20, color: color),
                    const SizedBox(width: 6),
                    Text('Ticked', style: t.labelLarge?.copyWith(color: color)),
                    const SizedBox(width: 8),
                    Text('$count', style: t.labelLarge?.copyWith(color: color.withValues(alpha: 0.8))),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
