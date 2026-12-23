import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';
import 'package:share_plus/share_plus.dart' show ShareParams, SharePlus;

import '../../core/category_icons.dart';
import '../../core/routing/app_router.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/responsive.dart';
import '../../data/models/models.dart';
import '../../state/app_controller.dart';
import '../../state/note_writers.dart';
import '../home/category_sheet.dart';
import '../lock/lock_actions.dart';
import '../parts.dart';
import '../reminders/reminder_actions.dart';
import '../widgets/common.dart';
import 'file_actions.dart' show canSendFiles;
import 'note_details.dart';
import 'templates.dart';

/// The shortcuts of a note's actions, shown in their tooltips.
abstract final class NoteKeys {
  static const pin = 'Alt+P';
  static const colour = 'Alt+C';
  static const move = 'Alt+M';
  static const archive = 'Alt+A';
  static const remind = 'Alt+R';
  static const file = 'Alt+I';
  static const history = 'Alt+H';
  static const duplicate = 'Alt+D';
  static const template = 'Alt+T';
  static const details = 'Alt+Enter';
  static const delete = 'Alt+Delete';
  static const close = 'Esc';
}

void _undoable(BuildContext context, String message, Future<void> Function() undo) =>
    showUndo(ScaffoldMessenger.of(context), message, undo);

void showUndo(ScaffoldMessengerState messenger, String message, Future<void> Function() undo) {
  messenger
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

/// Says what was moved, with Undo: a move to another top category can be taken back for some seconds only.
void offerUndoMove(ScaffoldMessengerState messenger, String message, UndoMove undo) =>
    showUndo(messenger, message, () async {
      if (await undo()) return;
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(const SnackBar(content: Text('It is too late to undo this. Move it back instead.')));
    });

/// Reminders for everyone stay behind when notes go to another top category: the person hears of it first.
Future<bool> mayLeaveReminders(BuildContext context, int left) async {
  if (left == 0) return true;
  return confirm(
    context,
    title: 'Move without ${left == 1 ? 'a reminder' : '$left reminders'} for everyone?',
    message:
        'In another top category, it is shared with other people or with nobody. Your own reminders go with it. '
        '${left == 1 ? 'The one' : 'Those'} set for everyone ${left == 1 ? 'is' : 'are'} deleted.',
    confirmLabel: 'Move',
  );
}

/// Into any place this person may write in, their other top categories too.
Future<void> moveNote(BuildContext context, Note n) async {
  final app = context.read<AppController>();
  final messenger = ScaffoldMessenger.of(context);
  final to = await pickPlace(
    context,
    title: 'Move to',
    places: app.writablePlaces(first: n.accountId),
    current: app.nearest(n.place),
  );
  if (to == null || !context.mounted) return;
  final left = await app.remindersLeft(to, notes: [n.id]);
  if (!context.mounted || !await mayLeaveReminders(context, left)) return;
  try {
    final undo = await app.moveNote(n, to);
    offerUndoMove(messenger, 'Moved to "${app.tree.name(to)}"', undo);
  } on MoveProblem catch (e) {
    messenger.showSnackBar(SnackBar(content: Text(e.message)));
  }
}

/// Copies of notes in any place this person may write in; from a category they can only look at, too.
Future<void> copyNotesTo(BuildContext context, List<String> ids, {String? first, VoidCallback? chosen}) async {
  final app = context.read<AppController>();
  final messenger = ScaffoldMessenger.of(context);
  final to = await pickPlace(
    context,
    title: ids.length == 1 ? 'Copy to' : 'Copy ${plural(ids.length, 'note')} to',
    places: app.writablePlaces(first: first),
  );
  if (to == null) return;
  chosen?.call();
  final made = await app.copyNotes(ids, to);
  messenger
    ..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(
        content: Text(
          made.isEmpty
              ? 'Nothing was copied'
              : '${made.length == 1 ? 'Copied' : '${made.length} notes copied'} to "${app.tree.name(to)}"',
        ),
      ),
    );
}

/// The note as plain text to another app; the clipboard where there is no share sheet to ask.
Future<void> sendNote(BuildContext context, Note n) async {
  if (!await mayRead(context, n) || !context.mounted) return;
  final AppController(:notes, :lock) = context.read<AppController>();
  final blocks = await notes.blocks(n.id);
  final text = noteToPlainText(n.title, blocks, await notes.files.ofNote(n.id));
  if (!context.mounted) return;
  if (text.trim().isEmpty) return toast(context, 'There are no words in this note to send');
  if (canSendFiles) {
    final box = context.findRenderObject();
    final from = box is RenderBox && box.hasSize ? box.localToGlobal(Offset.zero) & box.size : null;
    try {
      await lock.errand(
        () => SharePlus.instance.share(
          ShareParams(
            text: text,
            subject: n.title.trim().isEmpty ? null : n.title.trim(),
            sharePositionOrigin: from,
            mailToFallbackEnabled: false,
          ),
        ),
      );
      return;
    } on Object catch (e) {
      debugPrint('KeepFlow: nothing to share with here (${e.runtimeType})');
    }
  }
  await Clipboard.setData(ClipboardData(text: text));
  if (context.mounted) toast(context, 'Copied as plain text, to paste where you want it');
}

/// The note as Markdown or as plain text, on the clipboard.
Future<void> copyNoteAs(BuildContext context, Note n, {required bool markdown}) async {
  if (!await mayRead(context, n) || !context.mounted) return;
  final notes = context.read<AppController>().notes;
  final blocks = await notes.blocks(n.id);
  final files = await notes.files.ofNote(n.id);
  final text = markdown ? noteToMarkdown(n.title, blocks, files) : noteToPlainText(n.title, blocks, files);
  await Clipboard.setData(ClipboardData(text: text));
  if (context.mounted) toast(context, markdown ? 'Copied as Markdown' : 'Copied as plain text');
}

/// What the note said before, with a way back to it, as a page of its own. True when a version was put back.
Future<bool> showHistory(BuildContext context, Note n) async {
  if (!await mayRead(context, n) || !context.mounted) return false;
  return await context.push<bool>(Routes.history(n.id)) ?? false;
}

/// Make private, or remove it, as a row of a note's menu.
(IconData, String, Future<void> Function()) privateChoice(BuildContext context, Note? n) => (
  n?.private ?? false ? Icons.lock_open_rounded : Icons.lock_outline_rounded,
  n?.private ?? false ? 'Remove private' : 'Make private',
  () async {
    if (n != null) await togglePrivate(context, n);
  },
);

/// Keep as template, or make it a note again, as a row of a note's menu.
(IconData, String, Future<void> Function()) templateChoice(BuildContext context, Note? n) => (
  n?.template ?? false ? Icons.sticky_note_2_outlined : Icons.file_copy_outlined,
  n?.template ?? false ? 'Make it a note again' : 'Keep as template',
  () async {
    if (n != null) await toggleTemplate(context, n);
  },
);

/// Pin, colour, move, archive and delete, from a card's menu, and its reminders, its history and copying it, which a
/// viewer has too. [byHand]: the list is in the order by hand, so the note can go to its top or bottom, across the pages.
Future<void> showNoteMenu(BuildContext context, Note n, {Offset? at, bool byHand = false}) async {
  final app = context.read<AppController>();
  final edit = app.tree.account(n.accountId)?.canEdit ?? false;
  final writes = app.tree.tops.any((a) => a.canEdit);
  final copy = (Icons.copy_all_outlined, 'Copy to', () => copyNotesTo(context, [n.id], first: n.accountId));
  final actions = <(IconData, String, Future<void> Function())>[
    if (n.template && n.trashedAt == null && writes)
      (Icons.note_add_outlined, 'New note from this', () => useTemplate(context, n)),
    if (edit && byHand && !n.template && n.archivedAt == null && n.trashedAt == null) ...[
      (Icons.vertical_align_top_rounded, 'Move to top', () => app.noteToEdge(n, top: true)),
      (Icons.vertical_align_bottom_rounded, 'Move to bottom', () => app.noteToEdge(n, top: false)),
    ],
    if (edit && !n.template && n.archivedAt == null)
      (
        n.pinned ? Icons.push_pin_rounded : Icons.push_pin_outlined,
        n.pinned ? 'Unpin' : 'Pin',
        () => app.pinNote(n, !n.pinned),
      ),
    if (n.trashedAt == null) (Icons.notifications_none_rounded, 'Reminders', () => showReminders(context, n)),
    if (edit) ...[
      (Icons.palette_outlined, 'Colour', () => colourNote(context, n)),
      (Icons.drive_file_move_outline, 'Move to', () => moveNote(context, n)),
      copy,
      if (n.trashedAt == null) (Icons.control_point_duplicate_rounded, 'Duplicate', () => duplicateNote(context, n)),
      if (n.trashedAt == null) templateChoice(context, n),
      if (!n.template) (
        n.archivedAt == null ? Icons.archive_outlined : Icons.unarchive_outlined,
        n.archivedAt == null ? 'Archive' : 'Unarchive',
        () => archiveNote(context, n),
      ),
      privateChoice(context, n),
      (Icons.delete_outline_rounded, 'Delete', () => trashNote(context, n)),
    ],
    if (!edit && writes) copy,
    (Icons.send_outlined, 'Send', () => sendNote(context, n)),
    (Icons.history_rounded, 'History', () => showHistory(context, n)),
    (Icons.file_download_outlined, 'Export or print', () => openNoteExport(context, n)),
    (Icons.code_rounded, 'Copy as Markdown', () => copyNoteAs(context, n, markdown: true)),
    (Icons.short_text_rounded, 'Copy as plain text', () => copyNoteAs(context, n, markdown: false)),
    (Icons.info_outline_rounded, 'Note details', () => showNoteDetails(context, n)),
  ];

  final int? chosen;
  if (at == null || context.isPhone) {
    chosen = await showModalBottomSheet<int>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (ctx) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(ctx).height * 0.8),
          child: ListView(
            shrinkWrap: true,
            children: [
              for (final (i, a) in actions.indexed)
                ListTile(leading: Icon(a.$1), title: Text(a.$2), onTap: () => Navigator.of(ctx).pop(i)),
              const SizedBox(height: 8),
            ],
          ),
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
                    decoration: InputDecoration(labelText: 'Its name', helperText: 'Type "$name" to go on'),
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
