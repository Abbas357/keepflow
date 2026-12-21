import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../core/theme/app_theme.dart';
import '../../core/utils/formatters.dart';
import '../../core/utils/responsive.dart';
import '../../data/models/models.dart';
import '../../state/committee_controller.dart';
import '../debt/debt_widgets.dart' show DebtButton;
import '../people/send_reminder.dart';
import '../shop/shop_widgets.dart' show categoryColors;
import '../widgets/common.dart';
import 'committee_widgets.dart';

Future<void> showDrawWheel(BuildContext context, {required int round, bool redraw = false, CommitteeDraw? watch}) {
  final committee = context.read<CommitteeController>();
  final page = ChangeNotifierProvider.value(
    value: committee,
    child: DrawWheelPage(round: round, redraw: redraw, watch: watch),
  );
  if (context.isPhone) {
    return Navigator.of(context).push(MaterialPageRoute<void>(fullscreenDialog: true, builder: (_) => page));
  }
  return showDialog<void>(
    context: context,
    builder: (ctx) {
      final size = MediaQuery.sizeOf(ctx);
      return Dialog(
        clipBehavior: Clip.antiAlias,
        insetPadding: const EdgeInsets.all(24),
        child: SizedBox(width: 820, height: math.min(900, size.height - 48), child: page),
      );
    },
  );
}

enum _Phase { ready, spinning, result }

class DrawWheelPage extends StatefulWidget {
  final int round;
  final bool redraw;
  final CommitteeDraw? watch;

  const DrawWheelPage({super.key, required this.round, this.redraw = false, this.watch});

  @override
  State<DrawWheelPage> createState() => _DrawWheelPageState();
}

class _DrawWheelPageState extends State<DrawWheelPage> with TickerProviderStateMixin {
  late int _round = widget.round;
  late bool _redraw = widget.redraw;
  List<CommitteeShare> _slices = const [];
  _Phase _phase = _Phase.ready;
  CommitteeShare? _winner;
  double _angle = 0;
  final _jitter = math.Random();

  late final _spin = AnimationController(vsync: this, duration: const Duration(milliseconds: 5200));
  late final _party = AnimationController(vsync: this, duration: const Duration(milliseconds: 2600));
  Animation<double> _turn = const AlwaysStoppedAnimation(0);

  CommitteeController get _c => context.read<CommitteeController>();

  @override
  void initState() {
    super.initState();
    _setUp();
    final watch = widget.watch;
    if (watch != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => mounted ? _land(watch.shareId) : null);
    }
  }

  void _setUp() {
    final book = _c.book;
    final pool = book.pool(_round);
    int nth(CommitteeShare s) => book.memberOf(s)!.shares.indexOf(s);
    _slices = [...pool]
      ..sort((a, b) {
        final byTurn = nth(a).compareTo(nth(b));
        return byTurn != 0 ? byTurn : book.memberOf(a)!.index.compareTo(book.memberOf(b)!.index);
      });
    final taker = book.round(_round).taker;
    final drawn = widget.watch == null && !_redraw && taker != null;
    _phase = drawn ? _Phase.result : _Phase.ready;
    _winner = drawn ? taker : null;
    if (drawn) _angle = _restingAngle(_slices.indexWhere((s) => s.id == taker.id), jitter: 0);
  }

  @override
  void dispose() {
    _spin.dispose();
    _party.dispose();
    super.dispose();
  }

  double _restingAngle(int k, {required double jitter}) {
    if (k < 0 || _slices.isEmpty) return 0;
    final a = 2 * math.pi / _slices.length;
    return -((k + 0.5) * a + jitter * a);
  }

  Future<void> _start() async {
    setState(() => _phase = _Phase.spinning);
    try {
      // Saved before the wheel moves: closing the app now cannot change it.
      final d = await _c.draw(_round);
      if (!mounted) return;
      _redraw = false;
      _land(d.shareId);
    } catch (_) {
      if (!mounted) return;
      setState(() => _phase = _Phase.ready);
      toast(context, 'Could not draw this round.');
    }
  }

  void _land(String shareId) {
    var k = _slices.indexWhere((s) => s.id == shareId);
    if (k < 0) {
      setState(_setUp);
      k = _slices.indexWhere((s) => s.id == shareId);
    }
    final target = _restingAngle(k, jitter: (_jitter.nextDouble() - 0.5) * 0.6);
    if (MediaQuery.disableAnimationsOf(context)) {
      _stop(k, target);
      return;
    }
    const full = 2 * math.pi;
    var delta = (target - _angle) % full;
    if (delta < 0) delta += full;
    final end = _angle + 6 * full + delta;
    _turn = Tween(begin: _angle, end: end).animate(CurvedAnimation(parent: _spin, curve: Curves.easeOutQuart));
    setState(() => _phase = _Phase.spinning);
    _spin.forward(from: 0).whenComplete(() {
      if (mounted) _stop(k, end);
    });
  }

  void _stop(int k, double angle) {
    setState(() {
      _angle = angle;
      _turn = AlwaysStoppedAnimation(angle);
      _winner = k < 0 ? null : _slices[k];
      _phase = _Phase.result;
    });
    HapticFeedback.mediumImpact();
    if (!MediaQuery.disableAnimationsOf(context)) _party.forward(from: 0);
  }

  void _next() {
    setState(() {
      _round++;
      _angle = 0;
      _turn = const AlwaysStoppedAnimation(0);
      _setUp();
    });
  }

  @override
  Widget build(BuildContext context) {
    final c = context.watch<CommitteeController>();
    final book = c.book;
    final t = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    final round = book.round(_round);
    final winner = _winner == null ? null : book.memberOf(_winner!);
    final next = _round + 1;
    final hasNext = book.committee!.orderBy == CommitteeOrder.drawAll && next <= book.roundCount;
    final nextSpins = hasNext && book.canDraw(next) && book.round(next).taker == null;
    final lastOne = hasNext && book.pool(next).length == 1 ? book.memberOf(book.pool(next).single) : null;
    final colors = [for (final s in _slices) memberColor(context, book.memberOf(s)!)];
    final names = [for (final s in _slices) book.memberOf(s)!.person.name];

    Widget controls() {
      switch (_phase) {
        case _Phase.ready:
          if (!c.canEdit) {
            return Text('Waiting for the draw', style: t.titleMedium?.copyWith(color: context.cash.muted));
          }
          return SizedBox(
            width: 320,
            child: DebtButton(
              label: _redraw ? 'Draw again' : 'Start',
              icon: Icons.play_arrow_rounded,
              color: Theme.of(context).brightness == Brightness.dark ? const Color(0xFF0E8A50) : AppTheme.brandColor,
              height: 56,
              onTap: _slices.length < 2 ? null : _start,
            ),
          );
        case _Phase.spinning:
          return Text('Spinning…', style: t.titleMedium?.copyWith(color: context.cash.muted));
        case _Phase.result:
          return Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (winner != null)
                TweenAnimationBuilder<double>(
                  key: ValueKey('$_round${_winner!.id}'),
                  tween: Tween(begin: 0.6, end: 1),
                  duration: MediaQuery.disableAnimationsOf(context) ? Duration.zero : const Duration(milliseconds: 700),
                  curve: Curves.elasticOut,
                  builder: (_, v, child) => Transform.scale(scale: v, child: child),
                  child: Text(
                    winner.person.name,
                    textAlign: TextAlign.center,
                    style: t.displaySmall?.copyWith(fontWeight: FontWeight.w800, color: memberColor(context, winner)),
                  ),
                ),
              const SizedBox(height: 6),
              Text(
                'takes the pot of ${Fmt.money(book.pot)} in round $_round, ${Fmt.day(round.day)}',
                textAlign: TextAlign.center,
                style: t.bodyLarge,
              ),
              if (lastOne != null) ...[
                const SizedBox(height: 8),
                Text(
                  'Round $next goes to ${lastOne.person.name}, the last share left, with no spin.',
                  textAlign: TextAlign.center,
                  style: t.bodyMedium?.copyWith(color: context.cash.muted),
                ),
              ],
              const SizedBox(height: 16),
              Wrap(
                alignment: WrapAlignment.center,
                spacing: 10,
                runSpacing: 10,
                children: [
                  OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(minimumSize: const Size(0, 48)),
                    onPressed: () => showSendReminder(
                      context,
                      message: resultText(book, _round, c.title),
                      title: 'Send the result',
                      subject: '${c.title}: round $_round',
                    ),
                    icon: const Icon(Icons.send_rounded),
                    label: const Text('Send the result'),
                  ),
                  if (nextSpins && c.canEdit)
                    FilledButton.icon(
                      style: FilledButton.styleFrom(minimumSize: const Size(0, 48)),
                      onPressed: _next,
                      icon: const Icon(Icons.arrow_forward_rounded),
                      label: Text('Next: round $next'),
                    )
                  else
                    FilledButton(
                      style: FilledButton.styleFrom(minimumSize: const Size(120, 48)),
                      onPressed: () => Navigator.maybePop(context),
                      child: const Text('Done'),
                    ),
                ],
              ),
            ],
          );
      }
    }

    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
          tooltip: 'Close',
          icon: const Icon(Icons.close_rounded),
          onPressed: () => Navigator.maybePop(context),
        ),
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Round $_round of ${book.roundCount}'),
            Text(c.title, style: t.labelSmall),
          ],
        ),
      ),
      body: Stack(
        children: [
          Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
                child: Text(
                  _slices.length == 1
                      ? 'One share left: it takes this round with no spin.'
                      : '${_slices.length} shares on the wheel, each with the same chance',
                  textAlign: TextAlign.center,
                  style: t.bodyMedium?.copyWith(color: context.cash.muted),
                ),
              ),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Center(
                    child: AspectRatio(
                      aspectRatio: 1,
                      child: AnimatedBuilder(
                        animation: _spin,
                        builder: (_, _) => CustomPaint(
                          painter: WheelPainter(
                            names: names,
                            colors: colors,
                            angle: _phase == _Phase.spinning ? _turn.value : _angle,
                            win: _phase == _Phase.result && _winner != null
                                ? _slices.indexWhere((s) => s.id == _winner!.id)
                                : null,
                            rim: scheme.onSurface,
                            hub: scheme.surface,
                            text: t.titleMedium ?? const TextStyle(),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              SafeArea(
                top: false,
                child: Padding(padding: const EdgeInsets.fromLTRB(16, 0, 16, 20), child: controls()),
              ),
            ],
          ),
          Positioned.fill(
            child: IgnorePointer(
              child: AnimatedBuilder(
                animation: _party,
                builder: (_, _) =>
                    _party.isAnimating ? CustomPaint(painter: ConfettiPainter(_party.value)) : const SizedBox(),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class WheelPainter extends CustomPainter {
  final List<String> names;
  final List<Color> colors;
  final double angle;
  final int? win;
  final Color rim;
  final Color hub;
  final TextStyle text;

  WheelPainter({
    required this.names,
    required this.colors,
    required this.angle,
    required this.rim,
    required this.hub,
    required this.text,
    this.win,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final n = names.length;
    final center = size.center(Offset.zero);
    final r = size.shortestSide / 2 - 18;
    if (r <= 0) return;
    canvas.drawCircle(center, r + 8, Paint()..color = rim);
    final a = n == 0 ? 2 * math.pi : 2 * math.pi / n;
    final fontSize = (r * (n <= 6 ? 0.1 : (n <= 12 ? 0.08 : 0.06))).clamp(9.0, 24.0);
    final line = Paint()
      ..color = Colors.white
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2;

    for (var i = 0; i < n; i++) {
      final start = -math.pi / 2 + angle + i * a;
      final rect = Rect.fromCircle(center: center, radius: r);
      final fill = win == null || win == i ? colors[i] : Color.lerp(colors[i], rim, 0.35)!;
      canvas.drawArc(rect, start, a, true, Paint()..color = fill);
      if (n > 1) canvas.drawArc(rect, start, a, true, line);

      canvas.save();
      canvas.translate(center.dx, center.dy);
      canvas.rotate(start + a / 2);
      final label = TextPainter(
        text: TextSpan(
          text: names[i],
          style: text.copyWith(color: Colors.white, fontSize: fontSize, fontWeight: FontWeight.w800),
        ),
        maxLines: 1,
        ellipsis: '…',
        textDirection: TextDirection.ltr,
      )..layout(maxWidth: r * 0.66);
      label.paint(canvas, Offset(r * 0.92 - label.width, -label.height / 2));
      canvas.restore();
    }
    for (var i = 0; i < n && n > 1; i++) {
      final at = -math.pi / 2 + angle + i * a;
      canvas.drawCircle(center + Offset(math.cos(at), math.sin(at)) * (r + 2), 3.5, Paint()..color = Colors.white);
    }

    canvas.drawCircle(center, r * 0.13, Paint()..color = hub);
    canvas.drawCircle(
      center,
      r * 0.13,
      Paint()
        ..color = rim
        ..style = PaintingStyle.stroke
        ..strokeWidth = 4,
    );
    canvas.drawCircle(center, r * 0.05, Paint()..color = AppTheme.brandColor);

    final tip = Offset(center.dx, center.dy - r + 14);
    final pointer = Path()
      ..moveTo(tip.dx, tip.dy)
      ..lineTo(tip.dx - 16, tip.dy - 34)
      ..lineTo(tip.dx + 16, tip.dy - 34)
      ..close();
    canvas.drawPath(pointer, Paint()..color = AppTheme.accentColor);
    canvas.drawPath(
      pointer,
      Paint()
        ..color = rim
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3
        ..strokeJoin = StrokeJoin.round,
    );
  }

  @override
  bool shouldRepaint(WheelPainter old) =>
      old.angle != angle || old.win != win || old.names != names || old.colors != colors || old.rim != rim;
}

class ConfettiPainter extends CustomPainter {
  final double t;

  ConfettiPainter(this.t);

  static final _bits = List.generate(90, (i) {
    final r = math.Random(i * 7919);
    return (
      x: r.nextDouble(),
      delay: r.nextDouble() * 0.25,
      speed: 0.7 + r.nextDouble() * 0.6,
      drift: (r.nextDouble() - 0.5) * 0.25,
      spin: (r.nextDouble() - 0.5) * 18,
      color: Color(categoryColors[i % categoryColors.length]),
      w: 6 + r.nextDouble() * 6,
    );
  });

  @override
  void paint(Canvas canvas, Size size) {
    for (final b in _bits) {
      final p = ((t - b.delay) / (1 - b.delay)).clamp(0.0, 1.0);
      if (p <= 0) continue;
      final y = -20 + p * b.speed * (size.height + 40);
      final x = (b.x + b.drift * p) * size.width;
      final paint = Paint()..color = b.color.withValues(alpha: p > 0.8 ? (1 - p) * 5 : 1);
      canvas.save();
      canvas.translate(x, y);
      canvas.rotate(b.spin * p);
      canvas.drawRect(Rect.fromCenter(center: Offset.zero, width: b.w, height: b.w * 0.5), paint);
      canvas.restore();
    }
  }

  @override
  bool shouldRepaint(ConfettiPainter old) => old.t != t;
}
