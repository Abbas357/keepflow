import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart' show DateFormat;
import 'package:provider/provider.dart';

import '../../core/category_icons.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/responsive.dart';
import '../../data/models/models.dart';
import '../../services/cloud_sync.dart';
import '../../state/app_controller.dart';
import '../../state/category_tree.dart';
import '../../state/search.dart';
import '../../state/settings_controller.dart';
import '../navigation/menu_items.dart';
import '../notes/archive_page.dart';
import '../notes/note_actions.dart';
import '../notes/note_card.dart';
import '../widgets/common.dart';
import '../widgets/found_text.dart';

/// Where the search looks: "In Work > Meetings", and a tap widens it to everywhere or narrows it again.
class ScopeChip extends StatelessWidget {
  final Place place;
  final CategoryTree tree;
  final bool everywhere;
  final ValueChanged<bool> onEverywhere;

  const ScopeChip({
    super.key,
    required this.place,
    required this.tree,
    required this.everywhere,
    required this.onEverywhere,
  });

  /// In the top bar beside the box when the bar is at least this wide, else first in the row under it.
  static const besideFrom = 760.0;

  @override
  Widget build(BuildContext context) {
    final path = tree.path(place).map((c) => c.name).join(' > ');
    return FilterChip(
      avatar: Icon(everywhere ? Icons.public_rounded : Icons.folder_open_rounded, size: 18),
      tooltip: everywhere ? 'Look only in $path' : 'Look everywhere',
      label: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 190),
        child: Text(everywhere ? 'Everywhere' : 'In $path', maxLines: 1, overflow: TextOverflow.ellipsis),
      ),
      selected: !everywhere,
      onSelected: (_) => onEverywhere(!everywhere),
    );
  }
}

/// Under the search box: the chips, and what is found as it is typed; before anything is typed, the last searches.
class SearchPanel extends StatefulWidget {
  final Place place;
  final AppController app;
  final String query;
  final SearchFilter filter;
  final bool everywhere;
  final String? openId;
  final ValueChanged<bool> onEverywhere;
  final ValueChanged<SearchFilter> onFilter;

  /// A search used before is asked again.
  final ValueChanged<String> onQuery;
  final ValueChanged<Place> onOpen;
  final void Function(Note note, SearchQuery query) onOpenNote;

  /// Before a page of the app or an action found here is opened.
  final VoidCallback onLeave;

  const SearchPanel({
    super.key,
    required this.place,
    required this.app,
    required this.query,
    required this.filter,
    required this.everywhere,
    required this.openId,
    required this.onEverywhere,
    required this.onFilter,
    required this.onQuery,
    required this.onOpen,
    required this.onOpenNote,
    required this.onLeave,
  });

  @override
  State<SearchPanel> createState() => SearchPanelState();
}

class SearchPanelState extends State<SearchPanel> {
  static const _fewTiles = 6;

  int _page = 1;
  bool _allTiles = false;
  late SearchQuery _query = SearchQuery.parse(widget.query);

  @override
  void didUpdateWidget(SearchPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.query != widget.query) _query = SearchQuery.parse(widget.query);
    if (oldWidget.query != widget.query ||
        oldWidget.filter != widget.filter ||
        oldWidget.everywhere != widget.everywhere ||
        oldWidget.place != widget.place) {
      _page = 1;
      _allTiles = false;
    }
  }

  Place get _scope => widget.everywhere ? const Place.home() : widget.place;

  List<SearchHit> get _hits =>
      widget.filter.isEmpty ? widget.app.tree.search(_scope, widget.query) : const <SearchHit>[];

  /// The app's own pages, and the one action the menu had: (icon, name, what it does).
  List<(IconData, String, VoidCallback)> _pages(BuildContext context) {
    if (!widget.filter.isEmpty || _query.want.isEmpty || widget.query.trim().length < 2) return const [];
    final settings = context.read<SettingsController>();
    final dark = settings.isDark(context);
    final signedIn = context.read<CloudSync?>()?.signedIn ?? false;
    return [
      for (final item in menuItems())
        if ((signedIn || !item.signedInOnly) && _query.matches('${item.label} ${item.keywords}'))
          (item.icon, item.label, () => context.go(item.path)),
      if (_query.matches('Switch to ${dark ? 'light' : 'dark'} mode theme'))
        (
          dark ? Icons.light_mode_outlined : Icons.dark_mode_outlined,
          dark ? 'Switch to light mode' : 'Switch to dark mode',
          () => settings.setThemeMode(dark ? ThemeMode.light : ThemeMode.dark),
        ),
    ];
  }

  void _run(VoidCallback act) {
    widget.onLeave();
    act();
  }

  Future<NotePage> _read(int page) => widget.app.search(_scope, widget.query, filter: widget.filter, page: page);

  /// Enter on a computer: the first thing the panel shows.
  Future<void> openFirst() async {
    final hit = _hits.firstOrNull;
    if (hit != null) return widget.onOpen(hit.place);
    final page = _pages(context).firstOrNull;
    if (page != null) return _run(page.$3);
    final asked = widget;
    final note = (await _read(_page)).items.firstOrNull?.note;
    if (note != null && mounted && asked.query == widget.query) widget.onOpenNote(note, _query);
  }

  @override
  Widget build(BuildContext context) {
    final nothingAsked = _query.isEmpty && widget.filter.isEmpty;
    return LayoutBuilder(
      builder: (context, box) => ListView(
        padding: const EdgeInsets.symmetric(vertical: 8).clearOfSystemBars(context),
        children: [
          _Chips(
            app: widget.app,
            filter: widget.filter,
            scope: _scope,
            onFilter: widget.onFilter,
            first: widget.place.isHome || box.maxWidth >= ScopeChip.besideFrom
                ? null
                : ScopeChip(
                    place: widget.place,
                    tree: widget.app.tree,
                    everywhere: widget.everywhere,
                    onEverywhere: widget.onEverywhere,
                  ),
          ),
          if (nothingAsked) _Recent(onQuery: widget.onQuery) else ..._results(context, box.maxWidth),
        ],
      ),
    );
  }

  List<Widget> _results(BuildContext context, double width) {
    final t = Theme.of(context).textTheme;
    final app = widget.app;
    final hits = _hits;
    final pages = _pages(context);
    final settings = context.watch<SettingsController>();
    final asList = settings.notesAsList;
    final pad = context.isPhone ? 12.0 : 20.0;
    final trashed = widget.filter.trashed;
    final shown = _allTiles ? hits : hits.take(_fewTiles).toList();
    final columns = math.max(1, (width - 2 * pad + 8) ~/ 248);
    final tile = (width - 2 * pad - 8 * (columns - 1)) / columns;

    return [
      if (hits.isNotEmpty)
        Padding(
          padding: EdgeInsets.fromLTRB(pad, 8, pad, 4),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
                child: Text(plural(hits.length, 'category', 'categories'), style: t.titleSmall),
              ),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final hit in shown)
                    SizedBox(
                      width: math.min(tile, 340),
                      child: _HitTile(hit: hit, query: _query, onTap: () => widget.onOpen(hit.place)),
                    ),
                ],
              ),
              if (shown.length < hits.length)
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: TextButton(
                    onPressed: () => setState(() => _allTiles = true),
                    child: Text('Show all ${hits.length} categories'),
                  ),
                ),
            ],
          ),
        ),
      if (pages.isNotEmpty)
        Padding(
          padding: EdgeInsets.fromLTRB(pad, 8, pad, 4),
          child: Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text('Go to', style: t.labelMedium),
              for (final (icon, name, act) in pages)
                ActionChip(avatar: Icon(icon, size: 18), label: Text(name), onPressed: () => _run(act)),
            ],
          ),
        ),
      PagedNotes(
        // The same one while the sections above it come and go, so it keeps its page.
        key: const ValueKey('notes'),
        what: (_scope, widget.query, widget.filter, _page),
        list: 'search',
        read: () => _read(_page),
        builder: (context, p) {
          if (p.total == 0) {
            if (hits.isNotEmpty || pages.isNotEmpty) return const SizedBox.shrink();
            final where = _scope.isHome ? 'any category' : '"${app.tree.name(_scope)}"';
            final asked = widget.query.trim();
            return Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                children: [
                  Text(
                    _query.isEmpty ? 'No note in $where is like that.' : 'Nothing found in $where for $asked',
                    textAlign: TextAlign.center,
                    style: t.bodyMedium?.copyWith(color: context.tone.muted),
                  ),
                  if (!_scope.isHome)
                    TextButton(onPressed: () => widget.onEverywhere(true), child: const Text('Look everywhere')),
                ],
              ),
            );
          }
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
                  query: _query,
                  openId: widget.openId,
                  // Before the path, which may be cut short.
                  path: (i) => [
                    if (i.note.archivedAt != null) 'Archived',
                    if (i.note.trashedAt != null) 'In trash',
                    notePath(app, i.note),
                  ].join('  ·  '),
                  top: (i) => app.tree.account(i.note.accountId)?.color,
                  onOpen: (i) => widget.onOpenNote(i.note, _query),
                  onMenu: trashed ? null : (i, at) => showNoteMenu(context, i.note, at: at),
                  onTick: trashed ? null : (i, l) => app.tickItem(i.note.id, l.id),
                ),
                Pager(page: p, onPage: (n) => setState(() => _page = n)),
              ],
            ),
          );
        },
      ),
    ];
  }
}

/// A category that matches: its tile, its name and where it is.
class _HitTile extends StatelessWidget {
  final SearchHit hit;
  final SearchQuery query;
  final VoidCallback onTap;

  const _HitTile({required this.hit, required this.query, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final tone = context.tone;
    final swatch = tone.swatch(hit.color);
    return Material(
      color: Theme.of(context).colorScheme.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: tone.hairline),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(8),
          child: Row(
            children: [
              Container(
                width: 48,
                height: 48,
                decoration: BoxDecoration(color: swatch.fill, borderRadius: BorderRadius.circular(14)),
                child: Icon(categoryIcon(hit.icon), color: swatch.ink, size: 26),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text.rich(
                      foundSpan(tone, TextSpan(text: hit.name), query.ranges(hit.name)),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: t.titleSmall,
                    ),
                    Text(hit.pathText, maxLines: 1, overflow: TextOverflow.ellipsis, style: t.bodySmall),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Chips extends StatelessWidget {
  final AppController app;
  final SearchFilter filter;
  final Place scope;
  final ValueChanged<SearchFilter> onFilter;
  final Widget? first;

  const _Chips({
    required this.app,
    required this.filter,
    required this.scope,
    required this.onFilter,
    required this.first,
  });

  static final _day = DateFormat('d MMM');

  String get _editedLabel => switch (filter.edited) {
    null => 'Edited',
    EditedWhen.today => 'Edited today',
    EditedWhen.week => 'Edited this week',
    EditedWhen.month => 'Edited this month',
    EditedWhen.range => 'Edited ${_day.format(filter.days!.$1)} to ${_day.format(filter.days!.$2)}',
  };

  Future<void> _pickColour(BuildContext context) async {
    final chosen = await pickColour(context, filter.color?.$1);
    if (chosen != null) onFilter(filter.withColor(chosen));
  }

  /// A menu under the chip at [context].
  Future<T?> _menu<T>(BuildContext context, List<(T, String)> items, T? current) {
    final box = context.findRenderObject()! as RenderBox;
    final overlay = Overlay.of(context).context.findRenderObject()! as RenderBox;
    final at = box.localToGlobal(box.size.bottomLeft(Offset.zero), ancestor: overlay);
    return showMenu<T>(
      context: context,
      position: RelativeRect.fromRect(at & Size(box.size.width, 1), Offset.zero & overlay.size),
      items: [
        for (final (value, label) in items)
          CheckedPopupMenuItem(value: value, checked: value == current, child: Text(label)),
      ],
    );
  }

  Future<void> _pickEdited(BuildContext context) async {
    final chosen = await _menu(context, const [
      (EditedWhen.today, 'Today'),
      (EditedWhen.week, 'This week'),
      (EditedWhen.month, 'This month'),
      (EditedWhen.range, 'Choose days'),
    ], filter.edited);
    if (chosen == null) return;
    if (chosen != EditedWhen.range) return onFilter(filter.withEdited(chosen));
    if (!context.mounted) return;
    final days = filter.days;
    final range = await showDateRangePicker(
      context: context,
      firstDate: DateTime(2000),
      lastDate: DateTime.now(),
      initialDateRange: days == null ? null : DateTimeRange(start: days.$1, end: days.$2),
    );
    if (range != null) onFilter(filter.withEdited(EditedWhen.range, (range.start, range.end)));
  }

  Future<void> _pickFile(BuildContext context) async {
    final chosen = await _menu(context, const [
      (FileFilter.any, 'Any file'),
      (FileFilter.pictures, 'Pictures'),
      (FileFilter.video, 'Video'),
      (FileFilter.files, 'Files'),
    ], filter.file);
    if (chosen != null) onFilter(filter.withFile(chosen));
  }

  Future<void> _pickWriter(BuildContext context) async {
    final people = await app.writersIn(scope);
    if (!context.mounted) return;
    final chosen = await _menu(context, people, filter.writtenBy);
    if (chosen != null) onFilter(filter.withWriter(chosen));
  }

  @override
  Widget build(BuildContext context) {
    Widget toggle(String label, IconData icon, bool on, SearchFilter Function(bool) set) =>
        FilterChip(avatar: Icon(icon, size: 18), label: Text(label), selected: on, onSelected: (v) => onFilter(set(v)));
    // Asks first, so its cross is what takes it off.
    Widget asking(String label, Widget avatar, bool on, void Function(BuildContext) ask, SearchFilter off) => Builder(
      builder: (context) => FilterChip(
        avatar: avatar,
        label: Text(label),
        selected: on,
        onSelected: (_) => ask(context),
        onDeleted: on ? () => onFilter(off) : null,
        deleteButtonTooltipMessage: 'Remove',
      ),
    );

    final colour = filter.color?.$1;
    final chips = [
      ?first,
      asking(
        filter.color == null ? 'Colour' : (colour == null ? 'No colour' : TileColors.labels[colour] ?? colour),
        colour == null
            ? const Icon(Icons.palette_outlined, size: 18)
            : CircleAvatar(backgroundColor: context.tone.swatch(colour).ink),
        filter.color != null,
        _pickColour,
        filter.withColor(null),
      ),
      toggle('Has a list', Icons.checklist_rounded, filter.hasList, filter.withList),
      asking(
        switch (filter.file) {
          null || FileFilter.any => 'Has a file',
          FileFilter.pictures => 'Has pictures',
          FileFilter.video => 'Has video',
          FileFilter.files => 'Has files',
        },
        const Icon(Icons.attach_file_rounded, size: 18),
        filter.file != null,
        _pickFile,
        filter.withFile(null),
      ),
      toggle('Has a reminder', Icons.notifications_none_rounded, filter.hasReminder, filter.withReminder),
      toggle('Pinned', Icons.push_pin_outlined, filter.pinned, filter.withPinned),
      toggle('Archived', Icons.archive_outlined, filter.archived, filter.withArchived),
      toggle('Templates', Icons.file_copy_outlined, filter.template, filter.withTemplate),
      toggle('In trash', Icons.delete_outline_rounded, filter.trashed, filter.withTrashed),
      asking(
        _editedLabel,
        const Icon(Icons.event_outlined, size: 18),
        filter.edited != null,
        _pickEdited,
        filter.withEdited(null),
      ),
      if (app.sharedIn(scope) || filter.writtenBy != null)
        FutureBuilder(
          future: filter.writtenBy == null ? null : app.writersIn(const Place.home()),
          builder: (context, people) {
            final who = people.data?.where((p) => p.$1 == filter.writtenBy).firstOrNull?.$2;
            return asking(
              who == null || filter.writtenBy == null ? 'Written by' : 'Written by ${who == 'You' ? 'you' : who}',
              const Icon(Icons.person_outline_rounded, size: 18),
              filter.writtenBy != null,
              _pickWriter,
              filter.withWriter(null),
            );
          },
        ),
    ];

    if (!context.isPhone) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(20, 4, 20, 8),
        child: Wrap(spacing: 8, runSpacing: 8, children: chips),
      );
    }
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
      child: Row(spacing: 8, children: chips),
    );
  }
}

/// The last searches made on this device, and what can be typed.
class _Recent extends StatelessWidget {
  final ValueChanged<String> onQuery;

  const _Recent({required this.onQuery});

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<SettingsController>();
    final recent = settings.recentSearches;
    final t = Theme.of(context).textTheme;
    final muted = context.tone.muted;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (recent.isNotEmpty) ...[
          Padding(
            padding: EdgeInsets.fromLTRB(context.isPhone ? 16 : 24, 8, context.isPhone ? 8 : 16, 0),
            child: Row(
              children: [
                Expanded(child: Text('Recent searches', style: t.titleSmall)),
                TextButton(onPressed: settings.clearSearches, child: const Text('Clear all')),
              ],
            ),
          ),
          for (final q in recent)
            ListTile(
              contentPadding: EdgeInsetsDirectional.only(
                start: context.isPhone ? 16 : 24,
                end: context.isPhone ? 8 : 16,
              ),
              leading: Icon(Icons.history_rounded, color: muted),
              title: Text(q, maxLines: 1, overflow: TextOverflow.ellipsis),
              trailing: IconButton(
                tooltip: 'Remove "$q"',
                icon: const Icon(Icons.close_rounded, size: 18),
                onPressed: () => settings.removeSearch(q),
              ),
              onTap: () => onQuery(q),
            ),
        ],
        Padding(
          padding: const EdgeInsets.fromLTRB(24, 16, 24, 24),
          child: Text(
            'Put "words in quotes" to find them together, and a dash before a word, as in -milk, to leave it out.',
            style: t.bodyMedium?.copyWith(color: muted),
          ),
        ),
      ],
    );
  }
}
