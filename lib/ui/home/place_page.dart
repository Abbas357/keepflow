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
import '../navigation/app_menu.dart';
import '../sharing/notifications_page.dart';
import '../widgets/common.dart';
import 'category_grid.dart';
import 'category_sheet.dart';

/// Home, a top category or a sub-category at any depth: one screen for every place.
class PlacePage extends StatefulWidget {
  final Place place;

  const PlacePage({super.key, required this.place});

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

  Place get _place => context.read<AppController>().nearest(widget.place);

  @override
  void didUpdateWidget(PlacePage old) {
    super.didUpdateWidget(old);
    if (old.place != widget.place) _closeSearch();
  }

  @override
  void dispose() {
    _query.dispose();
    _searchFocus.dispose();
    _pageFocus.dispose();
    super.dispose();
  }

  void _go(Place p) => context.go(Routes.place(p));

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
    if (key == LogicalKeyboardKey.escape) {
      if (_searching) {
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

    return PopScope(
      canPop: place.isHome && !_searching,
      onPopInvokedWithResult: (popped, _) {
        if (popped) return;
        _searching ? _closeSearch() : _up();
      },
      child: Focus(
        focusNode: _pageFocus,
        autofocus: true,
        onKeyEvent: _onKey,
        child: Scaffold(
          drawer: drawer ? const AppMenu() : null,
          appBar: _TopBar(
            place: place,
            tree: app.tree,
            menu: drawer,
            canAdd: app.canEdit(place),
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
          body: AnimatedSwitcher(
            duration: still ? Duration.zero : const Duration(milliseconds: 160),
            child: query.isEmpty
                ? _Content(key: ValueKey(place), place: place, app: app)
                : _Results(
                    key: const ValueKey('search'),
                    place: place,
                    tree: app.tree,
                    query: query,
                    everywhere: _everywhere,
                    onEverywhere: (v) => setState(() => _everywhere = v),
                    onOpen: (p) {
                      _closeSearch();
                      _go(p);
                    },
                  ),
          ),
        ),
      ),
    );
  }
}

class _TopBar extends StatelessWidget implements PreferredSizeWidget {
  final Place place;
  final CategoryTree tree;
  final bool menu;
  final bool canAdd;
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

  String get _hint => place.isHome ? 'Search categories' : 'Search in ${tree.name(place)}';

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
        const SizedBox(width: 8),
        plus,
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

  const _Content({super.key, required this.place, required this.app});

  @override
  Widget build(BuildContext context) {
    final tree = app.tree;
    final tiles = place.isHome
        ? [for (final a in tree.tops) TileData(Place.top(a.id), a.name, a.icon, a.color, shared: a.sharedLook)]
        : [for (final c in tree.children(place)) TileData(Place.sub(c.accountId, c.id), c.name, c.icon, c.color)];
    final canEdit = app.canEdit(place);

    if (tiles.isEmpty) {
      return place.isHome
          ? const EmptyState(
              icon: Icons.grid_view_rounded,
              title: 'No categories',
              message: 'Every category was deleted. The plus at the top makes a new one.',
            )
          : EmptyState(
              icon: Icons.sticky_note_2_outlined,
              title: 'Nothing here yet',
              message: canEdit
                  ? 'The plus adds a sub-category. Notes arrive with the next update.'
                  : 'Notes arrive with the next update.',
            );
    }

    final t = Theme.of(context).textTheme;
    final pad = context.isPhone ? 8.0 : 20.0;
    return ListView(
      padding: EdgeInsets.fromLTRB(pad, 12, pad, 24).clearOfSystemBars(context),
      children: [
        CategoryGrid(tiles: tiles, canReorder: canEdit),
        if (!place.isHome) ...[
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 24, 12, 6),
            child: Text('Notes', style: t.titleSmall),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Text('Notes arrive with the next update.', style: t.bodyMedium?.copyWith(color: context.tone.muted)),
          ),
        ],
      ],
    );
  }
}

class _Results extends StatelessWidget {
  final Place place;
  final CategoryTree tree;
  final String query;
  final bool everywhere;
  final ValueChanged<bool> onEverywhere;
  final ValueChanged<Place> onOpen;

  const _Results({
    super.key,
    required this.place,
    required this.tree,
    required this.query,
    required this.everywhere,
    required this.onEverywhere,
    required this.onOpen,
  });

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final scope = everywhere ? const Place.home() : place;
    final hits = tree.search(scope, query);
    final where = scope.isHome ? 'any category' : '"${tree.name(scope)}"';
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
                  selected: !everywhere,
                  onSelected: (_) => onEverywhere(false),
                ),
                ChoiceChip(
                  label: const Text('Everywhere'),
                  selected: everywhere,
                  onSelected: (_) => onEverywhere(true),
                ),
              ],
            ),
          ),
        if (hits.isEmpty)
          Padding(
            padding: const EdgeInsets.all(24),
            child: Text(
              'No category called "$query" in $where.',
              textAlign: TextAlign.center,
              style: t.bodyMedium?.copyWith(color: context.tone.muted),
            ),
          ),
        for (final hit in hits)
          ListTile(
            leading: _SmallTile(icon: hit.icon, color: hit.color),
            title: Text(hit.name, maxLines: 1, overflow: TextOverflow.ellipsis),
            subtitle: Text(hit.pathText, maxLines: 1, overflow: TextOverflow.ellipsis),
            onTap: () => onOpen(hit.place),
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
