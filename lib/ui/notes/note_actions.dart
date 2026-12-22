import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../core/category_icons.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/responsive.dart';
import '../../data/models/models.dart';
import '../../state/app_controller.dart';
import '../../state/note_writers.dart';
import '../home/category_sheet.dart';
import '../parts.dart';
import '../reminders/reminder_actions.dart';
import '../widgets/common.dart';
import '../widgets/part.dart';

/// The shortcuts of a note's actions, shown in their tooltips.
abstract final class NoteKeys {
  static const pin = 'Alt+P';
  static const colour = 'Alt+C';
  static const move = 'Alt+M';
  static const archive = 'Alt+A';
  static const remind = 'Alt+R';
  static const file = 'Alt+I';
  static const history = 'Alt+H';
  static const delete = 'Alt+Delete';
  static const close = 'Esc';
}

void _undoable(BuildContext context, String message, Future<void> Function() undo) {
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(
        content: Text(message),
        duration: const Duration(seconds: 6),
        action: SnackBarAction(label: 'Undo', onPressed: () => undo()),
      ),
    );
}

Future<void> archiveNote(BuildContext context, Note n) async {
  final app = context.read<AppController>();
  final archived = n.archivedAt == null;
  await app.archiveNote(n, archived);
  if (!context.mounted) return;
  if (archived) {
    _undoable(context, 'Note archived', () => app.archiveNote(n, false));
  } else {
    toast(context, 'Note back in "${app.tree.name(n.place)}"');
  }
}

Future<void> trashNote(BuildContext context, Note n, {String message = 'Note in the trash'}) async {
  final app = context.read<AppController>();
  await app.trashNote(n);
  if (context.mounted) _undoable(context, message, () => app.untrashNote(n));
}

/// The colour chosen, as `(name,)` with a null name for none; null when nothing was chosen.
Future<(String?,)?> pickColour(BuildContext context, String? current) {
  Widget body(BuildContext ctx) => Wrap(
    spacing: 10,
    runSpacing: 10,
    alignment: WrapAlignment.center,
    children: [
      _NoColour(selected: current == null, onTap: () => Navigator.of(ctx).pop((null,))),
      for (final name in TileColors.names)
        ColourDot(name: name, selected: name == current, onTap: () => Navigator.of(ctx).pop((name,))),
    ],
  );
  if (context.isPhone) {
    return showModalBottomSheet<(String?,)>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('Colour', style: Theme.of(ctx).textTheme.titleMedium),
              const SizedBox(height: 16),
              body(ctx),
            ],
          ),
        ),
      ),
    );
  }
  return showDialog<(String?,)>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('Colour'),
      content: SizedBox(width: 300, child: body(ctx)),
      actions: [TextButton(onPressed: () => Navigator.of(ctx).pop(), child: const Text('Cancel'))],
    ),
  );
}

Future<void> colourNote(BuildContext context, Note n) async {
  final app = context.read<AppController>();
  final chosen = await pickColour(context, n.color);
  if (chosen != null) await app.colorNote(n, chosen.$1);
}

class _NoColour extends StatelessWidget {
  final bool selected;
  final VoidCallback onTap;

  const _NoColour({required this.selected, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Semantics(
      button: true,
      selected: selected,
      label: 'No colour',
      child: Tooltip(
        message: 'No colour',
        child: InkResponse(
          onTap: onTap,
          radius: 24,
          child: Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              color: scheme.surface,
              shape: BoxShape.circle,
              border: Border.all(color: selected ? scheme.onSurface : context.tone.hairline, width: selected ? 2.5 : 1),
            ),
            child: Icon(
              selected ? Icons.check_rounded : Icons.format_color_reset_outlined,
              size: 20,
              color: context.tone.muted,
            ),
          ),
        ),
      ),
    );
  }
}

/// Every place [places] offers, as a tree to choose from; the one at [current] is marked and not offered.
Future<Place?> pickPlace(BuildContext context, {required String title, required List<Place> places, Place? current}) {
  final app = context.read<AppController>();
  return showDialog<Place>(
    context: context,
    builder: (ctx) {
      final size = MediaQuery.sizeOf(ctx);
      return AlertDialog(
        title: Text(title),
        contentPadding: const EdgeInsets.symmetric(vertical: 8),
        content: SizedBox(
          width: 400,
          height: (places.length * 52.0).clamp(52, size.height * 0.6),
          child: ListView(
            children: [
              for (final p in places)
                () {
                  final path = app.tree.path(p);
                  final crumb = path.last;
                  final here = p == current;
                  final swatch = ctx.tone.swatch(crumb.color);
                  return ListTile(
                    contentPadding: EdgeInsetsDirectional.only(start: 16.0 + 20 * (path.length - 1), end: 16),
                    leading: Icon(categoryIcon(crumb.icon), color: swatch.ink),
                    title: Text(crumb.name, maxLines: 1, overflow: TextOverflow.ellipsis),
                    trailing: here ? const Icon(Icons.check_rounded) : null,
                    enabled: !here,
                    onTap: () => Navigator.of(ctx).pop(p),
                  );
                }(),
            ],
          ),
        ),
        actions: [TextButton(onPressed: () => Navigator.of(ctx).pop(), child: const Text('Cancel'))],
      );
    },
  );
}

/// The note's top category and everything in it: a note moves inside its top category only.
Future<void> moveNote(BuildContext context, Note n) async {
  final app = context.read<AppController>();
  final top = Place.top(n.accountId);
  final places = [top, for (final c in app.tree.under(top)) Place.sub(c.accountId, c.id)];
  final to = await pickPlace(context, title: 'Move to', places: places, current: app.nearest(n.place));
  if (to == null || !context.mounted) return;
  await app.moveNote(n, to);
  if (context.mounted) toast(context, 'Moved to "${app.tree.name(to)}"');
}

/// The note as Markdown or as plain text, on the clipboard.
Future<void> copyNoteAs(BuildContext context, Note n, {required bool markdown}) async {
  final notes = context.read<AppController>().notes;
  final blocks = await notes.blocks(n.id);
  final files = await notes.files.ofNote(n.id);
  final text = markdown ? noteToMarkdown(n.title, blocks, files) : noteToPlainText(n.title, blocks, files);
  await Clipboard.setData(ClipboardData(text: text));
  if (context.mounted) toast(context, markdown ? 'Copied as Markdown' : 'Copied as plain text');
}

/// Pin, colour, move, archive and delete, from a card's menu, and its reminders and copying it, which a viewer has too. [byHand]:
/// the list is in the order by hand, so the note can go to its top or bottom, across the pages.
/// What the note said before, with a way back to it. True when a version was put back.
Future<bool> showHistory(BuildContext context, Note n) async {
  if (!await loadPart(context, historyPart) || !context.mounted) return false;
  final changed = await Navigator.of(
    context,
    rootNavigator: true,
  ).push<bool>(MaterialPageRoute(builder: (_) => historyPage(n.id)));
  return changed ?? false;
}

Future<void> showNoteMenu(BuildContext context, Note n, {Offset? at, bool byHand = false}) async {
  final app = context.read<AppController>();
  final edit = app.tree.account(n.accountId)?.canEdit ?? false;
  final actions = <(IconData, String, Future<void> Function())>[
    if (edit && byHand && n.archivedAt == null && n.trashedAt == null) ...[
      (Icons.vertical_align_top_rounded, 'Move to top', () => app.noteToEdge(n, top: true)),
      (Icons.vertical_align_bottom_rounded, 'Move to bottom', () => app.noteToEdge(n, top: false)),
    ],
    if (edit && n.archivedAt == null)
      (
        n.pinned ? Icons.push_pin_rounded : Icons.push_pin_outlined,
        n.pinned ? 'Unpin' : 'Pin',
        () => app.pinNote(n, !n.pinned),
      ),
    if (n.trashedAt == null) (Icons.notifications_none_rounded, 'Reminders', () => showReminders(context, n)),
    if (edit) ...[
      (Icons.palette_outlined, 'Colour', () => colourNote(context, n)),
      (Icons.drive_file_move_outline, 'Move to', () => moveNote(context, n)),
      (
        n.archivedAt == null ? Icons.archive_outlined : Icons.unarchive_outlined,
        n.archivedAt == null ? 'Archive' : 'Unarchive',
        () => archiveNote(context, n),
      ),
      (Icons.delete_outline_rounded, 'Delete', () => trashNote(context, n)),
    ],
    (Icons.history_rounded, 'History', () => showHistory(context, n)),
    (Icons.code_rounded, 'Copy as Markdown', () => copyNoteAs(context, n, markdown: true)),
    (Icons.short_text_rounded, 'Copy as plain text', () => copyNoteAs(context, n, markdown: false)),
  ];

  final int? chosen;
  if (at == null || context.isPhone) {
    chosen = await showModalBottomSheet<int>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final (i, a) in actions.indexed)
              ListTile(leading: Icon(a.$1), title: Text(a.$2), onTap: () => Navigator.of(ctx).pop(i)),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
  } else {
    final overlay = Overlay.of(context).context.findRenderObject()! as RenderBox;
    chosen = await showMenu<int>(
      context: context,
      position: RelativeRect.fromRect(overlay.globalToLocal(at) & const Size(1, 1), Offset.zero & overlay.size),
      items: [
        for (final (i, a) in actions.indexed)
          PopupMenuItem(
            value: i,
            height: menuRowHeight,
            child: MoreRow(leading: Icon(a.$1), title: Text(a.$2)),
          ),
      ],
    );
  }
  if (chosen != null && context.mounted) await actions[chosen].$3();
}

/// What the person types to delete a top category that holds notes: its name, exactly.
Future<bool> confirmByName(BuildContext context, {required String name, required String message}) async {
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) {
      final typed = TextEditingController();
      return StatefulBuilder(
        builder: (ctx, setState) {
          final matches = typed.text.trim() == name.trim();
          return AlertDialog(
            title: Text('Delete "$name"?'),
            content: SizedBox(
              width: 400,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(message),
                  const SizedBox(height: 16),
                  TextField(
                    controller: typed,
                    autofocus: true,
                    decoration: InputDecoration(labelText: 'Type "$name" to go on'),
                    onChanged: (_) => setState(() {}),
                    onSubmitted: (_) {
                      if (matches) Navigator.pop(ctx, true);
                    },
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
              FilledButton(
                style: FilledButton.styleFrom(
                  backgroundColor: AppTheme.errorColor,
                  foregroundColor: Colors.white,
                  minimumSize: const Size(88, 44),
                ),
                onPressed: matches ? () => Navigator.pop(ctx, true) : null,
                child: const Text('Delete'),
              ),
            ],
          );
        },
      );
    },
  );
  return ok ?? false;
}

String plural(int n, String one, [String? many]) => n == 1 ? '1 $one' : '$n ${many ?? '${one}s'}';
