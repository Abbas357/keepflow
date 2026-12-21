import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/theme/app_theme.dart';
import '../../core/utils/formatters.dart';
import '../../core/utils/responsive.dart';
import '../../state/group_controller.dart';
import '../debt/debt_widgets.dart' show DebtButton;
import '../shop/shop_widgets.dart' show amountFormatter, moneyStyle, readAmount;
import '../widgets/common.dart';
import 'group_widgets.dart';

Future<void> openSettleForm(BuildContext context, {String? from, String? to, SettlementLine? line}) {
  final c = context.read<GroupController>();
  if (!c.canEdit) {
    toast(context, 'You can only view this account.');
    return Future.value();
  }
  if (c.book.people.length < 2) {
    toast(context, 'Add someone to the group first.');
    return Future.value();
  }
  return openAdaptive<void>(
    context,
    ChangeNotifierProvider.value(
      value: c,
      child: SettleFormPage(from: from, to: to, line: line),
    ),
    width: 560,
    height: 720,
  );
}

class SettleFormPage extends StatefulWidget {
  final String? from;
  final String? to;
  final SettlementLine? line;

  const SettleFormPage({super.key, this.from, this.to, this.line});

  @override
  State<SettleFormPage> createState() => _SettleFormPageState();
}

class _SettleFormPageState extends State<SettleFormPage> {
  late final GroupController _c = context.read<GroupController>();
  late final GroupBook _book = _c.book;
  late final _old = widget.line?.settlement;
  late String _from, _to;
  final _amount = TextEditingController();
  late final _note = TextEditingController(text: _old?.note ?? '');
  late DateTime _day = dayOf(_old?.occurredAt ?? DateTime.now());

  /// The amount was typed, so picking people does not replace it.
  bool _typed = false;
  String? _amountError, _peopleError;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    final old = _old;
    if (old != null) {
      _from = old.fromId;
      _to = old.toId;
      _amount.text = plain(old.amount);
      _typed = true;
      return;
    }
    final me = _book.me?.id;
    final first =
        _book.suggestions.where((s) => s.from == me || s.to == me).firstOrNull ?? _book.suggestions.firstOrNull;
    _from = widget.from ?? first?.from ?? me ?? _book.people.first.id;
    _to = widget.to ?? first?.to ?? _book.people.firstWhere((p) => p.id != _from).id;
    _fill();
  }

  @override
  void dispose() {
    _amount.dispose();
    _note.dispose();
    super.dispose();
  }

  int get _suggested {
    final s = _book.suggested(_from, _to);
    if (s > 0) return s;
    final owes = -_book.balanceOf(_from).cents, owed = _book.balanceOf(_to).cents;
    return owes > 0 && owed > 0 ? (owes < owed ? owes : owed) : 0;
  }

  void _fill() {
    if (_typed) return;
    final s = _suggested;
    _amount.text = s > 0 ? plain(fromCents(s)) : '';
  }

  void _pick({String? from, String? to}) => setState(() {
    if (from != null) _from = from;
    if (to != null) _to = to;
    _peopleError = null;
    _fill();
  });

  Future<void> _pickDay() async {
    final d = await showDatePicker(
      context: context,
      initialDate: _day,
      firstDate: DateTime(2000),
      lastDate: DateTime(DateTime.now().year + 2),
    );
    if (d != null) setState(() => _day = dayOf(d));
  }

  DateTime get _at {
    final old = _old;
    if (old != null && dayOf(old.occurredAt) == _day) return old.occurredAt;
    if (_day == dayOf(DateTime.now())) return DateTime.now();
    return _day.add(const Duration(hours: 12));
  }

  Future<void> _save() async {
    final amount = readAmount(_amount.text) ?? 0;
    setState(() {
      _amountError = toCents(amount) <= 0 ? 'Enter an amount greater than zero' : null;
      _peopleError = _from == _to ? 'Choose two different people' : null;
    });
    if (_amountError != null || _peopleError != null) return;
    setState(() => _saving = true);
    try {
      await _c.settle(from: _from, to: _to, amount: amount, at: _at, note: _note.text.trim(), old: _old);
      if (mounted) Navigator.pop(context);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _delete() async {
    final ok = await confirm(
      context,
      title: 'Delete this payment?',
      message: 'The two go back to owing what they did before it.',
    );
    if (!ok || !mounted) return;
    await _c.deleteSettlement(_old!);
    if (mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.watch<GroupController>();
    final t = Theme.of(context).textTheme;
    final cash = context.cash;
    final side = context.isPhone ? 16.0 : 24.0;
    final today = dayOf(DateTime.now());
    final people = _book.people;
    final suggested = _book.suggested(_from, _to);
    final amount = toCents(readAmount(_amount.text) ?? 0);
    final before = _old == null ? 0 : toCents(_old.amount);

    String after(String id, int change) {
      final p = _book.person(id)!;
      final cents = _book.balanceOf(id).cents + change;
      if (cents == 0) return '${p.label} ${p.isMe ? 'are' : 'is'} settled up';
      if (p.isMe) return cents > 0 ? 'You get back ${money(cents)}' : 'You owe ${money(cents)}';
      return '${p.name} ${cents > 0 ? 'gets back' : 'owes'} ${money(cents)}';
    }

    final sameAsOld = _old != null && _old.fromId == _from && _old.toId == _to;
    final fromChange = amount - (sameAsOld ? before : 0);
    final toChange = -amount + (sameAsOld ? before : 0);

    Widget person(String label, String value, ValueChanged<String> onPick) => DropdownButtonFormField<String>(
      initialValue: value,
      isExpanded: true,
      decoration: InputDecoration(labelText: label),
      items: [
        for (final p in people)
          DropdownMenuItem(
            value: p.id,
            child: Row(
              children: [
                GroupAvatar(p, radius: 12),
                const SizedBox(width: 10),
                Flexible(child: Text(p.isMe ? '${p.name} (you)' : p.name, overflow: TextOverflow.ellipsis)),
              ],
            ),
          ),
      ],
      onChanged: (v) => v == null ? null : onPick(v),
    );

    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(_old == null ? 'Settle up' : 'Edit payment'),
            Text(c.title, style: t.labelSmall),
          ],
        ),
        actions: [
          if (_old != null)
            IconButton(tooltip: 'Delete', icon: const Icon(Icons.delete_outline_rounded), onPressed: _delete),
          const SizedBox(width: 4),
        ],
      ),
      body: ListView(
        padding: EdgeInsets.fromLTRB(side, 16, side, 16),
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  children: [
                    person('Who paid', _from, (v) => _pick(from: v)),
                    const SizedBox(height: 12),
                    person('Who got it', _to, (v) => _pick(to: v)),
                  ],
                ),
              ),
              const SizedBox(width: 6),
              IconButton(
                tooltip: 'Swap',
                icon: const Icon(Icons.swap_vert_rounded),
                onPressed: () => _pick(from: _to, to: _from),
              ),
            ],
          ),
          if (_peopleError != null)
            Padding(
              padding: const EdgeInsets.only(left: 12, top: 6),
              child: Text(_peopleError!, style: t.bodySmall?.copyWith(color: Theme.of(context).colorScheme.error)),
            ),
          const SizedBox(height: 18),
          TextField(
            controller: _amount,
            autofocus: _old == null && suggested == 0,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            inputFormatters: [amountFormatter],
            style: moneyStyle(t.headlineSmall),
            onChanged: (_) => setState(() {
              _typed = true;
              _amountError = null;
            }),
            decoration: InputDecoration(
              labelText: 'Amount',
              prefixText: Fmt.currency.isEmpty ? null : '${Fmt.currency}  ',
              errorText: _amountError,
              helperText: suggested > 0 ? 'Suggested: ${money(suggested)}' : null,
              suffixIcon: suggested > 0 && amount != suggested
                  ? TextButton(
                      onPressed: () => setState(() {
                        _amount.text = plain(fromCents(suggested));
                        _typed = false;
                      }),
                      child: const Text('Use it'),
                    )
                  : null,
            ),
          ),
          const SizedBox(height: 18),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              ChoiceChip(
                label: const Text('Today'),
                selected: _day == today,
                showCheckmark: false,
                onSelected: (_) => setState(() => _day = today),
              ),
              InputChip(
                avatar: const Icon(Icons.event_rounded, size: 18),
                label: Text(_day == today ? 'Another day' : Fmt.day(_day)),
                selected: _day != today,
                showCheckmark: false,
                onPressed: _pickDay,
              ),
            ],
          ),
          const SizedBox(height: 18),
          TextField(
            controller: _note,
            textCapitalization: TextCapitalization.sentences,
            decoration: const InputDecoration(labelText: 'Note (optional)', hintText: 'Cash, bank transfer'),
          ),
          if (_from != _to && amount > 0) ...[
            const SizedBox(height: 20),
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: Theme.of(context).colorScheme.primary.withValues(alpha: 0.08),
                borderRadius: BorderRadius.circular(AppTheme.radius),
              ),
              child: Row(
                children: [
                  Icon(Icons.info_outline_rounded, color: Theme.of(context).colorScheme.primary),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      'After this\n${after(_from, fromChange)}\n${after(_to, toChange)}',
                      style: t.bodyMedium?.copyWith(color: cash.inText),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: EdgeInsets.fromLTRB(side, 8, side, 12 + MediaQuery.viewInsetsOf(context).bottom),
          child: DebtButton(
            label: _old == null ? 'Record payment' : 'Save changes',
            icon: settleUpIcon,
            color: groupColors(context).settle,
            onTap: _saving || !c.canEdit ? null : _save,
          ),
        ),
      ),
    );
  }
}
