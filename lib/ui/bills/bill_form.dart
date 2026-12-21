import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../core/theme/app_theme.dart';
import '../../core/utils/calculator.dart';
import '../../core/utils/formatters.dart';
import '../../core/utils/responsive.dart';
import '../../data/models/models.dart';
import '../../state/bills_controller.dart';
import '../debt/debt_widgets.dart' show DebtButton;
import '../entry/calculator_sheet.dart';
import '../widgets/common.dart';
import 'bills_widgets.dart';

Future<void> openBillForm(BuildContext context, {BillState? bill}) async {
  final bills = context.read<BillsController>();
  if (bill?.bill.newerEvery != null) {
    toast(context, 'This bill repeats in a way only a newer Cash Flow knows. Update the app to change it.');
    return;
  }
  return openAdaptive<void>(
    context,
    ChangeNotifierProvider.value(
      value: bills,
      child: BillFormPage(billId: bill?.bill.id),
    ),
    height: 880,
  );
}

enum _Repeat {
  weekly('Weekly'),
  monthly('Monthly'),
  months('Every few months'),
  yearly('Yearly'),
  once('Once');

  final String label;
  const _Repeat(this.label);

  static _Repeat of(Bill b) => switch (b.every) {
    BillEvery.weekly => weekly,
    BillEvery.monthly => b.everyN == 1 ? monthly : months,
    BillEvery.yearly => yearly,
    BillEvery.once => once,
  };

  BillEvery get every => switch (this) {
    weekly => BillEvery.weekly,
    monthly || months => BillEvery.monthly,
    yearly => BillEvery.yearly,
    once => BillEvery.once,
  };

  bool get byMonth => this == monthly || this == months;

  bool get byDay => byMonth || this == yearly;
}

const _starts = [
  ('Electricity', 'electricity', true),
  ('Gas', 'gas', true),
  ('Water', 'water', false),
  ('Internet', 'internet', false),
  ('Mobile', 'phone', false),
  ('Rent', 'rent', false),
  ('Netflix', 'streaming', false),
  ('School fees', 'education', false),
  ('Gym', 'fitness', false),
];

const _remindChoices = [0, 1, 2, 3, 5, 7];

class BillFormPage extends StatefulWidget {
  final String? billId;

  const BillFormPage({super.key, this.billId});

  @override
  State<BillFormPage> createState() => _BillFormPageState();
}

class _BillFormPageState extends State<BillFormPage> {
  late final BillState? _old = widget.billId == null ? null : context.read<BillsController>().bill(widget.billId!);
  late final _name = TextEditingController(text: _old?.bill.name ?? '');
  late final _amount = TextEditingController(
    text: _old == null || _old.bill.amount < 0.005 ? '' : _plain(_old.bill.amount),
  );
  late final _note = TextEditingController(text: _old?.bill.note ?? '');
  late bool _varies = _old?.bill.varies ?? false;
  late _Repeat _repeat = _old == null ? _Repeat.monthly : _Repeat.of(_old.bill);
  late int _everyN = _old != null && _old.bill.everyN > 1 ? _old.bill.everyN : 3;
  late DateTime _date = _old == null ? dayOf(DateTime.now()) : (_old.nextDue ?? _old.bill.startsOn);
  // The day of the month, kept apart from the date so a bill due on the 31st stays so while its next due day is the 30th.
  late int _dueDay = _old != null && _Repeat.of(_old.bill).byDay ? _old.bill.dueDay : _date.day;
  late int _remindDays = _old?.bill.remindDays ?? 3;
  late String _category = _old?.bill.category ?? '';
  String? _nameError, _amountError;
  bool _saving = false;

  bool get _editing => _old != null;

  static String _plain(double v) => v == v.roundToDouble() ? v.toStringAsFixed(0) : v.toString();

  static int _lastDay(DateTime d) => DateTime(d.year, d.month + 1, 0).day;

  @override
  void dispose() {
    _name.dispose();
    _amount.dispose();
    _note.dispose();
    super.dispose();
  }

  void _start((String, String, bool) s) => setState(() {
    _name.text = s.$1;
    _category = s.$2;
    _varies = s.$3;
    _nameError = null;
  });

  Future<void> _calculator() async {
    final v = await showCalculator(context, initial: _amount.text);
    if (v != null) {
      _amount.text = _plain(double.parse(v.toStringAsFixed(2)));
      setState(() => _amountError = null);
    }
  }

  /// A new schedule can only start after what is already paid.
  DateTime get _earliest {
    final last = _old?.lastSettled;
    return last == null ? DateTime(2000) : dayAfter(last, 1);
  }

  Future<void> _pickDate() async {
    final now = DateTime.now();
    final first = _earliest;
    final d = await showDatePicker(
      context: context,
      initialDate: _date.isBefore(first) ? first : _date,
      firstDate: first,
      lastDate: DateTime([now, _date, first].reduce((a, b) => a.isAfter(b) ? a : b).year + 5),
    );
    if (d == null) return;
    setState(() {
      _date = d;
      _dueDay = d.day;
    });
  }

  Bill _draft() {
    final now = DateTime.now();
    return Bill(
      id: _old?.bill.id ?? '',
      accountId: context.read<BillsController>().accountId,
      name: _name.text,
      every: _repeat.every,
      everyN: _repeat == _Repeat.months ? _everyN : 1,
      startsOn: _date,
      dueDay: _repeat.byDay ? _dueDay : _date.day,
      createdAt: now,
      updatedAt: now,
    );
  }

  Future<void> _save() async {
    if (_saving) return;
    final bills = context.read<BillsController>();
    final v = evaluateExpression(_amount.text);
    final amount = v == null ? 0.0 : double.parse(v.toStringAsFixed(2));
    setState(() {
      _nameError = _name.text.trim().isEmpty ? 'Give the bill a name' : null;
      _amountError = v == null && _amount.text.trim().isNotEmpty
          ? 'Enter a number'
          : amount < 0
          ? 'The amount cannot be below zero'
          : !_varies && amount <= 0
          ? 'Enter the amount, or choose Varies'
          : null;
    });
    if (_nameError != null || _amountError != null) return;
    setState(() => _saving = true);
    try {
      final draft = _draft();
      final old = _old;
      if (old == null) {
        await bills.addBill(
          Bill(
            id: '',
            accountId: draft.accountId,
            name: _name.text.trim(),
            amount: amount,
            varies: _varies,
            every: draft.every,
            everyN: draft.everyN,
            startsOn: draft.startsOn,
            dueDay: draft.dueDay,
            remindDays: _remindDays,
            category: _category,
            note: _note.text,
            createdAt: draft.createdAt,
            updatedAt: draft.updatedAt,
          ),
        );
      } else {
        final moved = old.rescheduled(
          every: draft.every,
          everyN: draft.everyN,
          from: draft.startsOn,
          dueDay: draft.dueDay,
        );
        await bills.updateBill(
          moved.copyWith(
            name: _name.text.trim(),
            amount: amount,
            varies: _varies,
            remindDays: _remindDays,
            category: _category,
            note: _note.text,
          ),
        );
      }
      if (mounted) Navigator.pop(context);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _delete() async {
    final bills = context.read<BillsController>();
    final old = _old!;
    final n = old.payments.length;
    final ok = await confirm(
      context,
      title: 'Delete ${old.bill.name}?',
      message: n == 0
          ? 'The bill will be removed from this account.'
          : 'The bill and its history of $n ${n == 1 ? 'payment' : 'payments'} will be removed from this account. '
                'Cash Out lines it wrote stay in their cash books. To keep the history, end the bill instead.',
    );
    if (!ok || !mounted) return;
    await bills.deleteBill(old.bill);
    if (mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final bills = context.watch<BillsController>();
    final t = Theme.of(context).textTheme;
    final c = context.cash;
    final side = context.isPhone ? 16.0 : 24.0;
    final amount = evaluateExpression(_amount.text);
    final sum = _amount.text.contains(RegExp(r'[+\-*/×÷−]')) && amount != null ? '= ${Fmt.number(amount)}' : null;
    final draft = _draft();
    final lastDayOffer = _repeat.byMonth && _date.day == _lastDay(_date) && _date.day < 31;
    final shortMonths = _repeat.byMonth && _dueDay > 28 && _dueDay < 31;
    final moved =
        _old != null &&
        !identical(
          _old.rescheduled(every: draft.every, everyN: draft.everyN, from: draft.startsOn, dueDay: draft.dueDay),
          _old.bill,
        );

    Widget label(String text) => Padding(
      padding: const EdgeInsets.only(top: 20, bottom: 8),
      child: Text(text, style: t.labelLarge),
    );

    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(_editing ? 'Edit bill' : 'New bill'),
            Text(bills.ledger.current?.name ?? '', style: t.labelSmall),
          ],
        ),
        actions: [
          if (_editing && bills.canEdit)
            IconButton(
              tooltip: 'Delete bill',
              icon: const Icon(Icons.delete_outline_rounded),
              color: AppTheme.errorColor,
              onPressed: _delete,
            ),
          const SizedBox(width: 4),
        ],
      ),
      body: ListView(
        padding: EdgeInsets.fromLTRB(side, 12, side, 16),
        children: [
          if (!_editing) ...[
            Text('Quick start', style: t.labelLarge),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final s in _starts)
                  ChoiceChip(
                    avatar: Icon(billCategory(s.$2).$1, size: 18),
                    label: Text(s.$1),
                    selected: _name.text.trim() == s.$1,
                    showCheckmark: false,
                    onSelected: (_) => _start(s),
                  ),
              ],
            ),
            const SizedBox(height: 18),
          ],
          TextField(
            controller: _name,
            autofocus: !_editing,
            textCapitalization: TextCapitalization.sentences,
            maxLength: 60,
            decoration: InputDecoration(
              labelText: 'Bill name',
              hintText: 'Electricity, Internet, Netflix',
              errorText: _nameError,
              counterText: '',
            ),
            onChanged: (_) => setState(() => _nameError = null),
          ),
          label('Amount'),
          SegmentedButton<bool>(
            showSelectedIcon: false,
            segments: const [
              ButtonSegment(value: false, label: Text('Fixed'), icon: Icon(Icons.lock_outline_rounded, size: 18)),
              ButtonSegment(value: true, label: Text('Varies'), icon: Icon(Icons.show_chart_rounded, size: 18)),
            ],
            selected: {_varies},
            onSelectionChanged: (s) => setState(() {
              _varies = s.first;
              _amountError = null;
            }),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _amount,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.+\-*/×÷−]'))],
            style: moneyStyle(t.headlineSmall),
            onChanged: (_) => setState(() => _amountError = null),
            decoration: InputDecoration(
              labelText: _varies ? 'About how much (optional)' : 'Amount each time',
              prefixText: Fmt.currency.isEmpty ? null : '${Fmt.currency}  ',
              errorText: _amountError,
              helperText:
                  sum ??
                  (_varies
                      ? 'Each payment asks for what it came to. The totals use the average of the last three.'
                      : _editing
                      ? 'A new amount counts from the next payment. Past payments keep theirs.'
                      : null),
              helperMaxLines: 2,
              suffixIcon: IconButton(
                tooltip: 'Calculator',
                icon: const Icon(Icons.calculate_outlined),
                onPressed: _calculator,
              ),
            ),
          ),
          label('Repeats'),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final r in _Repeat.values)
                ChoiceChip(
                  label: Text(r.label),
                  selected: r == _repeat,
                  showCheckmark: false,
                  onSelected: (_) => setState(() {
                    if (!_repeat.byDay) _dueDay = _date.day;
                    _repeat = r;
                  }),
                ),
            ],
          ),
          if (_repeat == _Repeat.months) ...[
            const SizedBox(height: 12),
            DropdownButtonFormField<int>(
              initialValue: _everyN,
              decoration: const InputDecoration(labelText: 'Every', prefixIcon: Icon(Icons.event_repeat_rounded)),
              items: [for (var n = 2; n <= 11; n++) DropdownMenuItem(value: n, child: Text('$n months'))],
              onChanged: (n) => setState(() => _everyN = n ?? 3),
            ),
          ],
          label(_editing ? 'Next due' : (_repeat == _Repeat.once ? 'Due on' : 'First due')),
          InkWell(
            onTap: _pickDate,
            borderRadius: BorderRadius.circular(AppTheme.radius),
            child: InputDecorator(
              decoration: const InputDecoration(prefixIcon: Icon(Icons.event_rounded)),
              child: Text(Fmt.day(_date)),
            ),
          ),
          if (lastDayOffer)
            CheckboxListTile(
              value: _dueDay >= 31,
              onChanged: (v) => setState(() => _dueDay = v == true ? 31 : _date.day),
              controlAffinity: ListTileControlAffinity.leading,
              contentPadding: EdgeInsets.zero,
              title: const Text('On the last day of every month'),
            ),
          const SizedBox(height: 6),
          Text(
            '${[everyLabel(draft), if (shortMonths) 'In shorter months, on the last day', if (moved) 'This applies from this due day on. Past payments keep theirs'].join('. ')}.',
            style: t.bodySmall?.copyWith(color: c.inText, fontWeight: FontWeight.w600),
          ),
          label('Remind me'),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final d in _remindChoices)
                ChoiceChip(
                  label: Text(remindLabel(d)),
                  selected: d == _remindDays,
                  showCheckmark: false,
                  onSelected: (_) => setState(() => _remindDays = d),
                ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            '${_remindDays == 0 ? 'On the due day' : '${remindLabel(_remindDays)} the due day, then on the day'}, '
            'and every day while it is overdue.',
            style: t.bodySmall,
          ),
          label('Category (optional)'),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final MapEntry(key: code, value: (icon, name, color)) in billCategories.entries)
                ChoiceChip(
                  avatar: Icon(icon, size: 18, color: code == _category ? null : tint(context, color)),
                  label: Text(name),
                  selected: code == _category,
                  showCheckmark: false,
                  onSelected: (on) => setState(() => _category = on ? code : ''),
                ),
            ],
          ),
          const SizedBox(height: 18),
          TextField(
            controller: _note,
            textCapitalization: TextCapitalization.sentences,
            maxLines: 2,
            minLines: 1,
            decoration: const InputDecoration(
              labelText: 'Note (optional)',
              hintText: 'Customer number, how you pay it',
            ),
          ),
        ],
      ),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: EdgeInsets.fromLTRB(side, 8, side, 12 + MediaQuery.viewInsetsOf(context).bottom),
          child: DebtButton(
            label: _editing ? 'Save changes' : 'Add bill',
            icon: _editing ? Icons.check_rounded : addBillIcon,
            color: billColors(context).add,
            onTap: _saving || !bills.canEdit ? null : _save,
          ),
        ),
      ),
    );
  }
}
