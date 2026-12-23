import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../data/models/models.dart';
import '../../services/picked_files.dart';
import '../../state/app_controller.dart';
import '../notes/note_actions.dart';
import '../widgets/common.dart';
import 'export_panel.dart';
import 'import_card.dart';

/// Notes in from a file, and out to one.
class TransferPage extends StatelessWidget {
  @visibleForTesting
  final PickedFiles? start;

  const TransferPage({super.key, this.start});

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Import and export')),
    body: LayoutBuilder(
      builder: (context, box) => box.maxWidth < 860
          ? PageBody(
              maxWidth: 640,
              children: [
                ImportCard(start: start),
                const SizedBox(height: 12),
                const _ExportCard(),
              ],
            )
          : PageBody(
              maxWidth: 1080,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(child: ImportCard(start: start)),
                    const SizedBox(width: 16),
                    const Expanded(child: _ExportCard()),
                  ],
                ),
              ],
            ),
    ),
  );
}

class _ExportCard extends StatefulWidget {
  const _ExportCard();

  @override
  State<_ExportCard> createState() => _ExportCardState();
}

class _ExportCardState extends State<_ExportCard> {
  Place _place = const Place.home();

  Future<void> _choose() async {
    final app = context.read<AppController>();
    final to = await pickPlace(
      context,
      title: 'Export which category?',
      places: [
        for (final a in app.tree.tops) ...[
          Place.top(a.id),
          for (final c in app.tree.under(Place.top(a.id))) Place.sub(c.accountId, c.id),
        ],
      ],
      current: _place,
    );
    if (to != null && mounted) setState(() => _place = to);
  }

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppController>();
    final t = Theme.of(context).textTheme;
    final place = app.tree.contains(_place) ? _place : const Place.home();
    return SectionCard(
      title: 'Export',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'One zip with a Markdown file for each note, in folders like your categories, and the pictures and files '
            'beside them. Any program can read it, and KeepFlow can take it back in.',
            style: t.bodyMedium,
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              ChoiceChip(
                label: const Text('Everything'),
                selected: place.isHome,
                onSelected: (_) => setState(() => _place = const Place.home()),
              ),
              ChoiceChip(
                label: Text(place.isHome ? 'One category' : app.tree.path(place).map((c) => c.name).join(' > ')),
                selected: !place.isHome,
                onSelected: (_) => _choose(),
              ),
            ],
          ),
          const SizedBox(height: 10),
          ExportPanel(place: place, name: place.isHome ? 'KeepFlow' : app.tree.name(place)),
        ],
      ),
    );
  }
}
