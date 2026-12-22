import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/category_icons.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/formatters.dart';
import '../../data/models/models.dart';
import '../../state/app_controller.dart';
import '../notes/note_actions.dart';
import '../widgets/common.dart';

/// Sub-category [p], with everything in it, into any place this person may write in, their other top categories too.
/// It cannot go into itself or into one of its own: those are not offered.
Future<void> moveCategoryTo(BuildContext context, Place p) async {
  final app = context.read<AppController>();
  final messenger = ScaffoldMessenger.of(context);
  final name = app.tree.name(p);
  final to = await pickPlace(
    context,
    title: 'Move "$name" into',
    places: app.movesFor(p),
    current: app.tree.parentOf(p),
  );
  if (to == null || !context.mounted) return;
  final left = await app.remindersLeft(to, category: p);
  if (!context.mounted || !await mayLeaveReminders(context, left)) return;
  try {
    final undo = await app.moveCategoryInto(p, to);
    offerUndoMove(messenger, '"$name" is in "${app.tree.name(to)}" now', undo);
  } on MoveProblem catch (e) {
    if (context.mounted) toast(context, e.message);
  }
}

/// How much is in a category and under it, when it was made, and who shares it.
Future<void> showCategoryDetails(BuildContext context, Place p) async {
  final app = context.read<AppController>();
  final details = await app.details(p);
  if (!context.mounted) return;
  final path = app.tree.path(p);
  final crumb = path.lastOrNull;
  if (crumb == null) return;
  final account = app.tree.account(p.accountId);
  await showDialog<void>(
    context: context,
    builder: (ctx) {
      final t = Theme.of(ctx).textTheme;
      final muted = ctx.tone.muted;
      final swatch = ctx.tone.swatch(crumb.color);
      Widget row(IconData icon, String label, String value) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(icon, size: 20, color: muted),
            const SizedBox(width: 12),
            SizedBox(
              width: 116,
              child: Text(label, style: t.bodyMedium?.copyWith(color: muted)),
            ),
            Expanded(child: Text(value, style: t.bodyMedium)),
          ],
        ),
      );
      String inAndUnder(int inIt, int all, String one, [String? many]) =>
          all == inIt ? plural(all, one, many) : '${plural(inIt, one, many)} in it, $all with all under it';
      final people = [
        for (final m in details.members)
          if (m.status != MemberStatus.declined) m,
      ];
      return AlertDialog(
        icon: Container(
          width: 48,
          height: 48,
          decoration: BoxDecoration(color: swatch.fill, borderRadius: BorderRadius.circular(14)),
          child: Icon(categoryIcon(crumb.icon), color: swatch.ink, size: 26),
        ),
        title: Text(crumb.name, maxLines: 2, overflow: TextOverflow.ellipsis),
        content: SizedBox(
          width: 420,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (path.length > 1)
                  row(Icons.account_tree_outlined, 'Where', path.take(path.length - 1).map((c) => c.name).join(' > ')),
                row(
                  Icons.grid_view_rounded,
                  'Sub-categories',
                  inAndUnder(details.subCategories, details.allSubCategories, 'sub-category', 'sub-categories'),
                ),
                row(Icons.sticky_note_2_outlined, 'Notes', inAndUnder(details.notes, details.allNotes, 'note')),
                if (details.createdAt != null) row(Icons.event_outlined, 'Made', Fmt.day(details.createdAt!)),
                row(
                  Icons.group_outlined,
                  'Shared with',
                  people.length <= 1
                      ? 'Nobody else'
                      : [
                          for (final m in people)
                            '${m.displayName.isNotEmpty ? m.displayName : m.email} (${m.role.label}'
                                '${m.status == MemberStatus.pending ? ', invited' : ''})',
                        ].join('\n'),
                ),
                if (!p.isTop && account != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text(
                      'A sub-category is shared with everyone who has "${account.name}".',
                      style: t.bodySmall?.copyWith(color: muted),
                    ),
                  ),
              ],
            ),
          ),
        ),
        actions: [TextButton(onPressed: () => Navigator.of(ctx).pop(), child: const Text('Close'))],
      );
    },
  );
}
