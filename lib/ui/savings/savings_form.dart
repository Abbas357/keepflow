import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../core/theme/app_theme.dart';
import '../../core/utils/calculator.dart';
import '../../core/utils/formatters.dart';
import '../../core/utils/responsive.dart';
import '../../data/models/models.dart';
import '../../state/savings_controller.dart';
import '../debt/debt_widgets.dart' show DebtButton;
import '../entry/calculator_sheet.dart';
import '../widgets/common.dart';
import '../widgets/note_field.dart';
import 'savings_widgets.dart';

Future<void> openSavingsForm(
  BuildContext context, {
  required SavingsKind kind,
  SavingsGoal? goal,
  SavingsEntry? entry,
}) async {
  final savings = context.read<SavingsController>();
  final passed = await openAdaptive<(String, int)>(
    context,
    ChangeNotifierProvider.value(
      value: savings,
      child: SavingsFormPage(kind: kind, goal: goal, entry: entry),
    ),
    height: 760,
  );
  if (passed != null && context.mounted) await _celebrate(context, savings, passed.$1, passed.$2);
}

Future<void> _celebrate(BuildContext context, SavingsController savings, String goalId, int mark) async {
  final g = savings.goal(goalId);
  if (g == null) return;
  if (mark < 100) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Row(
            children: [
              const Icon(Icons.flag_outlined, color: Colors.white, size: 20),
              const SizedBox(width: 10),
              Expanded(child: Text(markText(g, mark))),
            ],
          ),
        ),
      );
    return;
  }
  final finish = await showDialog<bool>(
    context: context,
    builder: (ctx) {
      final t = Theme.of(ctx).textTheme;
      final scheme = Theme.of(ctx).colorScheme;
      return AlertDialog(
        icon: CircleAvatar(
          radius: 30,
          backgroundColor: scheme.primary.withValues(alpha: 0.12),
          child: Icon(Icons.emoji_events_outlined, size: 32, color: scheme.primary),
        ),
        title: Text('You reached ${g.goal.name}', textAlign: TextAlign.center),
        content: Text(
          '${Fmt.money(g.saved)} saved of ${Fmt.money(g.target)}. '
          'Mark it finished to keep it as it is, or keep saving.',
          style: t.bodyMedium,
          textAlign: TextAlign.center,
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Keep saving')),
          FilledButton(
            style: FilledButton.styleFrom(minimumSize: const Size(88, 44)),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Mark finished'),
          ),
        ],
      );
    },
  );
  if (finish == true && savings.canEdit) await savings.setFinished(g.goal, true);
}

class SavingsFormPage extends StatefulWidget {
  final SavingsKind kind;
  final SavingsGoal? goal;
  final SavingsEntry? entry;

  const SavingsFormPage({super.key, required this.kind, this.goal, this.entry});

  @override
  State<SavingsFormPage> createState() => _SavingsFormPageState();
}

class _SavingsFormPageState extends State<SavingsFormPage> {
  late SavingsKind _kind = widget.entry?.kind ?? widget.kind;
  late String? _goalId = widget.entry?.goalId ?? widget.goal?.id;
  late final _amount = TextEditingController(text: widget.entry == null ? '' : _plain(widget.entry!.amount));
  late final _note = TextEditingController(text: widget.entry?.note ?? '');
  late DateTime _date = widget.entry?.occurredAt ?? DateTime.now();
  final _noteFocus = FocusNode();
  List<String> _notes = const [];
  String? _goalError, _amountError;
  bool _saving = false;

  bool get _editing => widget.entry != null;
  bool get _fixed => widget.goal != null || _editing;
  bool get _adding => _kind == SavingsKind.add;

  static String _plain(double v) => v == v.roundToDouble() ? v.toStringAsFixed(0) : v.toString();

  @override
  void initState() {
    super.initState();
    final savings = context.read<SavingsController>();
    final open = savings.book.open.toList();
    if (_goalId == null && open.length == 1) _goalId = open.single.goal.id;
    savings.noteSuggestions().then((n) {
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

  GoalProgress? get _goal => _goalId == null ? null : context.read<SavingsController>().goal(_goalId!);

  /// What is saved, plus this line when it is a withdrawal being changed.
  double _available(GoalProgress g) {
    final e = widget.entry;
    return g.saved + (e != null && !e.isAdd ? e.amount : 0);
  }

  double _after(GoalProgress g, double amount) => g.saved - (widget.entry?.signed ?? 0) + (_adding ? amount : -amount);

  bool _short(GoalProgress g, double amount) {
    final after = _after(g, amount);
    return after < -0.005 && after < g.saved - 0.005;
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
    final d = await showDatePicker(
      context: context,
      initialDate: _date,
      firstDate: DateTime(2000),
      lastDate: DateTime(now.year + 1),
    );
    if (d != null) setState(() => _date = DateTime(d.year, d.month, d.day, _date.hour, _date.minute));
  }

  Future<void> _save() async {
    final savings = context.read<SavingsController>();
    final g = _goal;
    final v = evaluateExpression(_amount.text);
    final amount = v == null ? 0.0 : double.parse(v.toStringAsFixed(2));
    setState(() {
      _goalError = g == null ? 'Choose a goal' : null;
      _amountError = amount <= 0
          ? 'Enter an amount greater than zero'
          : g == null || !_short(g, amount)
          ? null
          : _adding
          ? 'At least ${Fmt.money(widget.entry!.amount - g.saved)}: the rest is already taken out'
          : 'Only ${Fmt.money(_available(g))} is saved in ${g.goal.name}';
    });
    if (_goalError != null || _amountError != null) return;

    setState(() => _saving = true);
    try {
      final entry = widget.entry;
      if (entry != null) {
        await savings.updateEntry(entry.copyWith(amount: amount, occurredAt: _date, note: _note.text.trim()));
        if (mounted) Navigator.pop(context);
        return;
      }
      final mark = await savings.addEntry(goal: g!.goal, kind: _kind, amount: amount, at: _date, note: _note.text);
      if (mounted) Navigator.pop(context, mark == null ? null : (g.goal.id, mark));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _delete() async {
    final savings = context.read<SavingsController>();
    final entry = widget.entry!;
    final g = savings.goal(entry.goalId);
    if (entry.isAdd && g != null && g.saved - entry.amount < -0.005) {
      toast(context, 'Part of this money was taken out. Delete or lower that withdrawal first.');
      return;
    }
    final ok = await confirm(context, title: 'Delete this line?', message: 'What is saved changes to match.');
    if (!ok || !mounted) return;
    await savings.deleteEntry(entry);
    if (mounted) Navigator.pop(context);
  }

  String? _helper(GoalProgress? g, double? amount) {
    if (_amount.text.contains(RegExp(r'[+\-*/×÷−]')) && amount != null) return '= ${Fmt.number(amount)}';
    if (g == null) return null;
    if (amount == null || amount <= 0) {
      return _adding ? null : 'Up to ${Fmt.money(_available(g))} can be taken out';
    }
    final after = _after(g, amount);
    final percent = (after / g.target * 100 + 1e-9).floor();
    return '${g.goal.name} will have ${Fmt.money(after)}, $percent% of the target';
  }

  @override
  Widget build(BuildContext context) {
    final savings = context.watch<SavingsController>();
    final t = Theme.of(context).textTheme;
    final c = context.cash;
    final colors = savingsColors(context);
    final color = _adding ? c.inText : c.outText;
    final button = _adding ? colors.add : colors.withdraw;
    final g = _goal;
    final amount = evaluateExpression(_amount.text);
    final side = context.isPhone ? 16.0 : 24.0;
    final open = savings.book.open.toList();

    final title = _editing
        ? (_adding ? 'Edit money added' : 'Edit money withdrawn')
        : (_adding ? 'Add money' : 'Withdraw money');

    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title),
            Text(savings.ledger.current?.name ?? '', style: t.labelSmall),
          ],
        ),
        actions: [
          if (_editing && savings.canEdit)
            IconButton(
              tooltip: 'Delete',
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
            SegmentedButton<SavingsKind>(
              showSelectedIcon: false,
              style: SegmentedButton.styleFrom(
                selectedBackgroundColor: button,
                selectedForegroundColor: Colors.white,
                textStyle: const TextStyle(fontWeight: FontWeight.w600, fontSize: 15),
              ),
              segments: const [
                ButtonSegment(value: SavingsKind.add, icon: Icon(addIcon, size: 18), label: Text('Add')),
                ButtonSegment(value: SavingsKind.withdraw, icon: Icon(withdrawIcon, size: 18), label: Text('Withdraw')),
              ],
              selected: {_kind},
              onSelectionChanged: (s) => setState(() {
                _kind = s.first;
                _amountError = null;
              }),
            ),
            const SizedBox(height: 18),
          ],
          if (_fixed)
            _GoalLine(goal: g)
          else ...[
            Text('Goal', style: t.labelLarge),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final o in open)
                  ChoiceChip(
                    avatar: Icon(
                      goalIcon(o.goal.icon),
                      size: 18,
                      color: o.goal.id == _goalId ? null : tint(context, o.goal.color),
                    ),
                    label: Text(o.goal.name),
                    selected: o.goal.id == _goalId,
                    showCheckmark: false,
                    onSelected: (_) => setState(() {
                      _goalId = o.goal.id;
                      _goalError = null;
                      _amountError = null;
                    }),
                  ),
              ],
            ),
            if (_goalError != null)
              Padding(
                padding: const EdgeInsets.only(top: 6, left: 12),
                child: Text(_goalError!, style: t.bodySmall?.copyWith(color: Theme.of(context).colorScheme.error)),
              ),
            if (g != null) ...[
              const SizedBox(height: 6),
              Padding(
                padding: const EdgeInsets.only(left: 4),
                child: Text('${Fmt.money(g.saved)} saved of ${Fmt.money(g.target)}', style: t.bodySmall),
              ),
            ],
          ],
          const SizedBox(height: 18),
          TextField(
            controller: _amount,
            autofocus: _fixed && !_editing,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.+\-*/×÷−]'))],
            style: t.headlineMedium?.copyWith(color: color),
            onChanged: (_) => setState(() => _amountError = null),
            onSubmitted: (_) => _save(),
            decoration: InputDecoration(
              labelText: 'Amount',
              labelStyle: TextStyle(color: color, fontWeight: FontWeight.w600),
              floatingLabelStyle: TextStyle(color: color, fontWeight: FontWeight.w600),
              prefixText: Fmt.currency.isEmpty ? null : '${Fmt.currency}  ',
              errorText: _amountError,
              helperText: _helper(g, amount),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(AppTheme.radius),
                borderSide: BorderSide(color: color, width: 1.5),
              ),
              suffixIcon: IconButton(
                tooltip: 'Calculator',
                icon: const Icon(Icons.calculate_outlined),
                onPressed: _calculator,
              ),
            ),
          ),
          const SizedBox(height: 18),
          InkWell(
            onTap: _pickDate,
            borderRadius: BorderRadius.circular(AppTheme.radius),
            child: InputDecorator(
              decoration: InputDecoration(
                labelText: _adding ? 'Added on' : 'Taken out on',
                prefixIcon: const Icon(Icons.calendar_today_outlined),
              ),
              child: Text(Fmt.day(_date)),
            ),
          ),
          const SizedBox(height: 14),
          NoteField(controller: _note, focusNode: _noteFocus, notes: _notes, label: 'Notes (optional)'),
        ],
      ),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: EdgeInsets.fromLTRB(side, 8, side, 12 + MediaQuery.viewInsetsOf(context).bottom),
          child: DebtButton(
            label: _editing ? 'Save changes' : _kind.label,
            icon: _adding ? addIcon : withdrawIcon,
            color: button,
            onTap: _saving || !savings.canEdit ? null : _save,
          ),
        ),
      ),
    );
  }
}

class _GoalLine extends StatelessWidget {
  final GoalProgress? goal;

  const _GoalLine({required this.goal});

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final g = goal;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.primary.withValues(alpha: 0.06),
        borderRadius: BorderRadius.circular(AppTheme.radius),
      ),
      child: Row(
        children: [
          if (g != null) GoalBadge(g.goal, size: 36),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(g?.goal.name ?? 'Deleted goal', style: t.titleMedium, overflow: TextOverflow.ellipsis),
                if (g != null) Text('${Fmt.money(g.saved)} saved of ${Fmt.money(g.target)}', style: t.bodySmall),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
