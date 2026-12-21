import 'package:flutter/widgets.dart';

class Breakpoints {
  Breakpoints._();

  static const double tablet = 760;

  /// From here an open note sits beside its list.
  static const double pane = 900;

  static const double desktop = 1080;

  static const double wide = 1400;
}

extension ResponsiveX on BuildContext {
  double get width => MediaQuery.sizeOf(this).width;
  bool get isPhone => width < Breakpoints.tablet;
  bool get isDesktop => width >= Breakpoints.desktop;
  bool get isWide => width >= Breakpoints.wide;
}

class MaxWidth extends StatelessWidget {
  final double maxWidth;
  final Widget child;

  const MaxWidth({super.key, this.maxWidth = 760, required this.child});

  @override
  Widget build(BuildContext context) {
    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: maxWidth),
        child: child,
      ),
    );
  }
}
