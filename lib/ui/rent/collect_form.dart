import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../core/theme/app_theme.dart';
import '../../core/utils/calculator.dart';
import '../../core/utils/formatters.dart';
import '../../core/utils/responsive.dart';
import '../../data/models/models.dart';
import '../../state/rent_controller.dart';
import '../debt/debt_widgets.dart' show DebtButton;
import '../entry/calculator_sheet.dart';
import '../widgets/common.dart';
import '../widgets/note_field.dart';
import 'rent_receipt.dart';
import 'rent_widgets.dart';

Future<void> openCollectForm(BuildContext context, {String? tenancyId}) async {
  final rent = context.read<RentController>();
  final done = await openAdaptive<RentPayment>(
    context,
    ChangeNotifierProvider.value(
      value: rent,
      child: CollectFormPage(tenancyId: tenancyId),
    ),
    height: 760,
  );
  if (done == null || !context.mounted) return;
  await showRentReceipt(context, tenancyId: done.tenancyId, paymentId: done.id, fresh: true);
}

class CollectFormPage extends StatefulWidget {
  final String? tenancyId;

  const CollectFormPage({super.key, this.tenancyId});

  @override
  State<CollectFormPage> createState() => _CollectFormPageState();
}

class _CollectFormPageState extends State<CollectFormPage> {
  late String? _tenancyId = widget.tenancyId;
  final _amount = TextEditingController();
  final _note = TextEditingController();
  final _noteFocus = FocusNode();
  DateTime _date = DateTime.now();
  List<String> _notes = const [];
  String? _whoError, _amountError;
  bool _saving = false;

  RentController get _rent => context.read<RentController>();

  static String _plain(double v) => v == v.roundToDouble() ? v.toStringAsFixed(0) : v.toStringAsFixed(2);

  @override
  void initState() {
    super.initState();
    _tenancyId ??= _rent.book.payers.firstOrNull?.id;
    _choose(_tenancyId);
    _rent.noteSuggestions().then((n) {
      if (mounted) setState(() => _notes = n);
    });
  }

  @override
  void dispose() {
    _amount.dispose();
    _note.dispose();
    _noteFocus.dispose();
    super.dispose();
  }

  TenancyState? get _tenancy => _tenancyId == null ? null : _rent.tenancy(_tenancyId!);

  void _choose(String? id) {
    _tenancyId = id;
    _whoError = null;
    _amountError = null;
    final t = _tenancy;
    _amount.text = t == null || t.toCollect < 0.005 ? '' : _plain(t.toCollect);
  }

  double? get _value {
    final v = evaluateExpression(_amount.text);
    return v == null ? null : double.parse(v.toStringAsFixed(2));
  }

  Future<void> _calculator() async {
    final v = await showCalculator(context, initial: _amount.text);
    if (v != null) {
      _amount.text = _plain(double.parse(v.toStringAsFixed(2)));
      setState(() => _amountError = null);
    }
  }

  Future<void> _pickDate() async {
    final now = DateTime.now();
    final d = await showDatePicker(context: context, initialDate: _date, firstDate: DateTime(2000), lastDate: now);
    if (d != null) setState(() => _date = DateTime(d.year, d.month, d.day, now.hour, now.minute));
  }

  Future<void> _save() async {
    if (_saving) return;
    final t = _tenancy;
    final amount = _value ?? 0;
    setState(() {
      _whoError = t == null ? 'Choose a tenant' : null;
      _amountError = amount <= 0 ? 'Enter the rent received' : null;
    });
    if (t == null || _amountError != null) return;
    setState(() => _saving = true);
    try {
      final paid = await _rent.collect(t.tenancy, amount: amount, at: _date, note: _note.text);
      if (mounted) Navigator.pop(context, paid);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final rent = context.watch<RentController>();
    final t = Theme.of(context).textTheme;
    final c = context.cash;
    final scheme = Theme.of(context).colorScheme;
    final side = context.isPhone ? 16.0 : 24.0;
    final tenancy = _tenancy;
    final payers = rent.book.payers;

    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Collect rent'),
            Text(rent.ledger.current?.name ?? '', style: t.labelSmall),
          ],
        ),
      ),
      body: ListView(
        padding: EdgeInsets.fromLTRB(side, 12, side, 16),
        children: [
          if (widget.tenancyId == null && payers.length > 1) ...[
            Text('Tenant', style: t.labelLarge),
            const SizedBox(height: 8),
            Builder(
              builder: (context) {
                final chips = [
                  for (final p in payers)
                    ChoiceChip(
                      avatar: Icon(
                        dueStatusIcon(p.dues.status),
                        size: 18,
                        color: p.id == _tenancyId ? null : dueStatusColor(context, p.dues.status),
                      ),
                      label: Text(unitWithTenant(rent.book.unitOf(p.id), p)),
                      selected: p.id == _tenancyId,
                      showCheckmark: false,
                      onSelected: (_) => setState(() => _choose(p.id)),
                    ),
                ];
                if (!context.isPhone) return Wrap(spacing: 8, runSpacing: 8, children: chips);
                return SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  clipBehavior: Clip.none,
                  child: Row(
                    children: [
                      for (final (i, chip) in chips.indexed) ...[if (i > 0) const SizedBox(width: 8), chip],
                    ],
                  ),
                );
              },
            ),
            if (_whoError != null)
              Padding(
                padding: const EdgeInsets.only(top: 6, left: 12),
                child: Text(_whoError!, style: t.bodySmall?.copyWith(color: scheme.error)),
              ),
            const SizedBox(height: 16),
          ],
          if (tenancy == null)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 24),
              child: Text('Add a tenant first.', style: t.bodyMedium, textAlign: TextAlign.center),
            )
          else ...[
            _OwedLine(tenancy: tenancy),
            const SizedBox(height: 18),
            TextField(
              controller: _amount,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.+\-*/×÷−]'))],
              style: t.headlineMedium?.copyWith(color: c.inText),
              onChanged: (_) => setState(() => _amountError = null),
              onSubmitted: (_) => _save(),
              decoration: InputDecoration(
                labelText: 'Amount received',
                labelStyle: TextStyle(color: c.inText, fontWeight: FontWeight.w600),
                floatingLabelStyle: TextStyle(color: c.inText, fontWeight: FontWeight.w600),
                prefixText: Fmt.currency.isEmpty ? null : '${Fmt.currency}  ',
                errorText: _amountError,
                helperText: _amount.text.contains(RegExp(r'[+\-*/×÷−]')) && _value != null
                    ? '= ${Fmt.number(_value!)}'
                    : null,
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(AppTheme.radius),
                  borderSide: BorderSide(color: c.inText, width: 1.5),
                ),
                suffixIcon: IconButton(
                  tooltip: 'Calculator',
                  icon: const Icon(Icons.calculate_outlined),
                  onPressed: _calculator,
                ),
              ),
            ),
            const SizedBox(height: 10),
            _Pays(tenancy: tenancy, amount: _value ?? 0, at: _date),
            const SizedBox(height: 16),
            InkWell(
              onTap: _pickDate,
              borderRadius: BorderRadius.circular(AppTheme.radius),
              child: InputDecorator(
                decoration: const InputDecoration(
                  labelText: 'Received on',
                  prefixIcon: Icon(Icons.calendar_today_outlined),
                ),
                child: Text(Fmt.day(_date)),
              ),
            ),
            const SizedBox(height: 14),
            NoteField(controller: _note, focusNode: _noteFocus, notes: _notes, label: 'Notes (optional)'),
          ],
        ],
      ),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: EdgeInsets.fromLTRB(side, 8, side, 12 + MediaQuery.viewInsetsOf(context).bottom),
          child: DebtButton(
            label: 'Collect rent',
            icon: collectIcon,
            color: rentColors(context).collect,
            onTap: _saving || tenancy == null || !rent.canEdit ? null : _save,
          ),
        ),
      ),
    );
  }
}

class _OwedLine extends StatelessWidget {
  final TenancyState tenancy;

  const _OwedLine({required this.tenancy});

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final c = context.cash;
    final rent = context.watch<RentController>();
    final s = tenancy;
    final unit = rent.book.unitOf(s.id);
    final unpaid = s.dues.unpaid;
    final next = s.dues.next;
    final say = unpaid.isNotEmpty
        ? '${Fmt.money(s.dues.owed)} owed for ${monthsText([for (final m in unpaid) m.month])}.'
        : next == null
        ? 'Nothing is owed.'
        : 'Paid up. ${Fmt.month(next.month)} is due on ${Fmt.dayShort(next.dueOn)}.';
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: dueStatusColor(context, s.dues.status).withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(AppTheme.radius),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              if (unit != null) ...[UnitBadge(unit.unit, s, size: 40), const SizedBox(width: 12)],
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(s.name, style: t.titleMedium, overflow: TextOverflow.ellipsis),
                    Text(
                      [?unit?.unit.name, '${Fmt.money(s.rentNow)} a month'].join('  ·  '),
                      style: t.bodySmall,
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: 6),
                    RentStatusPill(s),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            say,
            style: t.bodySmall?.copyWith(
              color: unpaid.isNotEmpty && s.dues.lateDays > 0 ? c.outText : c.muted,
              fontWeight: unpaid.isNotEmpty ? FontWeight.w600 : null,
            ),
          ),
        ],
      ),
    );
  }
}

class _Pays extends StatelessWidget {
  final TenancyState tenancy;
  final double amount;
  final DateTime at;

  const _Pays({required this.tenancy, required this.amount, required this.at});

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final c = context.cash;
    if (amount <= 0) return const SizedBox.shrink();
    final s = tenancy;
    final pending = [for (final p in s.payments) (p.id, p.occurredAt, p.amount), ('new', at, amount)];
    final after = MonthlyDues.of(s.plan, pending, now: s.today);
    final covers = after.covers['new'] ?? const [];
    final beyond = amount - covers.fold(0.0, (sum, x) => sum + x.$2);
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
      decoration: BoxDecoration(
        border: Border.all(color: c.hairline),
        borderRadius: BorderRadius.circular(AppTheme.radius),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('This pays', style: t.labelMedium?.copyWith(color: c.muted)),
          const SizedBox(height: 4),
          for (final (month, part) in covers)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 2),
              child: Row(
                children: [
                  Icon(Icons.check_rounded, size: 16, color: c.inText),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      '${Fmt.month(month)}'
                      '${(part - (after.month(month)?.amount ?? part)).abs() < 0.005 ? '' : (after.month(month)?.settled ?? false) ? ', the rest' : ', part'}',
                      style: t.bodyMedium,
                    ),
                  ),
                  Text(Fmt.money(part), style: moneyStyle(t.bodyMedium, weight: FontWeight.w600)),
                ],
              ),
            ),
          if (beyond >= 0.005)
            Text('${Fmt.money(beyond)} is more than the rent owed.', style: t.bodySmall?.copyWith(color: warnColor(context))),
          const SizedBox(height: 4),
          Text(
            after.owed >= 0.005
                ? 'Still owed after this: ${Fmt.money(after.owed)}'
                : after.paidUpTo == null
                ? 'Nothing owed after this.'
                : 'Paid up to ${Fmt.month(after.paidUpTo!)} after this.',
            style: t.bodySmall?.copyWith(
              color: after.owed >= 0.005 ? c.outText : c.inText,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }
}
