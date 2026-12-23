import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/theme/app_theme.dart';
import '../../core/utils/text_direction.dart';
import '../../data/models/models.dart';
import '../../data/repositories/link_repository.dart';
import '../../state/app_controller.dart';

/// The `[[` before the cursor and what was typed after it, when a link to a note is being asked for.
({int start, String typed})? linkAsked(String text, int cursor) {
  if (cursor < 2 || cursor > text.length) return null;
  final start = text.substring(0, cursor).lastIndexOf('[[');
  if (start < 0) return null;
  final typed = text.substring(start + 2, cursor);
  return typed.length > 60 || typed.contains(']') || typed.contains('\n') ? null : (start: start, typed: typed);
}

/// A note as a row: its title, and where it lives under it.
class NoteRow extends StatelessWidget {
  final LinkedNote note;
  final VoidCallback onTap;
  final bool chosen;
  final IconData icon;

  const NoteRow({
    super.key,
    required this.note,
    required this.onTap,
    this.chosen = false,
    this.icon = Icons.sticky_note_2_outlined,
  });

  static String where(AppController app, Place place) =>
      app.tree.path(app.nearest(place)).map((c) => c.name).join(' > ');

  @override
  Widget build(BuildContext context) {
    final app = context.read<AppController>();
    final t = Theme.of(context).textTheme;
    final muted = context.tone.muted;
    return InkWell(
      canRequestFocus: false,
      onTap: onTap,
      child: ColoredBox(
        color: chosen ? Theme.of(context).colorScheme.primary.withValues(alpha: 0.12) : Colors.transparent,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: Row(
            children: [
              Icon(note.private ? Icons.lock_outline_rounded : icon, size: 18, color: muted),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      note.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textDirection: directionOf(note.title, Directionality.of(context)),
                      style: t.bodyMedium,
                    ),
                    Text(
                      where(app, note.place),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: t.labelSmall?.copyWith(color: muted),
                    ),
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

/// The notes `[[` offers, under the cursor.
class LinkPicker extends StatelessWidget {
  final List<LinkedNote> found;
  final int at;

  /// Nothing typed yet, so [found] is what was edited last.
  final bool recent;

  /// Still being read.
  final bool waiting;
  final ValueChanged<LinkedNote> onPick;

  const LinkPicker({
    super.key,
    required this.found,
    required this.at,
    required this.recent,
    required this.waiting,
    required this.onPick,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final t = Theme.of(context).textTheme;
    return Material(
      elevation: 4,
      color: scheme.surfaceContainerHigh,
      borderRadius: BorderRadius.circular(12),
      clipBehavior: Clip.antiAlias,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 340, maxHeight: 320),
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.symmetric(vertical: 6),
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 4, 12, 6),
              child: Text(
                waiting
                    ? 'Link to a note'
                    : found.isEmpty
                    ? 'No note with that title'
                    : recent
                    ? 'Link to a note: edited last'
                    : 'Link to a note',
                style: t.labelMedium?.copyWith(color: context.tone.muted),
              ),
            ),
            for (final (i, n) in found.indexed) NoteRow(note: n, chosen: i == at, onTap: () => onPick(n)),
          ],
        ),
      ),
    );
  }
}

/// At the foot of a note: the notes that link to it.
class LinkedFrom extends StatelessWidget {
  final List<LinkedNote> notes;
  final ValueChanged<String> onOpen;

  const LinkedFrom({super.key, required this.notes, required this.onOpen});

  static const _few = 20;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final muted = context.tone.muted;
    return Padding(
      padding: const EdgeInsets.only(top: 28),
      child: Material(
        color: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: BorderSide(color: context.tone.hairline),
        ),
        clipBehavior: Clip.antiAlias,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 10, 12, 4),
              child: Row(
                children: [
                  Icon(Icons.link_rounded, size: 18, color: muted),
                  const SizedBox(width: 8),
                  Text('Linked from', style: t.labelLarge?.copyWith(color: muted)),
                ],
              ),
            ),
            for (final n in notes.take(_few)) NoteRow(note: n, onTap: () => onOpen(n.id)),
            if (notes.length > _few)
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 2, 12, 10),
                child: Text('and ${notes.length - _few} more', style: t.labelMedium?.copyWith(color: muted)),
              ),
          ],
        ),
      ),
    );
  }
}
