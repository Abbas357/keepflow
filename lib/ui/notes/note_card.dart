import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../core/theme/app_theme.dart';
import '../../core/utils/formatters.dart';
import '../../core/utils/platform.dart';
import '../../core/utils/responsive.dart';
import '../../core/utils/text_direction.dart';
import '../../data/models/models.dart';
import '../../services/files.dart';
import '../../state/app_controller.dart';
import '../../state/marked_text.dart';
import '../../state/note_selection.dart';
import '../../state/search.dart';
import '../reminders/reminder_chip.dart';
import '../widgets/common.dart' show CardKeys, NewsDot;
import '../widgets/found_text.dart';
import 'marked_field.dart';
import 'note_actions.dart' show plural;

/// One note in a list: its title and first lines, in its colour.
class NoteCard extends StatefulWidget {
  final NoteItem item;
  final bool asList;
  final bool open;

  /// Where it lives, for lists that hold notes of many places.
  final String? path;

  /// The colour of the top category it lives in, beside [path]: `(null,)` for one with no colour.
  final (String?,)? top;

  /// Under the lines, as the trash's days left.
  final String? footer;
  final VoidCallback onOpen;
  final void Function(Offset? at)? onMenu;

  /// A tap on an item's box, without opening the note; null where a note cannot be changed, as in the trash.
  final ValueChanged<CardLine>? onTick;

  /// Marked where it is found, in search results.
  final SearchQuery query;

  /// Fewer lines, closer together.
  final bool compact;

  /// When it was last edited, at its foot.
  final bool showEdited;

  /// Chosen among many; null where notes are not chosen, as in search.
  final bool? selected;

  /// Some note is chosen, so a tap chooses rather than opens.
  final bool selecting;

  /// Chooses it or lets it go: a long press on a touch screen, Ctrl+click, or any tap while [selecting]. [range]
  /// for Shift+click.
  final void Function({bool range})? onSelect;

  /// A long press on a touch screen does not choose it: it is dragged, and chooses it when let go unmoved.
  final bool held;

  /// One place back or on in the order by hand, by the keyboard.
  final ValueChanged<int>? onStep;

  const NoteCard({
    super.key,
    required this.item,
    required this.onOpen,
    this.asList = false,
    this.open = false,
    this.path,
    this.top,
    this.footer,
    this.onMenu,
    this.onTick,
    this.query = SearchQuery.none,
    this.compact = false,
    this.showEdited = false,
    this.selected,
    this.selecting = false,
    this.onSelect,
    this.held = false,
    this.onStep,
  });

  static const gridHeight = 176.0;
  static const compactHeight = 124.0;

  static double heightOf(BuildContext context, {required bool compact}) =>
      (compact ? compactHeight : gridHeight) * context.textGrowth;

  @override
  State<NoteCard> createState() => _NoteCardState();
}

class _NoteCardState extends State<NoteCard> {
  bool _hovering = false;

  /// [child] under the note's cover, or beside it in a list.
  Widget _covered({
    required NoteFile? cover,
    required int pictures,
    required Color soft,
    required Color ink,
    required Widget child,
  }) {
    if (cover == null) return child;
    final picture = _Cover(file: cover, pictures: pictures, soft: soft, ink: ink);
    if (!widget.asList) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(height: widget.compact ? 50 : 84, child: picture),
          Expanded(child: child),
        ],
      );
    }
    final side = widget.compact ? 44.0 : 72.0;
    return Row(
      children: [
        Expanded(child: child),
        Padding(
          // Clear of the pin in the corner.
          padding: EdgeInsetsDirectional.only(end: widget.item.note.pinned ? 32 : 10, top: 8, bottom: 8),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(10),
            child: SizedBox.square(dimension: side, child: picture),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final note = widget.item.note;
    final t = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    final tone = context.tone;
    final swatch = note.color == null ? null : tone.swatch(note.color);
    final ink = swatch?.ink ?? scheme.onSurface;
    final soft = tone.soft(swatch);
    final fallback = Directionality.of(context);
    final all = widget.item.lines;
    final numbers = BlockKind.numbers([for (final l in all) (l.kind, l.indent)]);
    final compact = widget.compact;
    final lines = [
      for (final (k, l) in all.indexed)
        if (l.text.trim().isNotEmpty) (l, numbers[k]),
    ].take(widget.asList ? (compact ? 1 : 3) : (compact ? 4 : 8));
    final touch = context.isPhone || !isDesktopLike;
    final canTick =
        widget.onTick != null &&
        (context.select<AppController, bool>((a) => a.tree.account(note.accountId)?.canEdit ?? false));
    final item = widget.item;
    final cover = item.cover;
    final top = cover != null && !widget.asList;

    final content = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (note.title.trim().isNotEmpty)
          Padding(
            padding: EdgeInsets.only(right: note.pinned && !top ? 20 : 0, bottom: 6),
            child: Text.rich(
              foundSpan(tone, TextSpan(text: note.title), widget.query.ranges(note.title)),
              maxLines: compact ? 1 : 2,
              overflow: TextOverflow.ellipsis,
              textDirection: directionOf(note.title, fallback),
              style: t.titleSmall?.copyWith(color: ink, fontWeight: FontWeight.w600),
            ),
          ),
        for (final (l, n) in lines)
          if (l.isItem)
            _CardItem(
              line: l,
              ink: ink,
              box: swatch?.ink ?? scheme.primary,
              soft: soft,
              link: swatch?.ink ?? scheme.primary,
              oneLine: widget.asList,
              direction: directionOf(l.text, fallback),
              onTick: canTick ? () => widget.onTick!(l) : null,
              query: widget.query,
            )
          else
            _CardText(
              line: l,
              number: n,
              ink: ink,
              soft: soft,
              link: swatch?.ink ?? scheme.primary,
              oneLine: widget.asList,
              direction: directionOf(l.text, fallback),
              query: widget.query,
            ),
        if (note.private)
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Align(
              alignment: AlignmentDirectional.centerStart,
              child: Tooltip(
                message: 'Its words show after a check only',
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.lock_outline_rounded, size: 18, color: soft),
                    const SizedBox(width: 6),
                    Flexible(
                      child: Text('Private note', style: t.bodyMedium?.copyWith(color: soft)),
                    ),
                  ],
                ),
              ),
            ),
          )
        else if (note.title.trim().isEmpty && lines.isEmpty && item.pictures + item.attached == 0)
          Text(
            'Empty note',
            style: t.bodyMedium?.copyWith(color: soft, fontStyle: FontStyle.italic),
          ),
      ],
    );

    final app = context.read<AppController>();
    final editor = app.editorOf(note);
    final marked = widget.top != null && (widget.path?.isNotEmpty ?? false);
    final labels = [
      if (item.moving) 'Moving',
      if (widget.path case final p? when p.isNotEmpty) p,
      ?widget.footer,
      if (widget.showEdited) 'Edited ${Fmt.when(note.editedAt)}',
    ];
    final done = item.items > 0 ? '${item.ticked} of ${item.items}' : null;
    final clip = item.attached;
    final reminder = note.trashedAt == null ? item.reminder : null;
    final more = item.reminders - 1;
    final chip = reminder == null ? null : ReminderChip(reminder, more: more, ink: swatch?.ink);
    final selected = widget.selected ?? false;
    final select = widget.onSelect;
    void tap() {
      final keys = HardwareKeyboard.instance;
      if (select != null && keys.isShiftPressed) {
        select(range: true);
      } else if (select != null && (widget.selecting || keys.isControlPressed || keys.isMetaPressed)) {
        select();
      } else {
        widget.onOpen();
      }
    }

    final VoidCallback? longPress = !touch || widget.held
        ? null
        : select != null
        ? () {
            HapticFeedback.selectionClick();
            select();
          }
        : widget.onMenu == null
        ? null
        : () => widget.onMenu!(null);
    final card = Material(
      color: swatch?.fill ?? scheme.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(
          color: widget.open || selected ? scheme.primary : (swatch == null ? tone.hairline : Colors.transparent),
          width: widget.open || selected ? 2 : 1,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: tap,
        onLongPress: longPress,
        onSecondaryTapUp: widget.onMenu == null ? null : (d) => widget.onMenu!(d.globalPosition),
        child: _covered(
          cover: cover,
          pictures: item.pictures,
          soft: soft,
          ink: ink,
          child: Padding(
            padding: compact ? const EdgeInsets.fromLTRB(12, 9, 12, 9) : const EdgeInsets.fromLTRB(14, 12, 14, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (widget.asList)
                  content
                else
                  // Lines past the card's height are cut off by its edge.
                  Expanded(
                    child: ClipRect(
                      child: OverflowBox(alignment: Alignment.topLeft, maxHeight: double.infinity, child: content),
                    ),
                  ),
                // A line of its own where the foot already says something else.
                if (chip != null && (labels.isNotEmpty || done != null || clip > 0 || editor != null)) ...[
                  SizedBox(height: compact ? 5 : 7),
                  Align(alignment: AlignmentDirectional.centerStart, child: chip),
                ],
                if (labels.isNotEmpty || done != null || clip > 0 || chip != null || editor != null) ...[
                  SizedBox(height: compact ? 6 : 8),
                  Row(
                    children: [
                      if (editor != null) ...[_Initial(editor, ink: ink), const SizedBox(width: 8)],
                      if (done != null) ...[
                        Icon(
                          item.ticked == item.items ? Icons.task_alt_rounded : Icons.checklist_rounded,
                          size: 15,
                          color: soft,
                        ),
                        const SizedBox(width: 4),
                        Text(
                          done,
                          style: t.labelSmall?.copyWith(color: soft, fontWeight: FontWeight.w600),
                        ),
                        const SizedBox(width: 10),
                      ],
                      if (clip > 0) ...[
                        Icon(Icons.attach_file_rounded, size: 15, color: soft),
                        const SizedBox(width: 2),
                        Text(
                          '$clip',
                          style: t.labelSmall?.copyWith(color: soft, fontWeight: FontWeight.w600),
                        ),
                        const SizedBox(width: 10),
                      ],
                      if (marked) ...[
                        Icon(Icons.circle, size: 10, color: tone.swatch(widget.top!.$1).ink),
                        const SizedBox(width: 5),
                      ],
                      if (chip != null && labels.isEmpty && done == null && clip == 0 && editor == null)
                        Flexible(child: chip)
                      else
                        Expanded(
                          child: Text(
                            labels.join('  ·  '),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: t.labelSmall?.copyWith(color: soft),
                          ),
                        ),
                    ],
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );

    return Semantics(
      button: true,
      selected: widget.selected,
      label: [
        if (item.isNew) 'Changed by ${editor?.name ?? 'someone else'}',
        if (note.pinned) 'Pinned',
        if (note.private) 'Private',
        note.title.isEmpty ? 'Note' : note.title,
        if (done != null) '$done ticked',
        if (item.pictures > 0) plural(item.pictures, 'picture'),
        if (clip > 0) '${plural(clip, 'video or file', 'videos and files')} attached',
        if (reminder != null) ReminderChip.label(reminder, more: more),
        ...labels,
      ].join(', '),
      onLongPressHint: select != null ? 'Choose' : (widget.onMenu == null ? null : 'Options'),
      child: CardKeys(
        onMenu: widget.onMenu,
        onChoose: select == null ? null : () => select(),
        onStep: widget.onStep,
        child: MouseRegion(
          onEnter: (_) => setState(() => _hovering = true),
          onExit: (_) => setState(() => _hovering = false),
          // The card sizes the stack: the grid's fixed height, or its own lines in a list.
          child: Stack(
            fit: StackFit.passthrough,
            clipBehavior: Clip.none,
            children: [
              card,
              if (note.pinned)
                Positioned(
                  top: top ? 6 : 10,
                  right: top ? 6 : 10,
                  // On a cover it needs a ground of its own.
                  child: top
                      ? _OnCover(child: const Icon(Icons.push_pin_rounded, size: 14, color: Colors.white))
                      : Icon(Icons.push_pin_rounded, size: 16, color: soft),
                ),
              if (item.isNew && !(widget.selecting && widget.selected != null))
                const PositionedDirectional(top: -4, start: -4, child: NewsDot(size: 14)),
              if (selected || (widget.selecting && widget.selected != null))
                PositionedDirectional(top: -9, start: -9, child: _Chosen(selected: selected)),
              if (!touch && _hovering && widget.onMenu != null && !widget.selecting)
                Positioned(
                  bottom: 6,
                  right: 6,
                  child: Builder(
                    builder: (context) => IconButton(
                      tooltip: 'More',
                      visualDensity: VisualDensity.compact,
                      icon: Icon(Icons.more_horiz_rounded, size: 20, color: soft),
                      onPressed: () {
                        final box = context.findRenderObject()! as RenderBox;
                        widget.onMenu!(box.localToGlobal(box.size.bottomLeft(Offset.zero)));
                      },
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Who edited it last, in a category that more than one person has.
class _Initial extends StatelessWidget {
  final ({String name, String initial}) who;
  final Color ink;

  const _Initial(this.who, {required this.ink});

  @override
  Widget build(BuildContext context) => Tooltip(
    message: who.name == 'You' ? 'Edited by you' : 'Edited by ${who.name}',
    child: Container(
      width: 20,
      height: 20,
      alignment: Alignment.center,
      decoration: BoxDecoration(color: ink.withValues(alpha: 0.14), shape: BoxShape.circle),
      child: Text(
        who.initial,
        textScaler: TextScaler.noScaling,
        style: Theme.of(context).textTheme.labelSmall?.copyWith(color: ink, fontWeight: FontWeight.w700, height: 1),
      ),
    ),
  );
}

/// A small dark ground, so what is on a picture shows on any picture.
class _OnCover extends StatelessWidget {
  final Widget child;

  const _OnCover({required this.child});

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(color: Colors.black.withValues(alpha: 0.6), borderRadius: BorderRadius.circular(11)),
    child: Padding(padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 4), child: child),
  );
}

/// A note's first picture on its card, cropped to the place it has.
class _Cover extends StatelessWidget {
  final NoteFile file;
  final int pictures;
  final Color soft;
  final Color ink;

  const _Cover({required this.file, required this.pictures, required this.soft, required this.ink});

  @override
  Widget build(BuildContext context) {
    final files = context.read<Files?>();
    final empty = Center(child: Icon(Icons.image_outlined, size: 26, color: soft));
    return ColoredBox(
      color: ink.withValues(alpha: 0.07),
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (files == null)
            empty
          else
            ListenableBuilder(
              listenable: files,
              builder: (_, _) => files.isHere(file.id)
                  ? Image(
                      image: StoredPicture(files, file.id, small: true),
                      fit: BoxFit.cover,
                      excludeFromSemantics: true,
                      gaplessPlayback: true,
                      errorBuilder: (_, _, _) => empty,
                    )
                  : empty,
            ),
          if (pictures > 1)
            PositionedDirectional(
              bottom: 6,
              end: 6,
              child: _OnCover(
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.photo_library_outlined, size: 13, color: Colors.white),
                    const SizedBox(width: 4),
                    Text(
                      '$pictures',
                      style: Theme.of(context).textTheme.labelSmall
                          ?.copyWith(color: Colors.white, fontWeight: FontWeight.w600),
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// Cards in a grid, or one under another; pinned ones first under "Pinned" when [sections] is on.
class NoteCards extends StatelessWidget {
  final List<NoteItem> items;
  final bool asList;
  final bool sections;
  final String? openId;
  final String? Function(NoteItem item)? path;
  final String? Function(NoteItem item)? top;
  final String? Function(NoteItem item)? footer;
  final ValueChanged<NoteItem> onOpen;
  final void Function(NoteItem item, Offset? at)? onMenu;
  final void Function(NoteItem item, CardLine line)? onTick;
  final SearchQuery query;
  final bool compact;
  final bool showEdited;

  /// The notes chosen in this list, where notes can be chosen.
  final NoteSelection? selection;

  /// Which of them can be; null for all.
  final bool Function(NoteItem item)? canChoose;

  /// Dropped on [target], before it or after it: cards are dragged only where this is given (the order by hand).
  final void Function(NoteItem dragged, NoteItem target, bool after)? onReorder;

  const NoteCards({
    super.key,
    required this.items,
    required this.asList,
    required this.onOpen,
    this.sections = false,
    this.openId,
    this.path,
    this.top,
    this.footer,
    this.onMenu,
    this.onTick,
    this.query = SearchQuery.none,
    this.compact = false,
    this.showEdited = false,
    this.selection,
    this.canChoose,
    this.onReorder,
  });

  @override
  Widget build(BuildContext context) {
    final pinned = sections
        ? [
            for (final i in items)
              if (i.note.pinned) i,
          ]
        : const <NoteItem>[];
    final others = sections
        ? [
            for (final i in items)
              if (!i.note.pinned) i,
          ]
        : items;
    final t = Theme.of(context).textTheme;
    Widget heading(String text) => Padding(
      padding: const EdgeInsets.fromLTRB(4, 16, 4, 8),
      child: Text(text, style: t.titleSmall?.copyWith(color: context.tone.muted)),
    );
    Widget cards() => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (pinned.isNotEmpty) ...[heading('Pinned'), _group(context, pinned)],
        if (pinned.isNotEmpty && others.isNotEmpty) heading('Others'),
        if (others.isNotEmpty) _group(context, others),
      ],
    );
    final s = selection;
    return s == null ? cards() : ListenableBuilder(listenable: s, builder: (_, _) => cards());
  }

  /// More than a screen holds. The other cards of a page come in the frames after the first, into room already kept
  /// for them: a hundred at once kept a slow phone waiting for all of them.
  static const _atOnce = 20;

  Widget _group(BuildContext context, List<NoteItem> group) {
    final s = selection;
    final selecting = s?.isNotEmpty ?? false;
    final touch = context.isPhone || !isDesktopLike;
    final reorder = selecting ? null : onReorder;
    bool can(NoteItem i) => s != null && (canChoose?.call(i) ?? true);
    final page = [
      for (final i in items)
        if (can(i)) (i.note.id, i.note.pinned),
    ];
    void choose(NoteItem i, {bool range = false}) {
      if (range) {
        s!.range(page, i.note.id);
      } else {
        s!.toggle(i.note.id, pinned: i.note.pinned);
      }
    }

    NoteCard card(NoteItem i) => NoteCard(
      key: ValueKey(i.note.id),
      item: i,
      asList: asList,
      open: i.note.id == openId,
      path: path?.call(i),
      top: top == null ? null : (top!(i),),
      footer: footer?.call(i),
      compact: compact,
      showEdited: showEdited,
      selected: can(i) ? s!.contains(i.note.id) : null,
      selecting: selecting,
      onSelect: !can(i) ? null : ({bool range = false}) => choose(i, range: range),
      held: reorder != null && touch,
      onStep: reorder == null
          ? null
          : (by) {
              final to = group.indexOf(i) + by;
              if (to >= 0 && to < group.length) reorder(i, group[to], by > 0);
            },
      onOpen: () => onOpen(i),
      onMenu: onMenu == null ? null : (at) => onMenu!(i, at),
      onTick: onTick == null ? null : (l) => onTick!(i, l),
      query: query,
    );
    Widget cell(NoteItem i, double width, double? height) {
      final c = card(i);
      if (onReorder == null) return c;
      // Kept while choosing, only still: a card given another parent would lose the keyboard's focus.
      return _DragCard(
        key: ValueKey(('drag', i.note.id)),
        still: reorder == null,
        item: i,
        width: width,
        height: height,
        across: !asList,
        touch: touch,
        onDrop: (dragged, after) => onReorder!(dragged, i, after),
        onHeld: s == null ? null : () => choose(i),
        child: c,
      );
    }

    final gap = compact ? 8.0 : 10.0;
    if (asList) {
      return LayoutBuilder(
        builder: (context, box) => Column(
          children: [
            for (final i in group)
              Padding(
                key: ValueKey(i.note.id),
                padding: EdgeInsets.only(bottom: gap),
                child: cell(i, box.maxWidth, null),
              ),
          ],
        ),
      );
    }
    final height = NoteCard.heightOf(context, compact: compact);
    return LayoutBuilder(
      builder: (context, box) {
        final growth = context.textGrowth;
        final fit = ((box.maxWidth + gap) / ((compact ? 210 : 250) * growth)).floor();
        final columns = context.isPhone && growth < 1.4 ? 2 : math.max(growth < 1.4 ? 2 : 1, fit);
        final width = (box.maxWidth - gap * (columns - 1)) / columns;
        return Wrap(
          spacing: gap,
          runSpacing: gap,
          children: [
            for (final (k, i) in group.indexed)
              SizedBox(
                key: ValueKey(i.note.id),
                width: width,
                height: height,
                child: _Later(k ~/ _atOnce, child: () => cell(i, width, height)),
              ),
          ],
        );
      },
    );
  }
}

/// Empty for its first [frames] frames, and there from then on.
class _Later extends StatefulWidget {
  final int frames;
  final Widget Function() child;

  const _Later(this.frames, {required this.child});

  @override
  State<_Later> createState() => _LaterState();
}

class _LaterState extends State<_Later> {
  late int _left = widget.frames;

  @override
  void initState() {
    super.initState();
    if (_left > 0) _next();
  }

  void _next() => WidgetsBinding.instance
    ..addPostFrameCallback((_) {
      if (!mounted) return;
      if (_left == 1) {
        setState(() => _left = 0);
      } else {
        _left--;
        _next();
      }
    })
    ..scheduleFrame();

  @override
  Widget build(BuildContext context) => _left > 0 ? const SizedBox.shrink() : widget.child();
}

/// A card that can be dragged among the others of its group (pinned or not) and dropped before or after one.
class _DragCard extends StatefulWidget {
  final NoteItem item;
  final double width;
  final double? height;

  /// Side by side, in a grid: before and after are left and right; one under another, above and below.
  final bool across;
  final bool touch;

  /// Not dragged now.
  final bool still;
  final void Function(NoteItem dragged, bool after) onDrop;

  /// Held on a touch screen and let go without moving.
  final VoidCallback? onHeld;
  final Widget child;

  const _DragCard({
    super.key,
    required this.item,
    required this.width,
    required this.height,
    required this.across,
    required this.touch,
    required this.still,
    required this.onDrop,
    required this.onHeld,
    required this.child,
  });

  @override
  State<_DragCard> createState() => _DragCardState();
}

class _DragCardState extends State<_DragCard> {
  bool? _after;
  double _moved = 0;

  bool _isAfter(Offset feedbackTopLeft) {
    final box = context.findRenderObject()! as RenderBox;
    final middle = box.localToGlobal(box.size.center(Offset.zero));
    final size = Size(widget.width, widget.height ?? box.size.height);
    final centre = feedbackTopLeft + size.center(Offset.zero);
    return widget.across ? centre.dx > middle.dx : centre.dy > middle.dy;
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final note = widget.item.note;
    final feedback = Material(
      type: MaterialType.transparency,
      child: Opacity(
        opacity: 0.92,
        child: Container(
          width: widget.width,
          height: widget.height,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(16),
            boxShadow: [
              BoxShadow(color: Colors.black.withValues(alpha: 0.22), blurRadius: 14, offset: const Offset(0, 6)),
            ],
          ),
          child: IgnorePointer(child: widget.child),
        ),
      ),
    );
    final ghost = Opacity(opacity: 0.3, child: widget.child);
    // On a computer a mouse drags at once; a finger or a pen there (a tablet's browser) holds first, so a swipe
    // still scrolls.
    final Widget dragged = _HeldDrag<NoteItem>(
      mouseToo: widget.touch,
      maxSimultaneousDrags: widget.still ? 0 : null,
      data: widget.item,
      feedback: feedback,
      childWhenDragging: ghost,
      onDragStarted: () {
        _moved = 0;
        HapticFeedback.selectionClick();
      },
      onDragUpdate: (d) => _moved += d.delta.distance,
      onDraggableCanceled: (_, _) {
        if (_moved < 8) widget.onHeld?.call();
      },
      child: widget.touch
          ? widget.child
          : _MouseDrag<NoteItem>(
              maxSimultaneousDrags: widget.still ? 0 : null,
              data: widget.item,
              feedback: feedback,
              childWhenDragging: ghost,
              child: widget.child,
            ),
    );
    return DragTarget<NoteItem>(
      onWillAcceptWithDetails: (d) => d.data.note.id != note.id && d.data.note.pinned == note.pinned,
      onMove: (d) {
        final after = _isAfter(d.offset);
        if (after != _after) setState(() => _after = after);
      },
      onLeave: (_) => setState(() => _after = null),
      onAcceptWithDetails: (d) {
        final after = _isAfter(d.offset);
        setState(() => _after = null);
        widget.onDrop(d.data, after);
      },
      builder: (_, _, _) {
        final after = _after;
        final mark = Container(
          decoration: BoxDecoration(color: scheme.primary, borderRadius: BorderRadius.circular(2)),
        );
        return Stack(
          clipBehavior: Clip.none,
          children: [
            dragged,
            if (after != null)
              widget.across
                  ? PositionedDirectional(
                      top: 6,
                      bottom: 6,
                      start: after ? null : -6.5,
                      end: after ? -6.5 : null,
                      child: SizedBox(width: 3, child: mark),
                    )
                  : Positioned(
                      left: 6,
                      right: 6,
                      top: after ? null : -6.5,
                      bottom: after ? -6.5 : null,
                      child: SizedBox(height: 3, child: mark),
                    ),
          ],
        );
      },
    );
  }
}

/// A drag that starts after a hold; with [mouseToo] false, not for a mouse.
class _HeldDrag<T extends Object> extends LongPressDraggable<T> {
  final bool mouseToo;

  const _HeldDrag({
    required this.mouseToo,
    super.maxSimultaneousDrags,
    super.data,
    required super.feedback,
    super.childWhenDragging,
    super.onDragStarted,
    super.onDragUpdate,
    super.onDraggableCanceled,
    required super.child,
  }) : super(hapticFeedbackOnStart: false);

  @override
  DelayedMultiDragGestureRecognizer createRecognizer(GestureMultiDragStartCallback onStart) =>
      DelayedMultiDragGestureRecognizer(
        delay: delay,
        supportedDevices: mouseToo
            ? null
            : {
                for (final k in PointerDeviceKind.values)
                  if (k != PointerDeviceKind.mouse) k,
              },
      )..onStart = onStart;
}

/// A drag that starts at once, for a mouse only.
class _MouseDrag<T extends Object> extends Draggable<T> {
  const _MouseDrag({
    super.maxSimultaneousDrags,
    super.data,
    required super.feedback,
    super.childWhenDragging,
    required super.child,
  });

  @override
  MultiDragGestureRecognizer createRecognizer(GestureMultiDragStartCallback onStart) =>
      ImmediateMultiDragGestureRecognizer(supportedDevices: const {PointerDeviceKind.mouse})..onStart = onStart;
}

/// The mark of a chosen card, and the empty ring of one that can be chosen.
class _Chosen extends StatelessWidget {
  final bool selected;

  const _Chosen({required this.selected});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      width: 22,
      height: 22,
      decoration: BoxDecoration(
        color: selected ? scheme.primary : scheme.surface,
        shape: BoxShape.circle,
        border: Border.all(color: selected ? scheme.surface : context.tone.muted, width: 2),
      ),
      child: selected ? Icon(Icons.check_rounded, size: 15, color: scheme.onPrimary) : null,
    );
  }
}

/// Back, page numbers, Next, and where the person is: "101 to 200 of 340". Nothing for one page.
class Pager extends StatelessWidget {
  final NotePage page;
  final ValueChanged<int> onPage;

  const Pager({super.key, required this.page, required this.onPage});

  /// The first, the last and those around [at], with null where some are left out.
  static List<int?> shown(int at, int last) {
    final keep = {1, last, for (var n = at - 1; n <= at + 1; n++) n}.where((n) => n >= 1 && n <= last).toList()..sort();
    final out = <int?>[];
    for (final n in keep) {
      if (out.isNotEmpty && n - out.last! > 1) out.add(null);
      out.add(n);
    }
    return out;
  }

  @override
  Widget build(BuildContext context) {
    if (page.pages <= 1) return const SizedBox.shrink();
    final t = Theme.of(context).textTheme;
    final at = page.page;
    return Padding(
      padding: const EdgeInsets.only(top: 20),
      child: Column(
        children: [
          Wrap(
            alignment: WrapAlignment.center,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 4,
            runSpacing: 4,
            children: [
              TextButton.icon(
                onPressed: at > 1 ? () => onPage(at - 1) : null,
                icon: const Icon(Icons.chevron_left_rounded),
                label: const Text('Back'),
              ),
              for (final n in shown(at, page.pages))
                if (n == null)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    child: Text('…', style: t.bodyMedium?.copyWith(color: context.tone.muted)),
                  )
                else if (n == at)
                  FilledButton.tonal(
                    onPressed: null,
                    style: FilledButton.styleFrom(minimumSize: const Size(40, 40), padding: EdgeInsets.zero),
                    child: Text('$n', semanticsLabel: 'Page $n, this one'),
                  )
                else
                  TextButton(
                    onPressed: () => onPage(n),
                    style: TextButton.styleFrom(minimumSize: const Size(40, 40), padding: EdgeInsets.zero),
                    child: Text('$n', semanticsLabel: 'Page $n'),
                  ),
              TextButton.icon(
                onPressed: at < page.pages ? () => onPage(at + 1) : null,
                iconAlignment: IconAlignment.end,
                icon: const Icon(Icons.chevron_right_rounded),
                label: const Text('Next'),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            '${page.first} to ${page.last} of ${page.total}',
            style: t.labelMedium?.copyWith(color: context.tone.muted),
          ),
        ],
      ),
    );
  }
}

/// A page of notes read from the database, read again when anything is written. The last page read stays
/// on screen meanwhile, so nothing flickers.
class PagedNotes extends StatefulWidget {
  /// Changes when what is listed changes: another place, page or search.
  final Object what;

  /// What is listed without its order or filter: while it stays the same, the last page stays on screen.
  final Object? list;
  final Future<NotePage> Function() read;
  final Widget Function(BuildContext context, NotePage page) builder;

  const PagedNotes({super.key, required this.what, this.list, required this.read, required this.builder});

  @override
  State<PagedNotes> createState() => _PagedNotesState();
}

class _PagedNotesState extends State<PagedNotes> {
  NotePage? _page;
  bool _failed = false;
  Object? _readFor;
  Object? _listFor;
  int _asked = 0;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _read();
  }

  @override
  void didUpdateWidget(PagedNotes old) {
    super.didUpdateWidget(old);
    _read();
  }

  void _read() {
    final key = (widget.what, context.read<AppController>().revision);
    if (key == _readFor) return;
    final list = widget.list ?? widget.what;
    if (_readFor != null && _listFor != list) _page = null;
    _readFor = key;
    _listFor = list;
    final asked = ++_asked;
    widget.read().then(
      (p) {
        if (!mounted || asked != _asked) return;
        setState(() {
          _page = p;
          _failed = false;
        });
      },
      onError: (Object e) {
        debugPrint('KeepFlow: notes could not be read (${e.runtimeType})');
        if (mounted && asked == _asked) setState(() => _failed = true);
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    context.select<AppController, int>((a) => a.revision);
    _read();
    final page = _page;
    if (page == null) {
      if (!_failed) return const SizedBox(height: 120);
      return Padding(
        padding: const EdgeInsets.all(24),
        child: Text(
          'These notes could not be read. Try again in a moment.',
          textAlign: TextAlign.center,
          style: TextStyle(color: context.tone.muted),
        ),
      );
    }
    return widget.builder(context, page);
  }
}

/// A line of a card that is not an item, its formatting in small: a heading a little heavier, a bullet or a
/// number before a list line, and the marks in its words.
class _CardText extends StatelessWidget {
  final CardLine line;
  final int number;
  final SearchQuery query;
  final Color ink;
  final Color soft;
  final Color link;
  final bool oneLine;
  final TextDirection direction;

  const _CardText({
    required this.line,
    required this.number,
    required this.query,
    required this.ink,
    required this.soft,
    required this.link,
    required this.oneLine,
    required this.direction,
  });

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final base = t.bodyMedium?.copyWith(color: ink, height: 1.35);
    final style = switch (line.kind) {
      BlockKind.h1 => base?.copyWith(fontSize: 15.5, fontWeight: FontWeight.w700),
      BlockKind.h2 => base?.copyWith(fontWeight: FontWeight.w700),
      _ => base,
    };
    final words = Text.rich(
      foundSpan(
        context.tone,
        markedSpan(MarkedText.parse(line.text, line.marks), style, link: link),
        query.ranges(line.text),
      ),
      maxLines: oneLine ? 1 : 2,
      overflow: TextOverflow.ellipsis,
      textDirection: direction,
    );
    final mark = switch (line.kind) {
      BlockKind.bullet => '•',
      BlockKind.number => '$number.',
      _ => null,
    };
    if (mark == null) return words;
    return Padding(
      padding: EdgeInsetsDirectional.only(start: 14.0 * line.indent.clamp(0, BlockKind.maxIndent), bottom: 1),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ConstrainedBox(
            constraints: const BoxConstraints(minWidth: 18),
            child: Padding(
              padding: const EdgeInsetsDirectional.only(end: 6),
              child: Text(
                mark,
                textAlign: TextAlign.end,
                style: style?.copyWith(color: soft),
              ),
            ),
          ),
          Expanded(child: words),
        ],
      ),
    );
  }
}

/// An item on a card: its box, which ticks it without opening the note, and its words.
class _CardItem extends StatelessWidget {
  final CardLine line;
  final Color ink;
  final Color box;
  final Color soft;
  final Color link;
  final bool oneLine;
  final TextDirection direction;
  final VoidCallback? onTick;
  final SearchQuery query;

  const _CardItem({
    required this.line,
    required this.ink,
    required this.box,
    required this.soft,
    required this.link,
    required this.oneLine,
    required this.direction,
    required this.onTick,
    required this.query,
  });

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return Padding(
      padding: EdgeInsetsDirectional.only(start: 14.0 * line.indent.clamp(0, BlockKind.maxIndent), bottom: 1),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 24,
            height: 22,
            child: Checkbox(
              value: line.checked,
              onChanged: onTick == null ? null : (_) => onTick!(),
              visualDensity: const VisualDensity(
                horizontal: VisualDensity.minimumDensity,
                vertical: VisualDensity.minimumDensity,
              ),
              materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
              activeColor: box,
              side: BorderSide(color: soft, width: 1.6),
              semanticLabel: 'Tick',
            ),
          ),
          const SizedBox(width: 4),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.only(top: 1),
              child: Text.rich(
                foundSpan(
                  context.tone,
                  markedSpan(
                    MarkedText.parse(line.text, line.marks),
                    t.bodyMedium?.copyWith(
                      color: line.checked ? soft : ink,
                      height: 1.35,
                      decoration: line.checked ? TextDecoration.lineThrough : null,
                      decorationColor: soft,
                    ),
                    link: link,
                  ),
                  query.ranges(line.text),
                ),
                maxLines: oneLine ? 1 : 2,
                overflow: TextOverflow.ellipsis,
                textDirection: direction,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
