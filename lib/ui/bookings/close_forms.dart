import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../core/theme/app_theme.dart';
import '../../core/utils/calculator.dart';
import '../../core/utils/formatters.dart';
import '../../core/utils/responsive.dart';
import '../../data/models/models.dart';
import '../../state/booking_controller.dart';
import '../widgets/common.dart';
import 'booking_widgets.dart';

/// Back: late and damage charges, and the deposit given back. True when saved.
Future<bool> openReturnForm(BuildContext context, String bookingId) async {
  final c = context.read<BookingController>();
  final done = await openAdaptive<bool>(
    context,
    ChangeNotifierProvider.value(value: c, child: _ReturnForm(bookingId: bookingId)),
    height: 820,
  );
  return done ?? false;
}

/// Cancelled: what of the money paid is kept. True when saved.
Future<bool> openCancelForm(BuildContext context, String bookingId) async {
  final c = context.read<BookingController>();
  final done = await openAdaptive<bool>(
    context,
    ChangeNotifierProvider.value(value: c, child: _CancelForm(bookingId: bookingId)),
    height: 640,
  );
  return done ?? false;
}

String _plain(double v) => v == v.roundToDouble() ? v.toStringAsFixed(0) : v.toStringAsFixed(2);

double _value(TextEditingController c) {
  final v = evaluateExpression(c.text);
  return v == null ? 0 : double.parse(v.toStringAsFixed(2));
}

Widget _moneyField(TextEditingController c, String label, {String? helper, VoidCallback? onChanged, IconData? icon}) => TextField(
  controller: c,
  keyboardType: const TextInputType.numberWithOptions(decimal: true),
  inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.+\-*/×÷−]'))],
  onChanged: (_) => onChanged?.call(),
  decoration: InputDecoration(
    labelText: label,
    prefixText: Fmt.currency.isEmpty ? null : '${Fmt.currency}  ',
    prefixIcon: icon == null ? null : Icon(icon),
    helperText: helper,
    helperMaxLines: 2,
  ),
);

Widget _methods(BuildContext context, PayMethod method, ValueChanged<PayMethod> onChanged) => Wrap(
  spacing: 8,
  runSpacing: 8,
  children: [
    for (final m in PayMethod.values)
      ChoiceChip(label: Text(m.label), selected: method == m, showCheckmark: false, onSelected: (_) => onChanged(m)),
  ],
);

class _ReturnForm extends StatefulWidget {
  final String bookingId;

  const _ReturnForm({required this.bookingId});

  @override
  State<_ReturnForm> createState() => _ReturnFormState();
}

class _ReturnFormState extends State<_ReturnForm> {
  final _late = TextEditingController();
  final _damage = TextEditingController();
  final _damageNote = TextEditingController();
  final _back = TextEditingController();
  late DateTime _at;
  bool _lateTyped = false, _backTyped = false;
  PayMethod _method = PayMethod.cash;
  String? _error;
  bool _saving = false;

  BookingController get _c => context.read<BookingController>();

  BookingState? get _b => _c.booking(widget.bookingId);

  @override
  void initState() {
    super.initState();
    final now = DateTime.now();
    final b = _b;
    _at = b != null && !b.timed ? DateTime(now.year, now.month, now.day, now.hour, now.minute) : now;
    _suggest();
  }

  @override
  void dispose() {
    for (final c in [_late, _damage, _damageNote, _back]) {
      c.dispose();
    }
    super.dispose();
  }

  /// The late charge from the day it came back; the deposit back is what is held less what is still owed.
  void _suggest() {
    final b = _b;
    if (b == null) return;
    if (!_lateTyped) {
      final late = b.lateChargeAt(_at);
      _late.text = late < 0.005 ? '' : _plain(late);
    }
    if (!_backTyped) {
      final owed = math.max(0.0, b.total + _value(_late) + _value(_damage) - b.paymentsIn);
      final back = math.max(0.0, b.depositHeld - owed);
      _back.text = b.depositHeld < 0.005 ? '' : _plain(back);
    }
  }

  Future<void> _pickDay() async {
    final b = _b;
    final now = DateTime.now();
    final d = await showDatePicker(
      context: context,
      initialDate: _at,
      // Handed over early, it can come back before the booking's first day.
      firstDate: b == null ? DateTime(2000) : [dayOf(b.starts), dayOf(b.booking.outAt ?? b.starts), dayOf(_at)].reduce((x, y) => x.isBefore(y) ? x : y),
      lastDate: now,
      helpText: 'Came back on',
    );
    if (d == null || !mounted) return;
    setState(() {
      _at = DateTime(d.year, d.month, d.day, _at.hour, _at.minute);
      _suggest();
    });
  }

  Future<void> _pickTime() async {
    final t = await showTimePicker(context: context, initialTime: TimeOfDay.fromDateTime(_at));
    if (t == null || !mounted) return;
    setState(() {
      _at = DateTime(_at.year, _at.month, _at.day, t.hour, t.minute);
      _suggest();
    });
  }

  Future<void> _save() async {
    final b = _b;
    if (_saving || b == null) return;
    final back = _value(_back);
    setState(() => _error = (back * 100).round() > (b.depositHeld * 100).round() ? 'At most ${Fmt.money(b.depositHeld)} is held' : null);
    if (_error != null) return;
    setState(() => _saving = true);
    try {
      await _c.returned(
        b.booking,
        at: _at,
        late: _value(_late),
        damage: _value(_damage),
        damageNote: _damageNote.text,
        depositBack: back,
        method: _method,
      );
      if (mounted) Navigator.pop(context, true);
    } on BookingLocked catch (e) {
      if (mounted) toast(context, e.message);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final bc = context.watch<BookingController>();
    final b = bc.booking(widget.bookingId);
    final t = Theme.of(context).textTheme;
    final c = context.cash;
    final side = context.isPhone ? 16.0 : 24.0;
    if (b == null) return const Scaffold(body: EmptyState(icon: Icons.event_busy_outlined, title: 'Not here', message: 'This booking is no longer here.'));
    final late = lateLength(b.ends, _at, timed: b.timed);
    final charges = _value(_late) + _value(_damage);
    final total = b.total + charges;
    final kept = math.max(0.0, b.depositHeld - _value(_back));
    final owed = math.max(0.0, total - b.paymentsIn - kept);

    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [const Text('Back from the hire'), Text('${b.name}, ${b.things}', style: t.labelSmall)],
        ),
      ),
      body: ListView(
        padding: EdgeInsets.fromLTRB(side, 12, side, 16),
        children: [
          Row(
            children: [
              Expanded(
                child: InkWell(
                  onTap: _pickDay,
                  borderRadius: BorderRadius.circular(AppTheme.radius),
                  child: InputDecorator(
                    decoration: const InputDecoration(labelText: 'Came back on', prefixIcon: Icon(Icons.event_available_outlined)),
                    child: Text(Fmt.dayShort(_at)),
                  ),
                ),
              ),
              if (b.timed) ...[
                const SizedBox(width: 8),
                SizedBox(
                  width: 120,
                  child: InkWell(
                    onTap: _pickTime,
                    borderRadius: BorderRadius.circular(AppTheme.radius),
                    child: InputDecorator(decoration: const InputDecoration(labelText: 'At'), child: Text(Fmt.time(_at))),
                  ),
                ),
              ],
            ],
          ),
          const SizedBox(height: 6),
          Text(
            late.hours == 0
                ? 'On time: due back ${b.timed ? '${Fmt.dayShort(b.ends)} ${Fmt.time(b.ends)}' : Fmt.dayShort(b.ends)}.'
                : 'Late by ${b.timed && late.hours < 24 ? '${late.hours} ${late.hours == 1 ? 'hour' : 'hours'}' : '${late.days} ${late.days == 1 ? 'day' : 'days'}'}, charged at the booking\'s rates.',
            style: t.bodySmall?.copyWith(color: late.hours == 0 ? c.muted : c.outText),
          ),
          const SizedBox(height: 16),
          _moneyField(
            _late,
            'Late charge',
            icon: Icons.alarm_rounded,
            onChanged: () => setState(() {
              _lateTyped = true;
              _suggest();
            }),
          ),
          const SizedBox(height: 14),
          _moneyField(
            _damage,
            'Damage or missing things',
            icon: Icons.build_outlined,
            onChanged: () => setState(_suggest),
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _damageNote,
            textCapitalization: TextCapitalization.sentences,
            decoration: const InputDecoration(labelText: 'What was damaged or missing', hintText: '3 chairs broken', isDense: true),
          ),
          if (b.depositHeld >= 0.005) ...[
            const SizedBox(height: 18),
            _moneyField(
              _back,
              'Deposit given back',
              icon: Icons.lock_open_rounded,
              helper: '${Fmt.money(b.depositHeld)} held. What is not given back is kept towards the bill.',
              onChanged: () => setState(() {
                _backTyped = true;
                _error = null;
              }),
            ),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(top: 6, left: 4),
                child: Text(_error!, style: t.bodySmall?.copyWith(color: Theme.of(context).colorScheme.error)),
              ),
            const SizedBox(height: 12),
            Text('Given back by', style: t.labelLarge),
            const SizedBox(height: 8),
            _methods(context, _method, (m) => setState(() => _method = m)),
          ],
          const SizedBox(height: 18),
          Card(
            margin: EdgeInsets.zero,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
              child: Column(
                children: [
                  BookingSum('Booking', Fmt.money(b.total)),
                  if (charges >= 0.005) BookingSum('Late and damage', Fmt.money(charges)),
                  BookingSum('Final bill', Fmt.money(total), strong: true),
                  BookingSum('Paid', '-${Fmt.money(b.paymentsIn)}', color: c.inText),
                  if (kept >= 0.005) BookingSum('Deposit kept', '-${Fmt.money(kept)}', color: c.inText),
                  BookingSum(owed >= 0.005 ? 'Still to pay' : 'Paid in full', Fmt.money(owed), strong: true, color: owed >= 0.005 ? c.outText : c.inText),
                ],
              ),
            ),
          ),
        ],
      ),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: EdgeInsets.fromLTRB(side, 8, side, 12 + MediaQuery.viewInsetsOf(context).bottom),
          child: FilledButton.icon(
            style: FilledButton.styleFrom(minimumSize: const Size(0, 52), backgroundColor: bookingColors(context).add),
            onPressed: _saving || !bc.canEdit ? null : _save,
            icon: const Icon(Icons.assignment_turned_in_outlined),
            label: const Text('Mark as returned'),
          ),
        ),
      ),
    );
  }
}

class _CancelForm extends StatefulWidget {
  final String bookingId;

  const _CancelForm({required this.bookingId});

  @override
  State<_CancelForm> createState() => _CancelFormState();
}

class _CancelFormState extends State<_CancelForm> {
  final _keep = TextEditingController();
  PayMethod _method = PayMethod.cash;
  String? _error;
  bool _saving = false;

  BookingController get _c => context.read<BookingController>();

  double get _paid {
    final b = _c.booking(widget.bookingId);
    return b == null ? 0 : b.paymentsIn - b.refunded;
  }

  @override
  void dispose() {
    _keep.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final b = _c.booking(widget.bookingId);
    if (_saving || b == null) return;
    final keep = _value(_keep);
    setState(() => _error = (keep * 100).round() > (_paid * 100).round() ? 'At most ${Fmt.money(_paid)} was paid' : null);
    if (_error != null) return;
    setState(() => _saving = true);
    try {
      await _c.cancel(b.booking, at: DateTime.now(), keep: keep, method: _method);
      if (mounted) Navigator.pop(context, true);
    } on BookingLocked catch (e) {
      if (mounted) toast(context, e.message);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final bc = context.watch<BookingController>();
    final b = bc.booking(widget.bookingId);
    final t = Theme.of(context).textTheme;
    final c = context.cash;
    final side = context.isPhone ? 16.0 : 24.0;
    if (b == null) return const Scaffold(body: EmptyState(icon: Icons.event_busy_outlined, title: 'Not here', message: 'This booking is no longer here.'));
    final paid = _paid;
    final keep = math.min(_value(_keep), paid);
    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [const Text('Cancel the booking'), Text('${b.name}, ${b.when}', style: t.labelSmall)],
        ),
      ),
      body: ListView(
        padding: EdgeInsets.fromLTRB(side, 12, side, 16),
        children: [
          Text('Its dates are free again for other bookings.', style: t.bodyMedium),
          const SizedBox(height: 16),
          if (paid >= 0.005) ...[
            Text('${Fmt.money(paid)} was paid. How much is kept?', style: t.titleSmall),
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                ChoiceChip(
                  label: const Text('Give it all back'),
                  selected: keep < 0.005,
                  showCheckmark: false,
                  onSelected: (_) => setState(() => _keep.text = ''),
                ),
                ChoiceChip(
                  label: const Text('Keep it all'),
                  selected: (keep - paid).abs() < 0.005,
                  showCheckmark: false,
                  onSelected: (_) => setState(() => _keep.text = _plain(paid)),
                ),
              ],
            ),
            const SizedBox(height: 14),
            _moneyField(_keep, 'Kept', helper: 'What is kept stays as income.', onChanged: () => setState(() => _error = null)),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(top: 6, left: 4),
                child: Text(_error!, style: t.bodySmall?.copyWith(color: Theme.of(context).colorScheme.error)),
              ),
            const SizedBox(height: 12),
            BookingSum('Given back', Fmt.money(paid - keep), color: c.outText),
            BookingSum('Kept as income', Fmt.money(keep), color: c.inText),
          ] else
            Text('Nothing was paid on it.', style: t.bodyMedium?.copyWith(color: c.muted)),
          if (b.depositHeld >= 0.005) ...[
            const SizedBox(height: 12),
            BookingSum('Security deposit given back', Fmt.money(b.depositHeld), color: c.outText),
          ],
          if (paid - keep >= 0.005 || b.depositHeld >= 0.005) ...[
            const SizedBox(height: 16),
            Text('Given back by', style: t.labelLarge),
            const SizedBox(height: 8),
            _methods(context, _method, (m) => setState(() => _method = m)),
          ],
        ],
      ),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: EdgeInsets.fromLTRB(side, 8, side, 12 + MediaQuery.viewInsetsOf(context).bottom),
          child: FilledButton.icon(
            style: FilledButton.styleFrom(minimumSize: const Size(0, 52), backgroundColor: AppTheme.errorColor),
            onPressed: _saving || !bc.canEdit ? null : _save,
            icon: const Icon(Icons.event_busy_outlined),
            label: const Text('Cancel booking'),
          ),
        ),
      ),
    );
  }
}
