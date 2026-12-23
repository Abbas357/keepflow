import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/utils/formatters.dart';
import '../../data/models/models.dart';
import '../../state/app_controller.dart';
import '../../state/note_counts.dart';
import '../lock/lock_actions.dart';
import '../widgets/common.dart';
import 'archive_page.dart' show notePath;
import 'note_actions.dart' show plural;

/// When a note was made and edited and by whom, where it lives, and how much is in it.
Future<void> showNoteDetails(BuildContext context, Note n) async {
  if (!await mayRead(context, n) || !context.mounted) return;
  final app = context.read<AppController>();
  final blocks = await app.notes.blocks(n.id);
  final files = await app.notes.files.ofNote(n.id);
  if (!context.mounted) return;
  final counts = NoteCounts.of(n.title, blocks, files.values);
  final shared = app.tree.account(n.accountId)?.sharedLook ?? false;
  String at(DateTime d, String by) {
    final name = shared ? app.nameOf(by) : null;
    return '${Fmt.stamp(d)}${name == null ? '' : ', by ${name == 'You' ? 'you' : name}'}';
  }

  await showDialog<void>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(n.title.trim().isEmpty ? 'Note details' : n.title.trim(), maxLines: 2, overflow: TextOverflow.ellipsis),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              DetailRow(Icons.event_outlined, 'Made', at(n.createdAt, n.createdBy)),
              DetailRow(Icons.edit_outlined, 'Edited', at(n.editedAt, n.editedBy)),
              DetailRow(
                Icons.account_tree_outlined,
                'Where',
                [
                  notePath(app, n),
                  if (n.template) 'in Templates',
                  if (n.trashedAt != null) 'in the trash' else if (n.archivedAt != null) 'in the archive',
                ].join(', '),
              ),
              DetailRow(
                Icons.short_text_rounded,
                'Words',
                '${plural(counts.words, 'word')}, ${plural(counts.letters, 'letter')}',
              ),
              DetailRow(
                Icons.checklist_rounded,
                'Items',
                counts.items == 0 ? 'None' : '${plural(counts.items, 'item')}, ${counts.ticked} ticked',
              ),
              DetailRow(Icons.image_outlined, 'Pictures', counts.pictures == 0 ? 'None' : '${counts.pictures}'),
              DetailRow(
                Icons.attach_file_rounded,
                'Files',
                counts.files == 0 ? 'None' : plural(counts.files, 'video or file', 'videos and files'),
              ),
            ],
          ),
        ),
      ),
      actions: [TextButton(onPressed: () => Navigator.of(ctx).pop(), child: const Text('Close'))],
    ),
  );
}
