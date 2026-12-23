import 'dart:async';
import 'dart:math' as math;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart' show defaultTargetPlatform, kIsWeb, listEquals;
import 'package:flutter/gestures.dart' show PointerDeviceKind, kPrimaryButton, kTouchSlop;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';

import '../../core/category_icons.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/formatters.dart';
import '../../core/utils/platform.dart';
import '../../core/utils/responsive.dart';
import '../../core/utils/text_direction.dart';
import '../../data/models/models.dart';
import '../../data/repositories/app_repository.dart';
import '../../data/repositories/link_repository.dart';
import '../../data/repositories/note_repository.dart';
import '../../services/files.dart';
import '../../services/web_files_io.dart' if (dart.library.js_interop) '../../services/web_files_web.dart';
import '../../state/app_controller.dart';
import '../../state/category_tree.dart';
import '../../state/marked_text.dart';
import '../../state/file_rules.dart';
import '../../state/note_doc.dart';
import '../../state/note_writers.dart';
import '../../state/search.dart';
import '../lock/lock_actions.dart';
import '../lock/private_gate.dart';
import '../reminders/reminder_actions.dart';
import '../parts.dart';
import '../reminders/reminder_chip.dart';
import '../widgets/found_text.dart';
import '../widgets/part.dart';
import 'file_block.dart';
import 'find_bar.dart';
import 'link_picker.dart';
import 'marked_field.dart';
import 'note_actions.dart';
import 'note_details.dart';
import 'templates.dart';

/// One block's field. The field with the cursor goes with the cursor when lines split or join (see _carry), so
/// what is typed next never lands in another field: [id] is the block it shows now.
class _Field {
  String id;
  final MarkedController text;
  final FocusNode focus;
  final GlobalKey key = GlobalKey();

  /// The whole of a picture's or a file's block, of which the field is the caption.
  final GlobalKey box = GlobalKey();

  BuildContext? get place => box.currentContext ?? key.currentContext;

  _Field(this.id, this.text, this.focus);

  void dispose() {
    text.dispose();
    focus.dispose();
  }
}

/// What was last copied in KeepFlow: its words as the clipboard holds them, and its lines with their marks and
/// kinds. A paste of the same words brings those back; anything else pasted is plain text.
class _Clip {
  final String plain;
  final List<DocLine> lines;

  /// Whole lines: one pasted into an empty line takes its kind too.
  final bool whole;

  const _Clip(this.plain, this.lines, {this.whole = false});
}

_Clip? _clip;

String _flat(String s) => s.replaceAll('\r\n', '\n').replaceAll('\r', '\n');

/// An open note: the title and the body as one sheet, saved by itself a moment after typing stops.
class NoteEditor extends StatefulWidget {
  final String noteId;

  /// Where a note that is not written yet goes; null to close an id that is not in the database.
  final Place? newIn;

  /// The search it was opened from: it opens at the first match, every match marked.
  final SearchQuery? find;

  /// The line it opens at, from a reminder about it.
  final String? line;

  /// Beside a list, rather than a page of its own.
  final bool pane;
  final VoidCallback onClose;
  final ValueChanged<Place> onGo;

  /// A note this one links to, or that links to it: Back comes back here.
  final ValueChanged<String> onOpenNote;

  /// Opened from a link in another note: closing it goes back there.
  final bool linked;

  const NoteEditor({
    super.key,
    required this.noteId,
    required this.onClose,
    required this.onGo,
    required this.onOpenNote,
    this.linked = false,
    this.newIn,
    this.find,
    this.line,
    this.pane = false,
  });

  /// Whether Ctrl+[key] formats a note's words, so the app's own key for it stands aside: Ctrl+B and Ctrl+K in a
  /// line being typed in, Ctrl+B over chosen lines. In the title they stay the app's.
  static bool takes(LogicalKeyboardKey key) {
    final focus = FocusManager.instance.primaryFocus;
    final s = focus?.context?.findAncestorStateOfType<_NoteEditorState>();
    if (s == null || s._readOnly) return false;
    if (s._fields.values.any((f) => f.focus == focus)) return true;
    return focus == s._bodyFocus && key == LogicalKeyboardKey.keyB;
  }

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

  /// Private, and private notes are closed: the editor keeps what it holds, shows none of it, and reads nothing new.
  bool get _shut => (_note?.private ?? false) && !_app.lock.open;
  bool _wasShut = false;

  /// Nothing dropped or pasted on the page goes into a note that is not on screen.
  bool get _hidden => _shut || _app.lock.locked;
  bool _loading = false;

  /// Still on screen: false from the start of [dispose], where [mounted] is still true.
  bool get _alive => mounted && !_disposed;

  final _marks = FindMarks();
  late final _title = TitleText(_marks);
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

  /// The block the cursor was in last, for the toolbar's buttons.
  String? _last;

  /// Lists whose ticked items are folded away, by the id of their first item.
  final _folded = <String>{};

  /// Where a dragged item would go: above or below the line of this block.
  (String, bool)? _dropAt;
  final _sheetKey = GlobalKey();

  /// Those not done, by the line they are about (null: the note), as they were at [_remindedAt].
  Map<String?, List<Reminder>> _reminders = const {};
  int _remindedAt = -1;

  late final Files? _files = context.read<Files?>();

  /// Pictures, videos and files, by block.
  Map<String, NoteFile> _attached = const {};
  int _attachedAt = -1;

  /// How many are being read and made ready, and all of that work: leaving waits for it.
  int _adding = 0;
  Future<void> _addingAll = Future.value();

  /// The place the last files were meant for, and where the next one meant for it goes: a menu that was open while
  /// they went in gives the focus back to the line they were added at. Forgotten once the person types or moves.
  ((String, int), (String, int))? _putLast;
  WebFiles? _web;

  /// The line it was opened at, marked for a moment.
  String? _shownLine;
  Timer? _shownLineTimer;

  /// Lines another person has just changed, tinted for a moment.
  Set<String> _tinted = const {};
  Timer? _tintTimer;
  int _synced = 0;

  /// On its way to another top category: its files are still being copied.
  bool _moving = false;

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

  /// This person's steps since the note was opened, for Ctrl+Z and Ctrl+Y, and the note as the last step or the
  /// last change from elsewhere left it: what differs from it is the next step.
  final _steps = UndoStack();
  DocState? _base;
  (bool, bool) _canStep = (false, false);

  /// Nothing was changed yet since the note was opened: the first change keeps what it said before.
  bool _sitting = true;

  /// The line a shortcut was just typed at the start of: Backspace there, before anything else, takes it back.
  String? _shortcutIn;

  /// The link the mouse is over, with its block and where it shows.
  (String, LinkHit, Rect)? _hover;
  // Put in the overlay only while it shows: an OverlayPortal around the editor made a screen reader's cursor
  // leave the line on the first save.
  OverlayEntry? _hoverEntry;

  /// The next change to a line is a paste (Ctrl+V or the menu's Paste): only then can it be words copied here.
  bool _pasting = false;
  Timer? _hoverTimer;

  /// The link to a note that `[[` is asking for.
  _Asking? _asking;
  OverlayEntry? _askingEntry;

  /// The notes that link to this one, and the ids of those this one links to as they were last read.
  List<LinkedNote> _linkedFrom = const [];
  int _linksAt = -1;

  /// Where and when the last press on a line began, for telling a tap on a link.
  (Offset, DateTime, PointerDeviceKind)? _press;

  @override
  void initState() {
    super.initState();
    _arrivals = _app.arrivals;
    _synced = _app.synced;
    _app.addListener(_onApp);
    _app.openForMoves(_writeNow);
    _app.findAsked.addListener(_askFind);
    _life = AppLifecycleListener(
      onStateChange: (s) {
        if (s != AppLifecycleState.resumed) unawaited(_save());
      },
    );
    _titleFocus.addListener(() => _focusChanged(NoteDoc.titleFocus, _titleFocus.hasFocus));
    if (_files != null) {
      _web = WebFiles(
        onPaste: (chosen) {
          if (_mayAdd && !_hidden && (_focused != null || _bodyFocus.hasFocus || _noteFocus.hasFocus)) _add(chosen);
        },
        onDrop: (chosen, at) {
          final to = _dropAt;
          if (_alive) setState(() => _dropAt = null);
          if (_mayAdd && _over(at)) _add(chosen, at: to);
        },
        onOver: _overFile,
      );
    }
    unawaited(_load());
  }

  @override
  void didUpdateWidget(NoteEditor old) {
    super.didUpdateWidget(old);
    // Opened again from the results, by another search.
    if (widget.find != old.find && _doc != null) _findFromSearch();
    if (widget.line != old.line && _doc != null) _showLine();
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
    _app.lock.telling.remove(this);
    _app.findAsked.removeListener(_askFind);
    _app.closedForTicks(_tickFromCard);
    _web?.close();
    _life.dispose();
    _hoverTimer?.cancel();
    _shownLineTimer?.cancel();
    _tintTimer?.cancel();
    _hoverEntry?.remove();
    _askingEntry?.remove();
    // Left without closing: by the path, the browser's back, or another note opened in its place. A move waits for
    // what is still being written.
    final leaving = _left ? _saving ?? Future<void>.value() : _leave();
    unawaited(leaving.whenComplete(() => _app.closedForMoves(_writeNow)));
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
    if (_loading) return;
    _loading = true;
    try {
      await _open();
    } finally {
      _loading = false;
    }
  }

  Future<void> _open() async {
    final note = await _app.notes.note(widget.noteId);
    if (!mounted) return;
    if (note != null && note.deletedAt == null && note.private && !_app.lock.open) {
      if (note.trashedAt != null && _note != null && _note!.trashedAt == null) {
        _left = true;
        widget.onClose();
        return;
      }
      // Loaded once the check is passed (see _onApp).
      setState(() => _note = note);
      _wasShut = true;
      return;
    }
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
    _base = doc.state;
    _syncFields();
    unawaited(_readReminders());
    unawaited(_readFiles());
    unawaited(_readLinks());
    unawaited(_takeLost());
    unawaited(_see());
    unawaited(_readMoving());
    _findFromSearch();
    _showLine();
    if (!_readOnly) {
      _app.openForTicks(doc.id, _tickFromCard);
      if (note == null) {
        _focusFirst();
      } else if (doc.title.isEmpty && doc.body.isEmpty) {
        _titleFocus.requestFocus();
      }
    }
    // The keys of the note work as soon as it is open, unless its reader is typing in the search box.
    final typing = FocusManager.instance.primaryFocus?.context?.findAncestorStateOfType<EditableTextState>() != null;
    final blank = doc.title.isEmpty && doc.body.isEmpty;
    if (note != null && !blank && !typing) _noteFocus.requestFocus();
  }

  _Field _field(DocBlock b) => _fields.putIfAbsent(b.id, () {
    late final _Field f;
    f = _Field(
      b.id,
      MarkedController(b.marked, finding: _marks),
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
    if (_last == from) _last = to;
    // The cursor left the block it was in: a change that came for it meanwhile shows now.
    if (doc.indexOf(from) >= 0) {
      _record();
      doc.leave(from);
      _merged();
    }
  }

  /// What this person just did is one step for Ctrl+Z.
  void _record([String tag = '']) {
    final doc = _doc;
    final base = _base;
    if (doc == null || base == null) return;
    final step = doc.since(base, tag: tag);
    if (step == null) return;
    _steps.add(step);
    _base = doc.state;
    _stepsChanged();
  }

  void _stepsChanged() {
    final can = (_steps.canUndo, _steps.canRedo);
    if (can == _canStep) return;
    _canStep = can;
    if (_alive) setState(() {});
  }

  /// A change from elsewhere was taken in: it is no step of this person's, and words of a line that lost to it
  /// are kept in History.
  void _merged() {
    final doc = _doc;
    if (doc == null) return;
    _base = doc.state;
    final lost = doc.takeLost();
    if (lost.isNotEmpty) unawaited(_app.keepLost(doc.id, doc.accountId, lost));
  }

  /// Ctrl+Z and Ctrl+Y: this person's last step taken back, or made again. What came from elsewhere stays.
  void _takeBack({required bool redo}) {
    final doc = _doc;
    if (doc == null || _readOnly) return;
    _record();
    final place = _cursorPlace;
    final done = redo ? _steps.redo(doc) : _steps.undo(doc);
    _base = doc.state;
    _stepsChanged();
    if (done == null) return;
    _blocks = null;
    if (_title.text != doc.title) {
      _title.value = TextEditingValue(
        text: doc.title,
        selection: TextSelection.collapsed(offset: (done.titleAt ?? doc.title.length).clamp(0, doc.title.length)),
      );
    }
    _syncFields();
    _changed(structure: true);
    if (done.caret case final caret?) {
      _focusAt(caret);
    } else if (done.titleAt != null) {
      _titleFocus.requestFocus();
    } else {
      _keepCursorShown(place);
    }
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
        f.text.show(
          b.marked,
          selection: TextSelection.collapsed(offset: at < 0 ? b.text.length : math.min(at, b.text.length)),
        );
      } else if (f.text.marked.json != b.marks) {
        f.text.show(b.marked);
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

  /// The cursor to [c]. [keepStyle]: it got there by typing (Enter), so what typing puts on stays.
  void _focusAt(Caret c, {bool keepStyle = false}) {
    final doc = _doc;
    if (doc == null || doc.blocks.isEmpty) return;
    final b = doc.blocks[c.block.clamp(0, doc.blocks.length - 1)];
    final f = _field(b);
    final at = TextSelection.collapsed(offset: c.offset.clamp(0, f.text.text.length));
    if (keepStyle) {
      f.text.place(at);
    } else {
      f.text.selection = at;
    }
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
    _changed(structure: false, tag: UndoStep.typing);
  }

  void _onText(String id, String text) {
    final doc = _doc!;
    final i = doc.indexOf(id);
    final f = _fields[id];
    if (i < 0 || f == null) return;
    final wasEmpty = doc.blocks[i].text.isEmpty;
    var m = f.text.marked;
    final edit = f.text.lastEdit;
    final clip = _pasting ? _pasted(edit) : null;
    // Enter on a phone's keyboard comes as a line break: it takes the note that is offered.
    if (_asking case final asking? when asking.block == id && edit?.$3 == '\n' && asking.found.isNotEmpty) {
      final old = doc.blocks[i].marked;
      f.text.show(old, selection: TextSelection.collapsed(offset: math.min(asking.end, old.text.length)));
      return _pickLink(asking.found[asking.at]);
    }
    if (edit != null && edit.$3.isEmpty) {
      final had = doc.blocks[i].marked;
      final cut = had.linkAround(edit.$1, edit.$2);
      if (cut != null && had.replace(edit.$1, edit.$2, '').text == text) {
        m = had.replace(cut.start, cut.end, '', on: const {});
        text = m.text;
        f.text.show(m, selection: TextSelection.collapsed(offset: m.utf16(cut.start)));
      }
    }
    // Letters typed one after another are one step; a paste is a step of its own.
    final tag = _pasting || edit == null || edit.$3.characters.length > 1 ? '' : UndoStep.typing;
    _pasting = false;
    try {
      final cursor = f.text.selection.baseOffset < 0 ? text.length : f.text.selection.baseOffset;
      if (text.contains('\n') || text.contains('\r')) {
        _stopAsking();
        List<DocLine?>? styles;
        if (clip != null && clip.lines.length > 1) {
          m = m.paint(edit!.$1, MarkedText.joinLines([for (final l in clip.lines) l.text]));
          styles = [edit.$1 == 0 ? clip.lines.first : null, ...clip.lines.skip(1)];
        }
        final caret = doc.splitMarked(i, m, cursor, styles: styles);
        _carry(id, caret);
        _syncFields();
        _focusAt(caret, keepStyle: true);
        _changed(structure: true);
        return;
      }
      if (clip != null && clip.lines.length == 1) {
        m = m.paint(edit!.$1, clip.lines.single.text);
        f.text.show(m);
        if (clip.whole && wasEmpty) {
          doc.splitMarked(i, m, cursor, styles: [clip.lines.single]);
          _changed(structure: true);
          return;
        }
      }
      final hit = edit != null && edit.$1 == edit.$2 && edit.$3 == ' ' ? doc.shortcutIn(i, m.text) : null;
      doc.setMarked(i, m);
      if (hit != null) {
        // What was typed is a step, and the kind it turns into is the next: Ctrl+Z gives the letters back.
        _record(tag);
        final cut = doc.applyShortcut(i, m, hit);
        final at = math.max(0, f.text.selection.baseOffset - cut);
        final line = doc.blocks[i];
        f.text.show(line.marked, selection: TextSelection.collapsed(offset: math.min(at, line.text.length)));
        _changed(structure: true, tag: UndoStep.shortcut);
        _shortcutIn = id;
        return;
      }
    } on LimitProblem catch (p) {
      final old = doc.blocks[i];
      f.text.show(old.marked, selection: TextSelection.collapsed(offset: old.text.length));
      _tell(p.message);
    }
    _changed(structure: false, tag: tag);
    _askLink(f);
  }

  /// What was just pasted, when it is what was last copied in KeepFlow.
  _Clip? _pasted((int, int, String)? edit) {
    final c = _clip;
    if (c == null || edit == null || edit.$3.isEmpty) return null;
    return _flat(edit.$3) == c.plain ? c : null;
  }

  /// The words selected in block [id], kept with their marks for a paste inside KeepFlow.
  void _copyWords(String id) {
    final f = _fields[id];
    if (f == null) return;
    final sel = f.text.selection;
    if (!sel.isValid || sel.isCollapsed) return;
    final m = f.text.marked;
    final piece = m.slice(m.letterOf(sel.start), m.letterOf(sel.end));
    _clip = _Clip(_flat(piece.text), [for (final l in piece.lines()) DocLine(l)]);
  }

  void _copyLines(List<int> lines) {
    final doc = _doc!;
    _clip = _Clip(_flat(_textOf(lines)), [for (final k in lines) DocLine.of(doc.blocks[k])], whole: true);
  }

  void _changed({required bool structure, String tag = ''}) {
    _typed = true;
    _shortcutIn = null;
    _record(tag);
    if (_adding == 0) _putLast = null;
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

  /// Before a note goes to another top category: what is typed goes with it.
  Future<void> _writeNow() async {
    await _addingAll;
    await _save();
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
        final (stamps, stamp) = await _app.saveDoc(s, sitting: _sitting);
        _sitting = false;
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
    await _addingAll;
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
    _shutOrNot();
    if (_doc == null) {
      if (_note != null && (!_shut || _app.arrivals != _arrivals)) {
        _arrivals = _app.arrivals;
        unawaited(_load());
      }
      return;
    }
    if (_app.revision != _remindedAt) {
      unawaited(_readReminders());
      unawaited(_readMoving());
    }
    if (_app.revision != _attachedAt) unawaited(_readFiles());
    if (_app.revision != _linksAt) unawaited(_readLinks());
    if (_app.arrivals == _arrivals) return;
    _arrivals = _app.arrivals;
    unawaited(_takeArrivals());
  }

  void _shutOrNot() {
    if (_shut == _wasShut || !_alive) return;
    setState(() => _wasShut = _shut);
    if (_shut) {
      for (final f in [_titleFocus, _bodyFocus, _noteFocus, _findFocus, _byFocus, for (final f in _fields.values) f.focus]) {
        f.unfocus();
      }
      _hideLink();
      _stopAsking();
    } else if (_doc != null) {
      unawaited(_see());
    }
  }

  Future<void> _readMoving() async {
    final moving = (await _app.notes.moves.moving()).contains(widget.noteId);
    if (_alive && moving != _moving) setState(() => _moving = moving);
  }

  /// Open in front of this person, so what others changed in it is seen.
  Future<void> _see() async {
    if (_app.settings.userId.isNotEmpty && _note != null && !_shut) await _app.sawNote(widget.noteId);
  }

  /// How each line looks to a reader, to tell which ones a change from elsewhere touched.
  Map<String, (String, String?, String, bool)> _looks() => {
    if (_doc case final doc?) ...{
      NoteDoc.titleFocus: (doc.title, null, '', false),
      for (final b in doc.blocks) b.id: (b.text, b.marks, b.kind, b.checked),
    },
  };

  /// Tints what differs from [before], where another person may have written it.
  void _tint(Map<String, (String, String?, String, bool)> before) {
    final note = _note;
    if (note == null || !(_app.tree.account(note.accountId)?.sharedLook ?? false)) return;
    final now = _looks();
    final changed = {
      for (final e in now.entries)
        if (before[e.key] != e.value) e.key,
    };
    // Words this person wrote on another device of theirs are no news. A tick does not say whose it is.
    if (note.editedBy == _app.settings.userId) changed.removeWhere((id) => before[id]?.$1 != now[id]!.$1);
    if (changed.isEmpty) return;
    setState(() => _tinted = {..._tinted, ...changed});
    _tintTimer?.cancel();
    _tintTimer = Timer(const Duration(seconds: 3), () {
      if (_alive) setState(() => _tinted = const {});
    });
  }

  Future<void> _readReminders() async {
    final asked = _remindedAt = _app.revision;
    final all = (await _app.reminders.ofNotes([widget.noteId]))[widget.noteId] ?? const <Reminder>[];
    if (!_alive || asked != _remindedAt || all.isEmpty && _reminders.isEmpty) return;
    final by = <String?, List<Reminder>>{};
    for (final r in all) {
      (by[r.blockId] ??= []).add(r);
    }
    setState(() => _reminders = by);
  }

  /// Opened from a reminder about one line: the line on screen, marked for a moment.
  void _showLine() {
    final id = widget.line;
    if (id == null || (_doc?.indexOf(id) ?? -1) < 0) return;
    setState(() {
      _folded.clear();
      _shownLine = id;
    });
    _shownLineTimer?.cancel();
    _shownLineTimer = Timer(const Duration(seconds: 3), () {
      if (_alive) setState(() => _shownLine = null);
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final ctx = _alive ? _fields[id]?.key.currentContext : null;
      if (ctx != null) unawaited(Scrollable.ensureVisible(ctx, alignment: 0.3));
    });
  }

  Future<void> _takeArrivals() async {
    final doc = _doc;
    if (doc == null) return;
    final synced = _app.synced != _synced;
    _synced = _app.synced;
    final note = await _app.notes.note(doc.id);
    if (!mounted) return;
    // Moved to another top category, from here or from the list: it is another note now.
    if (_app.movedTo.containsKey(doc.id)) {
      _left = true;
      _timer?.cancel();
      widget.onClose();
      return;
    }
    if (note == null) return;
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
    _record();
    final before = _looks();
    final merged = doc.merge(note, rows, focused: _focused);
    _merged();
    _note = note;
    _edited = note.editedAt;
    _apply(merged);
    _shutOrNot();
    if (synced) {
      _tint(before);
      unawaited(_see());
    }
    if (!_readOnly && !(_app.tree.account(doc.accountId)?.canEdit ?? false)) {
      // Made a viewer while it was open.
      _app.closedForTicks(_tickFromCard);
      setState(() => _readOnly = true);
    }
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
      if (_adding == 0 && _putLast?.$1.$1 != id) _putLast = null;
      if (_shortcutIn != id) _shortcutIn = null;
      if (id != NoteDoc.titleFocus && _last != id) setState(() => _last = id);
      if (_blocks != null) setState(() => _blocks = null);
      return;
    }
    if (_focused == id) _focused = null;
    if (_asking?.block == id) _stopAsking();
    final doc = _doc;
    if (doc == null) return;
    // The line may hold a link whose note got another name while it was typed in.
    if (_linksAt >= 0 && doc.linked.isNotEmpty) unawaited(_readLinks());
    _record();
    final before = _looks();
    final m = doc.leave(id);
    _merged();
    if (m.any) {
      if (m.title) _title.text = doc.title;
      _syncFields();
      if (_alive) _tint(before);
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
    final pressed = HardwareKeyboard.instance;
    _pasting =
        (_ctrl && e.logicalKey == LogicalKeyboardKey.keyV) ||
        (pressed.isShiftPressed && e.logicalKey == LogicalKeyboardKey.insert);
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
    final listed = doc.blocks[i].isListed;
    if (_asking case final asking? when asking.block == id && !_ctrl && !keys.isAltPressed) {
      if (_askingKey(asking, key)) return KeyEventResult.handled;
    }
    // Lines are reached in the order they show, which is not their order when ticked items go to the bottom.
    final shown = _shown();
    final at = shown.indexOf(i);
    final before = at > 0 ? shown[at - 1] : null;
    final after = at >= 0 && at < shown.length - 1 ? shown[at + 1] : null;

    // Copied words keep their marks for a paste inside KeepFlow; the copy itself goes on as usual.
    if (_ctrl && !keys.isShiftPressed && (key == LogicalKeyboardKey.keyC || key == LogicalKeyboardKey.keyX)) {
      _copyWords(id);
    }

    if (!_readOnly && modPressed) {
      final shift = keys.isShiftPressed;
      final alt = keys.isAltPressed;
      final style = switch (key) {
        LogicalKeyboardKey.keyB when !shift && !alt => MarkKind.bold,
        LogicalKeyboardKey.keyI when !shift && !alt => MarkKind.italic,
        LogicalKeyboardKey.keyU when !shift && !alt => MarkKind.underline,
        LogicalKeyboardKey.keyX when shift && !alt => MarkKind.strike,
        _ => null,
      };
      if (style != null) {
        _style(style);
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.keyK && !shift && !alt) {
        unawaited(_link(id));
        return KeyEventResult.handled;
      }
      final kind = _kindKey(e, shift: shift, alt: alt);
      if (kind != null) {
        _kind(kind, [i]);
        return KeyEventResult.handled;
      }
    }

    if (!_readOnly) {
      if (key == LogicalKeyboardKey.keyC && _ctrl && keys.isShiftPressed) {
        _toggleItems([i]);
        return KeyEventResult.handled;
      }
      if ((key == LogicalKeyboardKey.enter || key == LogicalKeyboardKey.numpadEnter) && _ctrl) {
        if (item) _tick(i);
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.tab && listed && !_ctrl && !keys.isAltPressed) {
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
        // Right after a shortcut typed at the start, what was typed comes back as text.
        if (_steps.last case final s? when _shortcutIn == id && s.tag == UndoStep.shortcut && s.line == id) {
          _takeBack(redo: false);
          return KeyEventResult.handled;
        }
        // A heading or a list line turns into text first; the next Backspace joins it to the line above.
        final kind = doc.blocks[i].kind;
        if (kind != BlockKind.text && BlockKind.wordsOnly(kind)) {
          doc.setKind(i, BlockKind.text);
          _changed(structure: true);
          return KeyEventResult.handled;
        }
        if (before == null) {
          final goes = text.isEmpty && after != null && !doc.blocks[i].isAttached;
          return goes ? _removeEmpty(id, i, after) : KeyEventResult.handled;
        }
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

  void _deleteBlocks({bool files = true}) {
    final doc = _doc!;
    final shownBefore = _shown();
    final (lo, _) = _range;
    final keep = lo > 0 ? doc.blocks[shownBefore[lo - 1]].id : null;
    final gone = doc.removeWhere({
      for (final k in _selectedWithChildren)
        if (files || !doc.blocks[k].isAttached) doc.blocks[k].id,
    });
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
    if (!_readOnly && modPressed) {
      final shift = keys.isShiftPressed;
      final alt = keys.isAltPressed;
      final style = switch (key) {
        LogicalKeyboardKey.keyB when !shift && !alt => MarkKind.bold,
        LogicalKeyboardKey.keyI when !shift && !alt => MarkKind.italic,
        LogicalKeyboardKey.keyU when !shift && !alt => MarkKind.underline,
        LogicalKeyboardKey.keyX when shift && !alt => MarkKind.strike,
        _ => null,
      };
      final kind = _kindKey(e, shift: shift, alt: alt);
      if (style != null || kind != null) {
        style != null ? _style(style) : _kind(kind!, _selected);
        return KeyEventResult.handled;
      }
    }
    if (keys.isShiftPressed && key == LogicalKeyboardKey.arrowUp) {
      setState(() => _blocks = (anchor, math.max(0, extent - 1)));
    } else if (keys.isShiftPressed && key == LogicalKeyboardKey.arrowDown) {
      setState(() => _blocks = (anchor, math.min(last, extent + 1)));
    } else if (_ctrl && keys.isShiftPressed && key == LogicalKeyboardKey.keyC) {
      if (!_readOnly) _toggleItems(_selected);
    } else if (_ctrl && key == LogicalKeyboardKey.keyA) {
      setState(() => _blocks = (0, last));
    } else if (_ctrl && key == LogicalKeyboardKey.keyC) {
      _copyLines(_selected);
      unawaited(Clipboard.setData(ClipboardData(text: _textOf(_selected))));
    } else if (_ctrl && key == LogicalKeyboardKey.keyX && !keys.isShiftPressed) {
      final all = _readOnly ? _selected : _selectedWithChildren;
      // A copied line is words only, so cutting a picture would lose it.
      final lines = [
        for (final k in all)
          if (!doc.blocks[k].isAttached) k,
      ];
      if (lines.isNotEmpty) {
        _copyLines(lines);
        unawaited(Clipboard.setData(ClipboardData(text: _textOf(lines))));
        if (!_readOnly) _deleteBlocks(files: false);
      }
      if (lines.length < all.length) {
        _tell('Pictures and files stay in place. Move them by their handle or their menu.');
      }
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

  /// What the toolbar's buttons act on: the selected lines, else the line the cursor was in last.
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

  void _toggleItems(List<int> lines) => _kind(BlockKind.check, lines);

  /// Ctrl+Alt+1 and 2 for headings, Ctrl+Shift+8 for bullets, Ctrl+Shift+7 for numbered lines, by the key's place
  /// on the keyboard, so Shift's symbol does not matter.
  static String? _kindKey(KeyEvent e, {required bool shift, required bool alt}) {
    const physical = [
      PhysicalKeyboardKey.digit1,
      PhysicalKeyboardKey.digit2,
      PhysicalKeyboardKey.digit7,
      PhysicalKeyboardKey.digit8,
    ];
    const logical = [
      LogicalKeyboardKey.digit1,
      LogicalKeyboardKey.digit2,
      LogicalKeyboardKey.digit7,
      LogicalKeyboardKey.digit8,
    ];
    var k = physical.indexOf(e.physicalKey);
    if (k < 0) k = logical.indexOf(e.logicalKey);
    // AltGr comes as Ctrl+Alt on Windows, and with a digit it types a letter on many keyboards (~ on French ones).
    final down = HardwareKeyboard.instance.logicalKeysPressed;
    final heading =
        alt && !shift && !down.contains(LogicalKeyboardKey.altRight) && !down.contains(LogicalKeyboardKey.altGraph);
    return switch (k) {
      0 when heading => BlockKind.h1,
      1 when heading => BlockKind.h2,
      2 when shift && !alt => BlockKind.number,
      3 when shift && !alt => BlockKind.bullet,
      _ => null,
    };
  }

  /// Lines [lines] (else the buttons' target) become [kind], or text when they all are already.
  void _kind(String kind, [List<int>? lines]) {
    final doc = _doc;
    if (doc == null || _readOnly) return;
    final target = lines ?? _target;
    if (target.isEmpty) return;
    doc.toggleKind(target, kind);
    _changed(structure: true);
    _refocus(target.first);
  }

  /// Bold, italic, underline or strikethrough: over the selection, over every selected line, or for what is typed
  /// next.
  void _style(String kind) {
    final doc = _doc;
    if (doc == null || _readOnly) return;
    if (_blocks != null) {
      final lines = [
        for (final k in _selected)
          if (doc.blocks[k].text.isNotEmpty) k,
      ];
      if (lines.isEmpty) return;
      final all = lines.every((k) {
        final m = doc.blocks[k].marked;
        return m.covers(kind, 0, m.length);
      });
      for (final k in lines) {
        final m = doc.blocks[k].marked;
        doc.setMarked(k, all ? m.remove(kind, 0, m.length) : m.add(kind, 0, m.length));
      }
      _syncFields();
      _changed(structure: true);
      return;
    }
    final id = _last;
    final f = id == null ? null : _fields[id];
    final i = id == null ? -1 : doc.indexOf(id);
    if (f == null || i < 0) return;
    final sel = f.text.selection;
    final next = f.text.toggle(kind);
    if (next != null) {
      doc.setMarked(i, next);
      _changed(structure: false);
    }
    setState(() {});
    _refocusSel(id!, sel);
  }

  /// The cursor back in block [id] with [sel], after a button: what typing puts on stays.
  void _refocusSel(String id, TextSelection sel) {
    final f = _fields[id];
    if (f == null || !sel.isValid) return;
    f.text.place(
      TextSelection(
        baseOffset: sel.baseOffset.clamp(0, f.text.text.length),
        extentOffset: sel.extentOffset.clamp(0, f.text.text.length),
      ),
    );
    if (!f.focus.hasFocus) f.focus.requestFocus();
  }

  /// Ctrl+K: a link on the selection, on the link the cursor is in, or new words with a link at the cursor.
  Future<void> _link([String? at]) async {
    final doc = _doc;
    final id = at ?? _last;
    final f = id == null ? null : _fields[id];
    if (doc == null || f == null || _readOnly) return;
    final sel = f.text.selection.isValid ? f.text.selection : TextSelection.collapsed(offset: f.text.text.length);
    final m = f.text.marked;
    var a = m.letterOf(sel.start);
    var b = m.letterOf(sel.end);
    final current = a == b
        ? (m.linkAt(a) ?? (a > 0 ? m.linkAt(a - 1) : null))
        : m.marks.where((x) => x.kind == MarkKind.link && x.start <= a && x.end >= b).firstOrNull;
    if (a == b && current != null) {
      a = current.start;
      b = current.end;
    }
    final choice = await askLink(context, current: current?.url, askWords: a == b);
    if (!mounted) return;
    final i = doc.indexOf(f.id);
    if (choice == null || i < 0) return _refocusSel(f.id, sel);
    final now = f.text.marked;
    var moved = false;
    if (now.text != m.text) {
      // Changed from another device while the box was open: the words move with it, and a change to them is left.
      final (s, e, put) = m.diff(now.text);
      if (e <= a) {
        final by = MarkedText(put).length - (e - s);
        a += by;
        b += by;
        moved = true;
      } else if (s < b || (a == b && s <= a)) {
        return _refocusSel(f.id, f.text.selection);
      }
    }
    final MarkedText next;
    var after = moved ? TextSelection(baseOffset: now.utf16(a), extentOffset: now.utf16(b)) : sel;
    if (choice.remove) {
      next = now.remove(MarkKind.link, a, b);
    } else if (a == b) {
      final n = MarkedText(choice.words).length;
      next = now.replace(a, a, choice.words, on: const {}).add(MarkKind.link, a, a + n, choice.url);
      after = TextSelection.collapsed(offset: next.utf16(a + n));
    } else {
      next = now.add(MarkKind.link, a, b, choice.url);
    }
    try {
      doc.setMarked(i, next);
    } on LimitProblem catch (p) {
      return _tell(p.message);
    }
    f.text.show(next, selection: after);
    _changed(structure: false);
    _refocusSel(f.id, after);
  }

  void _removeLink(String id, LinkHit hit) {
    final doc = _doc;
    final f = _fields[id];
    final i = doc?.indexOf(id) ?? -1;
    if (doc == null || f == null || i < 0 || _readOnly) return;
    final m = f.text.marked;
    final next = m.remove(hit.note ? MarkKind.note : MarkKind.link, m.letterOf(hit.start), m.letterOf(hit.end));
    doc.setMarked(i, next);
    f.text.show(next);
    _changed(structure: false);
  }

  // ------------------------------------------------------------------ links

  /// The link under [global] in [f]'s words, and where it shows on screen.
  (LinkHit, Rect)? _linkAt(_Field f, Offset global) {
    final r = _render(f.key);
    if (r == null || !r.attached) return null;
    final local = r.globalToLocal(global);
    for (final l in linksIn(f.text.marked)) {
      for (final box in r.getBoxesForSelection(TextSelection(baseOffset: l.start, extentOffset: l.end))) {
        final rect = box.toRect();
        if (rect.inflate(1).contains(local)) return (l, MatrixUtils.transformRect(r.getTransformTo(null), rect));
      }
    }
    return null;
  }

  /// A tap on a link opens it on a touch screen; with a mouse, a click with Ctrl (Cmd) does, and a plain click
  /// places the cursor. Where nothing can be changed, a plain click opens it too.
  void _released(_Field f, PointerUpEvent e) {
    final p = _press;
    _press = null;
    if (p == null) return;
    final quick = DateTime.now().difference(p.$2) < const Duration(milliseconds: 500);
    if (!quick || (e.position - p.$1).distance > kTouchSlop) return;
    final touch = p.$3 == PointerDeviceKind.touch || p.$3 == PointerDeviceKind.stylus;
    final hit = _linkAt(f, e.position)?.$1;
    // A link to a note is one thing: there is nothing in it to put the cursor in, so a click opens it too.
    if (hit != null && (touch || modPressed || _readOnly || hit.note)) _openHit(hit);
  }

  void _openHit(LinkHit hit) => hit.note ? unawaited(_openNote(hit.url, hit.state)) : unawaited(openLink(context, hit.url));

  Future<void> _openNote(String id, [String? state]) async {
    if (state == LinkState.closed) {
      return _tell('You cannot open this note: it is not in a category you have, or it has not arrived here yet.');
    }
    if (state == LinkState.gone) return _tell('This note was deleted.');
    if (id == widget.noteId) return _tell('This link is to the note you are in.');
    _hideLink();
    await _leave();
    if (mounted) widget.onOpenNote(id);
  }

  /// The notes that link here, and the titles of those this one links to as they are now.
  Future<void> _readLinks() async {
    final asked = _linksAt = _app.revision;
    final doc = _doc;
    if (doc == null) return;
    final from = await _app.notes.links.to(widget.noteId);
    final linked = doc.linked;
    final shown = linked.isEmpty ? null : await _app.notes.links.reader(linked);
    if (!_alive || asked != _linksAt || _doc != doc) return;
    if (shown != null) {
      _record();
      final changed = doc.retitle(shown, focused: _focused);
      if (changed.isNotEmpty) {
        _steps.retitle(changed, shown);
        // No step of this person's, and nothing to save.
        _base = doc.state;
        _syncFields();
      }
    }
    if (!listEquals(from, _linkedFrom)) setState(() => _linkedFrom = from);
  }

  // ------------------------------------------------------------------ asking for a link to a note

  /// After a change to the words of [f]: `[[` just typed opens the list, and what follows it narrows the list.
  void _askLink(_Field f) {
    final sel = f.text.selection;
    final asked = sel.isValid && sel.isCollapsed ? linkAsked(f.text.text, sel.baseOffset) : null;
    final had = _asking;
    final same = had != null && asked != null && had.block == f.id && had.start == asked.start;
    if (asked == null || !same && asked.typed.isNotEmpty) return _stopAsking();
    if (same) {
      had
        ..typed = asked.typed
        ..at = 0
        ..narrow();
      _askingEntry?.markNeedsBuild();
      return;
    }
    if (!(f.text.lastEdit?.$3.endsWith('[') ?? false)) return _stopAsking();
    _stopAsking();
    _hideLink();
    final now = _asking = _Asking(f.id, asked.start);
    Overlay.of(context).insert(_askingEntry = OverlayEntry(builder: _askingList));
    unawaited(
      _app.notes.links.all(but: widget.noteId).then((all) {
        if (!_alive || _asking != now) return;
        now
          ..picks = LinkPicks(all)
          ..narrow();
        _askingEntry?.markNeedsBuild();
      }),
    );
  }

  void _stopAsking() {
    _asking = null;
    _askingEntry?.remove();
    _askingEntry = null;
  }

  /// The keys of the list while it shows. Any that moves the cursor closes it.
  bool _askingKey(_Asking asking, LogicalKeyboardKey key) {
    final n = asking.found.length;
    switch (key) {
      case LogicalKeyboardKey.escape:
        _stopAsking();
        return true;
      case LogicalKeyboardKey.arrowDown || LogicalKeyboardKey.arrowUp when n > 0:
        asking.at = (asking.at + (key == LogicalKeyboardKey.arrowDown ? 1 : n - 1)) % n;
        _askingEntry?.markNeedsBuild();
        return true;
      case LogicalKeyboardKey.enter || LogicalKeyboardKey.numpadEnter || LogicalKeyboardKey.tab when n > 0:
        _pickLink(asking.found[asking.at]);
        return true;
      case LogicalKeyboardKey.arrowDown ||
          LogicalKeyboardKey.arrowUp ||
          LogicalKeyboardKey.arrowLeft ||
          LogicalKeyboardKey.arrowRight ||
          LogicalKeyboardKey.home ||
          LogicalKeyboardKey.end:
        _stopAsking();
    }
    return false;
  }

  void _placeAsking(_Asking asking) {
    if (!_alive || _asking != asking) return;
    final f = _fields[asking.block];
    final r = f == null ? null : _render(f.key);
    final overlay = Overlay.of(context).context.findRenderObject() as RenderBox?;
    if (r == null || !r.attached || overlay == null) return;
    final caret = r.getLocalRectForCaret(TextPosition(offset: math.min(asking.start, f!.text.text.length)));
    final near = MatrixUtils.transformRect(r.getTransformTo(overlay), caret);
    if (near == asking.near) return;
    asking.near = near;
    _askingEntry?.markNeedsBuild();
  }

  Widget _askingList(BuildContext context) {
    final asking = _asking;
    if (asking == null) return const SizedBox.shrink();
    // The field cannot be measured while the page is being built.
    WidgetsBinding.instance.addPostFrameCallback((_) => _placeAsking(asking));
    final near = asking.near;
    if (near == null) return const SizedBox.shrink();
    // Above a phone's keyboard and its toolbar.
    final keyboard = MediaQuery.viewInsetsOf(context).bottom;
    return Padding(
      padding: EdgeInsets.only(bottom: keyboard),
      child: CustomSingleChildLayout(
        delegate: _NearRect(near),
        child: TextFieldTapRegion(
          child: LinkPicker(
            found: asking.found,
            at: asking.at,
            recent: asking.typed.trim().isEmpty,
            waiting: asking.picks == null,
            onPick: _pickLink,
          ),
        ),
      ),
    );
  }

  /// `[[` and what was typed after it become a link to [n].
  void _pickLink(LinkedNote n) {
    final asking = _asking;
    _stopAsking();
    final doc = _doc;
    final f = asking == null ? null : _fields[asking.block];
    final i = asking == null ? -1 : doc?.indexOf(asking.block) ?? -1;
    if (doc == null || f == null || i < 0 || _readOnly) return;
    final m = f.text.marked;
    // Changed from elsewhere meanwhile.
    if (asking!.end > m.text.length || m.text.substring(asking.start, asking.end) != '[[${asking.typed}') return;
    final a = m.letterOf(asking.start);
    final b = m.letterOf(asking.end);
    final rest = m.text.substring(asking.end);
    var next = m.replace(a, b, n.title, on: const {});
    final to = a + MarkedText(n.title).length;
    next = next.add(MarkKind.note, a, to, n.id);
    if (rest.isEmpty) next = next.replace(to, to, ' ', on: const {});
    try {
      doc.setMarked(i, next);
    } on LimitProblem catch (p) {
      return _tell(p.message);
    }
    f.text.show(next, selection: TextSelection.collapsed(offset: next.utf16(rest.isEmpty ? to + 1 : to)));
    _changed(structure: false);
    if (!f.focus.hasFocus) f.focus.requestFocus();
  }

  /// "Link to a note" in the menu: `[[` typed for the person, at the cursor, or at the end of the note.
  void _startLink() {
    final doc = _doc;
    if (doc == null || _readOnly) return;
    if (_fields[_last] == null) {
      final last = doc.blocks.last;
      var end = doc.blocks.length - 1;
      try {
        // Not in a caption, nor in an item that may be folded away.
        if (last.isAttached || last.checked) {
          end = doc.insert(doc.blocks.length).block;
          _syncFields();
          _changed(structure: true);
        }
      } on LimitProblem catch (p) {
        return _tell(p.message);
      }
      _last = doc.blocks[end].id;
      _focusAt(Caret(end, doc.blocks[end].text.length));
    }
    final f = _fields[_last]!;
    if (!f.focus.hasFocus) f.focus.requestFocus();
    final at = f.text.selection.isValid ? f.text.selection.end : f.text.text.length;
    final text = f.text.text;
    final put = at > 0 && text[at - 1].trim().isNotEmpty ? ' [[' : '[[';
    f.text.value = TextEditingValue(
      text: '${text.substring(0, at)}$put${text.substring(at)}',
      selection: TextSelection.collapsed(offset: at + put.length),
    );
    _onText(f.id, f.text.text);
  }

  void _hovered(_Field f, PointerHoverEvent e) {
    if (e.kind != PointerDeviceKind.mouse) return;
    final found = _linkAt(f, e.position);
    if (found == null) {
      if (_hover?.$1 == f.id) _hideLinkSoon();
      return;
    }
    _hoverTimer?.cancel();
    if (_hover?.$1 == f.id && _hover?.$2 == found.$1) return;
    setState(() => _hover = (f.id, found.$1, found.$2));
    final shown = _hoverEntry;
    if (shown != null) {
      shown.markNeedsBuild();
    } else {
      Overlay.of(context).insert(_hoverEntry = OverlayEntry(builder: _hoverCard));
    }
  }

  void _hideLinkSoon() {
    _hoverTimer?.cancel();
    _hoverTimer = Timer(const Duration(milliseconds: 350), _hideLink);
  }

  void _hideLink() {
    _hoverTimer?.cancel();
    if (!_alive) return;
    _hoverEntry?.remove();
    _hoverEntry = null;
    if (_hover != null) setState(() => _hover = null);
  }

  Widget _hoverCard(BuildContext context) {
    final h = _hover;
    final overlay = Overlay.of(context).context.findRenderObject() as RenderBox?;
    if (h == null || overlay == null) return const SizedBox.shrink();
    final (id, hit, rect) = h;
    final at = MatrixUtils.transformRect(overlay.getTransformTo(null).clone()..invert(), rect);
    return CustomSingleChildLayout(
      delegate: _NearRect(at),
      child: TextFieldTapRegion(
        child: MouseRegion(
          onEnter: (_) => _hoverTimer?.cancel(),
          onExit: (_) => _hideLinkSoon(),
          child: LinkCard(
            url: hit.note ? (_fields[id]?.text.text ?? '').safeCut(hit.start, hit.end) : hit.url,
            note: hit.note,
            onOpen: hit.state == LinkState.closed || hit.state == LinkState.gone
                ? null
                : () {
                    _hideLink();
                    _openHit(hit);
                  },
            onCopy: hit.note
                ? null
                : () {
                    _hideLink();
                    unawaited(copyAddress(this.context, hit.url));
                  },
            onRemove: hit.stored && !_readOnly
                ? () {
                    _hideLink();
                    _removeLink(id, hit);
                  }
                : null,
          ),
        ),
      ),
    );
  }

  /// The field's menu (a long press, or a right click): Copy and Cut keep the marks for a paste inside KeepFlow,
  /// and on a link its address with Open, Copy and Remove.
  Widget _menu(_Field f, EditableTextState state) {
    final items = [
      for (final x in state.contextMenuButtonItems)
        if (x.type == ContextMenuButtonType.copy || x.type == ContextMenuButtonType.cut)
          x.copyWith(
            onPressed: () {
              _copyWords(f.id);
              x.onPressed?.call();
            },
          )
        else if (x.type == ContextMenuButtonType.paste)
          x.copyWith(
            onPressed: () {
              _pasting = true;
              x.onPressed?.call();
            },
          )
        else
          x,
    ];
    final sel = f.text.selection;
    final hit = sel.isValid
        ? linksIn(f.text.marked).where((l) => l.start <= sel.start && sel.end <= l.end).firstOrNull
        : null;
    if (hit != null) {
      final shown = hit.note ? f.text.text.safeCut(hit.start, hit.end) : shownAddress(hit.url);
      final label = shown.length > 40 ? '${shown.substring(0, 39)}…' : shown;
      items.insertAll(0, [
        ContextMenuButtonItem(
          label: 'Open $label',
          onPressed: () {
            ContextMenuController.removeAny();
            _openHit(hit);
          },
        ),
        if (!hit.note)
          ContextMenuButtonItem(
            label: 'Copy address',
            onPressed: () {
              ContextMenuController.removeAny();
              unawaited(copyAddress(context, hit.url));
            },
          ),
        if (hit.stored && !_readOnly)
          ContextMenuButtonItem(
            label: 'Remove link',
            onPressed: () {
              ContextMenuController.removeAny();
              _removeLink(f.id, hit);
            },
          ),
      ]);
    }
    return AdaptiveTextSelectionToolbar.buttonItems(anchors: state.contextMenuAnchors, buttonItems: items);
  }

  Future<void> _copyAs({required bool markdown}) async {
    final doc = _doc;
    if (doc == null) return;
    final blocks = [for (final b in doc.blocks) b.toBlock(doc.accountId, doc.id)];
    await Clipboard.setData(
      ClipboardData(
        text: markdown ? noteToMarkdown(doc.title, blocks, _attached) : noteToPlainText(doc.title, blocks, _attached),
      ),
    );
    if (_alive) _tell(markdown ? 'Copied as Markdown' : 'Copied as plain text');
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

  /// The cursor back in line [i] after a toolbar button was used, where it was in it.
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

  // ------------------------------------------------------------------ pictures, videos and files

  bool get _mayAdd => !_readOnly && _files != null && _doc != null && !_left && _alive;

  /// A phone or a tablet, in the app or in its browser: a computer's camera is not what a note is made with.
  bool get _hasCamera =>
      (defaultTargetPlatform == TargetPlatform.android || defaultTargetPlatform == TargetPlatform.iOS) &&
      ImagePicker().supportsImageSource(ImageSource.camera);

  Future<void> _readFiles() async {
    final asked = _attachedAt = _app.revision;
    final all = await _app.notes.files.ofNote(widget.noteId);
    if (!_alive || asked != _attachedAt || all.isEmpty && _attached.isEmpty) return;
    setState(() => _attached = all);
  }

  /// [pick] asks the person, outside KeepFlow; what they chose goes in at the cursor.
  Future<void> _choose(Future<List<XFile>> Function() pick) async {
    final doc = _doc;
    if (doc == null || !_mayAdd) return;
    final settings = _app.settings;
    try {
      // Android may stop the app while the camera is open: then what was taken is here at the next start.
      await settings.setPickingFor(doc.id);
      final chosen = await _app.lock.errand(pick);
      if (chosen.isEmpty) return;
      _mayAdd ? _add(chosen) : _tell('The note was closed or can no longer be changed, so nothing was added.');
    } on PlatformException catch (e) {
      _tell(e.code.contains('denied') ? 'Allow it for KeepFlow in the settings of your device.' : 'That did not open.');
    } finally {
      await settings.setPickingFor(null);
    }
  }

  void _pickPicture({bool camera = false}) => unawaited(
    _choose(
      () async => camera
          ? [?await ImagePicker().pickImage(source: ImageSource.camera, requestFullMetadata: false)]
          : await ImagePicker().pickMultiImage(requestFullMetadata: false),
    ),
  );

  void _pickVideo({bool camera = false}) => unawaited(
    _choose(
      () async =>
          camera ? [?await ImagePicker().pickVideo(source: ImageSource.camera)] : await ImagePicker().pickMultiVideo(),
    ),
  );

  void _pickFiles() => unawaited(_choose(() async => [for (final f in await FilePicker.pickFiles()) f.xFile]));

  /// What the camera or the picker gave when Android had stopped the app meanwhile.
  Future<void> _takeLost() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
    final settings = _app.settings;
    if (_doc == null || settings.pickingFor != _doc!.id) return;
    await settings.setPickingFor(null);
    try {
      final lost = await ImagePicker().retrieveLostData();
      if (lost.files case final files? when files.isNotEmpty && _mayAdd) _add(files);
    } on Object catch (e) {
      debugPrint('KeepFlow: nothing came back from the picker (${e.runtimeType})');
    }
  }

  /// A picture or a sticker from the phone's keyboard.
  void _fromKeyboard(KeyboardInsertedContent c) {
    final bytes = c.data;
    if (bytes == null || bytes.isEmpty || !_mayAdd) return;
    final type = c.mimeType.split('/').last;
    _addAll(1, (_) => Files.prepareBytes(bytes, name: 'picture.$type', mime: c.mimeType));
  }

  void _add(List<XFile> chosen, {(String, bool)? at}) =>
      _addAll(chosen.length, (k) => Files.prepare(chosen[k]), at: at);

  /// The cursor, as a block and a place in it; the end of the note when there is none.
  (String, int) get _cursorSpot {
    final doc = _doc!;
    var i = _last == null ? -1 : doc.indexOf(_last!);
    final sel = i < 0 ? null : _fields[_last]?.text.selection;
    if (i < 0) i = doc.blocks.length - 1;
    final b = doc.blocks[i];
    final at = sel != null && sel.isValid ? sel.extentOffset : b.text.length;
    return (b.id, at > 0 && at >= b.text.length ? NoteDoc.below : at);
  }

  /// Reads each and puts it in the note, one after another, at the cursor or where it was dropped. One that is
  /// refused leaves nothing behind, and the others still go in.
  void _addAll(int count, Future<ReadyFile> Function(int k) read, {(String, bool)? at}) {
    final doc = _doc!;
    final files = _files!;
    // As it is now: what is typed while they are read does not move the place.
    final spot = at == null ? _cursorSpot : (at.$1, at.$2 ? NoteDoc.below : NoteDoc.above);
    setState(() => _adding += count);
    _addingAll = _addingAll.then((_) async {
      // Two pastes at one place keep their order.
      var after = _putLast?.$1 == spot ? _putLast!.$2 : spot;
      for (var k = 0; k < count; k++) {
        String? kept;
        try {
          final ready = await read(k);
          final block = AppRepository.newId();
          final file = await files.keep(ready, accountId: doc.accountId, noteId: doc.id, blockId: block);
          kept = file.id;
          if (_readOnly) throw const FileProblem('This note cannot be changed any more, so nothing was added.');
          _attached = {..._attached, block: file};
          _place(doc, block, file.kind, after);
          kept = null;
          after = (block, NoteDoc.below);
          _putLast = (spot, after);
          if (file.kind == BlockKind.file && FileRules.kindOf(file.mime) == BlockKind.image) {
            _tell('This picture went in unchanged, as a file. It may hold the place where it was taken.');
          }
        } on FileProblem catch (p) {
          _tell(p.message);
        } on LimitProblem catch (p) {
          _tell(p.message);
        } on Object catch (e) {
          debugPrint('KeepFlow: a file was not added (${e.runtimeType})');
          _tell('It could not be added. Try again.');
        }
        if (kept != null) await _app.notes.files.remove(kept);
        _adding--;
        if (_alive) setState(() {});
      }
    });
  }

  void _place(NoteDoc doc, String block, String kind, (String, int) at) {
    var i = doc.indexOf(at.$1);
    var offset = at.$2;
    if (i < 0) (i, offset) = (doc.blocks.length - 1, NoteDoc.below);
    final put = doc.insertAttached(i, offset, id: block, kind: kind);
    _typed = true;
    if (!_alive) return;
    final next = doc.blocks[put + 1].id;
    final typing = _focused != null && _focused != NoteDoc.titleFocus;
    _syncFields();
    _changed(structure: true);
    if (typing) {
      // Someone who went on typing in another line stays there.
      if (_focused == at.$1 || _focused == next) _focusAt(Caret(put + 1, 0));
    } else {
      _last = next;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final ctx = _alive ? _fields[block]?.place : null;
        if (ctx != null) unawaited(Scrollable.ensureVisible(ctx, alignment: 0.3));
      });
    }
  }

  void _removeFile(String block) {
    final doc = _doc!;
    final i = doc.indexOf(block);
    if (i < 0) return;
    final what = switch (doc.blocks[i].kind) {
      BlockKind.image => 'Picture',
      BlockKind.video => 'Video',
      _ => 'File',
    };
    final gone = doc.removeWhere({block});
    _syncFields();
    _changed(structure: true);
    _undoable('$what removed', (d) => d.bringBack(gone));
  }

  /// The viewer at the picture or video of [block], with the note's others beside it.
  Future<void> _view(String block) async {
    final files = _files;
    final doc = _doc;
    if (files == null || doc == null) return;
    final shown = [
      for (final b in doc.blocks)
        if (b.kind != BlockKind.file)
          if (_attached[b.id] case final f?) (f, b.text),
    ];
    final start = shown.indexWhere((s) => s.$1.blockId == block);
    if (start < 0 || !await loadPart(context, viewerPart) || !mounted) return;
    FocusManager.instance.primaryFocus?.unfocus();
    await Navigator.of(
      context,
      rootNavigator: true,
    ).push(MaterialPageRoute<void>(fullscreenDialog: true, builder: (_) => fileViewer(files, shown, start)));
    // Esc closes the note next.
    if (_alive) _noteFocus.requestFocus();
  }

  /// Whether [at] on the page is over this note.
  bool _over(Offset at) {
    final box = _alive && !_hidden ? context.findRenderObject() as RenderBox? : null;
    return box != null && box.attached && (Offset.zero & box.size).contains(box.globalToLocal(at));
  }

  /// A file dragged over the page from outside it: the line shows where it would go.
  void _overFile(Offset? at) {
    if (!_alive) return;
    if (at == null || !_mayAdd || !_over(at)) {
      if (_dropAt != null) setState(() => _dropAt = null);
      return;
    }
    _dragScroll(at);
    for (final id in _shownIds()) {
      final box = _fields[id]?.place?.findRenderObject() as RenderBox?;
      if (box == null || !box.attached) continue;
      if (box.globalToLocal(at).dy <= box.size.height) return _overDrop(id, at);
    }
    final last = _shownIds().lastOrNull;
    if (last != null && _dropAt != (last, true)) setState(() => _dropAt = (last, true));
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
    if (_doc == null || !_alive || _shut) return;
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
    final box = _fields[onto]?.place?.findRenderObject() as RenderBox?;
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
    final key = e.logicalKey;
    final keys = HardwareKeyboard.instance;
    final undo = key == LogicalKeyboardKey.keyZ || key == LogicalKeyboardKey.keyY;
    if (undo && _ctrl && !keys.isAltPressed && !_readOnly && (e is KeyDownEvent || e is KeyRepeatEvent)) {
      // The find bar's own boxes undo their own letters.
      if (_findFocus.hasFocus || _byFocus.hasFocus || _composing) return KeyEventResult.ignored;
      _takeBack(redo: key == LogicalKeyboardKey.keyY || keys.isShiftPressed);
      return KeyEventResult.handled;
    }
    if (e is! KeyDownEvent) return KeyEventResult.ignored;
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
    if (!HardwareKeyboard.instance.isAltPressed || _ctrl) return KeyEventResult.ignored;
    if (key == LogicalKeyboardKey.keyR && _canRemind) {
      unawaited(_remind());
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.keyH) {
      unawaited(_history());
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.enter || key == LogicalKeyboardKey.numpadEnter) {
      unawaited(_details());
      return KeyEventResult.handled;
    }
    if (_readOnly) return KeyEventResult.ignored;
    final template = _note?.template ?? false;
    final Future<void> Function()? action = switch (key) {
      LogicalKeyboardKey.keyD => _duplicate,
      LogicalKeyboardKey.keyT => _template,
      // A template is in none of the lists where these two show.
      LogicalKeyboardKey.keyP || LogicalKeyboardKey.keyA when template => null,
      LogicalKeyboardKey.keyP => _pin,
      LogicalKeyboardKey.keyC => _colour,
      LogicalKeyboardKey.keyM => _move,
      LogicalKeyboardKey.keyA => _archive,
      LogicalKeyboardKey.keyI when _mayAdd => () async => _pickFiles(),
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

  /// A viewer sets reminders of their own on a note they cannot change.
  bool get _canRemind => _doc != null && _note?.trashedAt == null;

  /// The bell of the note, or of its line [blockId].
  Future<void> _remind({String? blockId, Reminder? edit}) async {
    final n = await _written();
    if (n != null && mounted) await showReminders(context, n, blockId: blockId, edit: edit);
  }

  Widget _chips(List<Reminder> all, Color? ink) => Wrap(
    spacing: 6,
    runSpacing: 6,
    children: [
      for (final r in all)
        ReminderChip(
          r,
          ink: ink,
          // One that rang opens the list, with Done and Snooze.
          onTap: () =>
              _remind(blockId: r.blockId, edit: _app.canChangeReminder(r) && !r.overdue(DateTime.now()) ? r : null),
        ),
    ],
  );

  /// What the note said before, with a way back to it. A version put back there is read here from the start:
  /// the steps of this sitting are no longer steps on the note that shows.
  Future<void> _history() async {
    final n = await _written();
    if (n == null || !mounted) return;
    final changed = await showHistory(context, n);
    if (!_alive) return;
    if (changed) await _reload();
    if (_alive) _noteFocus.requestFocus();
  }

  Future<void> _reload() async {
    await _save();
    final note = await _app.notes.note(widget.noteId);
    if (!_alive || note == null || note.deletedAt != null) return;
    final doc = NoteDoc.load(note, await _app.notes.blocks(note.id), newId: AppRepository.newId);
    if (!_alive) return;
    _note = note;
    _edited = note.editedAt;
    _title.text = doc.title;
    _steps.clear();
    _sitting = true;
    _blocks = null;
    setState(() => _doc = doc);
    _base = doc.state;
    _stepsChanged();
    _syncFields();
    unawaited(_readFiles());
  }

  Future<void> _private() async {
    final n = await _written();
    if (n != null && mounted) await togglePrivate(context, n);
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
    // Into another top category it is a note of its own there, and this one closes (see _takeArrivals).
    if (!_app.movedTo.containsKey(n.id)) await _refresh();
  }

  Future<void> _copyTo() async {
    final n = await _written();
    if (n != null && mounted) await copyNotesTo(context, [n.id], first: n.accountId);
  }

  Future<void> _duplicate() async {
    final n = await _written();
    if (n != null && mounted) await duplicateNote(context, n);
  }

  Future<void> _template() async {
    final n = await _written();
    if (n == null || !mounted) return;
    await toggleTemplate(context, n);
    await _refresh();
  }

  Future<void> _use() async {
    final n = await _written();
    if (n != null && mounted) await useTemplate(context, n);
  }

  Future<void> _details() async {
    final n = await _written();
    if (n != null && mounted) await showNoteDetails(context, n);
    if (_alive) _noteFocus.requestFocus();
  }

  Future<void> _send() async {
    final n = await _written();
    if (n != null && mounted) await sendNote(context, n);
  }

  Future<void> _export() async {
    final n = await _written();
    if (n != null && mounted) await openNoteExport(context, n);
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
    final places = _app.writablePlaces();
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

    // The toolbar sits above the keyboard on a phone, and at the top of the note on a wider screen.
    final phone = context.isPhone;
    (note?.private ?? false) ? _app.lock.telling.add(this) : _app.lock.telling.remove(this);
    final body = _shut
        ? Column(
            children: [
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: Padding(padding: const EdgeInsets.fromLTRB(4, 4, 4, 0), child: _closeButton()),
              ),
              Expanded(child: PrivateGate(note: note!, ask: doc == null)),
            ],
          )
        : doc == null
        ? const Center(child: CircularProgressIndicator())
        : Focus(
            focusNode: _noteFocus,
            onKeyEvent: _onKey,
            child: Column(
              children: [
                _bar(context, doc),
                if (!_readOnly && !phone) _tools(context, doc, top: true),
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
                _foot(context, doc),
                if (!_readOnly && phone) _tools(context, doc, top: false),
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

  Widget _closeButton() => IconButton(
    tooltip: '${widget.linked ? 'Back to the note before' : 'Close'} (${NoteKeys.close})',
    onPressed: _close,
    icon: Icon(widget.pane && !widget.linked ? Icons.close_rounded : Icons.arrow_back_rounded),
  );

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
    final template = note?.template ?? false;
    String keyed(String label, String key) => context.isPhone ? label : '$label ($key)';
    final find = IconButton(
      tooltip: 'Find in note (Ctrl+F)',
      onPressed: _askFind,
      icon: const Icon(Icons.find_in_page_outlined),
    );
    // A phone has no room for every button.
    final narrow = context.isPhone && !_readOnly;
    final small = narrow && context.width < 360;
    final rings = _reminders.isNotEmpty;
    final actions = <Widget>[
      if (!narrow) find,
      if (!trashed)
        IconButton(
          tooltip: 'Reminders (${NoteKeys.remind})',
          onPressed: _remind,
          icon: Icon(rings ? Icons.notifications_active_rounded : Icons.notifications_none_rounded),
        ),
      if (trashed && (_app.tree.account(doc.accountId)?.canEdit ?? false)) ...[
        TextButton.icon(onPressed: _restore, icon: const Icon(Icons.restore_rounded), label: const Text('Restore')),
        IconButton(
          tooltip: 'Delete forever',
          onPressed: _deleteForever,
          icon: const Icon(Icons.delete_forever_outlined),
        ),
      ] else if (!_readOnly) ...[
        if (note?.archivedAt == null && !template)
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
        if (!small && !template)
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
      PopupMenuButton<VoidCallback>(
        tooltip: 'More',
        icon: const Icon(Icons.more_vert_rounded),
        onSelected: (act) => act(),
        itemBuilder: (_) => [
          for (final (act, icon, label) in <(VoidCallback, IconData, String)>[
            if (narrow) ...[
              (_askFind, Icons.find_in_page_outlined, 'Find in note'),
              (() => _askFind(replace: true), Icons.find_replace_rounded, 'Replace'),
              (() => unawaited(_move()), Icons.drive_file_move_outline, 'Move to'),
            ],
            if (small && !template)
              (
                () => unawaited(_archive()),
                note?.archivedAt == null ? Icons.archive_outlined : Icons.unarchive_outlined,
                note?.archivedAt == null ? 'Archive' : 'Unarchive',
              ),
            if (!trashed && _app.tree.tops.any((a) => a.canEdit))
              (() => unawaited(_copyTo()), Icons.copy_all_outlined, 'Copy to'),
            if (!_readOnly) ...[
              (
                () => unawaited(_duplicate()),
                Icons.control_point_duplicate_rounded,
                keyed('Duplicate', NoteKeys.duplicate),
              ),
              () {
                final (icon, label, _) = templateChoice(context, note);
                return (() => unawaited(_template()), icon, keyed(label, NoteKeys.template));
              }(),
              () {
                final (icon, label, _) = privateChoice(context, note);
                return (() => unawaited(_private()), icon, label);
              }(),
              (_startLink, Icons.sticky_note_2_outlined, keyed('Link to a note', '[[')),
            ],
            (() => unawaited(_send()), Icons.send_outlined, 'Send'),
            (() => unawaited(_history()), Icons.history_rounded, 'History${narrow ? '' : ' (${NoteKeys.history})'}'),
            (() => unawaited(_export()), Icons.file_download_outlined, 'Export or print'),
            (() => unawaited(_copyAs(markdown: true)), Icons.code_rounded, 'Copy as Markdown'),
            (() => unawaited(_copyAs(markdown: false)), Icons.short_text_rounded, 'Copy as plain text'),
            (() => unawaited(_details()), Icons.info_outline_rounded, keyed('Note details', NoteKeys.details)),
          ])
            PopupMenuItem(
              value: act,
              child: ListTile(leading: Icon(icon), title: Text(label)),
            ),
        ],
      ),
    ];

    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 4, 4, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              _closeButton(),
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
          if (template && !trashed)
            _Banner(
              text: 'A template: new notes are made from it',
              style: t.bodySmall,
              action: _app.newNotePlace == null
                  ? null
                  : TextButton.icon(
                      onPressed: _use,
                      icon: const Icon(Icons.note_add_outlined, size: 18),
                      label: const Text('New note from this'),
                      style: TextButton.styleFrom(visualDensity: VisualDensity.compact),
                    ),
            ),
          if (note?.private ?? false) _Banner(text: 'Private', style: t.bodySmall),
          if (_moving)
            _Banner(
              text: 'Moving: its files are still being copied. You can go on writing.',
              style: t.bodySmall,
            ),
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
    final numbers = BlockKind.numbers([for (final b in doc.blocks) (b.kind, b.indent)]);
    final linkColor = swatch?.ink ?? scheme.primary;
    final body = t.bodyLarge?.copyWith(height: 1.45);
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
      final heading = BlockKind.heading(b.kind);
      final style =
          switch (b.kind) {
            BlockKind.h1 => body?.copyWith(fontSize: 22, fontWeight: FontWeight.w700, height: 1.3),
            BlockKind.h2 => body?.copyWith(fontSize: 18.5, fontWeight: FontWeight.w700, height: 1.35),
            _ => body,
          }?.copyWith(
            color: ticked ? ink.withValues(alpha: 0.55) : ink,
            decoration: ticked ? TextDecoration.lineThrough : null,
            decorationColor: ink.withValues(alpha: 0.55),
          );
      f.text.link = linkColor;
      final lead = switch (b.kind) {
        BlockKind.bullet => _Bullet(depth: r.depth, style: style, color: ink.withValues(alpha: 0.8)),
        BlockKind.number => Text(
          '${numbers[i]}.',
          textAlign: TextAlign.end,
          style: style?.copyWith(fontFeatures: const [FontFeature.tabularFigures()], color: ink.withValues(alpha: 0.8)),
        ),
        _ => null,
      };
      // The field keeps its key wherever the line is, so turning a line into an item never takes the cursor away.
      final field = KeyedSubtree(
        key: f.key,
        child: Listener(
          onPointerDown: (e) => _press = e.buttons == kPrimaryButton ? (e.position, DateTime.now(), e.kind) : null,
          onPointerUp: (e) => _released(f, e),
          child: MouseRegion(
            onHover: (e) => _hovered(f, e),
            onExit: (_) {
              if (_hover?.$1 == f.id) _hideLinkSoon();
            },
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
                contentInsertionConfiguration: _files == null || _readOnly
                    ? null
                    : ContentInsertionConfiguration(onContentInserted: _fromKeyboard),
                decoration: plain(
                  b.isAttached && !_readOnly
                      ? 'Caption'
                      : shownCount == 1 && doc.blocks.length == 1 && !_readOnly
                      ? (b.isItem ? 'List item' : 'Note')
                      : null,
                ),
                contextMenuBuilder: (context, state) => _menu(f, state),
                onChanged: (text) => _onText(f.id, text),
                onTap: _clearBlocks,
              ),
            ),
          ),
        ),
      );
      final line = b.isAttached
          ? KeyedSubtree(
              key: f.box,
              child: FileBlock(
                key: ValueKey(b.id),
                file: _attached[b.id],
                kind: b.kind,
                files: _files,
                caption: field,
                id: b.id,
                readOnly: _readOnly,
                touch: touch,
                focus: f.focus,
                ink: swatch?.ink ?? scheme.primary,
                muted: hint,
                onView: () => unawaited(_view(b.id)),
                onRemove: () => _removeFile(b.id),
                onDragUpdate: _dragScroll,
                onDragEnd: () => setState(() => _dropAt = null),
              ),
            )
          : _Line(
              key: ValueKey(b.id),
              id: b.id,
              item: b.isItem,
              lead: lead,
              checked: b.checked,
              depth: r.depth,
              readOnly: _readOnly,
              touch: touch,
              focus: f.focus,
              ink: swatch?.ink ?? scheme.primary,
              muted: hint,
              field: field,
              reminders: _canRemind && (_reminders[b.id]?.isNotEmpty ?? false)
                  ? _chips(_reminders[b.id]!, swatch?.ink)
                  : null,
              onRemind: _canRemind ? () => _remind(blockId: b.id) : null,
              onTick: () => _tick(doc.indexOf(b.id)),
              onRemove: () => _removeItem(doc.indexOf(b.id)),
              onDragUpdate: _dragScroll,
              onDragEnd: () => setState(() => _dropAt = null),
            );
      final drop = _dropAt;
      final marked = chosen || _shownLine == b.id || _tinted.contains(b.id);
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
              color: marked ? scheme.primary.withValues(alpha: 0.16) : null,
              borderRadius: marked ? BorderRadius.circular(6) : null,
              border: drop?.$1 == b.id
                  ? Border(
                      top: drop!.$2 ? BorderSide.none : BorderSide(color: scheme.primary, width: 2),
                      bottom: drop.$2 ? BorderSide(color: scheme.primary, width: 2) : BorderSide.none,
                    )
                  : null,
            ),
            child: heading ? Padding(padding: const EdgeInsets.only(top: 8), child: line) : line,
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
            // Under a picture the next line is a line of text, not its caption.
            if (last.isAttached) return _newLastLine();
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
                  children: [
                    DecoratedBox(
                      decoration: BoxDecoration(
                        color: _tinted.contains(NoteDoc.titleFocus) ? scheme.primary.withValues(alpha: 0.16) : null,
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: title,
                    ),
                    if (_canRemind && (_reminders[null]?.isNotEmpty ?? false))
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 6),
                        child: _chips(_reminders[null]!, swatch?.ink),
                      ),
                    const SizedBox(height: 8),
                    ...lines,
                    if (_adding > 0)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 10),
                        child: Row(
                          children: [
                            SizedBox.square(
                              dimension: 16,
                              child: CircularProgressIndicator(strokeWidth: 2, color: swatch?.ink),
                            ),
                            const SizedBox(width: 10),
                            Text(
                              _adding == 1 ? 'Adding' : 'Adding $_adding',
                              style: t.labelLarge?.copyWith(color: hint),
                            ),
                          ],
                        ),
                      ),
                    if (_linkedFrom.isNotEmpty) LinkedFrom(notes: _linkedFrom, onOpen: _openNote),
                  ],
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

  /// The toolbar: marks in the line, kinds of line, depth and order, and the list's own menu. Each mark and kind
  /// shows whether it is on where the cursor is, or over the selection.
  Widget _tools(BuildContext context, NoteDoc doc, {required bool top}) {
    final target = _target;
    final one = target.length == 1 ? target.single : null;
    final listed = one != null && doc.blocks[one].isListed;
    final mode = _noteMode;
    final (ticked, items) = doc.tally;
    final phone = context.isPhone;
    final touch = phone || !isDesktopLike;
    final scheme = Theme.of(context).colorScheme;
    final kinds = {for (final k in target) doc.blocks[k].kind};
    final f = _last == null ? null : _fields[_last];
    final lines = _blocks != null;
    final mod = modKey;
    Widget button(String tip, Widget icon, VoidCallback? onPressed, {bool on = false}) => IconButton(
      tooltip: tip,
      icon: icon,
      isSelected: on,
      visualDensity: phone ? VisualDensity.standard : VisualDensity.compact,
      style: on
          ? IconButton.styleFrom(
              backgroundColor: scheme.primary.withValues(alpha: 0.14),
              foregroundColor: scheme.primary,
            )
          : null,
      onPressed: onPressed,
    );
    Widget kind(String tip, Widget icon, String k) =>
        button(tip, icon, target.isEmpty ? null : () => _kind(k), on: kinds.length == 1 && kinds.single == k);
    const gap = SizedBox(height: 24, child: VerticalDivider(width: 14));
    PopupMenuItem<void Function()> act(void Function() run, bool on, IconData icon, String label) => PopupMenuItem(
      value: run,
      enabled: on,
      child: ListTile(enabled: on, leading: Icon(icon), title: Text(label)),
    );

    final inline = ListenableBuilder(
      listenable: f?.text ?? const AlwaysStoppedAnimation(0),
      builder: (context, _) {
        final can = f != null || lines;
        bool isOn(String k) => !lines && (f?.text.isOn(k) ?? false);
        Widget mark(String tip, IconData icon, String k) =>
            button(tip, Icon(icon), can ? () => _style(k) : null, on: isOn(k));
        return Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            mark('Bold ($mod+B)', Icons.format_bold_rounded, MarkKind.bold),
            mark('Italic ($mod+I)', Icons.format_italic_rounded, MarkKind.italic),
            mark('Underline ($mod+U)', Icons.format_underlined_rounded, MarkKind.underline),
            mark('Strikethrough ($mod+Shift+X)', Icons.format_strikethrough_rounded, MarkKind.strike),
            button(
              'Link ($mod+K)',
              const Icon(Icons.add_link_rounded),
              f != null && !lines ? () => unawaited(_link()) : null,
              on: isOn(MarkKind.link),
            ),
          ],
        );
      },
    );

    return TextFieldTapRegion(
      child: DecoratedBox(
        decoration: BoxDecoration(
          border: Border(
            top: top ? BorderSide.none : BorderSide(color: context.tone.hairline),
            bottom: top ? BorderSide(color: context.tone.hairline) : BorderSide.none,
          ),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
          child: Builder(
            builder: (context) {
              final groups = [
                button('Undo ($mod+Z)', const Icon(Icons.undo_rounded), _steps.canUndo ? () => _takeBack(redo: false) : null),
                button('Redo ($mod+Y)', const Icon(Icons.redo_rounded), _steps.canRedo ? () => _takeBack(redo: true) : null),
                gap,
                inline,
                gap,
                kind('Heading 1 ($mod+Alt+1)', const _TextIcon('H1'), BlockKind.h1),
                kind('Heading 2 ($mod+Alt+2)', const _TextIcon('H2'), BlockKind.h2),
                kind('Bulleted list ($mod+Shift+8)', const Icon(Icons.format_list_bulleted_rounded), BlockKind.bullet),
                kind('Numbered list ($mod+Shift+7)', const Icon(Icons.format_list_numbered_rounded), BlockKind.number),
                kind('Checkbox (Ctrl+Shift+C)', const Icon(Icons.check_box_outlined), BlockKind.check),
                gap,
                button(
                  'Indent (Tab)',
                  const Icon(Icons.format_indent_increase_rounded),
                  listed ? () => _indent(one, 1) : null,
                ),
                button(
                  'Outdent (Shift+Tab)',
                  const Icon(Icons.format_indent_decrease_rounded),
                  listed ? () => _indent(one, -1) : null,
                ),
                button(
                  'Move up (Alt+Up)',
                  const Icon(Icons.arrow_upward_rounded),
                  one == null ? null : () => _moveLine(one, up: true),
                ),
                button(
                  'Move down (Alt+Down)',
                  const Icon(Icons.arrow_downward_rounded),
                  one == null ? null : () => _moveLine(one, up: false),
                ),
              ];
              final add = PopupMenuButton<void Function()>(
                tooltip: 'Add a picture, a video or a file',
                enabled: _mayAdd,
                icon: const Icon(Icons.attach_file_rounded),
                onSelected: (act) => act(),
                itemBuilder: (context) => [
                  if (_hasCamera) ...[
                    act(() => _pickPicture(camera: true), true, Icons.photo_camera_outlined, 'Take a picture'),
                    act(() => _pickVideo(camera: true), true, Icons.videocam_outlined, 'Record a video'),
                  ],
                  act(_pickPicture, true, Icons.image_outlined, 'Pictures'),
                  act(_pickVideo, true, Icons.movie_outlined, 'Videos'),
                  act(_pickFiles, true, Icons.insert_drive_file_outlined, 'Files${touch ? '' : ' (${NoteKeys.file})'}'),
                ],
              );
              final menu = PopupMenuButton<void Function()>(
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
                    doc.blocks.any(
                      (b) =>
                          (b.kind == BlockKind.text || b.kind == BlockKind.bullet || b.kind == BlockKind.number) &&
                          b.text.trim().isNotEmpty,
                    ),
                    Icons.playlist_add_check_rounded,
                    'Turn every line into an item',
                  ),
                  act(() => _everyLine(false), items > 0, Icons.notes_rounded, 'Turn items into text'),
                ],
              );
              // At the top it wraps onto a second row when the note is narrow; above a phone's keyboard it scrolls.
              if (top) {
                return Wrap(crossAxisAlignment: WrapCrossAlignment.center, children: [...groups, gap, add, menu]);
              }
              return Row(
                children: [
                  Expanded(
                    child: SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(children: groups),
                    ),
                  ),
                  add,
                  menu,
                ],
              );
            },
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
    // What is typed and not written yet is this person's.
    final by = !shared || note == null || (_doc?.peekSave()?.words ?? false) ? null : _app.nameOf(note.editedBy);
    final parts = [
      if (edited != null)
        by == null ? 'Edited ${Fmt.when(edited)}' : 'Edited by ${by == 'You' ? 'you' : by}, ${Fmt.when(edited)}',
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
}

class _Banner extends StatelessWidget {
  final String text;
  final TextStyle? style;
  final Widget? action;

  const _Banner({required this.text, this.style, this.action});

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(12, 6, 12, 0),
    child: Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.primary.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(10),
      ),
      child: action == null
          ? Text(text, style: style)
          : Wrap(
              spacing: 8,
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [Text(text, style: style), action!],
            ),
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

/// One line of the note: its field; for an item its handle, its box and a button that removes it; for a bullet or a
/// numbered line its mark.
class _Line extends StatefulWidget {
  final String id;
  final bool item;
  final Widget? lead;
  final bool checked;
  final int depth;
  final bool readOnly;
  final bool touch;
  final FocusNode focus;

  /// The box's colour when ticked, and the colour of the handle and the empty box.
  final Color ink;
  final Color muted;
  final Widget field;

  /// When this line's own reminders ring, under it.
  final Widget? reminders;

  /// The line's own bell; null where none can be set.
  final VoidCallback? onRemind;
  final VoidCallback onTick;
  final VoidCallback onRemove;
  final ValueChanged<Offset> onDragUpdate;
  final VoidCallback onDragEnd;

  const _Line({
    super.key,
    required this.id,
    required this.item,
    this.lead,
    required this.checked,
    required this.depth,
    required this.readOnly,
    required this.touch,
    required this.focus,
    required this.ink,
    required this.muted,
    required this.field,
    this.reminders,
    this.onRemind,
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
    if (!w.item) {
      final lead = w.lead;
      if (lead == null) return w.reminders == null ? w.field : _withReminders(w.field);
      // On the baseline of the line's first row of words, whatever the field's padding on this screen.
      return Padding(
        padding: EdgeInsetsDirectional.only(start: w.depth * _Line.step),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.baseline,
          textBaseline: TextBaseline.alphabetic,
          children: [
            Padding(
              padding: const EdgeInsetsDirectional.only(end: 8),
              child: ConstrainedBox(constraints: const BoxConstraints(minWidth: 20), child: lead),
            ),
            Expanded(child: _withReminders(w.field)),
          ],
        ),
      );
    }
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
                  Expanded(child: _withReminders(field!)),
                  if (w.onRemind case final remind?)
                    _button(near, 'Remind me of this item', Icons.notifications_none_rounded, remind),
                  if (!w.readOnly) _button(near, 'Remove item', Icons.close_rounded, w.onRemove),
                ],
              );
            },
            child: w.field,
          ),
        ),
      ),
    );
  }

  /// Its place is kept while it is hidden, so the words never move.
  Widget _button(bool shown, String tooltip, IconData icon, VoidCallback onPressed) => Visibility(
    visible: shown,
    maintainSize: true,
    maintainAnimation: true,
    maintainState: true,
    child: IconButton(
      tooltip: tooltip,
      constraints: const BoxConstraints.tightFor(width: 34, height: 34),
      padding: EdgeInsets.zero,
      style: const ButtonStyle(tapTargetSize: MaterialTapTargetSize.shrinkWrap),
      icon: Icon(icon, size: 18, color: widget.muted),
      onPressed: onPressed,
    ),
  );

  Widget _withReminders(Widget field) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      field,
      if (widget.reminders case final chips?) Padding(padding: const EdgeInsets.only(bottom: 6), child: chips),
    ],
  );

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

/// A bullet's mark, which changes with its depth: a dot, a ring, a square, an open square. It is set in a line of
/// [style], so it sits on the words' baseline.
class _Bullet extends StatelessWidget {
  final int depth;
  final TextStyle? style;
  final Color color;

  const _Bullet({required this.depth, required this.style, required this.color});

  @override
  Widget build(BuildContext context) {
    final round = depth % 4 < 2;
    final filled = depth.isEven;
    return Text.rich(
      TextSpan(
        children: [
          WidgetSpan(
            alignment: PlaceholderAlignment.middle,
            child: Container(
              width: 6.5,
              height: 6.5,
              decoration: BoxDecoration(
                shape: round ? BoxShape.circle : BoxShape.rectangle,
                color: filled ? color : null,
                border: filled ? null : Border.all(color: color, width: 1.3),
              ),
            ),
          ),
        ],
      ),
      textAlign: TextAlign.end,
      style: style,
    );
  }
}

/// A short label in place of an icon, as "H1".
class _TextIcon extends StatelessWidget {
  final String text;

  const _TextIcon(this.text);

  @override
  Widget build(BuildContext context) {
    final icon = IconTheme.of(context);
    return SizedBox.square(
      dimension: icon.size ?? 24,
      child: Center(
        child: Text(
          text,
          style: TextStyle(
            fontSize: 15,
            fontWeight: FontWeight.w800,
            color: icon.color,
            letterSpacing: -0.2,
            height: 1,
          ),
        ),
      ),
    );
  }
}

/// Puts a card just below [anchor], or above it when there is no room below, inside the screen.
extension on String {
  String safeCut(int start, int end) => substring(math.min(start, length), math.min(end, length));
}

/// A link to a note being asked for: `[[` at [start] in line [block], and the notes that fit what follows it.
class _Asking {
  final String block;
  final int start;
  String typed = '';
  int at = 0;
  LinkPicks? picks;
  List<LinkedNote> found = const [];

  /// Where the `[[` is on the page.
  Rect? near;

  _Asking(this.block, this.start);

  int get end => start + 2 + typed.length;

  void narrow() => found = picks?.of(typed) ?? const [];
}

class _NearRect extends SingleChildLayoutDelegate {
  final Rect anchor;

  const _NearRect(this.anchor);

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) => constraints.loosen();

  @override
  Offset getPositionForChild(Size size, Size child) {
    final x = math.max(8.0, math.min(anchor.left, size.width - child.width - 8));
    var y = anchor.bottom + 4;
    if (y + child.height > size.height - 8) y = anchor.top - 4 - child.height;
    return Offset(x, math.max(8.0, y));
  }

  @override
  bool shouldRelayout(_NearRect old) => old.anchor != anchor;
}
