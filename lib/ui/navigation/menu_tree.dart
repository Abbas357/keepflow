import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import '../../core/category_icons.dart';
import '../../core/routing/app_router.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/responsive.dart';
import '../../data/models/models.dart';
import '../../state/app_controller.dart';
import '../../state/category_tree.dart';
import '../../state/settings_controller.dart';

/// The categories under Home in the menu, as a tree that opens a level at a time, for going straight to a deep
/// one. The place open now is marked, and the levels above it start open.
class MenuTree extends StatefulWidget {
  final String location;
  final VoidCallback? onOpen;

  const MenuTree({super.key, required this.location, this.onOpen});

  @override
  State<MenuTree> createState() => _MenuTreeState();
}

class _MenuTreeState extends State<MenuTree> {
  final _open = <Place>{};
  Place? _markedFor;

  static Place? _placeOf(String location) {
    final parts = Uri.parse(location).pathSegments;
    if (parts.length < 2 || parts.first != 'c') return null;
    return parts.length == 2 ? Place.top(parts[1]) : Place.sub(parts[1], parts[2]);
  }

  @override
  Widget build(BuildContext context) {
    // Not there in the frame drawn at start-up, before the app has loaded.
    final app = context.watch<AppController?>();
    if (app == null) return const SizedBox.shrink();
    context.watch<SettingsController>();
    final tree = app.tree;
    final here = _placeOf(widget.location);
    // Each time another place opens, the levels above it open with it: once it is in the tree, as after a sync.
    if (here != _markedFor) {
      final path = here == null ? const <Crumb>[] : tree.path(here);
      if (here == null || path.isNotEmpty) _markedFor = here;
      if (path.isNotEmpty) _open.addAll([for (final c in path.take(path.length - 1)) c.place]);
    }

    final rows = <Widget>[];
    void add(Place p, String name, String? icon, String? color, int depth) {
      final children = app.tilesInOrder(
        p,
        [for (final c in tree.children(p)) Place.sub(c.accountId, c.id)],
        (c) => tree.name(c),
        (c) => '$c',
      );
      final open = _open.contains(p);
      rows.add(
        _TreeRow(
          key: ValueKey(p),
          name: name,
          icon: icon,
          color: color,
          depth: depth,
          selected: p == here,
          open: children.isEmpty ? null : open,
          onToggle: () => setState(() => open ? _open.remove(p) : _open.add(p)),
          onTap: () {
            widget.onOpen?.call();
            context.go(Routes.place(p));
          },
        ),
      );
      if (!open) return;
      for (final c in children) {
        final cat = tree.category(c.categoryId)!;
        add(c, cat.name, cat.icon, cat.color, depth + 1);
      }
    }

    final tops = app.tilesInOrder(const Place.home(), tree.tops, (a) => a.name, (a) => a.id);
    for (final a in tops) {
      add(Place.top(a.id), a.name, a.icon, a.color, 0);
    }
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: rows);
  }
}

class _TreeRow extends StatelessWidget {
  final String name;
  final String? icon;
  final String? color;
  final int depth;
  final bool selected;

  /// Null when there is nothing under it to open.
  final bool? open;
  final VoidCallback onToggle;
  final VoidCallback onTap;

  const _TreeRow({
    super.key,
    required this.name,
    required this.icon,
    required this.color,
    required this.depth,
    required this.selected,
    required this.open,
    required this.onToggle,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final swatch = context.tone.swatch(color);
    final fg = selected ? scheme.onSurface : scheme.onSurface.withValues(alpha: 0.82);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 1),
      child: Semantics(
        selected: selected,
        expanded: open,
        child: Material(
          color: selected ? scheme.primary.withValues(alpha: dark ? 0.18 : 0.12) : Colors.transparent,
          shape: const StadiumBorder(),
          child: InkWell(
            customBorder: const StadiumBorder(),
            hoverColor: scheme.onSurface.withValues(alpha: 0.05),
            onTap: onTap,
            child: SizedBox(
              height: context.rowOf(34),
              child: Row(
                children: [
                  SizedBox(width: 8.0 + 14 * depth),
                  SizedBox(
                    width: 28,
                    child: open == null
                        ? null
                        : IconButton(
                            tooltip: open! ? 'Close $name' : 'Open $name',
                            padding: EdgeInsets.zero,
                            visualDensity: VisualDensity.compact,
                            iconSize: 18,
                            onPressed: onToggle,
                            icon: Icon(
                              open! ? Icons.expand_more_rounded : Icons.chevron_right_rounded,
                              color: context.tone.muted,
                            ),
                          ),
                  ),
                  Container(
                    width: 22,
                    height: 22,
                    decoration: BoxDecoration(color: swatch.fill, borderRadius: BorderRadius.circular(7)),
                    child: Icon(categoryIcon(icon), size: 14, color: swatch.ink),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: t.bodyMedium?.copyWith(
                        color: fg,
                        fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
