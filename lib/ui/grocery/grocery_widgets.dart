import 'package:flutter/material.dart';

import '../../core/theme/app_theme.dart';
import '../../core/utils/formatters.dart';
import '../../data/models/models.dart';
import '../../state/grocery_controller.dart';
import '../shop/shop_widgets.dart' show moneyStyle, tint, warnColor;

const buyIcon = Icons.shopping_basket_outlined;
const addItemIcon = Icons.playlist_add_rounded;

({Color buy, Color add}) groceryColors(BuildContext context) {
  final c = context.cash;
  final dark = Theme.of(context).brightness == Brightness.dark;
  return (buy: c.outButton, add: dark ? const Color(0xFF0E8A50) : AppTheme.brandColor);
}

(IconData, int) categoryLook(GroceryCategory c) => switch (c) {
  GroceryCategory.staples => (Icons.rice_bowl_outlined, 0xFFB45309),
  GroceryCategory.produce => (Icons.eco_outlined, 0xFF15803D),
  GroceryCategory.dairy => (Icons.egg_outlined, 0xFF0369A1),
  GroceryCategory.meat => (Icons.set_meal_outlined, 0xFFB91C1C),
  GroceryCategory.cleaning => (Icons.cleaning_services_outlined, 0xFF7C3AED),
  GroceryCategory.other => (Icons.category_outlined, 0xFF475569),
};

class CategoryIcon extends StatelessWidget {
  final GroceryCategory category;
  final double size;

  const CategoryIcon(this.category, {super.key, this.size = 36});

  @override
  Widget build(BuildContext context) {
    final (icon, color) = categoryLook(category);
    final tone = tint(context, color);
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(color: tone.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(size / 3.6)),
      child: Icon(icon, size: size * 0.55, color: tone),
    );
  }
}

/// "up 8%" in red, "down 5%" in green.
class PriceChange extends StatelessWidget {
  final double? percent;
  final TextStyle? style;

  const PriceChange(this.percent, {super.key, this.style});

  @override
  Widget build(BuildContext context) {
    final p = percent;
    if (p == null) return const SizedBox.shrink();
    final c = context.cash;
    final up = p.round() > 0, down = p.round() < 0;
    final color = up ? c.outText : (down ? c.inText : c.muted);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (up || down) Icon(up ? Icons.arrow_upward_rounded : Icons.arrow_downward_rounded, size: 13, color: color),
        Text(
          priceChangeText(p),
          style: (style ?? Theme.of(context).textTheme.labelSmall)?.copyWith(color: color, fontWeight: FontWeight.w600),
        ),
      ],
    );
  }
}

/// Budget, spent so far, left or over, and how many items are bought out of how many.
class MonthNumbers extends StatelessWidget {
  final GroceryMonthState month;
  final bool readOnly;

  const MonthNumbers({super.key, required this.month, this.readOnly = false});

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final c = context.cash;
    final m = month;
    final hasBudget = m.budget >= 0.005;
    final share = hasBudget ? (m.spent / m.budget).clamp(0.0, 1.0) : 0.0;
    final over = m.overBudget;
    final barColor = over ? c.outText : (share > 0.9 ? warnColor(context) : c.inText);
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text('Spent in ${Fmt.month(m.start)}', style: t.labelLarge?.copyWith(color: c.muted)),
                ),
                if (readOnly) Text('Earlier month', style: t.labelSmall?.copyWith(color: c.muted)),
              ],
            ),
            const SizedBox(height: 6),
            Wrap(
              crossAxisAlignment: WrapCrossAlignment.end,
              spacing: 6,
              children: [
                Text(Fmt.money(m.spent), style: moneyStyle(t.headlineSmall, weight: FontWeight.w800)),
                if (hasBudget)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 3),
                    child: Text('of ${Fmt.money(m.budget)}', style: t.bodyMedium?.copyWith(color: c.muted)),
                  ),
              ],
            ),
            const SizedBox(height: 10),
            ClipRRect(
              borderRadius: BorderRadius.circular(6),
              child: LinearProgressIndicator(value: share, minHeight: 10, color: barColor, backgroundColor: c.hairline),
            ),
            const SizedBox(height: 12),
            IntrinsicHeight(
              child: Row(
                children: [
                  _Figure(over ? 'Over by' : 'Left', hasBudget ? Fmt.money(m.left.abs()) : 'No budget', over ? c.outText : c.inText),
                  VerticalDivider(width: 1, color: c.hairline),
                  _Figure('Planned', Fmt.money(m.planned), null),
                  VerticalDivider(width: 1, color: c.hairline),
                  _Figure('Bought', '${m.doneCount} of ${m.itemCount}', null),
                ],
              ),
            ),
            if (m.extras.isNotEmpty) ...[
              const SizedBox(height: 8),
              Text(
                m.extras.length == 1 ? 'One thing bought was not on the list.' : '${m.extras.length} things bought were not on the list.',
                style: t.bodySmall?.copyWith(color: c.muted),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _Figure extends StatelessWidget {
  final String label;
  final String value;
  final Color? color;

  const _Figure(this.label, this.value, this.color);

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return Expanded(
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
    );
  }
}

/// A bar per category: what was bought against what was planned.
class CategoryBars extends StatelessWidget {
  final GroceryMonthState month;

  const CategoryBars({super.key, required this.month});

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final c = context.cash;
    final rows = month.byCategory;
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('By category', style: t.titleSmall),
            const SizedBox(height: 4),
            Text('Bought against planned', style: t.bodySmall?.copyWith(color: c.muted)),
            if (rows.isEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Text('Nothing planned yet.', style: t.bodyMedium?.copyWith(color: c.muted)),
              ),
            for (final r in rows) ...[
              const SizedBox(height: 14),
              Row(
                children: [
                  CategoryIcon(r.category, size: 26),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(r.category.label, style: t.bodyMedium?.copyWith(fontWeight: FontWeight.w600)),
                  ),
                  Text(Fmt.money(r.spent), style: moneyStyle(t.bodyMedium, color: r.spent > r.planned + 0.004 && r.planned > 0 ? c.outText : null)),
                  Text('  of ${Fmt.money(r.planned)}', style: t.bodySmall?.copyWith(color: c.muted)),
                ],
              ),
              const SizedBox(height: 6),
              ClipRRect(
                borderRadius: BorderRadius.circular(4),
                child: LinearProgressIndicator(
                  value: r.planned < 0.005 ? (r.spent > 0 ? 1 : 0) : (r.spent / r.planned).clamp(0.0, 1.0),
                  minHeight: 8,
                  color: r.spent > r.planned + 0.004 ? c.outText : tint(context, categoryLook(r.category).$2),
                  backgroundColor: c.hairline,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class CategoryHeading extends StatelessWidget {
  final GroceryCategory category;
  final String? trailing;

  const CategoryHeading(this.category, {super.key, this.trailing});

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 14, 4, 6),
      child: Row(
        children: [
          CategoryIcon(category, size: 22),
          const SizedBox(width: 8),
          Expanded(
            child: Text(category.label.toUpperCase(), style: t.labelMedium?.copyWith(letterSpacing: 0.6, color: context.cash.muted)),
          ),
          if (trailing != null) Text(trailing!, style: t.labelMedium?.copyWith(color: context.cash.muted)),
        ],
      ),
    );
  }
}

/// A line of the month's list. [large] for the shopping view.
class LineTile extends StatelessWidget {
  final GroceryLineState line;
  final VoidCallback? onTap;
  final VoidCallback? onTick;
  final bool large;

  const LineTile({super.key, required this.line, this.onTap, this.onTick, this.large = false});

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final c = context.cash;
    final l = line;
    final finished = l.done || l.extra;
    final String sub;
    if (l.extra) {
      sub = 'Extra: ${l.qty(l.bought)} bought';
    } else if (l.over) {
      sub = '${l.qty(l.bought)} bought of ${l.qty(l.planned)}';
    } else if (l.done) {
      sub = '${l.qty(l.bought)} bought';
    } else if (l.partly) {
      sub = '${l.qty(l.bought)} of ${l.qty(l.planned)}, ${l.qty(l.left)} to buy';
    } else {
      sub = l.lastPrice > 0 ? '${l.qty(l.planned)} at ${Fmt.money(l.lastPrice)}' : '${l.qty(l.planned)}, no price yet';
    }
    final amount = finished || l.partly ? Fmt.money(l.spent) : (l.plannedCost > 0 ? Fmt.money(l.plannedCost) : '');
    final tick = Icon(
      finished ? Icons.check_circle_rounded : (l.partly ? Icons.timelapse_rounded : Icons.radio_button_unchecked_rounded),
      size: large ? 30 : 24,
      color: finished ? c.inText : (l.partly ? warnColor(context) : c.muted),
    );
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: EdgeInsets.symmetric(horizontal: 12, vertical: large ? 14 : 10),
        child: Row(
          children: [
            if (onTick != null)
              IconButton(tooltip: finished ? 'Bought' : 'Buy', onPressed: onTick, icon: tick, visualDensity: VisualDensity.compact)
            else
              Padding(padding: const EdgeInsets.symmetric(horizontal: 8), child: tick),
            const SizedBox(width: 6),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    l.name,
                    style: (large ? t.titleMedium : t.bodyLarge)?.copyWith(fontWeight: FontWeight.w600, color: finished && !l.extra ? c.muted : null),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  const SizedBox(height: 2),
                  Text(sub, style: (large ? t.bodyMedium : t.bodySmall)?.copyWith(color: l.over ? warnColor(context) : c.muted)),
                ],
              ),
            ),
            const SizedBox(width: 10),
            Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text(amount, style: moneyStyle(large ? t.titleMedium : t.bodyLarge, color: finished || l.partly ? null : c.muted)),
                if (l.change != null) PriceChange(l.change),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
