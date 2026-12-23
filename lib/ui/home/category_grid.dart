import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import '../../core/category_icons.dart';
import '../../core/routing/app_router.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/platform.dart';
import '../../core/utils/responsive.dart';
import '../../data/models/models.dart';
import '../../services/cloud_sync.dart';
import '../../state/app_controller.dart';
import '../notes/note_actions.dart';
import '../sharing/sharing_page.dart';
import '../parts.dart';
import '../widgets/common.dart';
import 'category_details.dart';
import 'category_sheet.dart';

class TileData {
  final Place place;
  final String name;
  final String? icon;
  final String? color;
  final bool shared;

  /// Its notes and those of everything under it.
  final int notes;

  /// Of those, how many others changed since this person last had them open.
  final int news;

  const TileData(this.place, this.name, this.icon, this.color, {this.shared = false, this.notes = 0, this.news = 0});
}

/// The tiles of one place, like the apps on a phone's screen: a fixed size, as many across as fit, four at least (fewer
/// where the person set larger text).
class CategoryGrid extends StatelessWidget {
  final List<TileData> tiles;
  final bool canReorder;

  const CategoryGrid({super.key, required this.tiles, required this.canReorder});

  static const _cell = 108.0;
  static const _height = 118.0;

  /// Of [_height], the two lines of the name.
  static const _words = 32.0;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, box) {
        final growth = context.textGrowth;
        final wide = _cell * math.min(growth, 1.5);
        final columns = math.max(math.max(2, (4 / growth).ceil()), (box.maxWidth / wide).floor());
        final width = math.min(wide, box.maxWidth / columns);
        final height = _height + _words * (growth - 1);
        return Wrap(
          children: [
            for (final (i, tile) in tiles.indexed)
              SizedBox(
                key: ValueKey(tile.place),
                width: width,
                height: height,
                child: _TileCell(
                  tile: tile,
                  size: Size(width, height),
                  onStep: canReorder ? (by) => _step(context, i, by) : null,
                  canReorder: canReorder,
                  onDrop: (dragged, after) => _drop(context, dragged, tile.place, after),
                ),
              ),
          ],
        );
      },
    );
  }

  void _step(BuildContext context, int from, int by) {
    final to = from + by;
    if (to >= 0 && to < tiles.length) context.read<AppController>().moveCategory(tiles[from].place, to);
  }

  void _drop(BuildContext context, Place dragged, Place target, bool after) {
    final rest = [
      for (final t in tiles)
        if (t.place != dragged) t.place,
    ];
    final at = rest.indexOf(target);
    if (at < 0) return;
    context.read<AppController>().moveCategory(dragged, at + (after ? 1 : 0));
  }
}

class _TileCell extends StatefulWidget {
  final TileData tile;
  final Size size;
  final bool canReorder;
  final void Function(Place dragged, bool after) onDrop;

  /// One place back or on, by the keyboard; null where tiles are not moved.
  final ValueChanged<int>? onStep;

  const _TileCell({
    required this.tile,
    required this.size,
    required this.canReorder,
    required this.onDrop,
    required this.onStep,
  });

  @override
  State<_TileCell> createState() => _TileCellState();
}

class _TileCellState extends State<_TileCell> {
  bool _hovering = false;

  /// Where a tile held over this one would land: before it, after it, or nowhere.
  bool? _dropAfter;
  double _moved = 0;

  Place get _place => widget.tile.place;

  bool _after(Offset feedbackTopLeft) {
    final box = context.findRenderObject()! as RenderBox;
    final middle = box.localToGlobal(box.size.center(Offset.zero)).dx;
    return feedbackTopLeft.dx + widget.size.width / 2 > middle;
  }

  void _open() => context.go(Routes.place(_place));

  @override
  Widget build(BuildContext context) {
    final touch = context.isPhone || !isDesktopLike;
    final face = _TileFace(tile: widget.tile, size: widget.size);
    final scheme = Theme.of(context).colorScheme;

    Widget cell = InkWell(
      borderRadius: BorderRadius.circular(16),
      onTap: _open,
      onLongPress: touch && !widget.canReorder ? () => showTileMenu(context, _place) : null,
      onSecondaryTapUp: (d) => showTileMenu(context, _place, at: d.globalPosition),
      child: face,
    );

    if (!touch) {
      cell = MouseRegion(
        onEnter: (_) => setState(() => _hovering = true),
        onExit: (_) => setState(() => _hovering = false),
        child: Stack(
          children: [
            Positioned.fill(child: cell),
            if (_hovering && _dropAfter == null)
              Positioned(
                top: 0,
                right: 4,
                child: _MoreButton(onPressed: (at) => showTileMenu(context, _place, at: at)),
              ),
          ],
        ),
      );
    }

    if (widget.canReorder) {
      final feedback = Material(
        type: MaterialType.transparency,
        child: Transform.scale(
          scale: 1.08,
          child: _TileFace(tile: widget.tile, size: widget.size, lifted: true),
        ),
      );
      final ghost = Opacity(opacity: 0.3, child: face);
      if (touch) {
        cell = LongPressDraggable<Place>(
          data: _place,
          feedback: feedback,
          childWhenDragging: ghost,
          onDragStarted: () {
            _moved = 0;
            HapticFeedback.selectionClick();
          },
          onDragUpdate: (d) => _moved += d.delta.distance,
          // Held and let go without moving: the menu, as a long press would give.
          onDraggableCanceled: (_, _) {
            if (_moved < 8) showTileMenu(context, _place);
          },
          child: cell,
        );
      } else {
        cell = Draggable<Place>(data: _place, feedback: feedback, childWhenDragging: ghost, child: cell);
      }
      // Taken before [cell] is reassigned: the builder below runs later.
      final dragged = cell;
      cell = DragTarget<Place>(
        onWillAcceptWithDetails: (d) => d.data != _place,
        onMove: (d) {
          final after = _after(d.offset);
          if (after != _dropAfter) setState(() => _dropAfter = after);
        },
        onLeave: (_) => setState(() => _dropAfter = null),
        onAcceptWithDetails: (d) {
          final after = _after(d.offset);
          setState(() => _dropAfter = null);
          widget.onDrop(d.data, after);
        },
        builder: (_, _, _) => Stack(
          children: [
            Positioned.fill(child: dragged),
            if (_dropAfter != null)
              Positioned(
                top: 8,
                bottom: 26,
                left: _dropAfter! ? null : 0,
                right: _dropAfter! ? 0 : null,
                child: Container(
                  width: 3,
                  decoration: BoxDecoration(color: scheme.primary, borderRadius: BorderRadius.circular(2)),
                ),
              ),
          ],
        ),
      );
    }

    return NamedButton(
      label: [
        widget.tile.name,
        if (widget.tile.shared) 'shared',
        if (widget.tile.notes > 0) plural(widget.tile.notes, 'note'),
        if (widget.tile.news > 0) '${widget.tile.news} changed by others',
      ].join(', '),
      onLongPressHint: 'Options',
      onTap: _open,
      onLongPress: () => showTileMenu(context, _place),
      child: CardKeys(
        onMenu: (at) => showTileMenu(context, _place, at: at),
        onStep: widget.onStep,
        child: cell,
      ),
    );
  }
}

class _TileFace extends StatelessWidget {
  final TileData tile;
  final Size size;
  final bool lifted;

  const _TileFace({required this.tile, required this.size, this.lifted = false});

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    final swatch = context.tone.swatch(tile.color);
    final square = math.min(64.0, size.width - 24);
    final notes = tile.notes > 9999 ? '9999+' : '${tile.notes}';
    // What large text adds to the count goes outwards, off the icon.
    final grown = math.min(context.textGrowth, 2.0) - 1;
    return SizedBox(
      width: size.width,
      height: size.height,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(4, 8, 4, 0),
        child: Column(
          children: [
            SizedBox.square(
              dimension: square,
              child: Stack(
                clipBehavior: Clip.none,
                children: [
                  Container(
                    width: square,
                    height: square,
                    decoration: BoxDecoration(
                      color: swatch.fill,
                      borderRadius: BorderRadius.circular(square * 0.3),
                      boxShadow: lifted
                          ? [
                              BoxShadow(
                                color: Colors.black.withValues(alpha: 0.22),
                                blurRadius: 14,
                                offset: const Offset(0, 6),
                              ),
                            ]
                          : null,
                    ),
                    child: Icon(categoryIcon(tile.icon), color: swatch.ink, size: square * 0.46),
                  ),
                  if (tile.notes > 0)
                    Positioned(
                      right: -6 - grown * 7 * notes.length,
                      top: -6 - grown * 4,
                      child: Container(
                        constraints: const BoxConstraints(minWidth: 22),
                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                        decoration: BoxDecoration(
                          color: scheme.surface,
                          borderRadius: BorderRadius.circular(11),
                          border: Border.all(color: context.tone.hairline),
                        ),
                        child: Text(
                          notes,
                          textAlign: TextAlign.center,
                          style: t.labelSmall?.copyWith(color: swatch.ink, fontWeight: FontWeight.w600),
                        ),
                      ),
                    ),
                  if (tile.news > 0) const Positioned(left: -4, top: -4, child: NewsDot(size: 14)),
                  if (tile.shared)
                    Positioned(
                      right: -4,
                      bottom: -4,
                      child: Container(
                        padding: const EdgeInsets.all(3),
                        decoration: BoxDecoration(
                          color: scheme.surface,
                          shape: BoxShape.circle,
                          border: Border.all(color: context.tone.hairline),
                        ),
                        child: Icon(Icons.group_rounded, size: 13, color: swatch.ink),
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 6),
            Text(
              tile.name,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: t.labelMedium?.copyWith(height: 1.2, color: scheme.onSurface),
            ),
          ],
        ),
      ),
    );
  }
}

class _MoreButton extends StatelessWidget {
  final void Function(Offset at) onPressed;

  const _MoreButton({required this.onPressed});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Builder(
      builder: (context) => Material(
        color: scheme.surface,
        shape: CircleBorder(side: BorderSide(color: context.tone.hairline)),
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: () {
            final box = context.findRenderObject()! as RenderBox;
            onPressed(box.localToGlobal(box.size.bottomLeft(Offset.zero)));
          },
          child: Tooltip(
            message: 'More',
            child: Padding(
              padding: const EdgeInsets.all(4),
              child: Icon(Icons.more_horiz_rounded, size: 18, color: context.tone.muted),
            ),
          ),
        ),
      ),
    );
  }
}

enum _TileAction { rename, look, move, share, export, details, delete }

/// Only what this person may do: a viewer is never offered something that would fail.
List<_TileAction> _actionsFor(BuildContext context, Place p) {
  final app = context.read<AppController>();
  final cloud = context.read<CloudSync?>();
  final edit = p.isTop ? app.canManage(p.accountId!) : app.canEdit(p);
  return [
    if (edit) ...[_TileAction.rename, _TileAction.look],
    if (edit && !p.isTop) _TileAction.move,
    if (cloud?.available ?? false) _TileAction.share,
    _TileAction.export,
    _TileAction.details,
    if (edit) _TileAction.delete,
  ];
}

Future<void> showTileMenu(BuildContext context, Place p, {Offset? at}) async {
  final actions = _actionsFor(context, p);
  if (actions.isEmpty) return;
  final name = context.read<AppController>().tree.name(p);
  // Only an owner invites; the others see who has it, and may leave.
  final owns = context.read<AppController>().canManage(p.accountId!);
  (IconData, String) look(_TileAction a) => switch (a) {
    _TileAction.rename => (Icons.edit_outlined, 'Rename'),
    _TileAction.look => (Icons.palette_outlined, 'Icon and colour'),
    _TileAction.move => (Icons.drive_file_move_outline, 'Move to'),
    _TileAction.share => owns ? (Icons.group_add_outlined, 'Share') : (Icons.group_outlined, 'People'),
    _TileAction.export => (Icons.file_download_outlined, 'Export'),
    _TileAction.details => (Icons.info_outline_rounded, 'Details'),
    _TileAction.delete => (Icons.delete_outline_rounded, 'Delete'),
  };

  final _TileAction? chosen;
  if (at == null || context.isPhone) {
    chosen = await showModalBottomSheet<_TileAction>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (ctx) => SafeArea(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
                child: Text(name, style: Theme.of(ctx).textTheme.titleMedium, overflow: TextOverflow.ellipsis),
              ),
              for (final a in actions)
                ListTile(leading: Icon(look(a).$1), title: Text(look(a).$2), onTap: () => Navigator.of(ctx).pop(a)),
              const SizedBox(height: 8),
            ],
          ),
        ),
      ),
    );
  } else {
    final overlay = Overlay.of(context).context.findRenderObject()! as RenderBox;
    chosen = await showMenu<_TileAction>(
      context: context,
      position: RelativeRect.fromRect(overlay.globalToLocal(at) & const Size(1, 1), Offset.zero & overlay.size),
      items: [
        for (final a in actions)
          PopupMenuItem(
            value: a,
            child: Row(children: [Icon(look(a).$1, size: 20), const SizedBox(width: 12), Text(look(a).$2)]),
          ),
      ],
    );
  }
  if (chosen == null || !context.mounted) return;
  final app = context.read<AppController>();
  switch (chosen) {
    case _TileAction.rename || _TileAction.look:
      await showCategorySheet(context, parent: app.tree.parentOf(p), editing: p);
    case _TileAction.move:
      await moveCategoryTo(context, p);
    case _TileAction.share:
      await _share(context, p);
    case _TileAction.export:
      await openExport(context, place: p, name: name);
    case _TileAction.details:
      await showCategoryDetails(context, p);
    case _TileAction.delete:
      await deleteCategory(context, p);
  }
}

Future<void> _share(BuildContext context, Place p) async {
  final account = context.read<AppController>().tree.account(p.accountId);
  if (account == null) return;
  if (p.isTop) return openSharing(context, account);
  await showDialog<void>(
    context: context,
    builder: (ctx) => AlertDialog(
      icon: const Icon(Icons.group_outlined),
      title: const Text('Shared with its top category'),
      content: Text(
        'A sub-category is shared through its top category, "${account.name}". '
        'Everyone who has "${account.name}" sees this one too.',
      ),
      actions: [
        TextButton(onPressed: () => Navigator.of(ctx).pop(), child: const Text('Close')),
        FilledButton(
          onPressed: () {
            Navigator.of(ctx).pop();
            openSharing(context, account);
          },
          child: Text('Sharing of "${account.name}"', overflow: TextOverflow.ellipsis),
        ),
      ],
    ),
  );
}

/// To the trash with everything under it, asking first when there is something under it. Undo brings all of it back.
/// A top category that holds notes is its owner's to delete, and they type its name to go on.
Future<void> deleteCategory(BuildContext context, Place p) async {
  final app = context.read<AppController>();
  final name = app.tree.name(p);
  final under = app.countUnder(p);
  final notes = await app.notesGoingWith(p);
  if (!context.mounted) return;
  final going = [if (under > 0) plural(under, 'sub-category', 'sub-categories'), if (notes > 0) plural(notes, 'note')];
  if (going.isNotEmpty) {
    final message =
        '${going.join(' and ')} go${going.length == 1 && (under + notes) == 1 ? 'es' : ''} to the trash with it. '
        'Everything in it can be restored from the trash for 30 days.';
    final ok = p.isTop && notes > 0
        ? await confirmByName(context, name: name, message: message)
        : await confirm(context, title: 'Delete "$name"?', message: message);
    if (!ok || !context.mounted) return;
  }
  final messenger = ScaffoldMessenger.of(context);
  await app.trash(p);
  messenger
    ..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(
        content: Text('"$name" is in the trash'),
        duration: const Duration(seconds: 6),
        action: SnackBarAction(label: 'Undo', onPressed: () => app.restore(p)),
      ),
    );
}
