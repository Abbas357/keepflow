import 'package:flutter/material.dart';

/// What `ListView(children: [...head, ...rows, ...tail])` draws, with each row built only as it scrolls into view.
class LazyList extends StatelessWidget {
  final EdgeInsetsGeometry? padding;
  final List<Widget> head;
  final int count;
  final IndexedWidgetBuilder row;
  final List<Widget> tail;

  const LazyList({
    super.key,
    this.padding,
    this.head = const [],
    required this.count,
    required this.row,
    this.tail = const [],
  });

  @override
  Widget build(BuildContext context) {
    // One child for all of the head: many small ones would make the list guess its length too short, and a fast scroll stop early.
    Widget block(List<Widget> children) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children);
    final before = head.isEmpty ? 0 : 1;
    final after = tail.isEmpty ? 0 : 1;
    return ListView.builder(
      padding: padding,
      itemCount: before + count + after,
      itemBuilder: (context, i) {
        if (i < before) return block(head);
        return i - before < count ? row(context, i - before) : block(tail);
      },
    );
  }
}

/// One row of a card whose rows are built one by one. Together they draw what `Card(clipBehavior: Clip.antiAlias, child: Column(children: rows))` draws.
class CardRow extends StatelessWidget {
  final int index;
  final int count;

  /// Drawn above every row but the first.
  final Widget? divider;

  /// Inside the card's edge: the sides on every row, the top on the first and the bottom on the last.
  final EdgeInsets padding;
  final Widget child;

  const CardRow({
    super.key,
    required this.index,
    required this.count,
    this.divider,
    this.padding = EdgeInsets.zero,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    final card = CardTheme.of(context);
    final shape = card.shape ?? const RoundedRectangleBorder(borderRadius: BorderRadius.all(Radius.circular(12)));
    final color = card.color ?? Theme.of(context).colorScheme.surfaceContainerLow;
    final direction = Directionality.of(context);
    final first = index == 0;
    final last = index == count - 1;
    // Just under half a screen pixel: a pixel that two rows share is filled by the upper row and edged by the lower one.
    final nudge = 0.49 / MediaQuery.devicePixelRatioOf(context);

    final body = CustomPaint(
      foregroundPainter: _CardPart(shape, null, first, last, direction, -nudge),
      child: Material(
        type: MaterialType.transparency,
        child: Padding(
          padding: EdgeInsets.fromLTRB(padding.left, first ? padding.top : 0, padding.right, last ? padding.bottom : 0),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [if (!first && divider != null) divider!, child],
          ),
        ),
      ),
    );
    return CustomPaint(
      painter: _CardPart(shape, color, first, last, direction, nudge),
      child: ClipPath(clipper: _CardClip(shape, first, last, direction), child: body),
    );
  }
}

/// The whole card as far as one row can tell: its own edges where the card ends, far away where it goes on.
Rect _card(Size size, bool first, bool last) =>
    Rect.fromLTRB(0, first ? 0 : -100, size.width, last ? size.height : size.height + 100);

class _CardPart extends CustomPainter {
  final ShapeBorder shape;

  /// The card's fill, or null for its border.
  final Color? fill;
  final bool first;
  final bool last;
  final TextDirection direction;
  final double nudge;

  const _CardPart(this.shape, this.fill, this.first, this.last, this.direction, this.nudge);

  @override
  void paint(Canvas canvas, Size size) {
    final card = _card(size, first, last);
    canvas.save();
    // Cut only where the next row takes over, so the card's own edges keep their smooth pixels.
    canvas.clipRect(
      Rect.fromLTRB(-1, first ? -1 : nudge, size.width + 1, last ? size.height + 1 : size.height + nudge),
      doAntiAlias: false,
    );
    if (fill != null) {
      canvas.drawPath(shape.getOuterPath(card, textDirection: direction), Paint()..color = fill!);
    } else {
      shape.paint(canvas, card, textDirection: direction);
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_CardPart old) =>
      old.shape != shape ||
      old.fill != fill ||
      old.first != first ||
      old.last != last ||
      old.direction != direction ||
      old.nudge != nudge;
}

class _CardClip extends CustomClipper<Path> {
  final ShapeBorder shape;
  final bool first;
  final bool last;
  final TextDirection direction;

  const _CardClip(this.shape, this.first, this.last, this.direction);

  @override
  Path getClip(Size size) => shape.getOuterPath(_card(size, first, last), textDirection: direction);

  @override
  bool shouldReclip(_CardClip old) =>
      old.shape != shape || old.first != first || old.last != last || old.direction != direction;
}
