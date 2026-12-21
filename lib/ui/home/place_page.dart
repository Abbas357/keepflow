import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import '../../core/category_icons.dart';
import '../../core/routing/app_router.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/responsive.dart';
import '../../data/models/models.dart';
import '../../services/cloud_sync.dart';
import '../../state/app_controller.dart';
import '../../state/category_tree.dart';
import '../../state/note_order.dart';
import '../../state/note_selection.dart';
import '../navigation/app_menu.dart';
import '../../state/settings_controller.dart';
import '../notes/archive_page.dart';
import '../notes/many_notes.dart';
import '../notes/new_note.dart';
import '../notes/note_actions.dart';
import '../notes/note_card.dart';
import '../notes/note_frame.dart';
import '../sharing/notifications_page.dart';
import '../widgets/common.dart';
import 'category_details.dart';
import 'category_grid.dart';
import 'category_sheet.dart';

/// Home, a top category or a sub-category at any depth: one screen for every place.
class PlacePage extends StatefulWidget {
  final Place place;

  /// The page of notes, from `?page=`.
  final int page;

  /// The note open over the place, from `?note=`.
  final String? noteId;

  const PlacePage({super.key, required this.place, this.page = 1, this.noteId});

  @override
  State<PlacePage> createState() => _PlacePageState();
}

class _PlacePageState extends State<PlacePage> {
  final _query = TextEditingController();
  final _searchFocus = FocusNode();
  final _pageFocus = FocusNode(debugLabel: 'place');

  /// On a phone the search box takes the top bar's place while open.
  bool _searchOpen = false;
  bool _everywhere = false;
  Place? _leaving;

  /// The notes chosen here, across the pages.
  final _selection = NoteSelection();

  /// The page of notes on screen, for Ctrl+A and the one chosen note's menu.
  NotePage? _shown;

  /// Only the notes of this colour, `(null,)` for none; null for every note.
  (String?,)? _colour;

  Place get _place => context.read<AppController>().nearest(widget.place);

  @override
  void didUpdateWidget(PlacePage old) {
    super.didUpdateWidget(old);
    if (old.place != widget.place) {
      _closeSearch();
      _selection.clear();
      _colour = null;
      _shown = null;
    }
  }

  @override
  void dispose() {
    _query.dispose();
    _searchFocus.dispose();
    _pageFocus.dispose();
    _selection.dispose();
    super.dispose();
  }

  void _filter((String?,)? colour) {
    setState(() => _colour = colour);
    if (widget.page != 1) _toPage(1);
  }

  /// A page read again: chosen notes no longer in the list (another colour, or moved by sync) leave the choice.
  void _onShown(NotePage page) {
    if (identical(page, _shown)) return;
    _shown = page;
    if (_selection.isEmpty) return;
    final (place, colour) = (_place, _colour);
    context.read<AppController>().notes.idsInPlace(place, colour: colour).then((all) {
      if (mounted && place == _place && colour == _colour) _selection.keepOnly({for (final (id, _) in all) id});
    });
  }

  void _selectPage() {
    final page = _shown;
    if (page == null || !context.read<AppController>().canWriteNotes(_place)) return;
    _selection.add([for (final i in page.items) (i.note.id, i.note.pinned)]);
  }

  Future<void> _selectAll() async {
    final ids = await context.read<AppController>().notes.idsInPlace(_place, colour: _colour);
    _selection.add(ids);
  }

  bool get _byHand => context.read<SettingsController>().noteSort(_place) == NoteSort.hand;

  void _go(Place p) => context.go(Routes.place(p));

  void _openNote(Note n) => context.go(Routes.place(_place, page: widget.page, note: n.id));

  void _closeAmong(List<String> ids) {
    if (ids.contains(widget.noteId)) _closeNote();
  }

  void _closeNote() {
    context.go(Routes.place(_place, page: widget.page));
    // The keys of the page (Esc, search) work again at once.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _pageFocus.requestFocus();
    });
  }

  void _toPage(int page) => context.go(Routes.place(_place, page: page, note: widget.noteId));

  void _newNote() => startNote(context, _place, page: widget.page);

  void _newList() => startNote(context, _place, page: widget.page, list: true);

  void _up() {
    final p = _place;
    if (!p.isHome) _go(context.read<AppController>().tree.parentOf(p));
  }

  void _openSearch() {
    setState(() => _searchOpen = true);
    _searchFocus.requestFocus();
  }

  void _closeSearch() {
    _query.clear();
    _searchOpen = false;
    _everywhere = false;
    if (mounted) setState(() {});
    _pageFocus.requestFocus();
  }

  bool get _searching => _searchOpen || _query.text.isNotEmpty;

  KeyEventResult _onKey(FocusNode _, KeyEvent e) {
    if (e is! KeyDownEvent) return KeyEventResult.ignored;
    final keys = HardwareKeyboard.instance;
    final key = e.logicalKey;
    final ctrl = keys.isControlPressed || keys.isMetaPressed;
    if (key == LogicalKeyboardKey.escape && _selection.isNotEmpty) {
      _selection.clear();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.keyA && ctrl && !_searchFocus.hasFocus && widget.noteId == null) {
      _selectPage();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.delete && _selection.isNotEmpty) {
      deleteChosen(context, _selection, before: _closeAmong);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.escape) {
      if (widget.noteId != null) {
        _closeNote();
      } else if (_searching) {
        _closeSearch();
      } else if (!_place.isHome) {
        _up();
      } else {
        return KeyEventResult.ignored;
      }
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowUp && keys.isAltPressed) {
      _up();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.keyF && (keys.isControlPressed || keys.isMetaPressed)) {
      _openSearch();
      return KeyEventResult.handled;
    }
    // Typed into the search box, a slash is a slash.
    if (e.character == '/' && !_searchFocus.hasFocus) {
      _openSearch();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  void _add(Place p) => showCategorySheet(context, parent: p);

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppController>();
    final place = app.nearest(widget.place);
    // Deleted here or on another device while open, or no longer shared: up to what is still there.
    if (place != widget.place && _leaving != widget.place) {
      _leaving = widget.place;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _go(place);
      });
    }

    final drawer = context.width < Breakpoints.desktop;
    final still = MediaQuery.disableAnimationsOf(context);
    final query = _query.text.trim();
    final canNew = place.isHome ? app.newNotePlace != null : app.canWriteNotes(place);

    final list = PopScope(
      canPop: place.isHome && !_searching && widget.noteId == null,
      onPopInvokedWithResult: (popped, _) {
        // An open note closes itself first.
        if (popped || widget.noteId != null) return;
        _searching ? _closeSearch() : _up();
      },
      child: Focus(
        focusNode: _pageFocus,
        autofocus: true,
        onKeyEvent: _onKey,
        child: Scaffold(
          drawer: drawer ? const AppMenu() : null,
          floatingActionButton: canNew && context.isPhone && !_searching
              ? Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    FloatingActionButton(
                      heroTag: 'new list',
                      tooltip: 'New list',
                      onPressed: _newList,
                      backgroundColor: Theme.of(context).colorScheme.secondaryContainer,
                      foregroundColor: Theme.of(context).colorScheme.onSecondaryContainer,
                      child: const Icon(Icons.checklist_rounded),
                    ),
                    const SizedBox(width: 12),
                    FloatingActionButton.extended(
                      heroTag: 'new note',
                      tooltip: 'New note',
                      onPressed: _newNote,
                      icon: const Icon(Icons.edit_outlined),
                      label: const Text('New note'),
                    ),
                  ],
                )
              : null,
          appBar: _Bars(
            selection: _selection,
            chosen: SelectionBar(
              selection: _selection,
              onSelectPage: _selectPage,
              onPin: () => pinChosen(context, _selection),
              onColour: () => colourChosen(context, _selection),
              onMove: () => moveChosen(context, _selection, from: place, before: _closeAmong),
              onArchive: () => archiveChosen(context, _selection, before: _closeAmong),
              onDelete: () => deleteChosen(context, _selection, before: _closeAmong),
              onMore: () => moreForChosen(context, _selection, _shown?.items ?? const [], byHand: _byHand),
            ),
            top: _TopBar(
              place: place,
              tree: app.tree,
              menu: drawer,
              canAdd: app.canEdit(place),
              tiles: place.isHome ? app.tree.tops.length : app.tree.children(place).length,
              searchOpen: _searchOpen,
              query: _query,
              searchFocus: _searchFocus,
              onQuery: () => setState(() {}),
              onOpenSearch: _openSearch,
              onCloseSearch: _closeSearch,
              onUp: _up,
              onGo: _go,
              onAdd: () => _add(place),
            ),
          ),
          body: AnimatedSwitcher(
            duration: still ? Duration.zero : const Duration(milliseconds: 160),
            child: query.isEmpty
                ? _Content(
                    key: ValueKey(place),
                    place: place,
                    app: app,
                    page: widget.page,
                    openId: widget.noteId,
                    canNew: canNew,
                    onNew: _newNote,
                    onNewList: _newList,
                    onOpen: _openNote,
                    onPage: _toPage,
                    selection: _selection,
                    colour: _colour,
                    onColour: _filter,
                    onShown: _onShown,
                    onSelectAll: _selectAll,
                  )
                : _Results(
                    key: const ValueKey('search'),
                    place: place,
                    app: app,
                    query: query,
                    everywhere: _everywhere,
                    onEverywhere: (v) => setState(() => _everywhere = v),
                    onOpen: (p) {
                      _closeSearch();
                      _go(p);
                    },
                    onOpenNote: (n) {
                      _closeSearch();
                      context.go(Routes.place(app.nearest(n.place), note: n.id));
                    },
                  ),
          ),
        ),
      ),
    );

    return NoteFrame(
      list: list,
      noteId: widget.noteId,
      newIn: place.isHome ? app.newNotePlace : place,
      onClose: _closeNote,
      onGo: _go,
    );
  }
}

/// The top bar, or the bar of the chosen notes while some are chosen.
class _Bars extends StatelessWidget implements PreferredSizeWidget {
  final NoteSelection selection;
  final PreferredSizeWidget chosen;
  final PreferredSizeWidget top;

  const _Bars({required this.selection, required this.chosen, required this.top});

  @override
  Size get preferredSize => const Size.fromHeight(kToolbarHeight);

  @override
  Widget build(BuildContext context) =>
      ListenableBuilder(listenable: selection, builder: (_, _) => selection.isEmpty ? top : chosen);
}

class _TopBar extends StatelessWidget implements PreferredSizeWidget {
  final Place place;
  final CategoryTree tree;
  final bool menu;
  final bool canAdd;

  /// How many tiles the place shows: their order is offered from two.
  final int tiles;
  final bool searchOpen;
  final TextEditingController query;
  final FocusNode searchFocus;
  final VoidCallback onQuery;
  final VoidCallback onOpenSearch;
  final VoidCallback onCloseSearch;
  final VoidCallback onUp;
  final ValueChanged<Place> onGo;
  final VoidCallback onAdd;

  const _TopBar({
    required this.place,
    required this.tree,
    required this.menu,
    required this.canAdd,
    required this.tiles,
    required this.searchOpen,
    required this.query,
    required this.searchFocus,
    required this.onQuery,
    required this.onOpenSearch,
    required this.onCloseSearch,
    required this.onUp,
    required this.onGo,
    required this.onAdd,
  });

  @override
  Size get preferredSize => const Size.fromHeight(kToolbarHeight);

  String get _hint => place.isHome ? 'Search notes and categories' : 'Search in ${tree.name(place)}';

  @override
  Widget build(BuildContext context) {
    final phone = context.isPhone;
    final plus = canAdd
        ? Padding(
            padding: const EdgeInsets.only(right: 8),
            child: IconButton.filledTonal(
              tooltip: place.isHome ? 'Add category' : 'Add sub-category',
              icon: const Icon(Icons.add_rounded),
              onPressed: onAdd,
            ),
          )
        : const SizedBox(width: 8);
    final back = IconButton(tooltip: 'Up one level', icon: const Icon(Icons.arrow_back_rounded), onPressed: onUp);
    final bell = place.isHome && (context.watch<CloudSync?>()?.signedIn ?? false);
    final options = _PlaceOptions(place: place, tiles: tiles);

    if (phone && searchOpen) {
      return AppBar(
        leading: IconButton(
          tooltip: 'Close search',
          icon: const Icon(Icons.arrow_back_rounded),
          onPressed: onCloseSearch,
        ),
        title: TextField(
          controller: query,
          focusNode: searchFocus,
          autofocus: true,
          textInputAction: TextInputAction.search,
          decoration: InputDecoration.collapsed(hintText: _hint)
              .copyWith(focusedBorder: InputBorder.none, enabledBorder: InputBorder.none, filled: false),
          onChanged: (_) => onQuery(),
        ),
        actions: [
          if (query.text.isNotEmpty)
            IconButton(
              tooltip: 'Clear',
              icon: const Icon(Icons.close_rounded),
              onPressed: () {
                query.clear();
                onQuery();
              },
            ),
        ],
      );
    }

    if (phone) {
      final path = tree.path(place);
      return AppBar(
        automaticallyImplyLeading: false,
        leading: place.isHome ? (menu ? const MenuButton() : null) : back,
        titleSpacing: place.isHome && !menu ? null : 0,
        title: place.isHome
            ? const Text('KeepFlow')
            : Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (path.length > 1)
                    Text(
                      path.take(path.length - 1).map((c) => c.name).join(' > '),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.labelSmall?.copyWith(color: context.tone.muted),
                    ),
                  Text(path.lastOrNull?.name ?? '', maxLines: 1, overflow: TextOverflow.ellipsis),
                ],
              ),
        actions: [
          if (bell) const NotificationBell(),
          IconButton(tooltip: 'Search', icon: const Icon(Icons.search_rounded), onPressed: onOpenSearch),
          options,
          plus,
        ],
      );
    }

    return AppBar(
      automaticallyImplyLeading: false,
      leading: menu ? const MenuButton() : null,
      titleSpacing: menu ? 0 : 16,
      title: Row(
        children: [
          if (!place.isHome) ...[back, const SizedBox(width: 4)],
          Expanded(
            child: place.isHome ? const Text('KeepFlow') : _Breadcrumb(path: tree.path(place), onGo: onGo),
          ),
        ],
      ),
      actions: [
        if (bell) const NotificationBell(),
        const SizedBox(width: 8),
        SizedBox(
          width: 280,
          child: TextField(
            controller: query,
            focusNode: searchFocus,
            textInputAction: TextInputAction.search,
            style: Theme.of(context).textTheme.bodyMedium,
            decoration: InputDecoration(
              isDense: true,
              hintText: _hint,
              prefixIcon: const Icon(Icons.search_rounded, size: 20),
              suffixIcon: query.text.isEmpty
                  ? null
                  : IconButton(
                      tooltip: 'Clear',
                      icon: const Icon(Icons.close_rounded, size: 18),
                      onPressed: onCloseSearch,
                    ),
            ),
            onChanged: (_) => onQuery(),
          ),
        ),
        const SizedBox(width: 4),
        options,
        plus,
      ],
    );
  }
}

enum _Option { tilesByHand, tilesByName, details, move }

/// The order of the tiles here, and for a category its Details and Move to.
class _PlaceOptions extends StatelessWidget {
  final Place place;
  final int tiles;

  const _PlaceOptions({required this.place, required this.tiles});

  @override
  Widget build(BuildContext context) {
    final app = context.read<AppController>();
    final sort = context.select<SettingsController, TileSort>((s) => s.tileSort(place));
    final move = !place.isHome && !place.isTop && app.canEdit(place);
    if (tiles < 2 && place.isHome) return const SizedBox.shrink();
    return PopupMenuButton<_Option>(
      tooltip: place.isHome ? 'Order of categories' : 'Category options',
      icon: const Icon(Icons.more_vert_rounded),
      onSelected: (o) => switch (o) {
        _Option.tilesByHand => context.read<SettingsController>().setTileSort(place, TileSort.hand),
        _Option.tilesByName => context.read<SettingsController>().setTileSort(place, TileSort.name),
        _Option.details => showCategoryDetails(context, place),
        _Option.move => moveCategoryTo(context, place),
      },
      itemBuilder: (_) => [
        if (tiles >= 2) ...[
          CheckedPopupMenuItem(
            value: _Option.tilesByHand,
            checked: sort == TileSort.hand,
            child: const Text('Categories by hand'),
          ),
          CheckedPopupMenuItem(
            value: _Option.tilesByName,
            checked: sort == TileSort.name,
            child: const Text('Categories by name'),
          ),
          if (!place.isHome) const PopupMenuDivider(),
        ],
        if (move)
          const PopupMenuItem(
            value: _Option.move,
            child: MoreRow(leading: Icon(Icons.drive_file_move_outline), title: Text('Move to')),
          ),
        if (!place.isHome)
          const PopupMenuItem(
            value: _Option.details,
            child: MoreRow(leading: Icon(Icons.info_outline_rounded), title: Text('Details')),
          ),
      ],
    );
  }
}

/// Each part a link; the last is where the person is.
class _Breadcrumb extends StatelessWidget {
  final List<Crumb> path;
  final ValueChanged<Place> onGo;

  const _Breadcrumb({required this.path, required this.onGo});

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final muted = context.tone.muted;
    // Scrolled from the end so the place itself stays in sight; a short path still sits on the left.
    return LayoutBuilder(
      builder: (context, box) => SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        reverse: true,
        child: ConstrainedBox(
          constraints: BoxConstraints(minWidth: box.maxWidth),
          child: Row(
            children: [
              for (final (i, crumb) in path.indexed) ...[
                if (i > 0) Icon(Icons.chevron_right_rounded, size: 20, color: muted),
                if (i == path.length - 1)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 6),
                    child: Text(crumb.name, style: t.titleLarge),
                  )
                else
                  TextButton(
                    onPressed: () => onGo(crumb.place),
                    style: TextButton.styleFrom(
                      foregroundColor: muted,
                      textStyle: t.titleMedium,
                      padding: const EdgeInsets.symmetric(horizontal: 6),
                      minimumSize: const Size(0, 36),
                    ),
                    child: Text(crumb.name),
                  ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _Content extends StatelessWidget {
  final Place place;
  final AppController app;
  final int page;
  final String? openId;
  final bool canNew;
  final VoidCallback onNew;
  final VoidCallback onNewList;
  final ValueChanged<Note> onOpen;
  final ValueChanged<int> onPage;
  final NoteSelection selection;
  final (String?,)? colour;
  final ValueChanged<(String?,)?> onColour;
  final ValueChanged<NotePage> onShown;
  final VoidCallback onSelectAll;

  const _Content({
    super.key,
    required this.place,
    required this.app,
    required this.page,
    required this.openId,
    required this.canNew,
    required this.onNew,
    required this.onNewList,
    required this.onOpen,
    required this.onPage,
    required this.selection,
    required this.colour,
    required this.onColour,
    required this.onShown,
    required this.onSelectAll,
  });

  @override
  Widget build(BuildContext context) {
    final tree = app.tree;
    TileData tile(Place p, String name, String? icon, String? color, {bool shared = false}) =>
        TileData(p, name, icon, color, shared: shared, notes: app.noteCount(p));
    final settings = context.watch<SettingsController>();
    final tiles = app.tilesInOrder(
      place,
      place.isHome
          ? [for (final a in tree.tops) tile(Place.top(a.id), a.name, a.icon, a.color, shared: a.sharedLook)]
          : [for (final c in tree.children(place)) tile(Place.sub(c.accountId, c.id), c.name, c.icon, c.color)],
      (t) => t.name,
      (t) => '${t.place}',
    );
    final canEdit = app.canEdit(place);
    final sort = settings.noteSort(place);
    final takeNote = canNew && !context.isPhone ? _TakeANote(onTap: onNew, onList: onNewList) : null;

    if (tiles.isEmpty && (place.isHome || app.noteCount(place) == 0)) {
      final empty = place.isHome
          ? const EmptyState(
              icon: Icons.grid_view_rounded,
              title: 'No categories',
              message: 'Every category was deleted. The plus at the top makes a new one.',
            )
          : EmptyState(
              icon: Icons.sticky_note_2_outlined,
              title: 'Nothing here yet',
              message: [
                if (canNew)
                  context.isPhone
                      ? 'New note starts one here, and the list button a checklist.'
                      : 'Take a note, or press $newNoteKey. $newListKey starts a list.',
                if (canEdit) 'The plus adds a sub-category.',
                if (!canNew) 'Notes written here by the people who share it show up here.',
              ].join(' '),
            );
      if (takeNote == null) return empty;
      return Column(
        children: [
          _padded(context, takeNote, top: 12),
          Expanded(child: empty),
        ],
      );
    }

    final pad = context.isPhone ? 8.0 : 20.0;
    return ListView(
      padding: EdgeInsets.fromLTRB(pad, 12, pad, context.isPhone ? 96 : 32).clearOfSystemBars(context),
      children: [
        if (takeNote != null) _padded(context, takeNote),
        if (page == 1) CategoryGrid(tiles: tiles, canReorder: canEdit && settings.tileSort(place) == TileSort.hand),
        if (!place.isHome)
          PagedNotes(
            what: (place, page, sort, colour),
            list: (place, page),
            read: () => app.notes.inPlace(place, page: page, sort: sort, colour: colour),
            builder: (context, p) {
              onShown(p);
              return _Notes(
                place: place,
                page: p,
                sort: sort,
                openId: openId,
                onOpen: onOpen,
                onPage: onPage,
                selection: app.canWriteNotes(place) ? selection : null,
                colour: colour,
                onColour: onColour,
                onSelectAll: onSelectAll,
              );
            },
          ),
      ],
    );
  }

  Widget _padded(BuildContext context, Widget child, {double top = 0}) => Padding(
    padding: EdgeInsets.fromLTRB(context.isPhone ? 12 : 32, top, context.isPhone ? 12 : 32, 12),
    child: Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 640), child: child),
    ),
  );
}

/// The line above the cards that begins a note, on a wide screen.
class _TakeANote extends StatelessWidget {
  final VoidCallback onTap;
  final VoidCallback onList;

  const _TakeANote({required this.onTap, required this.onList});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final muted = context.tone.muted;
    return Tooltip(
      message: 'New note ($newNoteKey)',
      child: Material(
        color: scheme.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: BorderSide(color: context.tone.hairline),
        ),
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 6, 8, 6),
            child: Row(
              children: [
                Icon(Icons.edit_outlined, color: scheme.primary, size: 20),
                const SizedBox(width: 12),
                Expanded(
                  child: Text('Take a note', style: Theme.of(context).textTheme.bodyLarge?.copyWith(color: muted)),
                ),
                IconButton(
                  tooltip: 'New list ($newListKey)',
                  visualDensity: VisualDensity.compact,
                  onPressed: onList,
                  icon: Icon(Icons.checklist_rounded, color: scheme.primary),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// A place's own notes: Pinned first, in the order chosen for it, grid or list, and the pages.
class _Notes extends StatelessWidget {
  final Place place;
  final NotePage page;
  final NoteSort sort;
  final String? openId;
  final ValueChanged<Note> onOpen;
  final ValueChanged<int> onPage;

  /// Null where notes cannot be chosen: a viewer changes nothing.
  final NoteSelection? selection;
  final (String?,)? colour;
  final ValueChanged<(String?,)?> onColour;
  final VoidCallback onSelectAll;

  const _Notes({
    required this.place,
    required this.page,
    required this.sort,
    required this.openId,
    required this.onOpen,
    required this.onPage,
    required this.selection,
    required this.colour,
    required this.onColour,
    required this.onSelectAll,
  });

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<SettingsController>();
    final app = context.read<AppController>();
    if (page.total == 0 && colour == null) return const SizedBox.shrink();
    final byHand = sort == NoteSort.hand;
    final s = selection;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 16),
            child: NotesHeader(
              total: page.total,
              sort: sort,
              sorts: NoteSort.forPlace,
              onSort: (v) => settings.setNoteSort(place, v),
            ),
          ),
          ColourRow(colours: page.colours, chosen: colour, onChoose: onColour),
          if (s != null) SelectAllOffer(selection: s, page: page, where: 'in this category', onAll: onSelectAll),
          NoteCards(
            items: page.items,
            asList: settings.notesAsList,
            compact: settings.cardsCompact,
            showEdited: settings.showEdited,
            sections: true,
            openId: openId,
            selection: s,
            onReorder: byHand && s != null ? (dragged, target, after) => app.placeNote(dragged.note, target.note, after: after) : null,
            onOpen: (i) => onOpen(i.note),
            onMenu: (i, at) => showNoteMenu(context, i.note, at: at, byHand: byHand),
            onTick: (i, l) => app.tickItem(i.note.id, l.id),
          ),
          Pager(page: page, onPage: onPage),
        ],
      ),
    );
  }
}

class _Results extends StatefulWidget {
  final Place place;
  final AppController app;
  final String query;
  final bool everywhere;
  final ValueChanged<bool> onEverywhere;
  final ValueChanged<Place> onOpen;
  final ValueChanged<Note> onOpenNote;

  const _Results({
    super.key,
    required this.place,
    required this.app,
    required this.query,
    required this.everywhere,
    required this.onEverywhere,
    required this.onOpen,
    required this.onOpenNote,
  });

  @override
  State<_Results> createState() => _ResultsState();
}

class _ResultsState extends State<_Results> {
  int _page = 1;

  @override
  void didUpdateWidget(_Results old) {
    super.didUpdateWidget(old);
    if (old.query != widget.query || old.everywhere != widget.everywhere || old.place != widget.place) _page = 1;
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final app = widget.app;
    final tree = app.tree;
    final place = widget.place;
    final query = widget.query;
    final scope = widget.everywhere ? const Place.home() : place;
    final hits = _page == 1 ? tree.search(scope, query) : const <SearchHit>[];
    final where = scope.isHome ? 'any category' : '"${tree.name(scope)}"';
    final settings = context.watch<SettingsController>();
    final asList = settings.notesAsList;
    final pad = context.isPhone ? 12.0 : 20.0;
    return ListView(
      padding: const EdgeInsets.symmetric(vertical: 8).clearOfSystemBars(context),
      children: [
        if (!place.isHome)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
            child: Wrap(
              spacing: 8,
              children: [
                ChoiceChip(
                  label: Text('In ${tree.name(place)}'),
                  selected: !widget.everywhere,
                  onSelected: (_) => widget.onEverywhere(false),
                ),
                ChoiceChip(
                  label: const Text('Everywhere'),
                  selected: widget.everywhere,
                  onSelected: (_) => widget.onEverywhere(true),
                ),
              ],
            ),
          ),
        for (final hit in hits)
          ListTile(
            leading: _SmallTile(icon: hit.icon, color: hit.color),
            title: Text(hit.name, maxLines: 1, overflow: TextOverflow.ellipsis),
            subtitle: Text(hit.pathText, maxLines: 1, overflow: TextOverflow.ellipsis),
            onTap: () => widget.onOpen(hit.place),
          ),
        PagedNotes(
          what: ('search', scope, query, _page),
          read: () => app.notes.search(scope, query, page: _page),
          builder: (context, p) {
            if (p.total == 0 && hits.isEmpty) {
              return Padding(
                padding: const EdgeInsets.all(24),
                child: Text(
                  'Nothing in $where has "$query".',
                  textAlign: TextAlign.center,
                  style: t.bodyMedium?.copyWith(color: context.tone.muted),
                ),
              );
            }
            if (p.total == 0) return const SizedBox.shrink();
            return Padding(
              padding: EdgeInsets.fromLTRB(pad, 8, pad, 32),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(4, 8, 4, 8),
                    child: Text(plural(p.total, 'note'), style: t.titleSmall),
                  ),
                  NoteCards(
                    items: p.items,
                    asList: asList,
                    compact: settings.cardsCompact,
                    showEdited: settings.showEdited,
                    path: (i) => [
                      notePath(app, i.note),
                      if (i.note.archivedAt != null) 'Archived',
                    ].join('  ·  '),
                    onOpen: (i) => widget.onOpenNote(i.note),
                    onMenu: (i, at) => showNoteMenu(context, i.note, at: at),
                    onTick: (i, l) => app.tickItem(i.note.id, l.id),
                  ),
                  Pager(page: p, onPage: (n) => setState(() => _page = n)),
                ],
              ),
            );
          },
        ),
      ],
    );
  }
}

class _SmallTile extends StatelessWidget {
  final String? icon;
  final String? color;

  const _SmallTile({required this.icon, required this.color});

  @override
  Widget build(BuildContext context) {
    final swatch = context.tone.swatch(color);
    return Container(
      width: 40,
      height: 40,
      decoration: BoxDecoration(color: swatch.fill, borderRadius: BorderRadius.circular(12)),
      child: Icon(categoryIcon(icon), color: swatch.ink, size: 22),
    );
  }
}
