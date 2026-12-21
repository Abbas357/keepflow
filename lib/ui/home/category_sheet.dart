import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../core/category_icons.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/responsive.dart';
import '../../data/models/models.dart';
import '../../state/app_controller.dart';
import '../../state/category_tree.dart';

/// Adds a category in [parent], or changes [editing]. A bottom sheet on a phone, a dialog on a wider screen.
Future<void> showCategorySheet(BuildContext context, {required Place parent, Place? editing}) {
  final sheet = CategorySheet(parent: parent, editing: editing);
  if (context.isPhone) {
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (_) => sheet,
    );
  }
  return showDialog<void>(
    context: context,
    builder: (_) => Dialog(
      clipBehavior: Clip.antiAlias,
      child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 460, maxHeight: 640), child: sheet),
    ),
  );
}

class CategorySheet extends StatefulWidget {
  final Place parent;
  final Place? editing;

  const CategorySheet({super.key, required this.parent, this.editing});

  @override
  State<CategorySheet> createState() => _CategorySheetState();
}

class _CategorySheetState extends State<CategorySheet> {
  late final AppController _app = context.read<AppController>();
  late final Crumb? _old = widget.editing == null ? null : _app.tree.path(widget.editing!).lastOrNull;
  late final _name = TextEditingController(text: _old?.name ?? '');
  // Kept as stored, not as shown: a newer app's icon or colour survives a rename here.
  late String _icon = _old?.icon ?? defaultCategoryIcon;
  late String _color = _old?.color ?? TileColors.known(null);
  String? _problem;
  bool _saving = false;

  bool get _adding => widget.editing == null;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_saving) return;
    setState(() => _saving = true);
    try {
      if (_adding) {
        await _app.addCategory(widget.parent, name: _name.text, icon: _icon, color: _color);
      } else {
        await _app.editCategory(widget.editing!, name: _name.text, icon: _icon, color: _color);
      }
      if (mounted) Navigator.of(context).pop();
    } on NameProblem catch (e) {
      if (mounted) setState(() => _problem = e.message);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final swatch = context.tone.swatch(_color);
    final title = !_adding
        ? 'Edit category'
        : widget.parent.isHome
        ? 'New category'
        : 'New sub-category';

    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: CallbackShortcuts(
        bindings: {const SingleActivator(LogicalKeyboardKey.escape): () => Navigator.of(context).maybePop()},
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: EdgeInsets.fromLTRB(20, context.isPhone ? 0 : 20, 20, 8),
              child: Row(
                children: [
                  Container(
                    width: 48,
                    height: 48,
                    decoration: BoxDecoration(color: swatch.fill, borderRadius: BorderRadius.circular(14)),
                    child: Icon(categoryIcon(_icon), color: swatch.ink, size: 26),
                  ),
                  const SizedBox(width: 14),
                  Expanded(child: Text(title, style: t.titleLarge)),
                ],
              ),
            ),
            Flexible(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    TextField(
                      controller: _name,
                      autofocus: true,
                      maxLength: CategoryTree.maxName,
                      textCapitalization: TextCapitalization.sentences,
                      textInputAction: TextInputAction.done,
                      decoration: InputDecoration(labelText: 'Name', errorText: _problem),
                      onChanged: (_) {
                        if (_problem != null) setState(() => _problem = null);
                      },
                      onSubmitted: (_) => _save(),
                    ),
                    const SizedBox(height: 8),
                    Text('Colour', style: t.titleSmall),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        for (final name in TileColors.names)
                          ColourDot(name: name, selected: name == _color, onTap: () => setState(() => _color = name)),
                      ],
                    ),
                    const SizedBox(height: 16),
                    Text('Icon', style: t.titleSmall),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 4,
                      runSpacing: 4,
                      children: [
                        for (final MapEntry(key: name, value: icon) in categoryIcons.entries)
                          _IconChoice(
                            icon: icon,
                            label: name,
                            selected: name == _icon,
                            swatch: swatch,
                            onTap: () => setState(() => _icon = name),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Cancel')),
                  const SizedBox(width: 8),
                  FilledButton(onPressed: _saving ? null : _save, child: Text(_adding ? 'Add' : 'Save')),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// One of the ten colours, to choose.
class ColourDot extends StatelessWidget {
  final String name;
  final bool selected;
  final VoidCallback onTap;

  const ColourDot({super.key, required this.name, required this.selected, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final swatch = context.tone.swatch(name);
    final scheme = Theme.of(context).colorScheme;
    return Semantics(
      button: true,
      selected: selected,
      label: TileColors.labels[name],
      child: Tooltip(
        message: TileColors.labels[name] ?? name,
        child: InkResponse(
          onTap: onTap,
          radius: 24,
          child: Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              color: swatch.fill,
              shape: BoxShape.circle,
              border: Border.all(
                color: selected ? scheme.onSurface : swatch.ink.withValues(alpha: 0.35),
                width: selected ? 2.5 : 1,
              ),
            ),
            child: selected ? Icon(Icons.check_rounded, size: 20, color: swatch.ink) : null,
          ),
        ),
      ),
    );
  }
}

class _IconChoice extends StatelessWidget {
  final IconData icon;
  final String label;
  final bool selected;
  final Swatch swatch;
  final VoidCallback onTap;

  const _IconChoice({
    required this.icon,
    required this.label,
    required this.selected,
    required this.swatch,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final muted = context.tone.muted;
    return Semantics(
      button: true,
      selected: selected,
      label: label,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: Container(
          width: 44,
          height: 44,
          decoration: BoxDecoration(
            color: selected ? swatch.fill : null,
            borderRadius: BorderRadius.circular(12),
            border: selected ? Border.all(color: swatch.ink, width: 1.5) : null,
          ),
          child: Icon(icon, size: 22, color: selected ? swatch.ink : muted),
        ),
      ),
    );
  }
}
