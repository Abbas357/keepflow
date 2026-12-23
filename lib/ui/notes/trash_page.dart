import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import '../../core/category_icons.dart';
import '../../core/routing/app_router.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/responsive.dart';
import '../../data/models/models.dart';
import '../../data/repositories/note_repository.dart';
import '../../state/app_controller.dart';
import '../../state/settings_controller.dart';
import '../widgets/common.dart';
import 'archive_page.dart';
import 'note_actions.dart';
import 'note_card.dart';
import 'note_frame.dart';

String _left(DateTime trashedAt) {
  final days = NoteRepository.daysLeft(trashedAt);
  return days == 0 ? 'Goes today' : '${plural(days, 'day')} left';
}

/// Deleted categories, with all that is in them, above deleted notes. Each has its 30 days.
class TrashPage extends StatefulWidget {
  final int page;
  final String? noteId;

  const TrashPage({super.key, this.page = 1, this.noteId});

  @override
  State<TrashPage> createState() => _TrashPageState();
}

class _TrashPageState extends State<TrashPage> {
  late final AppController _app = context.read<AppController>();
  Future<List<TrashedCategory>>? _categories;
  int _readAt = -1;

  void _go({int? page, String? note}) =>
      context.go(Routes.withNotes(Routes.trash, page: page ?? widget.page, note: note));

  Future<bool> _sure(String title, String message, {String label = 'Delete forever'}) =>
      confirm(context, title: title, message: message, confirmLabel: label);

  Future<void> _restoreCategory(TrashedCategory c) async {
    await _app.restoreCategory(c.place);
    if (mounted) toast(context, 'Restored "${c.name}"');
  }

  Future<void> _deleteCategory(TrashedCategory c) async {
    final ok = await _sure(
      'Delete "${c.name}" forever?',
      'It and everything in it are gone from every device and cannot be brought back.',
    );
    if (ok) await _app.deleteCategoryForever(c.place);
  }

  Future<void> _restoreNote(Note n) async {
    await _app.restoreNote(n);
    final back = await _app.notes.note(n.id);
    if (mounted) toast(context, 'Restored to "${_app.tree.name(back?.place ?? n.place)}"');
  }

  Future<void> _deleteNote(Note n) async {
    final ok = await _sure('Delete this note forever?', 'It is gone from every device and cannot be brought back.');
    if (ok) await _app.deleteNoteForever(n);
  }

  Future<void> _empty() async {
    final ok = await _sure(
      'Empty the trash?',
      'Everything in it that you may delete is gone from every device and cannot be brought back.',
      label: 'Empty trash',
    );
    if (!ok) return;
    await _app.emptyTrash();
    if (mounted) toast(context, 'The trash is empty');
  }

  Future<void> _noteMenu(Note n, Offset? at) async {
    if (!(_app.tree.account(n.accountId)?.canEdit ?? false)) return;
    final actions = [
      (Icons.restore_rounded, 'Restore', () => _restoreNote(n)),
      (Icons.delete_forever_outlined, 'Delete forever', () => _deleteNote(n)),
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
    if (chosen != null && mounted) await actions[chosen].$3();
  }

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppController>();
    if (_readAt != app.revision) {
      _readAt = app.revision;
      _categories = app.trashedCategories();
    }
    final asList = context.select<SettingsController, bool>((s) => s.notesAsList);
    final t = Theme.of(context).textTheme;
    final pad = context.isPhone ? 12.0 : 24.0;
    Widget heading(String text) => Padding(
      padding: const EdgeInsets.fromLTRB(4, 16, 4, 8),
      child: Text(text, style: t.titleSmall?.copyWith(color: context.tone.muted)),
    );

    final list = FutureBuilder<List<TrashedCategory>>(
      future: _categories,
      builder: (context, snap) {
        final categories = widget.page == 1 ? snap.data ?? const <TrashedCategory>[] : const <TrashedCategory>[];
        return PagedNotes(
          what: ('trash', widget.page),
          read: () => app.notes.trashed(page: widget.page),
          builder: (context, p) {
            // For what this person may delete: a viewer empties nothing.
            final mine =
                categories.any((c) => c.canChange) ||
                p.items.any((i) => app.tree.account(i.note.accountId)?.canEdit ?? false) ||
                p.pages > 1 && app.tree.tops.any((a) => a.canEdit);
            final nothing = categories.isEmpty && p.total == 0 && (snap.data?.isEmpty ?? false);
            return Scaffold(
              appBar: AppBar(
                title: const Text('Trash'),
                actions: [
                  if (mine)
                    Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: context.isPhone && context.textGrowth > 1.3
                          ? IconButton(
                              tooltip: 'Empty trash',
                              onPressed: _empty,
                              icon: const Icon(Icons.delete_sweep_outlined),
                            )
                          : TextButton.icon(
                              onPressed: _empty,
                              icon: const Icon(Icons.delete_sweep_outlined),
                              label: const Text('Empty trash'),
                            ),
                    ),
                ],
              ),
              body: nothing
                  ? const EmptyState(
                      icon: Icons.delete_outline_rounded,
                      title: 'The trash is empty',
                      message: 'A deleted note or category waits here for 30 days, then goes for good.',
                    )
                  : ListView(
                      padding: EdgeInsets.fromLTRB(pad, 4, pad, 32).clearOfSystemBars(context),
                      children: [
                        Padding(
                          padding: const EdgeInsets.fromLTRB(4, 8, 4, 0),
                          child: Text(
                            'Each thing here goes for good when its days are over.',
                            style: t.bodyMedium?.copyWith(color: context.tone.muted),
                          ),
                        ),
                        if (categories.isNotEmpty) ...[
                          heading('Categories'),
                          for (final c in categories)
                            _CategoryRow(
                              entry: c,
                              onRestore: () => _restoreCategory(c),
                              onDelete: () => _deleteCategory(c),
                            ),
                        ],
                        if (p.total > 0) ...[
                          heading('Notes'),
                          NoteCards(
                            items: p.items,
                            asList: asList,
                            openId: widget.noteId,
                            path: (i) => notePath(app, i.note),
                            footer: (i) => _left(i.note.trashedAt!),
                            onOpen: (i) => _go(note: i.note.id),
                            onMenu: (i, at) => _noteMenu(i.note, at),
                          ),
                          Pager(
                            page: p,
                            onPage: (n) => _go(page: n),
                          ),
                        ],
                      ],
                    ),
            );
          },
        );
      },
    );

    return NoteFrame(list: list, noteId: widget.noteId, onClose: () => _go(), onGo: (p) => context.go(Routes.place(p)));
  }
}

class _CategoryRow extends StatelessWidget {
  final TrashedCategory entry;
  final VoidCallback onRestore;
  final VoidCallback onDelete;

  const _CategoryRow({required this.entry, required this.onRestore, required this.onDelete});

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final swatch = context.tone.swatch(entry.color);
    final inside = [
      if (entry.subCategories > 0) plural(entry.subCategories, 'sub-category', 'sub-categories'),
      plural(entry.notes, 'note'),
    ].join(', ');
    final details = [if (entry.from.isNotEmpty) 'From ${entry.from}', inside, _left(entry.trashedAt)];
    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 10, 8, 10),
        child: Row(
          children: [
            Container(
              width: 44,
              height: 44,
              decoration: BoxDecoration(color: swatch.fill, borderRadius: BorderRadius.circular(13)),
              child: Icon(categoryIcon(entry.icon), color: swatch.ink, size: 24),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(entry.name, style: t.titleSmall, maxLines: 1, overflow: TextOverflow.ellipsis),
                  const SizedBox(height: 2),
                  Text(
                    details.join('  ·  '),
                    style: t.bodySmall?.copyWith(color: context.tone.muted),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ),
            ),
            if (entry.canChange) ...[
              TextButton(onPressed: onRestore, child: const Text('Restore')),
              IconButton(
                tooltip: 'Delete forever',
                onPressed: onDelete,
                icon: const Icon(Icons.delete_forever_outlined),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
