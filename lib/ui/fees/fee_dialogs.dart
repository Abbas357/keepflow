import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../core/theme/app_theme.dart';
import '../../core/utils/calculator.dart';
import '../../core/utils/formatters.dart';
import '../../data/models/models.dart';
import '../../state/fee_controller.dart';
import '../widgets/note_field.dart';
import 'fee_widgets.dart';

double? feeMoney(String text) {
  final v = evaluateExpression(text);
  return v == null ? null : double.parse(v.toStringAsFixed(2));
}

String plainMoney(double v) => v == v.roundToDouble() ? v.toStringAsFixed(0) : v.toStringAsFixed(2);

TextField feeAmountField(
  TextEditingController c, {
  required String label,
  String? error,
  String? helper,
  bool autofocus = false,
  ValueChanged<String>? onChanged,
  ValueChanged<String>? onSubmitted,
}) => TextField(
  controller: c,
  autofocus: autofocus,
  keyboardType: const TextInputType.numberWithOptions(decimal: true),
  inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.+\-*/×÷−]'))],
  onChanged: onChanged,
  onSubmitted: onSubmitted,
  decoration: InputDecoration(
    labelText: label,
    prefixText: Fmt.currency.isEmpty ? null : '${Fmt.currency}  ',
    errorText: error,
    helperText: helper,
    helperMaxLines: 2,
  ),
);

class DueDayField extends StatelessWidget {
  final int value;
  final ValueChanged<int> onChanged;

  const DueDayField({super.key, required this.value, required this.onChanged});

  @override
  Widget build(BuildContext context) => DropdownButtonFormField<int>(
    initialValue: value,
    isExpanded: true,
    menuMaxHeight: 360,
    decoration: const InputDecoration(labelText: 'Due each month on', prefixIcon: Icon(Icons.event_repeat_outlined)),
    items: [
      const DropdownMenuItem(value: FeeGroup.joiningDay, child: Text('The day each member joined')),
      for (var d = 1; d <= 28; d++) DropdownMenuItem(value: d, child: Text('The ${dueDayText(d).substring(4)}')),
      const DropdownMenuItem(value: 31, child: Text('The last day')),
    ],
    onChanged: (v) => onChanged(v ?? value),
  );
}

List<Widget> _actions(BuildContext context, String label, VoidCallback? onSave) => [
  TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
  FilledButton(
    style: FilledButton.styleFrom(minimumSize: const Size(88, 44)),
    onPressed: onSave,
    child: Text(label),
  ),
];

List<DateTime> _monthsAround(DateTime now, {DateTime? first, DateTime? last}) {
  var from = monthAfter(now, -12);
  if (first != null && from.isBefore(first)) from = first;
  var to = monthAfter(now, 24);
  if (last != null && last.isBefore(to)) to = last;
  if (to.isBefore(from)) to = from;
  return [for (var m = from; !m.isAfter(to); m = monthAfter(m, 1)) m];
}

DateTime _nextOr(List<DateTime> months, DateTime now) =>
    months.contains(monthAfter(now, 1)) ? monthAfter(now, 1) : (months.contains(now) ? now : months.last);

Widget _fromField(List<DateTime> months, DateTime value, ValueChanged<DateTime> onChanged) => DropdownButtonFormField<DateTime>(
  initialValue: value,
  isExpanded: true,
  menuMaxHeight: 360,
  decoration: const InputDecoration(labelText: 'From', prefixIcon: Icon(Icons.event_outlined)),
  items: [for (final m in months) DropdownMenuItem(value: m, child: Text(Fmt.month(m)))],
  onChanged: (m) => onChanged(m ?? value),
);

/// Its fee from the start can only change while nobody is in it; after that, Change the fee sets a new one from a month.
Future<FeeGroup?> openGroupForm(BuildContext context, {FeeGroup? group}) {
  final fees = context.read<FeeController>();
  return showDialog<FeeGroup>(context: context, builder: (_) => _GroupDialog(fees: fees, group: group));
}

class _GroupDialog extends StatefulWidget {
  final FeeController fees;
  final FeeGroup? group;

  const _GroupDialog({required this.fees, this.group});

  @override
  State<_GroupDialog> createState() => _GroupDialogState();
}

class _GroupDialogState extends State<_GroupDialog> {
  late final _name = TextEditingController(text: widget.group?.name ?? '');
  late final _fee = TextEditingController(text: widget.group == null ? '' : plainMoney(widget.group!.fee));
  late int _dueDay = widget.group?.dueDay ?? 10;
  late final bool _feeFixed = widget.group != null && widget.fees.book.used(widget.group!.id);
  String? _nameError, _feeError;

  @override
  void dispose() {
    _name.dispose();
    _fee.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final name = _name.text.trim();
    final fee = _feeFixed ? widget.group!.fee : feeMoney(_fee.text);
    setState(() {
      _nameError = name.isEmpty ? 'Name the group, such as Class 5 or Morning batch' : null;
      _feeError = fee == null || fee < 0 ? 'Enter the monthly fee' : null;
    });
    if (_nameError != null || _feeError != null) return;
    final g = widget.group;
    final nav = Navigator.of(context);
    if (g == null) {
      nav.pop(await widget.fees.addGroup(name, fee!, _dueDay));
    } else {
      final changed = g.copyWith(name: name, fee: fee, dueDay: _dueDay);
      await widget.fees.updateGroup(changed);
      nav.pop(changed);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final c = context.cash;
    final g = widget.group;
    return AlertDialog(
      title: Text(g == null ? 'New group' : 'Edit group'),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextField(
                controller: _name,
                autofocus: true,
                maxLength: 80,
                textCapitalization: TextCapitalization.words,
                onChanged: (_) => setState(() => _nameError = null),
                decoration: InputDecoration(
                  labelText: 'Group',
                  hintText: 'Class 5, Morning batch, Gold plan',
                  counterText: '',
                  errorText: _nameError,
                  prefixIcon: const Icon(groupIcon),
                ),
              ),
              const SizedBox(height: 14),
              if (_feeFixed)
                Text(
                  'The fee is ${Fmt.money(widget.fees.book.feeNow(g!.id))} a month now. To set a new fee from a month, '
                  'use Change the fee.',
                  style: t.bodySmall?.copyWith(color: c.muted),
                )
              else
                feeAmountField(
                  _fee,
                  label: 'Monthly fee',
                  error: _feeError,
                  onChanged: (_) => setState(() => _feeError = null),
                ),
              const SizedBox(height: 14),
              DueDayField(value: _dueDay, onChanged: (v) => setState(() => _dueDay = v)),
            ],
          ),
        ),
      ),
      actions: _actions(context, g == null ? 'Add group' : 'Save', _save),
    );
  }
}

/// Earlier months and members with a fee of their own keep theirs.
Future<void> openGroupFee(BuildContext context, FeeGroup group) {
  final fees = context.read<FeeController>();
  return showDialog<void>(context: context, builder: (_) => _GroupFeeDialog(fees: fees, group: group));
}

class _GroupFeeDialog extends StatefulWidget {
  final FeeController fees;
  final FeeGroup group;

  const _GroupFeeDialog({required this.fees, required this.group});

  @override
  State<_GroupFeeDialog> createState() => _GroupFeeDialogState();
}

class _GroupFeeDialogState extends State<_GroupFeeDialog> {
  final _amount = TextEditingController();
  late final DateTime _now = monthOf(widget.fees.book.today);
  late final List<DateTime> _months = _monthsAround(_now);
  late DateTime _from = _nextOr(_months, _now);
  String? _error;

  @override
  void dispose() {
    _amount.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final v = feeMoney(_amount.text);
    if (v == null || v < 0) {
      setState(() => _error = 'Enter the new monthly fee');
      return;
    }
    Navigator.pop(context);
    await widget.fees.changeGroupFee(widget.group, amount: v, fromMonth: _from);
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final c = context.cash;
    final book = widget.fees.book;
    final g = widget.group;
    final members = [for (final m in book.members) if (!m.left && m.group?.id == g.id) m];
    final onGroup = members.where((m) => onGroupFee(m.member, m.changes, _from)).length;
    final own = members.length - onGroup;
    final before = book.rules.feeIn(g.id, monthAfter(_from, -1));
    return AlertDialog(
      title: Text('Change the fee of ${g.name}'),
      content: SizedBox(
        width: 440,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('The fee is ${Fmt.money(book.feeNow(g.id))} a month now.', style: t.bodyMedium),
            const SizedBox(height: 16),
            feeAmountField(
              _amount,
              label: 'New monthly fee',
              error: _error,
              autofocus: true,
              onChanged: (_) => setState(() => _error = null),
              onSubmitted: (_) => _save(),
            ),
            const SizedBox(height: 14),
            _fromField(_months, _from, (m) => setState(() => _from = m)),
            const SizedBox(height: 10),
            Text(
              '${Fmt.month(monthAfter(_from, -1))} and earlier stay at ${Fmt.money(before)}.',
              style: t.bodySmall?.copyWith(color: c.muted),
            ),
            const SizedBox(height: 4),
            Text(
              [
                onGroup == 1 ? '1 member pays the new fee.' : '$onGroup members pay the new fee.',
                if (own > 0) own == 1 ? '1 with a fee of their own keeps it.' : '$own with a fee of their own keep theirs.',
              ].join(' '),
              style: t.bodySmall?.copyWith(color: c.muted),
            ),
          ],
        ),
      ),
      actions: _actions(context, 'Change fee', _save),
    );
  }
}

Future<void> openMemberFee(BuildContext context, MemberState member) {
  final fees = context.read<FeeController>();
  return showDialog<void>(context: context, builder: (_) => _MemberFeeDialog(fees: fees, member: member));
}

class _MemberFeeDialog extends StatefulWidget {
  final FeeController fees;
  final MemberState member;

  const _MemberFeeDialog({required this.fees, required this.member});

  @override
  State<_MemberFeeDialog> createState() => _MemberFeeDialogState();
}

class _MemberFeeDialogState extends State<_MemberFeeDialog> {
  final _amount = TextEditingController();
  late final DateTime _now = widget.member.dues.thisMonth;
  late final List<DateTime> _months = _monthsAround(
    _now,
    first: widget.member.plan.firstMonth,
    last: widget.member.plan.lastMonth,
  );
  late DateTime _from = _nextOr(_months, _now);
  late bool _own = widget.member.onGroupFeeNow;
  String? _error;

  @override
  void dispose() {
    _amount.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final v = feeMoney(_amount.text);
    if (_own && (v == null || v < 0)) {
      setState(() => _error = 'Enter their monthly fee');
      return;
    }
    Navigator.pop(context);
    await widget.fees.changeFee(widget.member.member, amount: _own ? v : null, fromMonth: _from);
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final c = context.cash;
    final s = widget.member;
    final group = widget.fees.book.group(groupIn(s.member, s.changes, _from));
    final groupFee = group == null ? 0.0 : widget.fees.book.rules.feeIn(group.id, _from);
    final before = s.plan.amountIn(monthAfter(_from, -1));
    final paidAhead = s.dues.months.where((m) => !m.month.isBefore(_from) && m.paid >= 0.005).length;
    return AlertDialog(
      title: const Text('Change the fee'),
      content: SizedBox(
        width: 440,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                '${s.name} pays ${Fmt.money(s.feeNow)} a month now, '
                '${s.onGroupFeeNow ? 'the fee of ${s.group?.name ?? 'their group'}' : 'a fee of their own'}.',
                style: t.bodyMedium,
              ),
              const SizedBox(height: 14),
              SegmentedButton<bool>(
                segments: const [
                  ButtonSegment(value: true, label: Text('Their own fee'), icon: Icon(Icons.sell_outlined)),
                  ButtonSegment(value: false, label: Text("The group's fee"), icon: Icon(groupIcon)),
                ],
                selected: {_own},
                onSelectionChanged: (v) => setState(() => _own = v.first),
              ),
              const SizedBox(height: 14),
              if (_own)
                feeAmountField(
                  _amount,
                  label: 'Their monthly fee',
                  helper: 'A discount, a scholarship or a different fee. Changes to the group fee no longer count for them.',
                  error: _error,
                  autofocus: true,
                  onChanged: (_) => setState(() => _error = null),
                  onSubmitted: (_) => _save(),
                )
              else
                Text(
                  'Back to ${Fmt.money(groupFee)} a month, the fee of ${group?.name ?? 'their group'}, '
                  'and any change to it from then on.',
                  style: t.bodyMedium,
                ),
              const SizedBox(height: 14),
              _fromField(_months, _from, (m) => setState(() => _from = m)),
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
                    'Money already paid for those months counts towards the new fee.',
                    style: t.bodySmall?.copyWith(color: warnColor(context)),
                  ),
                ),
            ],
          ),
        ),
      ),
      actions: _actions(context, 'Change fee', _save),
    );
  }
}

Future<void> openMove(BuildContext context, MemberState member) {
  final fees = context.read<FeeController>();
  return showDialog<void>(context: context, builder: (_) => _MoveDialog(fees: fees, member: member));
}

class _MoveDialog extends StatefulWidget {
  final FeeController fees;
  final MemberState member;

  const _MoveDialog({required this.fees, required this.member});

  @override
  State<_MoveDialog> createState() => _MoveDialogState();
}

class _MoveDialogState extends State<_MoveDialog> {
  late final DateTime _now = widget.member.dues.thisMonth;
  late final List<DateTime> _months = _monthsAround(
    _now,
    first: widget.member.plan.firstMonth,
    last: widget.member.plan.lastMonth,
  );
  late DateTime _from = _nextOr(_months, _now);
  late String? _to = _others.firstOrNull?.id;

  List<FeeGroup> get _others => [
    for (final g in widget.fees.book.groups)
      if (g.id != groupIn(widget.member.member, widget.member.changes, _from)) g,
  ];

  Future<void> _save() async {
    final to = _to;
    if (to == null) return;
    Navigator.pop(context);
    await widget.fees.move(widget.member.member, groupId: to, fromMonth: _from);
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final c = context.cash;
    final s = widget.member;
    final book = widget.fees.book;
    final others = _others;
    if (_to != null && !others.any((g) => g.id == _to)) _to = others.firstOrNull?.id;
    final to = _to == null ? null : book.group(_to!);
    final from = book.group(groupIn(s.member, s.changes, _from));
    final own = !onGroupFee(s.member, s.changes, _from);
    return AlertDialog(
      title: Text('Move ${s.name}'),
      content: SizedBox(
        width: 440,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (others.isEmpty)
              Text('There is no other group yet. Add one first.', style: t.bodyMedium)
            else ...[
              Text('${s.name} is in ${from?.name ?? 'a group'} now.', style: t.bodyMedium),
              const SizedBox(height: 16),
              DropdownButtonFormField<String>(
                initialValue: _to,
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'To', prefixIcon: Icon(groupIcon)),
                items: [for (final g in others) DropdownMenuItem(value: g.id, child: Text(g.name))],
                onChanged: (v) => setState(() => _to = v ?? _to),
              ),
              const SizedBox(height: 14),
              _fromField(_months, _from, (m) => setState(() => _from = m)),
              const SizedBox(height: 10),
              if (to != null)
                Text(
                  own
                      ? 'They keep their own fee of ${Fmt.money(s.plan.amountIn(_from))}.'
                      : 'From ${Fmt.month(_from)} they pay ${Fmt.money(book.rules.feeIn(to.id, _from))} a month, the fee of ${to.name}. '
                            'Earlier months stay as they were.',
                  style: t.bodySmall?.copyWith(color: c.muted),
                ),
              if (to != null && to.dueDay != from?.dueDay)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text(
                    'Fees in ${to.name} are due ${to.dueDay == FeeGroup.joiningDay ? 'on the day each joined' : 'on ${dueDayText(to.dueDay)}'}.',
                    style: t.bodySmall?.copyWith(color: c.muted),
                  ),
                ),
            ],
          ],
        ),
      ),
      actions: _actions(context, 'Move', others.isEmpty ? null : _save),
    );
  }
}

/// The fee is owed to the end of that month and not after, and their history stays.
Future<bool> openLeave(BuildContext context, MemberState member) async {
  final fees = context.read<FeeController>();
  return await showDialog<bool>(context: context, builder: (_) => _LeaveDialog(fees: fees, member: member)) ?? false;
}

class _LeaveDialog extends StatefulWidget {
  final FeeController fees;
  final MemberState member;

  const _LeaveDialog({required this.fees, required this.member});

  @override
  State<_LeaveDialog> createState() => _LeaveDialogState();
}

class _LeaveDialogState extends State<_LeaveDialog> {
  late DateTime _end = widget.member.today.isBefore(widget.member.member.joinedOn)
      ? widget.member.member.joinedOn
      : widget.member.today;

  (MonthlyDues, double) get _after {
    final s = widget.member;
    final plan = DuePlan(start: s.plan.start, end: _end, dueDay: s.plan.dueDay, amount: s.plan.amount, changes: s.plan.changes);
    final last = monthOf(_end).isAfter(s.dues.thisMonth) ? _end : s.today;
    final dues = MonthlyDues.of(plan, [
      for (final p in s.payments)
        if (p.chargeId == null) (p.id, p.occurredAt, p.amount),
    ], now: last);
    final charges = s.charges.where((c) => !c.settled && c.owedBy(last)).fold(0.0, (sum, c) => sum + c.left);
    return (dues, charges);
  }

  Future<void> _pick() async {
    final d = await showDatePicker(
      context: context,
      initialDate: _end,
      firstDate: widget.member.member.joinedOn,
      lastDate: DateTime.now().add(const Duration(days: 366)),
      helpText: 'Last day',
    );
    if (d != null) setState(() => _end = d);
  }

  Future<void> _save() async {
    Navigator.pop(context, true);
    await widget.fees.leave(widget.member.member, _end);
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final c = context.cash;
    final s = widget.member;
    final (after, charges) = _after;
    final owed = after.owed + charges;
    return AlertDialog(
      title: Text('${s.name} is leaving'),
      content: SizedBox(
        width: 440,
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
              'The fee is owed up to the end of ${Fmt.month(_end)} and not after. Their history stays.',
              style: t.bodySmall?.copyWith(color: c.muted),
            ),
            const SizedBox(height: 10),
            Text(
              owed >= 0.005 ? 'Still owed then: ${Fmt.money(owed)}.' : 'Nothing will be owed.',
              style: t.bodyMedium?.copyWith(fontWeight: FontWeight.w600, color: owed >= 0.005 ? c.outText : c.inText),
            ),
          ],
        ),
      ),
      actions: _actions(context, 'Member leaving', _save),
    );
  }
}

Future<void> openChargeForm(BuildContext context, {MemberState? member, FeeGroup? group}) {
  assert((member == null) != (group == null));
  final fees = context.read<FeeController>();
  return showDialog<void>(context: context, builder: (_) => _ChargeDialog(fees: fees, member: member, group: group));
}

class _ChargeDialog extends StatefulWidget {
  final FeeController fees;
  final MemberState? member;
  final FeeGroup? group;

  const _ChargeDialog({required this.fees, this.member, this.group});

  @override
  State<_ChargeDialog> createState() => _ChargeDialogState();
}

class _ChargeDialogState extends State<_ChargeDialog> {
  final _what = TextEditingController();
  final _whatFocus = FocusNode();
  final _amount = TextEditingController();
  late DateTime _date = widget.fees.book.today;
  List<String> _used = const [];
  String? _whatError, _amountError;

  static const _usual = ['Admission', 'Exam fee', 'Uniform', 'Books', 'Registration', 'Late fee', 'Annual charges', 'Trip'];

  List<MemberState> get _members => widget.member != null
      ? [widget.member!]
      : [for (final m in widget.fees.book.members) if (!m.left && m.group?.id == widget.group!.id) m];

  @override
  void initState() {
    super.initState();
    widget.fees.chargeSuggestions().then((n) {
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
    final d = await showDatePicker(
      context: context,
      initialDate: _date,
      firstDate: DateTime(2000),
      lastDate: DateTime.now().add(const Duration(days: 366)),
      helpText: 'Owed from',
    );
    if (d != null) setState(() => _date = d);
  }

  Future<void> _save() async {
    final v = feeMoney(_amount.text);
    final members = _members;
    setState(() {
      _whatError = _what.text.trim().isEmpty ? 'Say what it is for' : null;
      _amountError = v == null || v <= 0 ? 'Enter the amount' : null;
    });
    if (_whatError != null || _amountError != null || members.isEmpty) return;
    Navigator.pop(context);
    await widget.fees.addCharges([for (final m in members) m.member], what: _what.text, amount: v!, dueOn: _date);
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final c = context.cash;
    final n = _members.length;
    final group = widget.group;
    return AlertDialog(
      title: Text(group == null ? 'A charge for ${widget.member!.name}' : 'A charge for ${group.name}'),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              NoteField(controller: _what, focusNode: _whatFocus, notes: _used, label: 'What for', hint: 'Admission, exam fee'),
              if (_whatError != null)
                Padding(
                  padding: const EdgeInsets.only(left: 12, top: 4),
                  child: Text(_whatError!, style: TextStyle(color: Theme.of(context).colorScheme.error, fontSize: 12)),
                ),
              const SizedBox(height: 14),
              feeAmountField(
                _amount,
                label: group == null ? 'Amount' : 'Amount for each member',
                error: _amountError,
                onChanged: (_) => setState(() => _amountError = null),
              ),
              const SizedBox(height: 14),
              InkWell(
                onTap: _pick,
                borderRadius: BorderRadius.circular(AppTheme.radius),
                child: InputDecorator(
                  decoration: const InputDecoration(labelText: 'Owed from', prefixIcon: Icon(Icons.calendar_today_outlined)),
                  child: Text(Fmt.day(_date)),
                ),
              ),
              const SizedBox(height: 10),
              Text(
                group == null
                    ? 'Owed once, on top of the monthly fee, until it is paid.'
                    : n == 0
                    ? 'Nobody is in ${group.name} now.'
                    : 'Each of the $n ${n == 1 ? 'member' : 'members'} in ${group.name} owes it once, until it is paid.',
                style: t.bodySmall?.copyWith(color: c.muted),
              ),
            ],
          ),
        ),
      ),
      actions: _actions(context, 'Add charge', n == 0 ? null : _save),
    );
  }
}
