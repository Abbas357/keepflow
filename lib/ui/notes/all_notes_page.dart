import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import '../../core/routing/app_router.dart';
import '../../core/utils/responsive.dart';
import '../../data/models/models.dart';
import '../../state/app_controller.dart';
import '../../state/note_order.dart';
import '../../state/note_selection.dart';
import '../../state/settings_controller.dart';
import '../widgets/common.dart';
import 'archive_page.dart' show notePath;
import 'many_notes.dart';
import 'note_actions.dart';
import 'note_card.dart';
import 'new_note.dart';
import 'note_frame.dart';
import 'templates.dart';

/// Every note of every category in one list, each marked with where it lives.
class AllNotesPage extends StatefulWidget {
  final int page;
  final String? noteId;

  const AllNotesPage({super.key, this.page = 1, this.noteId});

  @override
  State<AllNotesPage> createState() => _AllNotesPageState();
}

class _AllNotesPageState extends State<AllNotesPage> {
  late final AppController _app = context.read<AppController>();
  final _selection = NoteSelection();
  final _focus = FocusNode(debugLabel: 'all notes');
  NotePage? _shown;

  /// Only the notes of this colour, `(null,)` for none; null for every note.
  (String?,)? _colour;

  /// How many can be chosen, once that was asked for.
  int? _most;

  @override
  void dispose() {
    _selection.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _go({int? to, String? note}) => context.go(Routes.withNotes(Routes.notes, page: to ?? widget.page, note: note));

  void _close() {
    _go();
    // The keys of the page work again at once.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _focus.requestFocus();
    });
  }

  void _filter((String?,)? colour) {
    setState(() {
      _colour = colour;
      _most = null;
    });
    if (widget.page != 1) _go(to: 1, note: widget.noteId);
  }

  /// Those this person may change: only they can be chosen.
  bool _can(NoteItem i) => _app.tree.account(i.note.accountId)?.canEdit ?? false;

  Future<List<(String, bool)>> _all() => _app.notes.idsEverywhere([
    for (final a in _app.tree.tops)
      if (a.canEdit) a.id,
  ], colour: _colour);

  Future<void> _selectAll() async {
    final all = await _all();
    if (!mounted) return;
    setState(() => _most = all.length);
    _selection.add(all);
  }

  /// A page read again: chosen notes no longer in the list leave the choice.
  void _onShown(NotePage page) {
    if (identical(page, _shown)) return;
    _shown = page;
    if (_selection.isEmpty) return;
    final colour = _colour;
    _all().then((all) {
      if (!(mounted && colour == _colour)) return;
      if (_most != null) setState(() => _most = all.length);
      _selection.keepOnly({for (final (id, _) in all) id});
    });
  }

  void _closeAmong(List<String> ids) {
    if (ids.contains(widget.noteId)) _close();
  }

  void _selectPage() => _selection.add([
    for (final i in _shown?.items ?? const <NoteItem>[])
      if (_can(i)) (i.note.id, i.note.pinned),
  ]);

  void _new({bool list = false}) =>
      startNote(context, const Place.home(), page: widget.page, list: list, over: Routes.notes);

  void _fromTemplate() =>
      unawaited(newFromTemplate(context, const Place.home(), page: widget.page, over: Routes.notes));

  KeyEventResult _onKey(FocusNode _, KeyEvent e) {
    if (e is! KeyDownEvent) return KeyEventResult.ignored;
    final keys = HardwareKeyboard.instance;
    if (e.logicalKey == LogicalKeyboardKey.escape && _selection.isNotEmpty) {
      _selection.clear();
      return KeyEventResult.handled;
    }
    if (e.logicalKey == LogicalKeyboardKey.keyA && (keys.isControlPressed || keys.isMetaPressed) && widget.noteId == null) {
      _selectPage();
      return KeyEventResult.handled;
    }
    if (e.logicalKey == LogicalKeyboardKey.delete && _selection.isNotEmpty) {
      deleteChosen(context, _selection, before: _closeAmong);
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    // For the place a new note goes to, and for what this person may do.
    final app = context.watch<AppController>();
    final settings = context.watch<SettingsController>();
    final sort = settings.allNotesSort;
    final phone = context.isPhone;
    final pad = phone ? 12.0 : 24.0;
    final writes = app.newNotePlace != null;

    final top = AppBar(title: const Text('All notes'));
    final chosen = SelectionBar(
      selection: _selection,
      onSelectPage: _selectPage,
      onPin: () => pinChosen(context, _selection),
      onColour: () => colourChosen(context, _selection),
      onMove: () => moveChosen(context, _selection, before: _closeAmong),
      onCopy: () => copyChosen(context, _selection),
      onArchive: () => archiveChosen(context, _selection, before: _closeAmong),
      onDelete: () => deleteChosen(context, _selection, before: _closeAmong),
      onMore: () => moreForChosen(context, _selection, _shown?.items ?? const []),
    );
    final takeNote = writes && !phone
        ? Padding(
            padding: const EdgeInsets.only(top: 8, bottom: 12),
            child: Align(
              alignment: Alignment.topCenter,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 640),
                child: TakeANote(onTap: _new, onList: () => _new(list: true), onTemplate: _fromTemplate),
              ),
            ),
          )
        : null;

    final list = Focus(
      focusNode: _focus,
      autofocus: true,
      onKeyEvent: _onKey,
      child: Scaffold(
        floatingActionButton: writes && phone
            ? NewNoteButtons(onNote: _new, onList: () => _new(list: true), onTemplate: _fromTemplate)
            : null,
        appBar: PreferredSize(
          preferredSize: const Size.fromHeight(kToolbarHeight),
          child: ListenableBuilder(listenable: _selection, builder: (_, _) => _selection.isEmpty ? top : chosen),
        ),
        body: PagedNotes(
          what: ('notes', widget.page, sort, _colour),
          list: ('notes', widget.page),
          read: () => app.notes.everywhere(page: widget.page, sort: sort, colour: _colour),
          builder: (context, p) {
            _onShown(p);
            if (p.total == 0 && _colour == null) {
              return Column(
                children: [
                  if (takeNote != null) Padding(padding: EdgeInsets.symmetric(horizontal: pad), child: takeNote),
                  const Expanded(
                    child: EmptyState(
                      icon: Icons.sticky_note_2_outlined,
                      title: 'No notes yet',
                      message: 'The notes of all your categories show here, in one list.',
                    ),
                  ),
                ],
              );
            }
            return ListView(
              padding: EdgeInsets.fromLTRB(pad, 4, pad, phone ? 96 : 32).clearOfSystemBars(context),
              children: [
                ?takeNote,
                NotesHeader(total: p.total, sort: sort, sorts: NoteSort.forAll, onSort: settings.setAllNotesSort),
                ColourRow(colours: p.colours, chosen: _colour, onChoose: _filter),
                if (writes)
                  SelectAllOffer(
                    selection: _selection,
                    page: p,
                    where: 'in all categories',
                    can: _can,
                    total: _most,
                    onAll: _selectAll,
                  ),
                NoteCards(
                  items: p.items,
                  asList: settings.notesAsList,
                  compact: settings.cardsCompact,
                  showEdited: settings.showEdited,
                  sections: true,
                  openId: widget.noteId,
                  selection: writes ? _selection : null,
                  canChoose: _can,
                  path: (i) => notePath(app, i.note),
                  top: (i) => app.tree.account(i.note.accountId)?.color,
                  onOpen: (i) => _go(note: i.note.id),
                  onMenu: (i, at) => showNoteMenu(context, i.note, at: at),
                  onTick: (i, l) => app.tickItem(i.note.id, l.id),
                ),
                Pager(page: p, onPage: (n) => _go(to: n)),
              ],
            );
          },
        ),
      ),
    );

    return NoteFrame(
      list: list,
      noteId: widget.noteId,
      newIn: app.newNotePlace,
      onClose: _close,
      onGo: (p) => context.go(Routes.place(p)),
    );
  }
}
