import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../core/theme/app_theme.dart';
import '../../core/utils/calculator.dart';
import '../../core/utils/formatters.dart';
import '../../core/utils/responsive.dart';
import '../../state/fee_controller.dart';
import '../debt/debt_widgets.dart' show DebtButton;
import '../entry/calculator_sheet.dart';
import '../widgets/common.dart';
import '../widgets/note_field.dart';
import 'fee_receipt.dart';
import 'fee_widgets.dart';

Future<void> openFeeCollect(BuildContext context, {String? memberId, String? groupId}) async {
  final fees = context.read<FeeController>();
  final done = await openAdaptive<(String, String)>(
    context,
    ChangeNotifierProvider.value(
      value: fees,
      child: FeeCollectPage(memberId: memberId, groupId: groupId),
    ),
    height: 800,
  );
  if (done == null || !context.mounted) return;
  await showFeeReceipt(context, memberId: done.$1, receiptId: done.$2, fresh: true);
}

String _plain(double v) => v == v.roundToDouble() ? v.toStringAsFixed(0) : v.toStringAsFixed(2);

int _cents(double v) => (v * 100).round();

class FeeCollectPage extends StatefulWidget {
  final String? memberId;
  final String? groupId;

  const FeeCollectPage({super.key, this.memberId, this.groupId});

  @override
  State<FeeCollectPage> createState() => _FeeCollectPageState();
}

class _FeeCollectPageState extends State<FeeCollectPage> {
  String? _memberId;
  final _amount = TextEditingController();
  final _note = TextEditingController();
  final _noteFocus = FocusNode();
  DateTime _date = DateTime.now();
  Set<String> _charges = {};
  List<String> _notes = const [];
  String? _whoError, _amountError;
  bool _saving = false;

  FeeController get _fees => context.read<FeeController>();

  @override
  void initState() {
    super.initState();
    final book = _fees.book;
    _choose(
      widget.memberId ??
          (book.toRemind(widget.groupId).firstOrNull ?? book.inGroup(widget.groupId).firstOrNull ?? book.active.firstOrNull)
              ?.id,
    );
    _fees.noteSuggestions().then((n) {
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

  MemberState? get _member => _memberId == null ? null : _fees.member(_memberId!);

  void _choose(String? id) {
    _memberId = id;
    _whoError = null;
    _amountError = null;
    final s = _member;
    _charges = {for (final c in s?.chargesOwing ?? const <ChargeState>[]) c.id};
    _amount.text = s == null || s.toCollect < 0.005 ? '' : _plain(s.toCollect);
  }

  double? get _value {
    final v = evaluateExpression(_amount.text);
    return v == null ? null : double.parse(v.toStringAsFixed(2));
  }

  double _chargesTicked(MemberState s) => s.charges.where((c) => _charges.contains(c.id)).fold(0, (sum, c) => sum + c.left);

  double _forMonths(MemberState s, int n) => (_cents(s.monthsAmount(n)) + _cents(_chargesTicked(s))) / 100;

  void _setMonths(MemberState s, int n) => setState(() {
    _amount.text = _plain(_forMonths(s, n));
    _amountError = null;
  });

  void _tick(ChargeState c, bool on) => setState(() {
    on ? _charges.add(c.id) : _charges.remove(c.id);
    final v = (_value ?? 0) + (on ? c.left : -c.left);
    _amount.text = v < 0.005 ? '' : _plain(v);
    _amountError = null;
  });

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

  Future<void> _pickMember() async {
    final fees = _fees;
    final id = await showDialog<String>(
      context: context,
      builder: (_) => ChangeNotifierProvider.value(
        value: fees,
        child: _MemberPicker(groupId: widget.groupId, selected: _memberId),
      ),
    );
    if (id != null && mounted) setState(() => _choose(id));
  }

  Future<void> _save() async {
    if (_saving) return;
    final s = _member;
    final amount = _value ?? 0;
    setState(() {
      _whoError = s == null ? 'Choose a member' : null;
      _amountError = amount <= 0 ? 'Enter the fee received' : null;
    });
    if (s == null || _amountError != null) return;
    setState(() => _saving = true);
    try {
      final split = feeSplit(s, amount, _charges);
      final receipt = await _fees.collect(s.member, months: split.months, charges: split.charges, at: _date, note: _note.text);
      if (mounted) Navigator.pop(context, receipt == null ? null : (s.id, receipt));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final fees = context.watch<FeeController>();
    final t = Theme.of(context).textTheme;
    final c = context.cash;
    final scheme = Theme.of(context).colorScheme;
    final side = context.isPhone ? 16.0 : 24.0;
    final s = _member;
    final value = _value ?? 0;
    final open = s?.dues.open.toList() ?? const <DueMonth>[];
    final owedMonths = s?.dues.unpaid.length ?? 0;
    final choices = {
      if (owedMonths > 0) owedMonths,
      for (final n in const [1, 2, 3, 6, 12]) n,
    }.where((n) => n <= open.length).toList()..sort();
    final chosen = s == null ? null : choices.where((n) => (_forMonths(s, n) - value).abs() < 0.005).firstOrNull;
    final unsettled = [for (final x in s?.charges ?? const <ChargeState>[]) if (!x.settled) x];

    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Collect fee'),
            Text(fees.ledger.current?.name ?? '', style: t.labelSmall),
          ],
        ),
      ),
      body: ListView(
        padding: EdgeInsets.fromLTRB(side, 12, side, 16),
        children: [
          if (s == null)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 24),
              child: Text('Add a member first.', style: t.bodyMedium, textAlign: TextAlign.center),
            )
          else ...[
            _OwedLine(member: s, onChange: widget.memberId == null && fees.book.active.length > 1 ? _pickMember : null),
            if (_whoError != null)
              Padding(
                padding: const EdgeInsets.only(top: 6, left: 12),
                child: Text(_whoError!, style: t.bodySmall?.copyWith(color: scheme.error)),
              ),
            if (choices.isNotEmpty) ...[
              const SizedBox(height: 18),
              Text('Months', style: t.labelLarge),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final n in choices)
                    ChoiceChip(
                      label: Text(n == 1 ? '1 month' : '$n months'),
                      selected: chosen == n,
                      showCheckmark: false,
                      onSelected: (_) => _setMonths(s, n),
                    ),
                ],
              ),
              if (chosen != null)
                Padding(
                  padding: const EdgeInsets.only(top: 6, left: 4),
                  child: Text(
                    monthsText([for (final m in open.take(chosen)) m.month]),
                    style: t.bodySmall?.copyWith(color: c.muted),
                  ),
                ),
            ],
            if (unsettled.isNotEmpty) ...[
              const SizedBox(height: 14),
              Text('Charges', style: t.labelLarge),
              const SizedBox(height: 4),
              for (final x in unsettled)
                CheckboxListTile(
                  value: _charges.contains(x.id),
                  onChanged: (v) => _tick(x, v ?? false),
                  contentPadding: EdgeInsets.zero,
                  controlAffinity: ListTileControlAffinity.leading,
                  dense: true,
                  title: Text(x.charge.what, maxLines: 1, overflow: TextOverflow.ellipsis),
                  subtitle: Text(
                    [
                      if (x.partPaid) '${Fmt.money(x.paid)} paid',
                      x.owedBy(s.today) ? 'since ${Fmt.dayShort(x.charge.dueOn)}' : 'due ${Fmt.dayShort(x.charge.dueOn)}',
                    ].join('  ·  '),
                  ),
                  secondary: Text(Fmt.money(x.left), style: moneyStyle(t.bodyMedium, weight: FontWeight.w600)),
                ),
            ],
            const SizedBox(height: 16),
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
                helperText: _amount.text.contains(RegExp(r'[+\-*/×÷−]')) && _value != null ? '= ${Fmt.number(_value!)}' : null,
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(AppTheme.radius),
                  borderSide: BorderSide(color: c.inText, width: 1.5),
                ),
                suffixIcon: IconButton(tooltip: 'Calculator', icon: const Icon(Icons.calculate_outlined), onPressed: _calculator),
              ),
            ),
            const SizedBox(height: 10),
            _Pays(member: s, amount: value, charges: _charges, at: _date),
            const SizedBox(height: 16),
            InkWell(
              onTap: _pickDate,
              borderRadius: BorderRadius.circular(AppTheme.radius),
              child: InputDecorator(
                decoration: const InputDecoration(labelText: 'Received on', prefixIcon: Icon(Icons.calendar_today_outlined)),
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
            label: 'Collect fee',
            icon: collectIcon,
            color: dueColors(context).collect,
            onTap: _saving || s == null || !fees.canEdit ? null : _save,
          ),
        ),
      ),
    );
  }
}

class _OwedLine extends StatelessWidget {
  final MemberState member;
  final VoidCallback? onChange;

  const _OwedLine({required this.member, required this.onChange});

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final c = context.cash;
    final s = member;
    final unpaid = s.dues.unpaid;
    final charges = s.chargesOwing;
    final next = s.dues.next;
    final say = s.owing
        ? '${Fmt.money(s.owed)} owed for ${owedFor(unpaid, charges)}.'
        : next == null
        ? 'Nothing is owed.'
        : 'Paid up. ${Fmt.month(next.month)} is due on ${Fmt.dayShort(next.dueOn)}.';
    return Material(
      color: dueStatusColor(context, s.status).withValues(alpha: 0.08),
      borderRadius: BorderRadius.circular(AppTheme.radius),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onChange,
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  MemberAvatar(s),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(s.name, style: t.titleMedium, overflow: TextOverflow.ellipsis),
                        Text(
                          [?s.group?.name, '${Fmt.money(s.feeNow)} a month'].join('  ·  '),
                          style: t.bodySmall,
                          overflow: TextOverflow.ellipsis,
                        ),
                        const SizedBox(height: 6),
                        FeeStatusPill(s),
                      ],
                    ),
                  ),
                  if (onChange != null) ...[
                    const SizedBox(width: 8),
                    Text('Change', style: t.labelLarge?.copyWith(color: Theme.of(context).colorScheme.primary)),
                  ],
                ],
              ),
              const SizedBox(height: 10),
              Text(
                say,
                style: t.bodySmall?.copyWith(
                  color: s.owing && s.status == DueStatus.overdue ? c.outText : c.muted,
                  fontWeight: s.owing ? FontWeight.w600 : null,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Pays extends StatelessWidget {
  final MemberState member;
  final double amount;
  final Set<String> charges;
  final DateTime at;

  const _Pays({required this.member, required this.amount, required this.charges, required this.at});

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final c = context.cash;
    if (amount <= 0) return const SizedBox.shrink();
    final s = member;
    final split = feeSplit(s, amount, charges);
    final after = MonthlyDues.of(s.plan, [
      for (final p in s.payments)
        if (p.chargeId == null) (p.id, p.occurredAt, p.amount),
      if (split.months >= 0.005) ('new', at, split.months),
    ], now: s.today);
    final covers = after.covers['new'] ?? const [];
    final beyond = split.months - covers.fold(0.0, (sum, x) => sum + x.$2);
    final paidTo = {for (final (id, a) in split.charges) id: a};
    final chargesLeft = s.chargesOwing.fold(0, (sum, x) => sum + math.max(0, _cents(x.left) - _cents(paidTo[x.id] ?? 0)));
    final still = (_cents(after.owed) + chargesLeft) / 100;

    Widget line(String what, double part) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        children: [
          Icon(Icons.check_rounded, size: 16, color: c.inText),
          const SizedBox(width: 6),
          Expanded(child: Text(what, style: t.bodyMedium)),
          Text(Fmt.money(part), style: moneyStyle(t.bodyMedium, weight: FontWeight.w600)),
        ],
      ),
    );

    return Container(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
      decoration: BoxDecoration(border: Border.all(color: c.hairline), borderRadius: BorderRadius.circular(AppTheme.radius)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('This pays', style: t.labelMedium?.copyWith(color: c.muted)),
          const SizedBox(height: 4),
          for (final (month, part) in covers)
            line(
              '${Fmt.month(month)}'
              '${(part - (after.month(month)?.amount ?? part)).abs() < 0.005 ? '' : (after.month(month)?.settled ?? false) ? ', the rest' : ', part'}',
              part,
            ),
          for (final (id, part) in split.charges)
            if (s.charge(id) case final x?) line('${x.charge.what}${(part - x.left).abs() < 0.005 ? '' : ', part'}', part),
          if (beyond >= 0.005)
            Text('${Fmt.money(beyond)} is more than the fees owed.', style: t.bodySmall?.copyWith(color: warnColor(context))),
          const SizedBox(height: 4),
          Text(
            still >= 0.005
                ? 'Still owed after this: ${Fmt.money(still)}'
                : after.paidUpTo == null
                ? 'Nothing owed after this.'
                : 'Paid up to ${Fmt.month(after.paidUpTo!)} after this.',
            style: t.bodySmall?.copyWith(color: still >= 0.005 ? c.outText : c.inText, fontWeight: FontWeight.w600),
          ),
        ],
      ),
    );
  }
}

class _MemberPicker extends StatefulWidget {
  final String? groupId;
  final String? selected;

  const _MemberPicker({required this.groupId, required this.selected});

  @override
  State<_MemberPicker> createState() => _MemberPickerState();
}

class _MemberPickerState extends State<_MemberPicker> {
  final _search = TextEditingController();

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final book = context.watch<FeeController>().book;
    final t = Theme.of(context).textTheme;
    final c = context.cash;
    final found = book.list(query: _search.text);
    final shown = [
      for (final m in found) if (m.owing && (widget.groupId == null || m.group?.id == widget.groupId)) m,
      for (final m in found) if (!m.owing || (widget.groupId != null && m.group?.id != widget.groupId)) m,
    ];
    return Dialog(
      clipBehavior: Clip.antiAlias,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 460, maxHeight: 620),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
              child: TextField(
                controller: _search,
                autofocus: !context.isPhone,
                onChanged: (_) => setState(() {}),
                decoration: const InputDecoration(
                  hintText: 'Search by name or phone',
                  prefixIcon: Icon(Icons.search_rounded),
                  isDense: true,
                ),
              ),
            ),
            Flexible(
              child: shown.isEmpty
                  ? Padding(
                      padding: const EdgeInsets.all(24),
                      child: Text('No member found.', style: t.bodyMedium?.copyWith(color: c.muted)),
                    )
                  : ListView.builder(
                      shrinkWrap: true,
                      itemCount: shown.length,
                      itemBuilder: (_, i) {
                        final m = shown[i];
                        return ListTile(
                          selected: m.id == widget.selected,
                          leading: MemberAvatar(m, radius: 18),
                          title: Text(m.name, maxLines: 1, overflow: TextOverflow.ellipsis),
                          subtitle: Text(
                            [?m.group?.name, feeStatusLabel(m)].join('  ·  '),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          trailing: m.owing
                              ? Text(Fmt.money(m.owed), style: moneyStyle(t.bodyMedium, color: dueStatusColor(context, m.status)))
                              : null,
                          onTap: () => Navigator.pop(context, m.id),
                        );
                      },
                    ),
            ),
            Align(
              alignment: Alignment.centerRight,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
                child: TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
