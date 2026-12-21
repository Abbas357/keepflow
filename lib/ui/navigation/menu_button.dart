import 'package:flutter/material.dart';

class SidebarIcon extends StatelessWidget {
  final double? size;
  final Color? color;

  const SidebarIcon({super.key, this.size, this.color});

  @override
  Widget build(BuildContext context) {
    final theme = IconTheme.of(context);
    final ink = color ?? theme.color ?? Theme.of(context).colorScheme.onSurface;
    return CustomPaint(
      size: Size.square(size ?? theme.size ?? 24),
      painter: _SidebarPainter(ink.withValues(alpha: ink.a * (theme.opacity ?? 1))),
    );
  }
}

class _SidebarPainter extends CustomPainter {
  final Color color;

  const _SidebarPainter(this.color);

  @override
  void paint(Canvas canvas, Size size) {
    // Drawn on a 24 by 24 grid, like the Material icons beside it.
    final u = size.shortestSide / 24;
    final pen = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.8 * u
      ..strokeCap = StrokeCap.round;
    canvas
      ..drawRRect(
        RRect.fromRectAndRadius(Rect.fromLTRB(3 * u, 4.5 * u, 21 * u, 19.5 * u), Radius.circular(4.5 * u)),
        pen,
      )
      ..drawLine(Offset(8 * u, 8.75 * u), Offset(8 * u, 15.25 * u), pen);
  }

  @override
  bool shouldRepaint(_SidebarPainter old) => old.color != color;
}

/// Stands at the left of a top bar, in a Scaffold that has the menu as its drawer.
class MenuButton extends StatelessWidget {
  const MenuButton({super.key});

  @override
  Widget build(BuildContext context) => IconButton(
    tooltip: 'Menu',
    icon: const SidebarIcon(),
    onPressed: () => Scaffold.of(context).openDrawer(),
  );
}
