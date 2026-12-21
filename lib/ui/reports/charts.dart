import 'dart:math' as math;

import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../core/theme/app_theme.dart';
import '../../core/utils/days.dart';
import '../../core/utils/formatters.dart';
import '../../state/analytics.dart';

/// Charts never rely on colour alone, so every two-series chart carries a legend.
class LegendDot extends StatelessWidget {
  final Color color;
  final String label;

  const LegendDot({super.key, required this.color, required this.label});

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 10,
          height: 10,
          decoration: BoxDecoration(
            color: color,
            borderRadius: BorderRadius.circular(3),
          ),
        ),
        const SizedBox(width: 6),
        Text(label, style: Theme.of(context).textTheme.labelMedium),
      ],
    );
  }
}

double _niceStep(double span) {
  final raw = span <= 0 ? 2.5 : span / 4;
  final mag = math.pow(10, (math.log(raw) / math.ln10).floor()).toDouble();
  for (final m in [1, 2, 2.5, 5, 10]) {
    if (m * mag >= raw) return m * mag;
  }
  return 10 * mag;
}

double _snap(double v, double step) =>
    v >= 0 ? (v / step).ceil() * step : (v / step).floor() * step;

FlTitlesData _titles(
  BuildContext context, {
  required Widget Function(double, TitleMeta) bottom,
  required double interval,
  double? bottomInterval,
}) {
  final style = Theme.of(context).textTheme.labelSmall;
  return FlTitlesData(
    topTitles: const AxisTitles(),
    rightTitles: const AxisTitles(),
    leftTitles: AxisTitles(
      sideTitles: SideTitles(
        showTitles: true,
        reservedSize: 44,
        interval: interval,
        getTitlesWidget: (v, meta) => (v / interval - (v / interval).round()).abs() > 0.001
            ? const SizedBox.shrink()
            : Padding(
                padding: const EdgeInsets.only(right: 6),
                child: Text(Fmt.compact(v), style: style, textAlign: TextAlign.right),
              ),
      ),
    ),
    bottomTitles: AxisTitles(
      sideTitles: SideTitles(
        showTitles: true,
        reservedSize: 28,
        interval: bottomInterval,
        getTitlesWidget: bottom,
      ),
    ),
  );
}

FlGridData _grid(BuildContext context, double interval) => FlGridData(
  drawVerticalLine: false,
  horizontalInterval: interval,
  getDrawingHorizontalLine: (_) =>
      FlLine(color: context.cash.hairline, strokeWidth: 1),
);

Color _tooltipBg(BuildContext context) =>
    Theme.of(context).brightness == Brightness.dark
        ? const Color(0xFF2C3631)
        : const Color(0xFF212121);

class InOutBarChart extends StatelessWidget {
  final List<Bucket> buckets;
  final double height;

  const InOutBarChart({super.key, required this.buckets, this.height = 240});

  @override
  Widget build(BuildContext context) {
    final c = context.cash;
    final style = Theme.of(context).textTheme.labelSmall;
    final peak = buckets.fold<double>(0, (m, b) => math.max(m, math.max(b.cashIn, b.cashOut)));
    if (peak == 0) {
      return SizedBox(
        height: height * 0.5,
        child: Center(
          child: Text(
            'No entries in these months yet',
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ),
      );
    }
    final interval = _niceStep(peak);
    final maxY = math.max(interval, _snap(peak, interval));
    final barWidth = buckets.length > 8 ? 7.0 : 10.0;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 16,
          children: [
            LegendDot(color: c.inChart, label: 'Cash in'),
            LegendDot(color: c.outChart, label: 'Cash out'),
          ],
        ),
        const SizedBox(height: 16),
        SizedBox(
          height: height,
          child: BarChart(
            BarChartData(
              maxY: maxY,
              minY: 0,
              alignment: BarChartAlignment.spaceAround,
              gridData: _grid(context, interval),
              borderData: FlBorderData(
                show: true,
                border: Border(bottom: BorderSide(color: c.hairline)),
              ),
              titlesData: _titles(
                context,
                interval: interval,
                bottom: (v, meta) {
                  final i = v.toInt();
                  if (i < 0 || i >= buckets.length) return const SizedBox.shrink();
                  final every = buckets.length > 8 ? 2 : 1;
                  if (i % every != 0 && i != buckets.length - 1) {
                    return const SizedBox.shrink();
                  }
                  return Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Text(buckets[i].label, style: style),
                  );
                },
              ),
              barTouchData: BarTouchData(
                touchTooltipData: BarTouchTooltipData(
                  getTooltipColor: (_) => _tooltipBg(context),
                  tooltipBorderRadius: BorderRadius.circular(8),
                  getTooltipItem: (group, gi, rod, ri) => BarTooltipItem(
                    '${buckets[gi].label}\n',
                    const TextStyle(color: Colors.white70, fontSize: 11),
                    children: [
                      TextSpan(
                        text: '${ri == 0 ? 'In' : 'Out'}  ${Fmt.money(rod.toY)}',
                        style: const TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.w600,
                          fontSize: 13,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              barGroups: [
                for (var i = 0; i < buckets.length; i++)
                  BarChartGroupData(
                    x: i,
                    barsSpace: 2,
                    barRods: [
                      BarChartRodData(
                        toY: buckets[i].cashIn,
                        color: c.inChart,
                        width: barWidth,
                        borderRadius: const BorderRadius.vertical(top: Radius.circular(4)),
                      ),
                      BarChartRodData(
                        toY: buckets[i].cashOut,
                        color: c.outChart,
                        width: barWidth,
                        borderRadius: const BorderRadius.vertical(top: Radius.circular(4)),
                      ),
                    ],
                  ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

/// One bar for each label: above the line in the colour of money in, below it in the colour of money out.
class NetBarChart extends StatelessWidget {
  final List<(String, double)> bars;
  final String upLabel;
  final String downLabel;
  final double height;

  const NetBarChart({super.key, required this.bars, required this.upLabel, required this.downLabel, this.height = 240});

  @override
  Widget build(BuildContext context) {
    final c = context.cash;
    final style = Theme.of(context).textTheme.labelSmall;
    final hi = bars.fold<double>(0, (m, b) => math.max(m, b.$2));
    final lo = bars.fold<double>(0, (m, b) => math.min(m, b.$2));
    if (hi == 0 && lo == 0) {
      return SizedBox(
        height: height * 0.5,
        child: Center(child: Text('Nothing saved in these months', style: Theme.of(context).textTheme.bodySmall)),
      );
    }
    final interval = _niceStep(hi - lo);
    final maxY = math.max(interval, _snap(hi, interval));
    final minY = lo >= 0 ? 0.0 : _snap(lo, interval);
    final barWidth = bars.length > 18 ? 6.0 : (bars.length > 8 ? 12.0 : 18.0);
    final every = (bars.length / 12).ceil();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 16,
          children: [
            LegendDot(color: c.inChart, label: upLabel),
            LegendDot(color: c.outChart, label: downLabel),
          ],
        ),
        const SizedBox(height: 16),
        SizedBox(
          height: height,
          child: BarChart(
            BarChartData(
              maxY: maxY,
              minY: minY,
              alignment: BarChartAlignment.spaceAround,
              gridData: _grid(context, interval),
              borderData: FlBorderData(show: true, border: Border(bottom: BorderSide(color: c.hairline))),
              titlesData: _titles(
                context,
                interval: interval,
                bottom: (v, meta) {
                  final i = v.toInt();
                  if (i < 0 || i >= bars.length) return const SizedBox.shrink();
                  if (i % every != 0 && i != bars.length - 1) return const SizedBox.shrink();
                  return Padding(padding: const EdgeInsets.only(top: 6), child: Text(bars[i].$1, style: style));
                },
              ),
              extraLinesData: ExtraLinesData(
                horizontalLines: [if (minY < 0) HorizontalLine(y: 0, color: c.muted, strokeWidth: 1)],
              ),
              barTouchData: BarTouchData(
                touchTooltipData: BarTouchTooltipData(
                  getTooltipColor: (_) => _tooltipBg(context),
                  tooltipBorderRadius: BorderRadius.circular(8),
                  getTooltipItem: (group, gi, rod, ri) => BarTooltipItem(
                    '${bars[gi].$1}\n',
                    const TextStyle(color: Colors.white70, fontSize: 11),
                    children: [
                      TextSpan(
                        text: Fmt.money(rod.toY, signed: true),
                        style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600, fontSize: 13),
                      ),
                    ],
                  ),
                ),
              ),
              barGroups: [
                for (final (i, b) in bars.indexed)
                  BarChartGroupData(
                    x: i,
                    barRods: [
                      BarChartRodData(
                        toY: b.$2,
                        color: b.$2 < 0 ? c.outChart : c.inChart,
                        width: barWidth,
                        borderRadius: b.$2 < 0
                            ? const BorderRadius.vertical(bottom: Radius.circular(4))
                            : const BorderRadius.vertical(top: Radius.circular(4)),
                      ),
                    ],
                  ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class BalanceLineChart extends StatelessWidget {
  final List<Bucket> buckets;
  final double height;

  const BalanceLineChart({super.key, required this.buckets, this.height = 220});

  @override
  Widget build(BuildContext context) {
    final c = context.cash;
    final primary = Theme.of(context).colorScheme.primary;
    final style = Theme.of(context).textTheme.labelSmall;
    final values = buckets.map((b) => b.closing).toList();
    final hi = values.fold<double>(0, math.max);
    final lo = values.fold<double>(0, math.min);
    final interval = _niceStep(hi - lo);
    final maxY = math.max(interval, _snap(hi, interval));
    final minY = lo >= 0 ? 0.0 : _snap(lo, interval);

    return SizedBox(
      height: height,
      child: LineChart(
        LineChartData(
          minY: minY,
          maxY: maxY,
          gridData: _grid(context, interval),
          borderData: FlBorderData(show: false),
          titlesData: _titles(
            context,
            interval: interval,
            bottom: (v, meta) {
              final i = v.toInt();
              if (v != i || i < 0 || i >= buckets.length) return const SizedBox.shrink();
              final every = buckets.length > 8 ? 2 : 1;
              if (i % every != 0 && i != buckets.length - 1) return const SizedBox.shrink();
              return Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(buckets[i].label, style: style),
              );
            },
          ),
          extraLinesData: ExtraLinesData(
            horizontalLines: [
              if (minY < 0) HorizontalLine(y: 0, color: c.muted, strokeWidth: 1, dashArray: [4, 4]),
            ],
          ),
          lineTouchData: LineTouchData(
            touchTooltipData: LineTouchTooltipData(
              getTooltipColor: (_) => _tooltipBg(context),
              tooltipBorderRadius: BorderRadius.circular(8),
              getTooltipItems: (spots) => [
                for (final s in spots)
                  LineTooltipItem(
                    '${buckets[s.x.toInt()].label}\n',
                    const TextStyle(color: Colors.white70, fontSize: 11),
                    children: [
                      TextSpan(
                        text: Fmt.money(s.y),
                        style: const TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.w600,
                          fontSize: 13,
                        ),
                      ),
                    ],
                  ),
              ],
            ),
          ),
          lineBarsData: [
            LineChartBarData(
              spots: [
                for (var i = 0; i < values.length; i++) FlSpot(i.toDouble(), values[i]),
              ],
              color: primary,
              barWidth: 2,
              isCurved: false,
              dotData: FlDotData(
                getDotPainter: (s, _, _, _) => FlDotCirclePainter(
                  radius: 4,
                  color: primary,
                  strokeWidth: 2,
                  strokeColor: Theme.of(context).colorScheme.surface,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class RankBar extends StatelessWidget {
  final String label;
  final double value;
  final double max;
  final String trailing;
  final Color color;

  const RankBar({
    super.key,
    required this.label,
    required this.value,
    required this.max,
    required this.trailing,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final frac = max <= 0 ? 0.0 : (value / max).clamp(0.0, 1.0);
    return Tooltip(
      message: '$label: ${Fmt.money(value)}',
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(label, style: t.bodyMedium, overflow: TextOverflow.ellipsis),
                ),
                Text(
                  trailing,
                  style: t.bodyMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            LayoutBuilder(
              builder: (_, box) => Stack(
                children: [
                  Container(
                    height: 8,
                    decoration: BoxDecoration(
                      color: context.cash.hairline,
                      borderRadius: BorderRadius.circular(4),
                    ),
                  ),
                  Container(
                    height: 8,
                    width: math.max(4, box.maxWidth * frac),
                    decoration: BoxDecoration(
                      color: color,
                      borderRadius: BorderRadius.circular(4),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class GoalChart extends StatelessWidget {
  final List<(DateTime, double)> balance;
  final DateTime start;

  final DateTime paceFrom;
  final double target;
  final DateTime? targetOn;
  final Color color;
  final double height;

  const GoalChart({
    super.key,
    required this.balance,
    required this.start,
    required this.paceFrom,
    required this.target,
    required this.targetOn,
    required this.color,
    this.height = 200,
  });

  @override
  Widget build(BuildContext context) {
    final c = context.cash;
    final style = Theme.of(context).textTheme.labelSmall;
    final today = dayOf(DateTime.now());
    double x(DateTime d) => daysBetween(start, d).toDouble();

    final spots = <FlSpot>[
      if (balance.isEmpty || x(balance.first.$1) > 0) const FlSpot(0, 0),
      for (final (day, saved) in balance) FlSpot(x(day), saved),
    ];
    if (x(today) > spots.last.x) spots.add(FlSpot(x(today), spots.last.y));
    final due = targetOn == null ? null : x(targetOn!);
    final maxX = math.max(1.0, math.max(spots.last.x, due ?? 0));
    final hi = spots.fold<double>(target, (m, s) => math.max(m, s.y));
    final lo = spots.fold<double>(0, (m, s) => math.min(m, s.y));
    final interval = _niceStep(hi - lo);
    final maxY = _snap(hi * 1.05, interval);
    final minY = lo >= 0 ? 0.0 : _snap(lo, interval);
    final dates = maxX > 300 ? DateFormat('MMM yy') : DateFormat('d MMM');
    final pace = color.withValues(alpha: 0.45);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 16,
          children: [
            LegendDot(color: color, label: 'Saved'),
            if (due != null) LegendDot(color: pace, label: 'Pace to the date'),
            LegendDot(color: c.muted, label: 'Target'),
          ],
        ),
        const SizedBox(height: 14),
        SizedBox(
          height: height,
          child: LineChart(
            LineChartData(
              minX: 0,
              maxX: maxX,
              minY: minY,
              maxY: maxY,
              gridData: _grid(context, interval),
              borderData: FlBorderData(show: true, border: Border(bottom: BorderSide(color: c.hairline))),
              titlesData: _titles(
                context,
                interval: interval,
                bottomInterval: maxX / 3,
                bottom: (v, meta) {
                  if (v < 0 || v > maxX) return const SizedBox.shrink();
                  return SideTitleWidget(
                    meta: meta,
                    space: 6,
                    fitInside: SideTitleFitInsideData.fromTitleMeta(meta, distanceFromEdge: 0),
                    child: Text(dates.format(dayAfter(start, v.round())), style: style),
                  );
                },
              ),
              extraLinesData: ExtraLinesData(
                horizontalLines: [HorizontalLine(y: target, color: c.muted, strokeWidth: 1.5, dashArray: [6, 4])],
              ),
              lineTouchData: LineTouchData(
                touchTooltipData: LineTouchTooltipData(
                  getTooltipColor: (_) => _tooltipBg(context),
                  tooltipBorderRadius: BorderRadius.circular(8),
                  getTooltipItems: (spots) => [
                    for (final s in spots)
                      s.barIndex != 0
                          ? null
                          : LineTooltipItem(
                              '${Fmt.dayShort(dayAfter(start, s.x.round()))}\n',
                              const TextStyle(color: Colors.white70, fontSize: 11),
                              children: [
                                TextSpan(
                                  text: Fmt.money(s.y),
                                  style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600, fontSize: 13),
                                ),
                              ],
                            ),
                  ],
                ),
              ),
              lineBarsData: [
                LineChartBarData(
                  spots: spots,
                  isStepLineChart: true,
                  color: color,
                  barWidth: 2.5,
                  dotData: const FlDotData(show: false),
                  belowBarData: BarAreaData(show: true, color: color.withValues(alpha: 0.12)),
                ),
                if (due != null)
                  LineChartBarData(
                    spots: [FlSpot(x(paceFrom), 0), FlSpot(due, target)],
                    color: pace,
                    barWidth: 1.5,
                    dashArray: [6, 4],
                    dotData: const FlDotData(show: false),
                  ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class BillAmountChart extends StatelessWidget {
  final List<(DateTime, double)> paid;
  final double expected;
  final Color color;
  final double height;

  const BillAmountChart({
    super.key,
    required this.paid,
    required this.expected,
    required this.color,
    this.height = 180,
  });

  @override
  Widget build(BuildContext context) {
    final c = context.cash;
    final style = Theme.of(context).textTheme.labelSmall;
    final peak = paid.fold<double>(expected, (m, p) => math.max(m, p.$2));
    final interval = _niceStep(peak);
    final maxY = math.max(interval, _snap(peak * 1.05, interval));
    final label = DateFormat(
      paid.length > 1 && paid.last.$1.difference(paid.first.$1).inDays > 300 ? 'MMM yy' : 'd MMM',
    );
    final every = (paid.length / 6).ceil();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 16,
          children: [
            LegendDot(color: color, label: 'Paid'),
            if (expected > 0) LegendDot(color: c.muted, label: 'Expected now'),
          ],
        ),
        const SizedBox(height: 14),
        SizedBox(
          height: height,
          child: BarChart(
            BarChartData(
              maxY: maxY,
              minY: 0,
              alignment: BarChartAlignment.spaceAround,
              gridData: _grid(context, interval),
              borderData: FlBorderData(
                show: true,
                border: Border(bottom: BorderSide(color: c.hairline)),
              ),
              titlesData: _titles(
                context,
                interval: interval,
                bottom: (v, meta) {
                  final i = v.toInt();
                  if (i < 0 || i >= paid.length || (paid.length - 1 - i) % every != 0) {
                    return const SizedBox.shrink();
                  }
                  return Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Text(label.format(paid[i].$1), style: style),
                  );
                },
              ),
              extraLinesData: ExtraLinesData(
                horizontalLines: [
                  if (expected > 0) HorizontalLine(y: expected, color: c.muted, strokeWidth: 1.5, dashArray: [6, 4]),
                ],
              ),
              barTouchData: BarTouchData(
                touchTooltipData: BarTouchTooltipData(
                  getTooltipColor: (_) => _tooltipBg(context),
                  tooltipBorderRadius: BorderRadius.circular(8),
                  getTooltipItem: (group, gi, rod, ri) => BarTooltipItem(
                    'Due ${Fmt.dayShort(paid[gi].$1)}\n',
                    const TextStyle(color: Colors.white70, fontSize: 11),
                    children: [
                      TextSpan(
                        text: Fmt.money(rod.toY),
                        style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600, fontSize: 13),
                      ),
                    ],
                  ),
                ),
              ),
              barGroups: [
                for (final (i, (_, amount)) in paid.indexed)
                  BarChartGroupData(
                    x: i,
                    barRods: [
                      BarChartRodData(
                        toY: amount,
                        color: color,
                        width: paid.length > 12 ? 8 : 14,
                        borderRadius: const BorderRadius.vertical(top: Radius.circular(4)),
                      ),
                    ],
                  ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}
