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
import 'many_notes.dart';
import 'note_actions.dart';
import 'note_card.dart';
import 'note_frame.dart';

/// Where a note sits, as "Work > Meetings".
String notePath(AppController app, Note n) => app.tree.path(app.nearest(n.place)).map((c) => c.name).join(' > ');

/// The archived notes of every category, each marked with where it lives.
class ArchivePage extends StatefulWidget {
  final int page;
  final String? noteId;

  const ArchivePage({super.key, this.page = 1, this.noteId});

  @override
  State<ArchivePage> createState() => _ArchivePageState();
}

class _ArchivePageState extends State<ArchivePage> {
  final _selection = NoteSelection();
  NotePage? _shown;

  @override
  void dispose() {
    _selection.dispose();
    super.dispose();
  }

  void _go({int? to, String? note}) =>
      context.go(Routes.withNotes(Routes.archive, page: to ?? widget.page, note: note));

  /// A page read again: chosen notes no longer archived leave the choice.
  void _onShown(NotePage page) {
    if (identical(page, _shown)) return;
    _shown = page;
    if (_selection.isEmpty) return;
    _all().then((all) {
      if (!(mounted)) return;
      if (_most != null) setState(() => _most = all.length);
      _selection.keepOnly({for (final (id, _) in all) id});
    });
  }

  /// Those this person may change: only they can be chosen.
  bool _can(NoteItem i) => context.read<AppController>().tree.account(i.note.accountId)?.canEdit ?? false;

  Future<List<(String, bool)>> _all() {
    final app = context.read<AppController>();
    return app.notes.idsArchived([
      for (final a in app.tree.tops)
        if (a.canEdit) a.id,
    ]);
  }

  /// How many can be chosen, once that was asked for.
  int? _most;

  Future<void> _selectAll() async {
    final all = await _all();
    if (!mounted) return;
    setState(() => _most = all.length);
    _selection.add(all);
  }

  void _closeAmong(List<String> ids) {
    if (ids.contains(widget.noteId)) _go();
  }

  void _selectPage() {
    final page = _shown;
    if (page == null) return;
    _selection.add([
      for (final i in page.items)
        if (_can(i)) (i.note.id, i.note.pinned),
    ]);
  }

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
    final app = context.read<AppController>();
    final settings = context.watch<SettingsController>();
    final sort = settings.archiveSort;
    final pad = context.isPhone ? 12.0 : 24.0;
    final writes = app.tree.tops.any((a) => a.canEdit);

    final top = AppBar(title: const Text('Archive'));
    final chosen = SelectionBar(
      selection: _selection,
      archive: true,
      onSelectPage: _selectPage,
      onPin: () {},
      onColour: () => colourChosen(context, _selection),
      onMove: () => moveChosen(context, _selection, before: _closeAmong),
      onCopy: () => copyChosen(context, _selection),
      onArchive: () => archiveChosen(context, _selection, archive: false, before: _closeAmong),
      onDelete: () => deleteChosen(context, _selection, before: _closeAmong),
      onMore: () => moreForChosen(context, _selection, _shown?.items ?? const []),
    );

    final list = Focus(
      autofocus: true,
      onKeyEvent: _onKey,
      child: Scaffold(
        appBar: PreferredSize(
          preferredSize: const Size.fromHeight(kToolbarHeight),
          child: ListenableBuilder(listenable: _selection, builder: (_, _) => _selection.isEmpty ? top : chosen),
        ),
        body: PagedNotes(
          what: ('archive', widget.page, sort),
          list: ('archive', widget.page),
          read: () => app.notes.archived(page: widget.page, sort: sort),
          builder: (context, p) {
            _onShown(p);
            if (p.total == 0) {
              return const EmptyState(
                icon: Icons.archive_outlined,
                title: 'Nothing archived',
                message: 'An archived note leaves its category and waits here. Unarchive puts it back.',
              );
            }
            return ListView(
              padding: EdgeInsets.fromLTRB(pad, 4, pad, 32).clearOfSystemBars(context),
              children: [
                NotesHeader(total: p.total, sort: sort, sorts: NoteSort.forArchive, onSort: settings.setArchiveSort),
                if (writes)
                  SelectAllOffer(
                    selection: _selection,
                    page: p,
                    where: 'in the archive',
                    can: _can,
                    total: _most,
                    onAll: _selectAll,
                  ),
                const SizedBox(height: 8),
                NoteCards(
                  items: p.items,
                  asList: settings.notesAsList,
                  compact: settings.cardsCompact,
                  showEdited: settings.showEdited,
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
      onClose: () => _go(),
      onGo: (p) => context.go(Routes.place(p)),
    );
  }
}
