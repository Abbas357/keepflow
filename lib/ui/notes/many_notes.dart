import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/theme/app_theme.dart';
import '../../core/utils/responsive.dart';
import '../../data/models/models.dart';
import '../../state/app_controller.dart';
import '../../state/note_order.dart';
import '../../state/note_selection.dart';
import '../../state/settings_controller.dart';
import '../parts.dart';
import 'note_actions.dart';

/// The line above a list's cards: how many notes there are, their order and how the cards look.
class NotesHeader extends StatelessWidget {
  final int total;
  final NoteSort sort;
  final List<NoteSort> sorts;
  final ValueChanged<NoteSort> onSort;

  const NotesHeader({super.key, required this.total, required this.sort, required this.sorts, required this.onSort});

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return Row(
      children: [
        Expanded(
          child: Padding(
            padding: const EdgeInsets.only(left: 4),
            child: Text(plural(total, 'note'), style: t.titleSmall),
          ),
        ),
        SortButton(sort: sort, sorts: sorts, onSort: onSort),
        const ViewButton(),
      ],
    );
  }
}

/// The order of a list, chosen from a menu; its name shows beside it on a wide screen.
class SortButton extends StatelessWidget {
  final NoteSort sort;
  final List<NoteSort> sorts;
  final ValueChanged<NoteSort> onSort;

  const SortButton({super.key, required this.sort, required this.sorts, required this.onSort});

  @override
  Widget build(BuildContext context) {
    final muted = context.tone.muted;
    return PopupMenuButton<NoteSort>(
      tooltip: 'Order: ${sort.label}',
      initialValue: sort,
      onSelected: onSort,
      itemBuilder: (_) => [
        for (final s in sorts) CheckedPopupMenuItem(value: s, checked: s == sort, child: Text(s.label)),
      ],
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.swap_vert_rounded, color: muted),
            if (!context.isPhone) ...[
              const SizedBox(width: 6),
              Text(sort.label, style: Theme.of(context).textTheme.labelLarge?.copyWith(color: muted)),
            ],
          ],
        ),
      ),
    );
  }
}

enum _View { grid, list, roomy, compact, edited }

/// Grid or list, roomy or compact cards, and the edited time on them: this device's own, for every list.
class ViewButton extends StatelessWidget {
  const ViewButton({super.key});

  @override
  Widget build(BuildContext context) {
    final s = context.watch<SettingsController>();
    PopupMenuItem<_View> choice(_View v, String label, bool on) =>
        CheckedPopupMenuItem(value: v, checked: on, child: Text(label));
    return PopupMenuButton<_View>(
      tooltip: 'View',
      icon: Icon(s.notesAsList ? Icons.view_agenda_outlined : Icons.grid_view_rounded),
      onSelected: (v) => switch (v) {
        _View.grid => s.setNotesAsList(false),
        _View.list => s.setNotesAsList(true),
        _View.roomy => s.setCardsCompact(false),
        _View.compact => s.setCardsCompact(true),
        _View.edited => s.setShowEdited(!s.showEdited),
      },
      itemBuilder: (_) => [
        choice(_View.grid, 'Grid', !s.notesAsList),
        choice(_View.list, 'List', s.notesAsList),
        const PopupMenuDivider(),
        choice(_View.roomy, 'Roomy cards', !s.cardsCompact),
        choice(_View.compact, 'Compact cards', s.cardsCompact),
        const PopupMenuDivider(),
        choice(_View.edited, 'Edited time on cards', s.showEdited),
      ],
    );
  }
}

/// The colours in use in a list, as dots: a tap keeps only that colour, a second tap shows them all again.
class ColourRow extends StatelessWidget {
  final List<String?> colours;

  /// `(null,)` keeps the notes with no colour; null keeps every note.
  final (String?,)? chosen;
  final ValueChanged<(String?,)?> onChoose;

  const ColourRow({super.key, required this.colours, required this.chosen, required this.onChoose});

  /// The app's colours in their order, a name this version does not know after them, and no colour last.
  static List<String?> ordered(List<String?> colours) => [
    for (final n in TileColors.names)
      if (colours.contains(n)) n,
    for (final n in colours)
      if (n != null && !TileColors.names.contains(n)) n,
    if (colours.contains(null)) null,
  ];

  @override
  Widget build(BuildContext context) {
    if (colours.length < 2 && chosen == null) return const SizedBox.shrink();
    final scheme = Theme.of(context).colorScheme;
    final muted = context.tone.muted;
    final shown = ordered(colours);
    Widget dot(String? name) {
      final on = chosen != null && chosen!.$1 == name;
      final swatch = name == null ? null : context.tone.swatch(name);
      final label = name == null ? 'No colour' : TileColors.labels[name] ?? name;
      return Semantics(
        button: true,
        selected: on,
        label: 'Only $label',
        child: Tooltip(
          message: on ? 'Show every colour' : 'Only $label',
          child: InkResponse(
            onTap: () => onChoose(on ? null : (name,)),
            radius: 20,
            child: Container(
              width: 28,
              height: 28,
              decoration: BoxDecoration(
                color: swatch?.fill ?? scheme.surface,
                shape: BoxShape.circle,
                border: Border.all(
                  color: on ? scheme.onSurface : (swatch?.ink.withValues(alpha: 0.35) ?? context.tone.hairline),
                  width: on ? 2.5 : 1,
                ),
              ),
              child: on
                  ? Icon(Icons.check_rounded, size: 16, color: swatch?.ink ?? muted)
                  : (name == null ? Icon(Icons.format_color_reset_outlined, size: 14, color: muted) : null),
            ),
          ),
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.only(left: 4, top: 4, bottom: 4),
      child: Wrap(
        spacing: 8,
        runSpacing: 8,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Icon(Icons.filter_list_rounded, size: 18, color: muted),
          for (final c in shown) dot(c),
          if (chosen != null)
            TextButton(
              onPressed: () => onChoose(null),
              style: TextButton.styleFrom(minimumSize: const Size(0, 32), visualDensity: VisualDensity.compact),
              child: const Text('Show all'),
            ),
        ],
      ),
    );
  }
}

/// "Select all 340 in this category": shown once the whole page is chosen and there are more on other pages.
class SelectAllOffer extends StatelessWidget {
  final NoteSelection selection;
  final NotePage page;

  /// Where the list is, as "in this category" or "in the archive".
  final String where;
  final VoidCallback onAll;

  /// Those that can be chosen; null for every note of the list, as where each may be changed.
  final bool Function(NoteItem item)? can;

  /// How many can be chosen in all, where that is not every note and it is known.
  final int? total;

  const SelectAllOffer({
    super.key,
    required this.selection,
    required this.page,
    required this.where,
    required this.onAll,
    this.can,
    this.total,
  });

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: selection,
    builder: (context, _) {
      final here = [
        for (final i in page.items)
          if (can?.call(i) ?? true) i,
      ];
      final wholePage = here.isNotEmpty && here.every((i) => selection.contains(i.note.id));
      final all = total ?? page.total;
      if (!wholePage || selection.count >= all) return const SizedBox.shrink();
      final scheme = Theme.of(context).colorScheme;
      return Padding(
        padding: const EdgeInsets.only(top: 8),
        child: Material(
          color: scheme.primary.withValues(alpha: 0.08),
          borderRadius: BorderRadius.circular(12),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 4, 6, 4),
            child: Wrap(
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 8,
              children: [
                Text('${plural(selection.count, 'note')} on this page chosen.'),
                TextButton(onPressed: onAll, child: Text('Select all $all $where')),
              ],
            ),
          ),
        ),
      );
    },
  );
}

/// The top bar while notes are chosen: how many, and what can be done to all of them at once.
class SelectionBar extends StatelessWidget implements PreferredSizeWidget {
  final NoteSelection selection;

  /// In the Archive: Unarchive in place of Archive, and no Pin.
  final bool archive;
  final VoidCallback onSelectPage;
  final VoidCallback onPin;
  final VoidCallback onColour;
  final VoidCallback onMove;
  final VoidCallback onCopy;
  final VoidCallback onArchive;
  final VoidCallback onDelete;

  /// The chosen note's own menu, offered while just one is chosen.
  final VoidCallback? onMore;

  const SelectionBar({
    super.key,
    required this.selection,
    required this.onSelectPage,
    required this.onPin,
    required this.onColour,
    required this.onMove,
    required this.onCopy,
    required this.onArchive,
    required this.onDelete,
    this.onMore,
    this.archive = false,
  });

  @override
  Size get preferredSize => const Size.fromHeight(kToolbarHeight);

  @override
  Widget build(BuildContext context) =>
      ListenableBuilder(listenable: selection, builder: (context, _) => _bar(context));

  Widget _bar(BuildContext context) {
    final phone = context.isPhone;
    final scheme = Theme.of(context).colorScheme;
    final pinned = selection.allPinned;
    final one = onMore != null && selection.count == 1;
    final actions = <(IconData, String, VoidCallback)>[
      if (!phone) (Icons.select_all_rounded, 'Select all on this page (Ctrl+A)', onSelectPage),
      if (!archive) (pinned ? Icons.push_pin_rounded : Icons.push_pin_outlined, pinned ? 'Unpin' : 'Pin', onPin),
      (Icons.palette_outlined, 'Colour', onColour),
      (Icons.drive_file_move_outline, 'Move to', onMove),
      if (!phone) (Icons.copy_all_outlined, 'Copy to', onCopy),
      if (archive)
        (Icons.unarchive_outlined, 'Unarchive', onArchive)
      else
        (Icons.archive_outlined, 'Archive', onArchive),
      (Icons.delete_outline_rounded, 'Delete (Delete)', onDelete),
    ];
    void export() => openExport(context, ids: selection.ids, name: 'Notes');
    return AppBar(
      backgroundColor: scheme.primary.withValues(alpha: 0.1),
      leading: IconButton(
        tooltip: 'Clear the choice (Esc)',
        icon: const Icon(Icons.close_rounded),
        onPressed: selection.clear,
      ),
      titleSpacing: 0,
      title: Text(phone ? '${selection.count}' : '${selection.count} chosen'),
      actions: [
        for (final (icon, label, onPressed) in actions)
          IconButton(tooltip: label, icon: Icon(icon), onPressed: onPressed),
        if (!phone)
          IconButton(tooltip: 'Export', icon: const Icon(Icons.file_download_outlined), onPressed: export),
        if (phone || one)
          PopupMenuButton<int>(
            tooltip: 'More actions',
            onSelected: (v) => switch (v) {
              0 => onSelectPage(),
              1 => onMore?.call(),
              2 => onCopy(),
              _ => export(),
            },
            itemBuilder: (_) => [
              if (phone) const PopupMenuItem(value: 0, child: Text('Select all on this page')),
              if (phone) const PopupMenuItem(value: 2, child: Text('Copy to')),
              if (phone) const PopupMenuItem(value: 3, child: Text('Export')),
              if (one) const PopupMenuItem(value: 1, child: Text('More for this note')),
            ],
          ),
        const SizedBox(width: 4),
      ],
    );
  }
}

/// Does [act] to every chosen note, lets the choice go, and offers one Undo for all of it. [before] closes an
/// open note that is among them, when they leave the list.
Future<void> actOnChosen(
  BuildContext context,
  NoteSelection selection,
  String Function(int count) done,
  Future<ManyUndo> Function(List<String> ids) act, {
  void Function(List<String> ids)? before,
}) async {
  final app = context.read<AppController>();
  final messenger = ScaffoldMessenger.of(context);
  // Let go first: a second click on the same button then finds nothing to do, and the first Undo stays good.
  final ids = selection.ids;
  if (ids.isEmpty) return;
  selection.clear();
  before?.call(ids);
  final undo = await act(ids);
  if (undo.isEmpty) return;
  messenger
    ..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(
        content: Text(done(undo.length)),
        duration: const Duration(seconds: 6),
        action: SnackBarAction(label: 'Undo', onPressed: () => app.undoMany(undo)),
      ),
    );
}

/// The chosen notes, from wherever they are, into one place.
Future<void> moveChosen(
  BuildContext context,
  NoteSelection selection, {
  Place? from,
  void Function(List<String> ids)? before,
}) async {
  final app = context.read<AppController>();
  final messenger = ScaffoldMessenger.of(context);
  final accounts = await app.notes.accountsOf(selection.ids);
  if (!context.mounted) return;
  final to = await pickPlace(
    context,
    title: 'Move ${plural(selection.count, 'note')} to',
    places: app.writablePlaces(first: accounts.firstOrNull),
    current: from,
  );
  if (to == null || !context.mounted) return;
  final left = await app.remindersLeft(to, notes: selection.ids);
  if (!context.mounted || !await mayLeaveReminders(context, left)) return;
  final ids = selection.ids;
  if (ids.isEmpty) return;
  selection.clear();
  before?.call(ids);
  try {
    final undo = await app.moveNotes(ids, to);
    offerUndoMove(messenger, '${plural(ids.length, 'note')} moved to "${app.tree.name(to)}"', undo);
  } on MoveProblem catch (e) {
    messenger.showSnackBar(SnackBar(content: Text(e.message)));
  }
}

Future<void> copyChosen(BuildContext context, NoteSelection selection) =>
    copyNotesTo(context, selection.ids, chosen: selection.clear);

Future<void> colourChosen(BuildContext context, NoteSelection selection) async {
  final app = context.read<AppController>();
  final chosen = await pickColour(context, null);
  if (chosen == null || !context.mounted) return;
  await actOnChosen(
    context,
    selection,
    (n) => '${plural(n, 'note')} coloured',
    (ids) => app.colorNotes(ids, chosen.$1),
  );
}

Future<void> pinChosen(BuildContext context, NoteSelection selection) {
  final app = context.read<AppController>();
  final pin = !selection.allPinned;
  return actOnChosen(
    context,
    selection,
    (n) => '${plural(n, 'note')} ${pin ? 'pinned' : 'unpinned'}',
    (ids) => app.pinNotes(ids, pin),
  );
}

Future<void> archiveChosen(
  BuildContext context,
  NoteSelection selection, {
  bool archive = true,
  void Function(List<String> ids)? before,
}) {
  final app = context.read<AppController>();
  return actOnChosen(
    context,
    selection,
    (n) => '${plural(n, 'note')} ${archive ? 'archived' : 'back in their categories'}',
    (ids) => app.archiveNotes(ids, archive),
    before: before,
  );
}

Future<void> deleteChosen(BuildContext context, NoteSelection selection, {void Function(List<String> ids)? before}) {
  final app = context.read<AppController>();
  return actOnChosen(context, selection, (n) => '${plural(n, 'note')} in the trash', app.trashNotes, before: before);
}

/// The one chosen note's own menu, as a long press gave it before notes could be chosen.
Future<void> moreForChosen(
  BuildContext context,
  NoteSelection selection,
  List<NoteItem> page, {
  bool byHand = false,
}) async {
  if (selection.count != 1) return;
  final id = selection.ids.single;
  final app = context.read<AppController>();
  final note = page.where((i) => i.note.id == id).firstOrNull?.note ?? await app.notes.note(id);
  if (note == null || !context.mounted) return;
  selection.clear();
  await showNoteMenu(context, note, byHand: byHand);
}
