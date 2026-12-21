import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../core/theme/app_theme.dart';
import '../../core/utils/calculator.dart';
import '../../core/utils/formatters.dart';
import '../../data/models/models.dart';
import '../../state/rent_controller.dart';
import '../widgets/note_field.dart';
import 'rent_widgets.dart';

double? _money(String text) {
  final v = evaluateExpression(text);
  return v == null ? null : double.parse(v.toStringAsFixed(2));
}

TextField _amountField(
  TextEditingController c, {
  required String label,
  String? error,
  bool autofocus = false,
  ValueChanged<String>? onChanged,
}) => TextField(
  controller: c,
  autofocus: autofocus,
  keyboardType: const TextInputType.numberWithOptions(decimal: true),
  inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.+\-*/×÷−]'))],
  onChanged: onChanged,
  decoration: InputDecoration(
    labelText: label,
    prefixText: Fmt.currency.isEmpty ? null : '${Fmt.currency}  ',
    errorText: error,
  ),
);

List<Widget> _actions(BuildContext context, String label, VoidCallback? onSave) => [
  TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
  FilledButton(
    style: FilledButton.styleFrom(minimumSize: const Size(88, 44)),
    onPressed: onSave,
    child: Text(label),
  ),
];

Future<void> openUnitForm(BuildContext context, {RentUnit? unit}) {
  final rent = context.read<RentController>();
  return showDialog<void>(context: context, builder: (_) => _UnitDialog(rent: rent, unit: unit));
}

class _UnitDialog extends StatefulWidget {
  final RentController rent;
  final RentUnit? unit;

  const _UnitDialog({required this.rent, this.unit});

  @override
  State<_UnitDialog> createState() => _UnitDialogState();
}

class _UnitDialogState extends State<_UnitDialog> {
  late final _name = TextEditingController(text: widget.unit?.name ?? '');
  late final _address = TextEditingController(text: widget.unit?.address ?? '');
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    _address.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final name = _name.text.trim();
    if (name.isEmpty) {
      setState(() => _error = 'Name the unit, such as Flat 2');
      return;
    }
    Navigator.pop(context);
    final u = widget.unit;
    if (u == null) {
      await widget.rent.addUnit(name, _address.text);
    } else {
      await widget.rent.updateUnit(u.copyWith(name: name, address: _address.text));
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.unit == null ? 'New unit' : 'Edit unit'),
      content: SizedBox(
        width: 400,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: _name,
              autofocus: true,
              maxLength: 80,
              textCapitalization: TextCapitalization.words,
              onChanged: (_) => setState(() => _error = null),
              decoration: InputDecoration(
                labelText: 'Unit',
                hintText: 'Flat 2, House 14, Shop 3',
                counterText: '',
                errorText: _error,
                prefixIcon: Icon(unitIcon(_name.text)),
              ),
            ),
            const SizedBox(height: 14),
            TextField(
              controller: _address,
              maxLength: 200,
              textCapitalization: TextCapitalization.words,
              onSubmitted: (_) => _save(),
              decoration: const InputDecoration(
                labelText: 'Address (optional)',
                counterText: '',
                prefixIcon: Icon(Icons.place_outlined),
              ),
            ),
          ],
        ),
      ),
      actions: _actions(context, widget.unit == null ? 'Add unit' : 'Save', _save),
    );
  }
}

/// The months before keep theirs.
Future<void> openChangeRent(BuildContext context, TenancyState tenancy) {
  final rent = context.read<RentController>();
  return showDialog<void>(context: context, builder: (_) => _ChangeRentDialog(rent: rent, tenancy: tenancy));
}

class _ChangeRentDialog extends StatefulWidget {
  final RentController rent;
  final TenancyState tenancy;

  const _ChangeRentDialog({required this.rent, required this.tenancy});

  @override
  State<_ChangeRentDialog> createState() => _ChangeRentDialogState();
}

class _ChangeRentDialogState extends State<_ChangeRentDialog> {
  final _amount = TextEditingController();
  late DateTime _from = _months.contains(monthAfter(widget.tenancy.dues.thisMonth, 1))
      ? monthAfter(widget.tenancy.dues.thisMonth, 1)
      : _months.last;
  String? _error;

  List<DateTime> get _months {
    final s = widget.tenancy;
    final now = s.dues.thisMonth;
    final first = s.plan.firstMonth;
    var from = monthAfter(now, -12);
    if (from.isBefore(first)) from = first;
    var to = monthAfter(now, 24);
    final last = s.plan.lastMonth;
    if (last != null && last.isBefore(to)) to = last;
    if (to.isBefore(from)) to = from;
    return [for (var m = from; !m.isAfter(to); m = monthAfter(m, 1)) m];
  }

  @override
  void dispose() {
    _amount.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final v = _money(_amount.text);
    if (v == null || v <= 0) {
      setState(() => _error = 'Enter the new monthly rent');
      return;
    }
    Navigator.pop(context);
    await widget.rent.changeRent(widget.tenancy.tenancy, amount: v, fromMonth: _from);
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final c = context.cash;
    final s = widget.tenancy;
    final before = s.plan.amountIn(monthAfter(_from, -1));
    final paidAhead = s.dues.months.where((m) => !m.month.isBefore(_from) && m.paid >= 0.005).length;
    return AlertDialog(
      title: const Text('Change the rent'),
      content: SizedBox(
        width: 420,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('${s.name} pays ${Fmt.money(s.rentNow)} a month now.', style: t.bodyMedium),
            const SizedBox(height: 16),
            _amountField(
              _amount,
              label: 'New monthly rent',
              error: _error,
              autofocus: true,
              onChanged: (_) => setState(() => _error = null),
            ),
            const SizedBox(height: 14),
            DropdownButtonFormField<DateTime>(
              initialValue: _from,
              isExpanded: true,
              menuMaxHeight: 360,
              decoration: const InputDecoration(labelText: 'From', prefixIcon: Icon(Icons.event_outlined)),
              items: [for (final m in _months) DropdownMenuItem(value: m, child: Text(Fmt.month(m)))],
              onChanged: (m) => setState(() => _from = m ?? _from),
            ),
            const SizedBox(height: 10),
            Text(
              s.plan.covers(monthAfter(_from, -1))
                  ? '${Fmt.month(monthAfter(_from, -1))} and earlier stay at ${Fmt.money(before)}.'
                  : 'From the first month.',
              style: t.bodySmall?.copyWith(color: c.muted),
            ),
            if (paidAhead > 0)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(
                  'Money already paid for those months counts towards the new rent.',
                  style: t.bodySmall?.copyWith(color: warnColor(context)),
                ),
              ),
          ],
        ),
      ),
      actions: _actions(context, 'Change rent', _save),
    );
  }
}

/// Kept, the advance can pay the rent still owed.
Future<bool> openLeave(BuildContext context, TenancyState tenancy) async {
  final rent = context.read<RentController>();
  return await showDialog<bool>(context: context, builder: (_) => _LeaveDialog(rent: rent, tenancy: tenancy)) ?? false;
}

class _LeaveDialog extends StatefulWidget {
  final RentController rent;
  final TenancyState tenancy;

  const _LeaveDialog({required this.rent, required this.tenancy});

  @override
  State<_LeaveDialog> createState() => _LeaveDialogState();
}

class _LeaveDialogState extends State<_LeaveDialog> {
  late DateTime _end = DateTime.now().isBefore(widget.tenancy.tenancy.startOn) ? widget.tenancy.tenancy.startOn : DateTime.now();
  String _back = 'returned';
  bool _forRent = true;

  MonthlyDues get _after {
    final s = widget.tenancy;
    final plan = DuePlan(
      start: s.plan.start,
      end: _end,
      dueDay: s.plan.dueDay,
      amount: s.plan.amount,
      changes: s.plan.changes,
    );
    final last = monthOf(_end).isAfter(s.dues.thisMonth) ? _end : s.today;
    return MonthlyDues.of(plan, [for (final p in s.payments) (p.id, p.occurredAt, p.amount)], now: last);
  }

  Future<void> _pick() async {
    final d = await showDatePicker(
      context: context,
      initialDate: _end,
      firstDate: widget.tenancy.tenancy.startOn,
      lastDate: DateTime.now().add(const Duration(days: 366)),
      helpText: 'Last day',
    );
    if (d != null) setState(() => _end = d);
  }

  Future<void> _save(double kept) async {
    Navigator.pop(context, true);
    await widget.rent.leave(widget.tenancy.tenancy, endOn: _end, advanceBack: _back, keptForRent: kept);
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final c = context.cash;
    final s = widget.tenancy;
    final advance = s.tenancy.advance;
    final after = _after;
    final owed = after.owed;
    final kept = _back == 'kept' && _forRent ? (owed < advance ? owed : advance) : 0.0;
    return AlertDialog(
      title: Text('${s.name} is leaving'),
      content: SizedBox(
        width: 440,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              InkWell(
                onTap: _pick,
                borderRadius: BorderRadius.circular(AppTheme.radius),
                child: InputDecorator(
                  decoration: const InputDecoration(labelText: 'Last day', prefixIcon: Icon(Icons.logout_rounded)),
                  child: Text(Fmt.day(_end)),
                ),
              ),
              const SizedBox(height: 8),
              Text(
                'Rent is owed up to the end of ${Fmt.month(_end)} and not after. Their history stays.',
                style: t.bodySmall?.copyWith(color: c.muted),
              ),
              const SizedBox(height: 10),
              Text(
                owed >= 0.005
                    ? 'Still owed then: ${Fmt.money(owed)} for ${monthsText([for (final m in after.unpaid) m.month])}.'
                    : 'Nothing will be owed.',
                style: t.bodyMedium?.copyWith(
                  fontWeight: FontWeight.w600,
                  color: owed >= 0.005 ? c.outText : c.inText,
                ),
              ),
              if (advance >= 0.005) ...[
                const SizedBox(height: 18),
                Text('The advance of ${Fmt.money(advance)}', style: t.labelLarge),
                const SizedBox(height: 8),
                SegmentedButton<String>(
                  segments: const [
                    ButtonSegment(value: 'returned', label: Text('Returned'), icon: Icon(Icons.undo_rounded)),
                    ButtonSegment(value: 'kept', label: Text('Kept'), icon: Icon(Icons.lock_outline_rounded)),
                  ],
                  selected: {_back},
                  onSelectionChanged: (v) => setState(() => _back = v.first),
                ),
                if (_back == 'kept' && owed >= 0.005)
                  CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    value: _forRent,
                    onChanged: (v) => setState(() => _forRent = v ?? false),
                    title: Text('Use ${Fmt.money(owed < advance ? owed : advance)} of it for the rent owed'),
                    subtitle: const Text('Recorded as rent paid from the advance'),
                  ),
              ],
            ],
          ),
        ),
      ),
      actions: _actions(context, 'Close tenancy', () => _save(kept)),
    );
  }
}

Future<void> openCostForm(BuildContext context, RentUnit unit) {
  final rent = context.read<RentController>();
  return showDialog<void>(context: context, builder: (_) => _CostDialog(rent: rent, unit: unit));
}

class _CostDialog extends StatefulWidget {
  final RentController rent;
  final RentUnit unit;

  const _CostDialog({required this.rent, required this.unit});

  @override
  State<_CostDialog> createState() => _CostDialogState();
}

class _CostDialogState extends State<_CostDialog> {
  final _what = TextEditingController();
  final _whatFocus = FocusNode();
  final _amount = TextEditingController();
  DateTime _date = DateTime.now();
  List<String> _used = const [];
  String? _whatError, _amountError;

  static const _usual = ['Repair', 'Property tax', 'Paint', 'Plumbing', 'Electrician', 'Cleaning', 'Water tank', 'Agent fee'];

  @override
  void initState() {
    super.initState();
    widget.rent.costSuggestions().then((n) {
      if (mounted) setState(() => _used = [...n, for (final u in _usual) if (!n.contains(u)) u]);
    });
  }

  @override
  void dispose() {
    _what.dispose();
    _whatFocus.dispose();
    _amount.dispose();
    super.dispose();
  }

  Future<void> _pick() async {
    final d = await showDatePicker(context: context, initialDate: _date, firstDate: DateTime(2000), lastDate: DateTime.now());
    if (d != null) setState(() => _date = d);
  }

  Future<void> _save() async {
    final v = _money(_amount.text);
    setState(() {
      _whatError = _what.text.trim().isEmpty ? 'Say what it was for' : null;
      _amountError = v == null || v <= 0 ? 'Enter the amount' : null;
    });
    if (_whatError != null || _amountError != null) return;
    Navigator.pop(context);
    await widget.rent.addCost(widget.unit, what: _what.text, amount: v!, at: _date);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text('A cost on ${widget.unit.name}'),
      content: SizedBox(
        width: 420,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            NoteField(
              controller: _what,
              focusNode: _whatFocus,
              notes: _used,
              label: 'What for',
              hint: 'Repair, property tax',
            ),
            if (_whatError != null)
              Padding(
                padding: const EdgeInsets.only(left: 12, top: 4),
                child: Text(_whatError!, style: TextStyle(color: Theme.of(context).colorScheme.error, fontSize: 12)),
              ),
            const SizedBox(height: 14),
            _amountField(_amount, label: 'Amount', error: _amountError, onChanged: (_) => setState(() => _amountError = null)),
            const SizedBox(height: 14),
            InkWell(
              onTap: _pick,
              borderRadius: BorderRadius.circular(AppTheme.radius),
              child: InputDecorator(
                decoration: const InputDecoration(labelText: 'Paid on', prefixIcon: Icon(Icons.calendar_today_outlined)),
                child: Text(Fmt.day(_date)),
              ),
            ),
          ],
        ),
      ),
      actions: _actions(context, 'Add cost', _save),
    );
  }
}
