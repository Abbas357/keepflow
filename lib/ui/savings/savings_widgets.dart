import 'package:flutter/material.dart';

import '../../core/theme/app_theme.dart';
import '../../core/utils/formatters.dart';
import '../../data/models/models.dart';
import '../../state/savings_controller.dart';
import '../shop/shop_widgets.dart' show moneyStyle, tint, warnColor;

export '../shop/shop_widgets.dart' show categoryColors, moneyStyle, tint, warnColor;

const goalIcons = <String, (IconData, String)>{
  'savings': (Icons.savings_outlined, 'Savings'),
  'phone': (Icons.smartphone_rounded, 'Phone'),
  'hajj': (Icons.mosque_outlined, 'Hajj or Umrah'),
  'wedding': (Icons.favorite_border_rounded, 'Wedding'),
  'emergency': (Icons.shield_outlined, 'Emergency fund'),
  'home': (Icons.home_outlined, 'Home'),
  'car': (Icons.directions_car_outlined, 'Car'),
  'bike': (Icons.two_wheeler_rounded, 'Motorbike'),
  'education': (Icons.school_outlined, 'Education'),
  'travel': (Icons.flight_takeoff_rounded, 'Travel'),
  'laptop': (Icons.laptop_outlined, 'Laptop'),
  'gift': (Icons.card_giftcard_rounded, 'Gift'),
  'health': (Icons.medical_services_outlined, 'Health'),
  'business': (Icons.storefront_outlined, 'Business'),
  'baby': (Icons.child_friendly_outlined, 'Baby'),
  'celebration': (Icons.celebration_outlined, 'Celebration'),
};

IconData goalIcon(String code) => (goalIcons[code] ?? goalIcons['savings']!).$1;

const addIcon = Icons.add_rounded;
const withdrawIcon = Icons.remove_rounded;

({Color add, Color withdraw}) savingsColors(BuildContext context) =>
    (add: context.cash.inButton, withdraw: context.cash.outButton);

class GoalBadge extends StatelessWidget {
  final SavingsGoal goal;
  final double size;

  const GoalBadge(this.goal, {super.key, this.size = 40});

  @override
  Widget build(BuildContext context) => Container(
    width: size,
    height: size,
    decoration: BoxDecoration(color: tint(context, goal.color), borderRadius: BorderRadius.circular(size * 0.3)),
    child: Icon(goalIcon(goal.icon), size: size * 0.55, color: Colors.white),
  );
}

(Color, IconData, String) goalState(BuildContext context, GoalProgress g) {
  if (g.goal.finished) return (context.cash.muted, Icons.flag_outlined, 'Finished');
  return switch (g.status) {
    GoalStatus.onTrack => (context.cash.inText, Icons.trending_up_rounded, g.status.label),
    GoalStatus.behind => (warnColor(context), Icons.schedule_rounded, g.status.label),
    GoalStatus.reached => (Theme.of(context).colorScheme.primary, Icons.emoji_events_outlined, g.status.label),
  };
}

class GoalStatusPill extends StatelessWidget {
  final GoalProgress goal;

  const GoalStatusPill(this.goal, {super.key});

  @override
  Widget build(BuildContext context) {
    final (color, icon, label) = goalState(context, goal);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(color: color.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(20)),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 14, color: color),
          const SizedBox(width: 4),
          Text(
            label,
            style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: color),
          ),
        ],
      ),
    );
  }
}

class GoalBar extends StatelessWidget {
  final GoalProgress goal;
  final double height;

  const GoalBar(this.goal, {super.key, this.height = 10});

  @override
  Widget build(BuildContext context) {
    final color = tint(context, goal.goal.color);
    final fill = goal.fraction.clamp(0.0, 1.0);
    final pace = goal.pace;
    final tick = pace == null || goal.reached || goal.goal.finished ? null : (pace / goal.target).clamp(0.0, 1.0);
    final scheme = Theme.of(context).colorScheme;
    return Semantics(
      label: '${goal.percent}% saved',
      child: SizedBox(
        height: height + 6,
        child: Stack(
          alignment: Alignment.centerLeft,
          children: [
            Container(
              height: height,
              decoration: BoxDecoration(
                color: color.withValues(alpha: 0.16),
                borderRadius: BorderRadius.circular(height / 2),
              ),
            ),
            if (fill > 0)
              FractionallySizedBox(
                widthFactor: fill,
                child: Container(
                  height: height,
                  decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(height / 2)),
                ),
              ),
            if (tick != null && tick > 0)
              Align(
                alignment: Alignment(tick * 2 - 1, 0),
                child: Tooltip(
                  message: 'Pace: ${Fmt.money(pace!)} by now',
                  child: Container(width: 2, height: height + 6, color: scheme.onSurface.withValues(alpha: 0.55)),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

String goalPlanLine(GoalProgress g) {
  if (g.goal.finished) return 'Finished on ${Fmt.dayShort(g.goal.finishedAt!)}';
  if (g.reached) {
    final when = g.reachedOn == null ? 'Reached' : 'Reached on ${Fmt.dayShort(g.reachedOn!)}';
    return g.over >= 0.005 ? '$when  ·  ${Fmt.money(g.over)} over' : when;
  }
  final days = g.daysLeft;
  if (days == null) {
    final eta = g.eta;
    if (eta == null) return 'No date set';
    return 'About ${Fmt.money(g.averagePerMonth.roundToDouble())} a month  ·  there by ${Fmt.month(eta)}';
  }
  if (days < 0) return 'Date passed ${-days} ${days == -1 ? 'day' : 'days'} ago';
  if (days == 0) return 'Due today';
  final left = '$days ${days == 1 ? 'day' : 'days'} left';
  final pace = g.perMonthShown!;
  return g.monthsLeft == 1 ? '$left  ·  save ${Fmt.money(pace)}' : '$left  ·  save ${Fmt.money(pace)} a month';
}

class GoalCard extends StatelessWidget {
  final GoalProgress goal;
  final bool selected;
  final VoidCallback onTap;

  const GoalCard({super.key, required this.goal, required this.onTap, this.selected = false});

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final c = context.cash;
    final scheme = Theme.of(context).colorScheme;
    final g = goal;
    final target = g.goal.targetOn;
    final (stateColor, _, _) = goalState(context, g);

    return Opacity(
      opacity: g.goal.finished ? 0.75 : 1,
      child: Material(
        color: scheme.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppTheme.radius),
          side: BorderSide(color: selected ? scheme.primary : c.hairline, width: selected ? 1.5 : 1),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    GoalBadge(g.goal),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            g.goal.name,
                            style: t.titleMedium?.copyWith(fontWeight: FontWeight.w700),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          Text(
                            target == null ? 'No date' : 'By ${Fmt.dayShort(target)}',
                            style: t.bodySmall?.copyWith(color: c.muted),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    GoalStatusPill(g),
                  ],
                ),
                const SizedBox(height: 14),
                Wrap(
                  crossAxisAlignment: WrapCrossAlignment.end,
                  spacing: 6,
                  children: [
                    Text(Fmt.money(g.saved), style: moneyStyle(t.headlineSmall, weight: FontWeight.w800)),
                    Padding(
                      padding: const EdgeInsets.only(bottom: 3),
                      child: Text('of ${Fmt.money(g.target)}', style: t.bodyMedium?.copyWith(color: c.muted)),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                GoalBar(g),
                const SizedBox(height: 4),
                Row(
                  children: [
                    Text('${g.percent}%', style: moneyStyle(t.labelLarge, color: stateColor)),
                    const Spacer(),
                    Text(
                      g.reached ? 'Target reached' : '${Fmt.money(g.left)} left',
                      style: moneyStyle(t.bodySmall, weight: FontWeight.w600),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Divider(height: 1, color: c.hairline),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Icon(Icons.event_outlined, size: 16, color: c.muted),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        goalPlanLine(g),
                        style: t.bodySmall?.copyWith(color: c.muted),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
