import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../core/theme/app_theme.dart';
import '../../core/utils/formatters.dart';
import '../../core/utils/responsive.dart';
import '../../data/models/models.dart';
import '../../state/staff_controller.dart';
import '../debt/debt_widgets.dart' show DebtButton;
import '../widgets/common.dart';
import '../widgets/lazy_rows.dart';
import 'salary_slip.dart';
import 'staff_widgets.dart';

List<Widget> _actions(BuildContext context, String label, VoidCallback? onSave) => [
  TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
  FilledButton(style: FilledButton.styleFrom(minimumSize: const Size(88, 44)), onPressed: onSave, child: Text(label)),
];

Widget _amountBox(
  BuildContext context,
  TextEditingController controller, {
  required String label,
  required Color color,
  String? error,
  ValueChanged<String>? onChanged,
  ValueChanged<String>? onSubmitted,
}) {
  final t = Theme.of(context).textTheme;
  return TextField(
    controller: controller,
    keyboardType: const TextInputType.numberWithOptions(decimal: true),
    inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.+\-*/×÷−]'))],
    style: t.headlineMedium?.copyWith(color: color),
    onChanged: onChanged,
    onSubmitted: onSubmitted,
    decoration: InputDecoration(
      labelText: label,
      labelStyle: TextStyle(color: color, fontWeight: FontWeight.w600),
      floatingLabelStyle: TextStyle(color: color, fontWeight: FontWeight.w600),
      prefixText: Fmt.currency.isEmpty ? null : '${Fmt.currency}  ',
      errorText: error,
      helperText: controller.text.contains(RegExp(r'[+\-*/×÷−]')) && feeMoney(controller.text) != null
          ? '= ${Fmt.number(feeMoney(controller.text)!)}'
          : null,
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(AppTheme.radius),
        borderSide: BorderSide(color: color, width: 1.5),
      ),
    ),
  );
}

class _Who extends StatelessWidget {
  final StaffState staff;
  final DateTime month;
  final VoidCallback? onChange;
  final String? error;

  const _Who({required this.staff, required this.month, this.onChange, this.error});

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    final s = staff;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Material(
          color: dueStatusColor(context, s.statusIn(month)).withValues(alpha: 0.08),
          borderRadius: BorderRadius.circular(AppTheme.radius),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onChange,
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Row(
                children: [
                  StaffAvatar(s, month),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(s.name, style: t.titleMedium, overflow: TextOverflow.ellipsis),
                        Text(
                          [if (s.member.role.isNotEmpty) s.member.role, payText(s.daily, s.salaryIn(month))].join('  ·  '),
                          style: t.bodySmall,
                          overflow: TextOverflow.ellipsis,
                        ),
                        const SizedBox(height: 6),
                        StaffStatusPill(s, month),
                      ],
                    ),
                  ),
                  if (onChange != null) ...[
                    const SizedBox(width: 8),
                    Text('Change', style: t.labelLarge?.copyWith(color: scheme.primary)),
                  ],
                ],
              ),
            ),
          ),
        ),
        if (error != null)
          Padding(
            padding: const EdgeInsets.only(top: 6, left: 12),
            child: Text(error!, style: t.bodySmall?.copyWith(color: scheme.error)),
          ),
      ],
    );
  }
}

Future<String?> _pickStaff(BuildContext context, DateTime month, {String? selected, bool working = false}) {
  final staff = context.read<StaffController>();
  return showDialog<String>(
    context: context,
    builder: (_) => ChangeNotifierProvider.value(
      value: staff,
      child: _StaffPicker(month: month, selected: selected, working: working),
    ),
  );
}

class _StaffPicker extends StatefulWidget {
  final DateTime month;
  final String? selected;

  final bool working;

  const _StaffPicker({required this.month, this.selected, this.working = false});

  @override
  State<_StaffPicker> createState() => _StaffPickerState();
}

class _StaffPickerState extends State<_StaffPicker> {
  final _search = TextEditingController();

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final book = context.watch<StaffController>().book;
    final t = Theme.of(context).textTheme;
    final c = context.cash;
    final m = widget.month;
    final found = [
      for (final s in book.list(m, query: _search.text))
        if (!widget.working || !s.left) s,
    ];
    final shown = [
      for (final s in found) if (s.toPayIn(m) >= 0.005) s,
      for (final s in found) if (s.toPayIn(m) < 0.005) s,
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
                  hintText: 'Search by name, role or phone',
                  prefixIcon: Icon(Icons.search_rounded),
                  isDense: true,
                ),
              ),
            ),
            Flexible(
              child: shown.isEmpty
                  ? Padding(
                      padding: const EdgeInsets.all(24),
                      child: Text('No employee found.', style: t.bodyMedium?.copyWith(color: c.muted)),
                    )
                  : ListView.builder(
                      shrinkWrap: true,
                      itemCount: shown.length,
                      itemBuilder: (_, i) {
                        final s = shown[i];
                        final owed = s.toPayIn(m);
                        return ListTile(
                          selected: s.id == widget.selected,
                          leading: StaffAvatar(s, m, radius: 18),
                          title: Text(s.name, maxLines: 1, overflow: TextOverflow.ellipsis),
                          subtitle: Text(
                            [if (s.member.role.isNotEmpty) s.member.role, s.statusLabelIn(m)].join('  ·  '),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          trailing: owed >= 0.005
                              ? Text(Fmt.money(owed), style: moneyStyle(t.bodyMedium, color: dueStatusColor(context, s.statusIn(m))))
                              : null,
                          onTap: () => Navigator.pop(context, s.id),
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

Future<void> openPaySalary(BuildContext context, {String? memberId, required DateTime month}) async {
  final staff = context.read<StaffController>();
  final done = await openAdaptive<StaffPay>(
    context,
    ChangeNotifierProvider.value(
      value: staff,
      child: PaySalaryPage(memberId: memberId, month: month),
    ),
    height: 860,
  );
  if (done == null || !context.mounted) return;
  await showSalarySlip(context, memberId: done.member.id, month: done.month, paid: done.amount);
}

class PaySalaryPage extends StatefulWidget {
  final String? memberId;
  final DateTime month;

  const PaySalaryPage({super.key, this.memberId, required this.month});

  @override
  State<PaySalaryPage> createState() => _PaySalaryPageState();
}

class _PaySalaryPageState extends State<PaySalaryPage> with CashOutMemory {
  String? _memberId;
  late DateTime _month = widget.month;
  final _amount = TextEditingController();
  final _note = TextEditingController();
  DateTime _date = DateTime.now();
  String? _whoError, _amountError;
  bool _saving = false;

  StaffController get _staff => context.read<StaffController>();

  @override
  void initState() {
    super.initState();
    final book = _staff.book;
    _choose(widget.memberId ?? (book.toPay(widget.month).firstOrNull ?? book.list(widget.month).firstOrNull)?.id);
    loadCashBook();
  }

  @override
  void dispose() {
    _amount.dispose();
    _note.dispose();
    super.dispose();
  }

  StaffState? get _member => _memberId == null ? null : _staff.member(_memberId!);

  void _choose(String? id) {
    _memberId = id;
    _whoError = _amountError = null;
    final s = _member;
    if (s == null) return;
    _month = s.countsIn(widget.month);
    _fill(s);
  }

  void _fill(StaffState s) {
    final owed = s.toPayIn(_month);
    _amount.text = owed < 0.005 ? '' : plainMoney(owed);
  }

  Future<void> _pick() async {
    final id = await _pickStaff(context, widget.month, selected: _memberId);
    if (id != null && mounted) setState(() => _choose(id));
  }

  Future<void> _save() async {
    if (_saving) return;
    final s = _member;
    final amount = feeMoney(_amount.text) ?? 0;
    setState(() {
      _whoError = s == null ? 'Choose an employee' : null;
      _amountError = amount <= 0 ? 'Enter the salary paid' : null;
    });
    if (s == null || _amountError != null) return;
    setState(() => _saving = true);
    try {
      final pay = (member: s.member, name: s.name, month: _month, amount: amount);
      await _staff.pay([pay], at: _date, note: _note.text, cashBook: record ? cashBook : null);
      if (mounted) Navigator.pop(context, pay);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final staff = context.watch<StaffController>();
    final t = Theme.of(context).textTheme;
    final side = context.isPhone ? 16.0 : 24.0;
    final s = _member;
    final mo = s?.at(_month);
    final amount = feeMoney(_amount.text) ?? 0;
    final color = staffColors(context).pay;

    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [const Text('Pay salary'), Text(staff.ledger.current?.name ?? '', style: t.labelSmall)],
        ),
      ),
      body: ListView(
        padding: EdgeInsets.fromLTRB(side, 12, side, 16),
        children: [
          if (s == null || mo == null)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 24),
              child: Text('Add an employee first.', style: t.bodyMedium, textAlign: TextAlign.center),
            )
          else ...[
            _Who(
              staff: s,
              month: _month,
              error: _whoError,
              onChange: widget.memberId == null && staff.book.list(widget.month).length > 1 ? _pick : null,
            ),
            const SizedBox(height: 14),
            MonthField(
              label: 'Salary for',
              value: _month,
              months: monthsFor(s),
              onChanged: (m) => setState(() {
                _month = m;
                _fill(s);
              }),
            ),
            const SizedBox(height: 12),
            _Lines(month: mo),
            const SizedBox(height: 16),
            _amountBox(
              context,
              _amount,
              label: 'Amount paid',
              color: color,
              error: _amountError,
              onChanged: (_) => setState(() => _amountError = null),
              onSubmitted: (_) => _save(),
            ),
            if (amount > 0) _After(month: mo, paying: amount),
            const SizedBox(height: 16),
            DayField(label: 'Paid on', value: _date, last: DateTime.now(), onChanged: (d) => setState(() => _date = d)),
            const SizedBox(height: 14),
            TextField(
              controller: _note,
              maxLength: 200,
              textCapitalization: TextCapitalization.sentences,
              decoration: const InputDecoration(labelText: 'Notes (optional)', hintText: 'Cash, bank transfer', counterText: ''),
            ),
            const SizedBox(height: 14),
            cashOutChoice(),
          ],
        ],
      ),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: EdgeInsets.fromLTRB(side, 8, side, 12 + MediaQuery.viewInsetsOf(context).bottom),
          child: DebtButton(
            label: 'Pay salary',
            icon: paySalaryIcon,
            color: color,
            onTap: _saving || s == null || !staff.canEdit ? null : _save,
          ),
        ),
      ),
    );
  }
}

class _Lines extends StatelessWidget {
  final StaffMonth month;

  const _Lines({required this.month});

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final c = context.cash;
    final mo = month;
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
      decoration: BoxDecoration(
        border: Border.all(color: c.hairline),
        borderRadius: BorderRadius.circular(AppTheme.radius),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final (what, v) in payLines(mo)) PayLine(what, v, signed: what != baseLabel(mo)),
          Divider(height: 14, color: c.hairline),
          PayLine('Net payable', mo.due, signed: false, style: t.titleSmall),
          if (mo.paid >= 0.005) PayLine('Paid already', -mo.paid),
        ],
      ),
    );
  }
}

class _After extends StatelessWidget {
  final StaffMonth month;
  final double paying;

  const _After({required this.month, required this.paying});

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final c = context.cash;
    final left = ((month.left * 100).round() - (paying * 100).round()) / 100;
    final next = Fmt.month(monthAfter(month.month, 1));
    final (text, color) = left.abs() < 0.005
        ? ('Paid in full for ${Fmt.month(month.month)}.', c.inText)
        : left > 0
        ? ('${Fmt.money(left)} still owed, carried to $next.', warnColor(context))
        : ('${Fmt.money(-left)} paid ahead, taken off $next.', c.muted);
    return Padding(
      padding: const EdgeInsets.only(top: 8, left: 4),
      child: Text(text, style: t.bodySmall?.copyWith(color: color, fontWeight: FontWeight.w600)),
    );
  }
}

Future<void> openPayAll(BuildContext context, DateTime month) async {
  final staff = context.read<StaffController>();
  final n = await openAdaptive<int>(
    context,
    ChangeNotifierProvider.value(
      value: staff,
      child: PayAllPage(month: month),
    ),
    height: 820,
  );
  if (n != null && n > 0 && context.mounted) toast(context, n == 1 ? 'Salary paid' : 'Paid $n salaries');
}

class PayAllPage extends StatefulWidget {
  final DateTime month;

  const PayAllPage({super.key, required this.month});

  @override
  State<PayAllPage> createState() => _PayAllPageState();
}

class _PayAllPageState extends State<PayAllPage> with CashOutMemory {
  late final List<StaffState> _all = staffOf.book.toPay(widget.month);
  late final Set<String> _on = {for (final s in _all) s.id};
  DateTime _date = DateTime.now();
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    loadCashBook();
  }

  List<StaffState> get _chosen => [for (final s in _all) if (_on.contains(s.id)) s];

  double get _total => _chosen.fold(0, (sum, s) => sum + (s.toPayIn(widget.month) * 100).round()) / 100;

  Future<void> _save() async {
    final chosen = _chosen;
    if (_saving || chosen.isEmpty) return;
    setState(() => _saving = true);
    try {
      await staffOf.pay(
        [
          for (final s in chosen) (member: s.member, name: s.name, month: s.countsIn(widget.month), amount: s.toPayIn(widget.month)),
        ],
        at: _date,
        cashBook: record ? cashBook : null,
      );
      if (mounted) Navigator.pop(context, chosen.length);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final staff = context.watch<StaffController>();
    final t = Theme.of(context).textTheme;
    final c = context.cash;
    final side = context.isPhone ? 16.0 : 24.0;
    final m = widget.month;
    final n = _chosen.length;
    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [const Text('Pay everyone'), Text(Fmt.month(m), style: t.labelSmall)],
        ),
      ),
      body: LazyList(
        padding: EdgeInsets.fromLTRB(side, 12, side, 16),
        head: [
          Text(
            _all.isEmpty
                ? 'Everyone is paid for ${Fmt.month(m)}.'
                : 'Each is paid what is still owed. Untick anyone to pay them on their own later.',
            style: t.bodyMedium?.copyWith(color: c.muted),
          ),
          const SizedBox(height: 10),
        ],
        count: _all.length,
        row: (_, i) {
          final s = _all[i];
          return CardRow(
            index: i,
            count: _all.length,
            divider: Divider(height: 1, indent: 16, color: c.hairline),
            child: CheckboxListTile(
              value: _on.contains(s.id),
              onChanged: (v) => setState(() => v == true ? _on.add(s.id) : _on.remove(s.id)),
              controlAffinity: ListTileControlAffinity.leading,
              title: Text(s.name, maxLines: 1, overflow: TextOverflow.ellipsis),
              subtitle: Text(
                [if (s.member.role.isNotEmpty) s.member.role, s.statusLabelIn(m)].join('  ·  '),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              secondary: Text(Fmt.money(s.toPayIn(m)), style: moneyStyle(t.titleSmall)),
            ),
          );
        },
        tail: [
          const SizedBox(height: 16),
          DayField(label: 'Paid on', value: _date, last: DateTime.now(), onChanged: (d) => setState(() => _date = d)),
          const SizedBox(height: 14),
          cashOutChoice(),
          if (record && staff.cashBooks.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 6, left: 4),
              child: Text('One Cash Out line for each salary.', style: t.bodySmall?.copyWith(color: c.muted)),
            ),
        ],
      ),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: EdgeInsets.fromLTRB(side, 8, side, 12 + MediaQuery.viewInsetsOf(context).bottom),
          child: DebtButton(
            label: n == 0 ? 'Pay everyone' : 'Pay $n, ${Fmt.money(_total)}',
            icon: paySalaryIcon,
            color: staffColors(context).pay,
            onTap: _saving || n == 0 || !staff.canEdit ? null : _save,
          ),
        ),
      ),
    );
  }
}

Future<void> openAdvance(BuildContext context, {String? memberId, required DateTime month}) {
  final staff = context.read<StaffController>();
  return openAdaptive<void>(
    context,
    ChangeNotifierProvider.value(
      value: staff,
      child: AdvancePage(memberId: memberId, month: month),
    ),
    height: 860,
  );
}

class AdvancePage extends StatefulWidget {
  final String? memberId;
  final DateTime month;

  const AdvancePage({super.key, this.memberId, required this.month});

  @override
  State<AdvancePage> createState() => _AdvancePageState();
}

class _AdvancePageState extends State<AdvancePage> with CashOutMemory {
  String? _memberId;
  late DateTime _from = widget.month;
  final _amount = TextEditingController();
  final _each = TextEditingController();
  final _reason = TextEditingController();
  DateTime _date = DateTime.now();
  bool _spread = false;
  String? _whoError, _amountError, _eachError;
  bool _saving = false;

  StaffController get _staff => context.read<StaffController>();

  @override
  void initState() {
    super.initState();
    final book = _staff.book;
    _choose(widget.memberId ?? book.list(widget.month).where((s) => !s.left).firstOrNull?.id);
    loadCashBook();
  }

  @override
  void dispose() {
    for (final c in [_amount, _each, _reason]) {
      c.dispose();
    }
    super.dispose();
  }

  StaffState? get _member => _memberId == null ? null : _staff.member(_memberId!);

  void _choose(String? id) {
    _memberId = id;
    _whoError = null;
    final s = _member;
    if (s != null) _from = s.countsIn(widget.month);
  }

  Future<void> _pick() async {
    final id = await _pickStaff(context, widget.month, selected: _memberId, working: true);
    if (id != null && mounted) setState(() => _choose(id));
  }

  List<(DateTime, int)> _parts(StaffState s, double amount, double? each) {
    final now = DateTime.now();
    final a = StaffAdjustment(
      id: '',
      accountId: '',
      memberId: s.id,
      kind: StaffKind.advance,
      kindCode: StaffKind.advance.name,
      month: _from,
      amount: amount,
      perMonth: each,
      occurredAt: _date,
      createdBy: '',
      createdAt: now,
      updatedAt: now,
    );
    return advanceTakes(a, s.firstMonth, s.lastMonth);
  }

  Future<void> _save() async {
    if (_saving) return;
    final s = _member;
    final amount = feeMoney(_amount.text) ?? 0;
    final each = _spread ? feeMoney(_each.text) : null;
    setState(() {
      _whoError = s == null ? 'Choose an employee' : null;
      _amountError = amount <= 0 ? 'Enter the advance given' : null;
      _eachError = _spread && (each == null || each <= 0)
          ? 'Enter what comes off each month'
          : (_spread && each! >= amount ? 'Less than the advance, or take it all at once' : null);
    });
    if (s == null || _amountError != null || _eachError != null) return;
    setState(() => _saving = true);
    try {
      await _staff.addAdjustment(
        s,
        kind: StaffKind.advance,
        month: _from,
        amount: amount,
        perMonth: each,
        reason: _reason.text,
        at: _date,
        cashBook: record ? cashBook : null,
      );
      if (mounted) Navigator.pop(context);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final staff = context.watch<StaffController>();
    final t = Theme.of(context).textTheme;
    final c = context.cash;
    final side = context.isPhone ? 16.0 : 24.0;
    final s = _member;
    final amount = feeMoney(_amount.text) ?? 0;
    final each = feeMoney(_each.text);
    final color = staffColors(context).advance;
    final parts = s == null || amount <= 0 || (_spread && (each == null || each <= 0))
        ? const <(DateTime, int)>[]
        : _parts(s, amount, _spread ? each : null);
    final out = s?.advanceOutIn(s.thisMonth) ?? 0;

    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [const Text('Give advance'), Text(staff.ledger.current?.name ?? '', style: t.labelSmall)],
        ),
      ),
      body: ListView(
        padding: EdgeInsets.fromLTRB(side, 12, side, 16),
        children: [
          if (s == null)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 24),
              child: Text('Add an employee first.', style: t.bodyMedium, textAlign: TextAlign.center),
            )
          else ...[
            _Who(
              staff: s,
              month: s.countsIn(widget.month),
              error: _whoError,
              onChange: widget.memberId == null && staff.book.list(widget.month).where((x) => !x.left).length > 1
                  ? _pick
                  : null,
            ),
            if (out >= 0.005)
              Padding(
                padding: const EdgeInsets.only(top: 6, left: 12),
                child: Text(
                  '${Fmt.money(out)} of earlier advances is still to come off their pay.',
                  style: t.bodySmall?.copyWith(color: warnColor(context)),
                ),
              ),
            const SizedBox(height: 16),
            _amountBox(
              context,
              _amount,
              label: 'Advance given',
              color: color,
              error: _amountError,
              onChanged: (_) => setState(() => _amountError = null),
            ),
            const SizedBox(height: 16),
            DayField(label: 'Given on', value: _date, last: DateTime.now(), onChanged: (d) => setState(() => _date = d)),
            const SizedBox(height: 16),
            Text('Take it off their pay', style: t.labelLarge),
            const SizedBox(height: 8),
            SegmentedButton<bool>(
              segments: const [
                ButtonSegment(value: false, label: Text('All at once'), icon: Icon(Icons.looks_one_outlined)),
                ButtonSegment(value: true, label: Text('Over months'), icon: Icon(Icons.date_range_outlined)),
              ],
              selected: {_spread},
              onSelectionChanged: (v) => setState(() {
                _spread = v.first;
                _eachError = null;
              }),
            ),
            const SizedBox(height: 14),
            MonthField(
              label: 'From the pay of',
              value: _from,
              months: monthsFor(s),
              onChanged: (m) => setState(() => _from = m),
            ),
            if (_spread) ...[
              const SizedBox(height: 14),
              feeAmountField(
                _each,
                label: 'Taken off each month',
                error: _eachError,
                onChanged: (_) => setState(() => _eachError = null),
              ),
            ],
            if (parts.isNotEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(4, 8, 4, 0),
                child: Text(_spreadText(parts), style: t.bodySmall?.copyWith(color: c.muted)),
              ),
            const SizedBox(height: 14),
            ReasonField(controller: _reason, kind: StaffKind.advance, hint: 'Medical, a wedding, school fees'),
            const SizedBox(height: 14),
            cashOutChoice(),
          ],
        ],
      ),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: EdgeInsets.fromLTRB(side, 8, side, 12 + MediaQuery.viewInsetsOf(context).bottom),
          child: DebtButton(
            label: 'Give advance',
            icon: advanceIcon,
            color: color,
            onTap: _saving || s == null || !staff.canEdit ? null : _save,
          ),
        ),
      ),
    );
  }
}

String _spreadText(List<(DateTime, int)> parts) {
  if (parts.length == 1) return 'Taken off the pay of ${Fmt.month(parts.single.$1)}.';
  final first = parts.first, last = parts.last;
  final odd = last.$2 != first.$2;
  return '${Fmt.money(first.$2 / 100)} a month from ${Fmt.month(first.$1)} to ${Fmt.month(last.$1)}, '
      '${parts.length} months${odd ? ', the last ${Fmt.money(last.$2 / 100)}' : ''}.';
}

Future<void> openAdjust(BuildContext context, StaffState staff, StaffKind kind, DateTime month) {
  final controller = context.read<StaffController>();
  return showDialog<void>(
    context: context,
    builder: (_) => ChangeNotifierProvider.value(
      value: controller,
      child: _AdjustDialog(staff: staff, kind: kind, month: month),
    ),
  );
}

class _AdjustDialog extends StatefulWidget {
  final StaffState staff;
  final StaffKind kind;
  final DateTime month;

  const _AdjustDialog({required this.staff, required this.kind, required this.month});

  @override
  State<_AdjustDialog> createState() => _AdjustDialogState();
}

class _AdjustDialogState extends State<_AdjustDialog> {
  final _value = TextEditingController();
  final _reason = TextEditingController();
  late DateTime _month = widget.staff.countsIn(widget.month);
  String? _error;
  bool _saving = false;

  bool get _days => widget.kind == StaffKind.absence || widget.kind == StaffKind.days;

  @override
  void dispose() {
    _value.dispose();
    _reason.dispose();
    super.dispose();
  }

  (String title, String label, String hint, String button) get _words => switch (widget.kind) {
    StaffKind.bonus => ('Add a bonus', 'Bonus', 'Eid, Diwali, overtime, good work', 'Add bonus'),
    StaffKind.deduction => ('Add a deduction', 'Deduction', 'Damage, a loss, a fine', 'Add deduction'),
    StaffKind.absence => ('Days absent', 'Days absent', 'Sick, leave without pay', 'Cut pay'),
    StaffKind.days => ('Days worked', 'Days worked', 'Week 1, the wedding season', 'Add days'),
    StaffKind.advance => ('Give advance', 'Advance', '', 'Give advance'),
  };

  Future<void> _save() async {
    if (_saving) return;
    final v = feeMoney(_value.text) ?? 0;
    final dim = daysInMonth(_month);
    setState(() {
      _error = v <= 0
          ? (_days ? 'Enter the number of days' : 'Enter the amount')
          : _days && v > dim
          ? '${Fmt.month(_month)} has $dim days'
          : null;
    });
    if (_error != null) return;
    setState(() => _saving = true);
    try {
      await context.read<StaffController>().addAdjustment(
        widget.staff,
        kind: widget.kind,
        month: _month,
        amount: _days ? 0 : v,
        days: _days ? v : 0,
        reason: _reason.text,
        at: DateTime.now(),
      );
      if (mounted) Navigator.pop(context);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final c = context.cash;
    final s = widget.staff;
    final (title, label, hint, button) = _words;
    final v = feeMoney(_value.text) ?? 0;
    final rate = s.salaryIn(_month);
    final dim = daysInMonth(_month);
    final money = switch (widget.kind) {
      StaffKind.absence => s.daily ? rate * v : rate / dim * v,
      StaffKind.days => rate * v,
      _ => v,
    };
    final say = switch (widget.kind) {
      StaffKind.absence =>
        s.daily
            ? 'Cuts ${Fmt.money(rate)} a day.'
            : 'Cuts ${Fmt.money(rate)} ÷ $dim days = ${Fmt.money((rate / dim * 100).round() / 100)} a day.',
      StaffKind.days => 'Paid ${Fmt.money(rate)} a day.',
      StaffKind.bonus => 'Added to the pay of ${Fmt.month(_month)}.',
      _ => 'Taken off the pay of ${Fmt.month(_month)}.',
    };
    return AlertDialog(
      title: Text(title),
      content: SizedBox(
        width: 440,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(s.name, style: t.titleSmall),
              const SizedBox(height: 14),
              if (_days)
                TextField(
                  controller: _value,
                  autofocus: true,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.]'))],
                  onChanged: (_) => setState(() => _error = null),
                  onSubmitted: (_) => _save(),
                  decoration: InputDecoration(labelText: label, errorText: _error, suffixText: 'days'),
                )
              else
                feeAmountField(
                  _value,
                  label: label,
                  error: _error,
                  autofocus: true,
                  onChanged: (_) => setState(() => _error = null),
                  onSubmitted: (_) => _save(),
                ),
              const SizedBox(height: 14),
              MonthField(label: 'In the pay of', value: _month, months: monthsFor(s), onChanged: (m) => setState(() => _month = m)),
              const SizedBox(height: 8),
              Text(
                v > 0 && _days
                    ? '$say ${widget.kind == StaffKind.days ? 'Adds' : 'Takes off'} ${Fmt.money((money * 100).round() / 100)}.'
                    : say,
                style: t.bodySmall?.copyWith(color: c.muted),
              ),
              const SizedBox(height: 14),
              ReasonField(controller: _reason, kind: widget.kind, hint: hint),
            ],
          ),
        ),
      ),
      actions: _actions(context, button, _saving ? null : _save),
    );
  }
}

Future<void> openRaise(BuildContext context, StaffState staff) {
  final controller = context.read<StaffController>();
  return showDialog<void>(
    context: context,
    builder: (_) => _RaiseDialog(controller: controller, staff: staff),
  );
}

class _RaiseDialog extends StatefulWidget {
  final StaffController controller;
  final StaffState staff;

  const _RaiseDialog({required this.controller, required this.staff});

  @override
  State<_RaiseDialog> createState() => _RaiseDialogState();
}

class _RaiseDialogState extends State<_RaiseDialog> {
  final _amount = TextEditingController();
  late final List<DateTime> _months = () {
    final s = widget.staff;
    var to = monthAfter(s.thisMonth, 24);
    final last = s.lastMonth;
    if (last != null && last.isBefore(to)) to = last;
    if (to.isBefore(s.firstMonth)) to = s.firstMonth;
    return [for (var m = s.firstMonth; !m.isAfter(to); m = monthAfter(m, 1)) m];
  }();
  late DateTime _from = () {
    final next = monthAfter(widget.staff.thisMonth, 1);
    return _months.contains(next) ? next : _months.last;
  }();
  String? _error;

  @override
  void dispose() {
    _amount.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final v = feeMoney(_amount.text);
    if (v == null || v < 0) {
      setState(() => _error = widget.staff.daily ? 'Enter the new pay for one day' : 'Enter the new monthly salary');
      return;
    }
    Navigator.pop(context);
    await widget.controller.changeSalary(widget.staff.member, salary: v, fromMonth: _from);
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final c = context.cash;
    final s = widget.staff;
    final before = monthAfter(_from, -1);
    final paid = s.months.where((m) => !m.month.isBefore(_from) && m.paid >= 0.005).length;
    return AlertDialog(
      title: Text(s.daily ? 'Change the daily wage' : 'Raise salary'),
      content: SizedBox(
        width: 440,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('${s.name} is paid ${payText(s.daily, s.salaryNow)} now.', style: t.bodyMedium),
              const SizedBox(height: 14),
              feeAmountField(
                _amount,
                label: s.daily ? 'New pay for one day' : 'New monthly salary',
                error: _error,
                autofocus: true,
                onChanged: (_) => setState(() => _error = null),
                onSubmitted: (_) => _save(),
              ),
              const SizedBox(height: 14),
              MonthField(label: 'From', value: _from, months: _months, onChanged: (m) => setState(() => _from = m)),
              const SizedBox(height: 8),
              Text(
                before.isBefore(s.firstMonth)
                    ? 'From the first month.'
                    : '${Fmt.month(before)} and earlier stay at ${payText(s.daily, s.salaryIn(before))}.',
                style: t.bodySmall?.copyWith(color: c.muted),
              ),
              if (paid > 0)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text(
                    'Salary already paid for those months counts towards the new amount.',
                    style: t.bodySmall?.copyWith(color: warnColor(context)),
                  ),
                ),
            ],
          ),
        ),
      ),
      actions: _actions(context, 'Save', _save),
    );
  }
}

Future<void> openStaffLeave(BuildContext context, StaffState staff) {
  final controller = context.read<StaffController>();
  return showDialog<void>(context: context, builder: (_) => _LeaveDialog(controller: controller, staff: staff));
}

class _LeaveDialog extends StatefulWidget {
  final StaffController controller;
  final StaffState staff;

  const _LeaveDialog({required this.controller, required this.staff});

  @override
  State<_LeaveDialog> createState() => _LeaveDialogState();
}

class _LeaveDialogState extends State<_LeaveDialog> {
  late DateTime _end = widget.staff.today.isBefore(widget.staff.member.joinedOn) ? widget.staff.member.joinedOn : widget.staff.today;

  double get _owed {
    final s = widget.staff;
    final after = StaffState.of(
      s.member.copyWith(leftOn: _end),
      s.person,
      changes: s.changes,
      adjustments: s.adjustments,
      payments: s.payments,
      settings: s.settings,
      now: s.today,
    );
    return after.balanceIn(after.lastMonth ?? after.thisMonth);
  }

  Future<void> _save() async {
    Navigator.pop(context);
    await widget.controller.leave(widget.staff.member, DateTime(_end.year, _end.month, _end.day));
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final c = context.cash;
    final s = widget.staff;
    final owed = _owed;
    return AlertDialog(
      title: Text('${s.name} is leaving'),
      content: SizedBox(
        width: 440,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            DayField(
              label: 'Last day',
              value: _end,
              icon: Icons.logout_rounded,
              first: s.member.joinedOn,
              last: DateTime.now().add(const Duration(days: 366)),
              onChanged: (d) => setState(() => _end = d),
            ),
            const SizedBox(height: 8),
            Text(
              s.daily
                  ? 'Paid for the days worked up to then. Their history stays.'
                  : 'Paid up to that day and not after. Any advance still to come off is taken from the last pay. Their history stays.',
              style: t.bodySmall?.copyWith(color: c.muted),
            ),
            const SizedBox(height: 10),
            Text(
              owed >= 0.005
                  ? 'Still to pay them then: ${Fmt.money(owed)}.'
                  : owed <= -0.005
                  ? 'They will owe you ${Fmt.money(-owed)}.'
                  : 'Nothing will be owed either way.',
              style: t.bodyMedium?.copyWith(
                fontWeight: FontWeight.w600,
                color: owed.abs() < 0.005 ? c.inText : (owed > 0 ? c.outText : warnColor(context)),
              ),
            ),
          ],
        ),
      ),
      actions: _actions(context, 'Employee leaving', _save),
    );
  }
}

Future<void> openPayDay(BuildContext context) {
  final controller = context.read<StaffController>();
  return showDialog<void>(context: context, builder: (_) => _PayDayDialog(controller: controller));
}

class _PayDayDialog extends StatefulWidget {
  final StaffController controller;

  const _PayDayDialog({required this.controller});

  @override
  State<_PayDayDialog> createState() => _PayDayDialogState();
}

class _PayDayDialogState extends State<_PayDayDialog> {
  late int _day = widget.controller.book.settings.payDay;

  Future<void> _save() async {
    Navigator.pop(context);
    if (_day != widget.controller.book.settings.payDay) await widget.controller.setPayDay(_day);
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final c = context.cash;
    return AlertDialog(
      title: const Text('Pay day'),
      content: SizedBox(
        width: 400,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            DropdownButtonFormField<int>(
              initialValue: _day,
              isExpanded: true,
              menuMaxHeight: 360,
              decoration: const InputDecoration(labelText: "A month's salary is paid on", prefixIcon: Icon(Icons.event_outlined)),
              items: [
                for (final d in [StaffSettings.lastDay, for (var i = 1; i <= 28; i++) i])
                  DropdownMenuItem(value: d, child: Text(_capital(payDayText(d)))),
              ],
              onChanged: (d) => setState(() => _day = d ?? _day),
            ),
            const SizedBox(height: 10),
            Text(
              'Until then the main screen shows the month being paid, and a reminder comes on the day for anyone not paid.',
              style: t.bodySmall?.copyWith(color: c.muted),
            ),
          ],
        ),
      ),
      actions: _actions(context, 'Save', _save),
    );
  }
}

String _capital(String s) => s.isEmpty ? s : '${s[0].toUpperCase()}${s.substring(1)}';
