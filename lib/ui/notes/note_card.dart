import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/theme/app_theme.dart';
import '../../core/utils/platform.dart';
import '../../core/utils/responsive.dart';
import '../../core/utils/text_direction.dart';
import '../../data/models/models.dart';
import '../../state/app_controller.dart';
import '../../state/search.dart';
import '../widgets/marked_text.dart';

/// One note in a list: its title and first lines, in its colour.
class NoteCard extends StatefulWidget {
  final NoteItem item;
  final bool asList;
  final bool open;

  /// Where it lives, for lists that hold notes of many places.
  final String? path;

  /// Under the lines, as the trash's days left.
  final String? footer;
  final VoidCallback onOpen;
  final void Function(Offset? at)? onMenu;

  /// A tap on an item's box, without opening the note; null where a note cannot be changed, as in the trash.
  final ValueChanged<CardLine>? onTick;

  /// Marked where it is found, in search results.
  final SearchQuery query;

  const NoteCard({
    super.key,
    required this.item,
    required this.onOpen,
    this.asList = false,
    this.open = false,
    this.path,
    this.footer,
    this.onMenu,
    this.onTick,
    this.query = SearchQuery.none,
  });

  static const gridHeight = 176.0;

  @override
  State<NoteCard> createState() => _NoteCardState();
}

class _NoteCardState extends State<NoteCard> {
  bool _hovering = false;

  @override
  Widget build(BuildContext context) {
    final note = widget.item.note;
    final t = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    final tone = context.tone;
    final swatch = note.color == null ? null : tone.swatch(note.color);
    final ink = swatch?.ink ?? scheme.onSurface;
    final soft = swatch == null ? tone.muted : swatch.ink.withValues(alpha: 0.8);
    final fallback = Directionality.of(context);
    final lines = [
      for (final l in widget.item.lines)
        if (l.text.trim().isNotEmpty) l,
    ].take(widget.asList ? 3 : 8);
    final touch = context.isPhone || !isDesktopLike;
    final canTick =
        widget.onTick != null &&
        (context.select<AppController, bool>((a) => a.tree.account(note.accountId)?.canEdit ?? false));
    final item = widget.item;

    final content = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (note.title.trim().isNotEmpty)
          Padding(
            padding: EdgeInsets.only(right: note.pinned ? 20 : 0, bottom: 6),
            child: Text.rich(
              markedSpan(tone, note.title, widget.query.ranges(note.title)),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              textDirection: directionOf(note.title, fallback),
              style: t.titleSmall?.copyWith(color: ink, fontWeight: FontWeight.w600),
            ),
          ),
        for (final l in lines)
          if (l.isItem)
            _CardItem(
              line: l,
              ink: ink,
              box: swatch?.ink ?? scheme.primary,
              soft: soft,
              oneLine: widget.asList,
              direction: directionOf(l.text, fallback),
              onTick: canTick ? () => widget.onTick!(l) : null,
              query: widget.query,
            )
          else
            Text.rich(
              markedSpan(tone, l.text, widget.query.ranges(l.text)),
              maxLines: widget.asList ? 1 : 2,
              overflow: TextOverflow.ellipsis,
              textDirection: directionOf(l.text, fallback),
              style: t.bodyMedium?.copyWith(color: ink, height: 1.35),
            ),
        if (note.title.trim().isEmpty && lines.isEmpty)
          Text(
            'Empty note',
            style: t.bodyMedium?.copyWith(color: soft, fontStyle: FontStyle.italic),
          ),
      ],
    );

    final labels = [if (widget.path case final p? when p.isNotEmpty) p, ?widget.footer];
    final done = item.items > 0 ? '${item.ticked} of ${item.items}' : null;
    final card = Material(
      color: swatch?.fill ?? scheme.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(
          color: widget.open ? scheme.primary : (swatch == null ? tone.hairline : Colors.transparent),
          width: widget.open ? 2 : 1,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: widget.onOpen,
        onLongPress: touch && widget.onMenu != null ? () => widget.onMenu!(null) : null,
        onSecondaryTapUp: widget.onMenu == null ? null : (d) => widget.onMenu!(d.globalPosition),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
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
              if (labels.isNotEmpty || done != null) ...[
                const SizedBox(height: 8),
                Row(
                  children: [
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
                      if (labels.isNotEmpty) const SizedBox(width: 10),
                    ],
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
    );

    return Semantics(
      button: true,
      label: [
        if (note.pinned) 'Pinned',
        note.title.isEmpty ? 'Note' : note.title,
        if (done != null) '$done ticked',
        ...labels,
      ].join(', '),
      onLongPressHint: widget.onMenu == null ? null : 'Options',
      child: MouseRegion(
        onEnter: (_) => setState(() => _hovering = true),
        onExit: (_) => setState(() => _hovering = false),
        // The card sizes the stack: the grid's fixed height, or its own lines in a list.
        child: Stack(
          fit: StackFit.passthrough,
          children: [
            card,
            if (note.pinned) Positioned(top: 10, right: 10, child: Icon(Icons.push_pin_rounded, size: 16, color: soft)),
            if (!touch && _hovering && widget.onMenu != null)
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
  final String? Function(NoteItem item)? footer;
  final ValueChanged<NoteItem> onOpen;
  final void Function(NoteItem item, Offset? at)? onMenu;
  final void Function(NoteItem item, CardLine line)? onTick;
  final SearchQuery query;

  const NoteCards({
    super.key,
    required this.items,
    required this.asList,
    required this.onOpen,
    this.sections = false,
    this.openId,
    this.path,
    this.footer,
    this.onMenu,
    this.onTick,
    this.query = SearchQuery.none,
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
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (pinned.isNotEmpty) ...[heading('Pinned'), _group(pinned)],
        if (pinned.isNotEmpty && others.isNotEmpty) heading('Others'),
        if (others.isNotEmpty) _group(others),
      ],
    );
  }

  Widget _group(List<NoteItem> group) {
    NoteCard card(NoteItem i) => NoteCard(
      key: ValueKey(i.note.id),
      item: i,
      asList: asList,
      open: i.note.id == openId,
      path: path?.call(i),
      footer: footer?.call(i),
      onOpen: () => onOpen(i),
      onMenu: onMenu == null ? null : (at) => onMenu!(i, at),
      onTick: onTick == null ? null : (l) => onTick!(i, l),
      query: query,
    );
    if (asList) {
      return Column(
        children: [for (final i in group) Padding(padding: const EdgeInsets.only(bottom: 10), child: card(i))],
      );
    }
    return LayoutBuilder(
      builder: (context, box) {
        const gap = 10.0;
        final columns = context.isPhone ? 2 : math.max(2, ((box.maxWidth + gap) / 250).floor());
        final width = (box.maxWidth - gap * (columns - 1)) / columns;
        return Wrap(
          spacing: gap,
          runSpacing: gap,
          children: [for (final i in group) SizedBox(width: width, height: NoteCard.gridHeight, child: card(i))],
        );
      },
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
/// on screen meanwhile, so nothing flickers; with [keep] also while another search is read.
class PagedNotes extends StatefulWidget {
  /// Changes when what is listed changes: another place, page or search.
  final Object what;
  final Future<NotePage> Function() read;
  final Widget Function(BuildContext context, NotePage page) builder;
  final bool keep;

  const PagedNotes({super.key, required this.what, required this.read, required this.builder, this.keep = false});

  @override
  State<PagedNotes> createState() => _PagedNotesState();
}

class _PagedNotesState extends State<PagedNotes> {
  NotePage? _page;
  bool _failed = false;
  Object? _readFor;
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
    if (!widget.keep && _readFor is (Object, int) && (_readFor! as (Object, int)).$1 != widget.what) _page = null;
    _readFor = key;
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

/// An item on a card: its box, which ticks it without opening the note, and its words.
class _CardItem extends StatelessWidget {
  final CardLine line;
  final Color ink;
  final Color box;
  final Color soft;
  final bool oneLine;
  final TextDirection direction;
  final VoidCallback? onTick;
  final SearchQuery query;

  const _CardItem({
    required this.line,
    required this.ink,
    required this.box,
    required this.soft,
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
                markedSpan(context.tone, line.text, query.ranges(line.text)),
                maxLines: oneLine ? 1 : 2,
                overflow: TextOverflow.ellipsis,
                textDirection: direction,
                style: t.bodyMedium?.copyWith(
                  color: line.checked ? ink.withValues(alpha: 0.55) : ink,
                  height: 1.35,
                  decoration: line.checked ? TextDecoration.lineThrough : null,
                  decorationColor: ink.withValues(alpha: 0.55),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
