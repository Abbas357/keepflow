import 'package:flutter/material.dart';

import '../../core/theme/app_theme.dart';
import '../../core/utils/formatters.dart';
import '../../core/utils/responsive.dart';
import '../debt/debt_widgets.dart' show DebtButton;
import 'due_widgets.dart';

typedef DuesAction = ({String label, String tip, IconData icon, Color color, VoidCallback onTap});

class DuesBar extends StatelessWidget {
  final bool canEdit;
  final DuesAction collect;
  final DuesAction add;
  final double expected;
  final double collected;
  final double outstanding;
  final double arrears;
  final (String, String, String, String) labels;

  final Widget? instead;
  final Widget? footer;

  /// The last total's colour when it is not money owed.
  final Color? lastColor;

  const DuesBar({
    super.key,
    required this.canEdit,
    required this.collect,
    required this.add,
    required this.expected,
    required this.collected,
    required this.outstanding,
    required this.arrears,
    this.labels = ('Expected', 'Collected', 'Outstanding', 'Arrears'),
    this.instead,
    this.footer,
    this.lastColor,
  });

  Widget _button(DuesAction a) => Expanded(
    child: Tooltip(
      message: a.tip,
      waitDuration: const Duration(milliseconds: 600),
      child: DebtButton(label: a.label, icon: a.icon, color: a.color, onTap: a.onTap),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final c = context.cash;
    final side = context.isPhone ? 12.0 : 20.0;

    return Material(
      color: scheme.surface,
      child: Container(
        decoration: BoxDecoration(border: Border(top: BorderSide(color: c.hairline))),
        child: SafeArea(
          top: false,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              MaxWidth(
                maxWidth: 940,
                child: Padding(
                  padding: EdgeInsets.fromLTRB(side, 12, side, 10),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (instead != null)
                        instead!
                      else if (canEdit)
                        Row(children: [_button(collect), const SizedBox(width: 10), _button(add)])
                      else
                        Container(
                          height: 48,
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            color: scheme.surfaceContainerHighest,
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(Icons.visibility_outlined, size: 18, color: c.muted),
                              const SizedBox(width: 8),
                              Text('View only: shared with you', style: TextStyle(color: c.muted)),
                            ],
                          ),
                        ),
                      const SizedBox(height: 10),
                      IntrinsicHeight(
                        child: Row(
                          children: [
                            _Total(labels.$1, Fmt.money(expected), scheme.onSurface),
                            VerticalDivider(width: 1, color: c.hairline),
                            _Total(labels.$2, Fmt.money(collected), c.inText),
                            VerticalDivider(width: 1, color: c.hairline),
                            _Total(labels.$3, Fmt.money(outstanding), outstanding >= 0.005 ? warnColor(context) : scheme.onSurface),
                            VerticalDivider(width: 1, color: c.hairline),
                            _Total(labels.$4, Fmt.money(arrears), lastColor ?? (arrears >= 0.005 ? c.outText : scheme.onSurface)),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              ?footer,
            ],
          ),
        ),
      ),
    );
  }
}

class _Total extends StatelessWidget {
  final String label;
  final String value;
  final Color color;

  const _Total(this.label, this.value, this.color);

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return Expanded(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
        child: Column(
          children: [
            Text(label, style: t.labelSmall, maxLines: 1, overflow: TextOverflow.ellipsis),
            const SizedBox(height: 4),
            FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(value, style: moneyStyle(t.titleMedium, color: color)),
            ),
          ],
        ),
      ),
    );
  }
}
