import 'package:flutter/material.dart';

import '../../core/theme/app_theme.dart';
import '../../core/utils/formatters.dart';
import '../../state/project_controller.dart';
import '../shop/shop_widgets.dart' show moneyStyle, warnColor;

const receiveIcon = Icons.south_west_rounded;
const costIcon = Icons.north_east_rounded;
const priceIcon = Icons.handshake_outlined;

/// Says so when the project was finished in the meantime (on another device, say) rather than failing.
Future<void> guardFinished(BuildContext context, Future<void> Function() write) async {
  final messenger = ScaffoldMessenger.of(context);
  try {
    await write();
  } on ProjectFinished catch (e) {
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text('$e')));
  }
}

({Color receive, Color cost}) projectColors(BuildContext context) =>
    (receive: context.cash.inButton, cost: context.cash.outButton);

class BudgetBar extends StatelessWidget {
  final HeadingState heading;
  final bool selected;
  final VoidCallback? onTap;

  const BudgetBar(this.heading, {super.key, this.selected = false, this.onTap});

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final c = context.cash;
    final h = heading;
    final scheme = Theme.of(context).colorScheme;
    final fill = h.used >= 0.9 && !h.over ? warnColor(context) : scheme.primary;
    final (status, statusColor) = !h.budgeted
        ? (h.spent >= 0.005 ? 'No budget set' : 'Nothing planned', c.muted)
        : h.over
        ? ('Over by ${Fmt.money(h.overBy)}', c.outText)
        : ('${Fmt.money(h.left)} left', h.used >= 0.9 ? warnColor(context) : c.muted);

    return Material(
      color: selected ? scheme.primary.withValues(alpha: 0.08) : Colors.transparent,
      borderRadius: BorderRadius.circular(10),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(10),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  if (h.over) ...[Icon(Icons.warning_amber_rounded, size: 17, color: c.outText), const SizedBox(width: 6)],
                  Expanded(
                    child: Text(
                      h.name,
                      style: t.bodyMedium?.copyWith(fontWeight: FontWeight.w600, fontStyle: h.heading == null ? FontStyle.italic : null),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text.rich(
                    TextSpan(
                      children: [
                        TextSpan(text: Fmt.money(h.spent), style: moneyStyle(t.bodyMedium, color: h.over ? c.outText : null)),
                        if (h.budgeted) TextSpan(text: '  of ${Fmt.money(h.planned)}', style: t.bodySmall?.copyWith(color: c.muted)),
                      ],
                    ),
                  ),
                ],
              ),
              if (h.budgeted) ...[
                const SizedBox(height: 6),
                SizedBox(
                  height: 8,
                  child: LayoutBuilder(
                    builder: (context, box) {
                      final w = box.maxWidth;
                      final plan = h.over ? w * h.planned / h.spent : w;
                      final done = h.over ? plan : w * h.used.clamp(0.0, 1.0);
                      return Stack(
                        children: [
                          Container(decoration: BoxDecoration(color: c.hairline, borderRadius: BorderRadius.circular(4))),
                          if (h.over)
                            Container(decoration: BoxDecoration(color: c.outText, borderRadius: BorderRadius.circular(4))),
                          Container(
                            width: done,
                            decoration: BoxDecoration(
                              color: fill,
                              borderRadius: h.over
                                  ? const BorderRadius.horizontal(left: Radius.circular(4))
                                  : BorderRadius.circular(4),
                            ),
                          ),
                          if (h.over)
                            Positioned(
                              left: plan - 1,
                              top: 0,
                              bottom: 0,
                              child: Container(width: 2, color: scheme.surface),
                            ),
                        ],
                      );
                    },
                  ),
                ),
              ],
              const SizedBox(height: 4),
              Text(
                '$status${h.costs > 0 ? '  ·  ${h.costs} ${h.costs == 1 ? 'cost' : 'costs'}' : ''}',
                style: t.bodySmall?.copyWith(color: statusColor, fontWeight: h.over ? FontWeight.w700 : null),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class ProjectLineTile extends StatelessWidget {
  final ProjectLine line;
  final VoidCallback? onTap;

  const ProjectLineTile({super.key, required this.line, this.onTap});

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final c = context.cash;
    final l = line;
    final warn = warnColor(context);
    final (icon, soft, strong) = switch (l.kind) {
      ProjectLineKind.cost => (costIcon, c.outSoft, c.outText),
      ProjectLineKind.receipt => (receiveIcon, c.inSoft, c.inText),
      ProjectLineKind.price => (priceIcon, warn.withValues(alpha: 0.14), warn),
    };
    final title = switch (l.kind) {
      ProjectLineKind.cost => l.note.isEmpty ? (l.heading?.name ?? 'Cost') : l.note,
      ProjectLineKind.receipt => l.note.isEmpty ? 'Payment received' : l.note,
      ProjectLineKind.price => l.note.isEmpty ? (l.amount > 0 ? 'Price raised' : 'Price lowered') : l.note,
    };
    final meta = [
      Fmt.dayShort(l.at),
      switch (l.kind) {
        ProjectLineKind.cost => l.heading?.name ?? 'No heading',
        ProjectLineKind.receipt => 'From the client',
        ProjectLineKind.price => 'Price now ${Fmt.money(l.priceAfter)}',
      },
    ].join('  ·  ');
    final amount = switch (l.kind) {
      ProjectLineKind.cost => Fmt.money(-l.amount),
      ProjectLineKind.receipt => Fmt.money(l.amount, signed: true),
      ProjectLineKind.price => Fmt.money(l.amount, signed: true),
    };

    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
        child: Row(
          children: [
            Container(
              width: 38,
              height: 38,
              decoration: BoxDecoration(color: soft, borderRadius: BorderRadius.circular(12)),
              child: Icon(icon, size: 19, color: strong),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: t.bodyLarge?.copyWith(fontWeight: FontWeight.w500), maxLines: 2, overflow: TextOverflow.ellipsis),
                  const SizedBox(height: 2),
                  Row(
                    children: [
                      Flexible(child: Text(meta, style: t.bodySmall, maxLines: 1, overflow: TextOverflow.ellipsis)),
                      if (l.cost?.photo != null) ...[
                        const SizedBox(width: 6),
                        Icon(Icons.photo_outlined, size: 14, color: c.muted),
                      ],
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(width: 10),
            Text(
              amount,
              style: moneyStyle(t.titleMedium, color: l.kind == ProjectLineKind.price ? null : strong),
            ),
          ],
        ),
      ),
    );
  }
}

String projectDates(ProjectBook b, DateTime now) {
  final p = b.project;
  if (p == null) return '';
  final left = b.daysLeft(now);
  return [
    if (p.startOn.isAfter(now)) 'Starts ${Fmt.dayShort(p.startOn)}' else 'Started ${Fmt.dayShort(p.startOn)}',
    if (p.finishedOn != null) 'Finished ${Fmt.dayShort(p.finishedOn!)}',
    if (left != null) left.abs() > 60 ? 'End day ${Fmt.dayShort(p.endOn!)}' : daysLeftText(left),
  ].join('  ·  ');
}
