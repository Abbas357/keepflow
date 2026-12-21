import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../core/theme/app_theme.dart';
import '../../core/utils/calculator.dart';
import '../../core/utils/formatters.dart';
import '../../core/utils/responsive.dart';
import '../../data/models/models.dart';
import '../../services/contact_picker.dart';
import '../../services/notifier.dart';
import '../../state/debts.dart';
import '../../state/ledger_controller.dart';
import '../../state/settings_controller.dart';
import '../entry/calculator_sheet.dart';
import '../people/person_fields.dart';
import '../widgets/common.dart';
import '../widgets/note_field.dart';
import 'debt_widgets.dart';

const debtEmailHelp = 'If they use Cash Flow with this email, they get a notification of what is owed and when.';

Future<void> openDebtForm(BuildContext context, {required DebtKind kind, Person? person, DebtEntry? entry}) =>
    openAdaptive<void>(context, DebtFormPage(kind: kind, person: person, entry: entry), height: 780);

class DebtFormPage extends StatefulWidget {
  final DebtKind kind;
  final Person? person;
  final DebtEntry? entry;

  const DebtFormPage({super.key, required this.kind, this.person, this.entry});

  @override
  State<DebtFormPage> createState() => _DebtFormPageState();
}

class _DebtFormPageState extends State<DebtFormPage> {
  late DebtKind _kind = widget.entry?.kind ?? widget.kind;
  late Person? _person = widget.person;
  late final _name = TextEditingController(text: _person?.name ?? '');
  late final _email = TextEditingController(text: _person?.email ?? '');
  late final _phone = TextEditingController(text: _person?.phone ?? '');
  late final _amount = TextEditingController(text: widget.entry == null ? '' : _plain(widget.entry!.amount));
  late final _note = TextEditingController(text: widget.entry?.note ?? '');
  late DateTime _date = widget.entry?.occurredAt ?? DateTime.now();
  late DateTime? _due = widget.entry?.dueOn;
  final _nameFocus = FocusNode();
  final _noteFocus = FocusNode();
  List<String> _notes = const [];
  String? _nameError, _emailError, _amountError;
  bool _saving = false;

  bool get _editing => widget.entry != null;
  bool get _settling => _kind == DebtKind.settle;
  bool get _fixed => widget.person != null || _editing;

  static String _plain(double v) => v == v.roundToDouble() ? v.toStringAsFixed(0) : v.toString();

  @override
  void initState() {
    super.initState();
    final ledger = context.read<LedgerController>();
    if (_editing) _person ??= ledger.people.where((p) => p.id == widget.entry!.personId).firstOrNull;
    if (_settling && !_editing) _fillOwed();
    final account = ledger.current?.id;
    if (account != null) {
      ledger.repo.debtNoteSuggestions(account).then((n) {
        if (mounted) setState(() => _notes = n);
      });
    }
  }

  @override
  void dispose() {
    for (final c in [_name, _email, _phone, _amount, _note]) {
      c.dispose();
    }
    _nameFocus.dispose();
    _noteFocus.dispose();
    super.dispose();
  }

  PersonDebt? get _debt {
    final p = _person;
    return p == null ? null : context.read<LedgerController>().debts.person(p.id);
  }

  /// Above zero they owe me; below zero I owe them.
  double get _owed => _debt?.balance ?? 0;

  void _fillOwed() {
    final owed = _owed.abs();
    _amount.text = owed < 0.005 ? '' : _plain(double.parse(owed.toStringAsFixed(2)));
  }

  void _choose(Person p) {
    setState(() {
      _person = p;
      _name.text = p.name;
      _email.text = p.email;
      _phone.text = p.phone;
      _nameError = null;
      _emailError = null;
      if (_settling) _fillOwed();
    });
  }

  Person? _known(String name) {
    final q = name.trim().toLowerCase();
    if (q.isEmpty) return null;
    return context.read<LedgerController>().people.where((p) => p.name.trim().toLowerCase() == q).firstOrNull;
  }

  void _typed(String name) {
    final known = _known(name);
    setState(() {
      _nameError = null;
      if (known != null && known.id != _person?.id) {
        _person = known;
        _email.text = known.email;
        _phone.text = known.phone;
      } else if (known == null && _person != null) {
        // Their phone and email were filled in for them, not for someone new.
        _person = null;
        _email.clear();
        _phone.clear();
      }
    });
  }

  Future<void> _pickContact({bool email = false}) async {
    final picked = await ContactPicker.pick(email: email);
    if (picked == null || !mounted) return;
    final known = email ? null : _known(picked.name);
    if (known != null) {
      _choose(known);
      if (picked.phone.isNotEmpty && known.phone.isEmpty) _phone.text = picked.phone;
      return;
    }
    setState(() {
      if (picked.name.isNotEmpty && (!email || _name.text.trim().isEmpty)) {
        _name.text = picked.name.length > 100 ? picked.name.substring(0, 100) : picked.name;
        if (_person != null) {
          _email.clear();
          _phone.clear();
        }
        _person = null;
      }
      if (picked.phone.isNotEmpty) _phone.text = picked.phone;
      if (picked.email.isNotEmpty) _email.text = picked.email;
      _nameError = null;
      _emailError = null;
    });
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
      lastDate: DateTime(now.year + 5),
    );
    if (d != null) setState(() => _date = DateTime(d.year, d.month, d.day, _date.hour, _date.minute));
  }

  Future<void> _pickDue() async {
    final now = DateTime.now();
    final d = await showDatePicker(
      context: context,
      helpText: 'Due back on',
      initialDate: _due ?? dayOf(_date).add(const Duration(days: 7)),
      firstDate: DateTime(2000),
      lastDate: DateTime(now.year + 10),
    );
    if (d != null) setState(() => _due = dayOf(d));
  }

  DateTime _after({int days = 0, int months = 0}) => DateTime(_date.year, _date.month + months, _date.day + days);

  Future<void> _save() async {
    final ledger = context.read<LedgerController>();
    final settings = context.read<SettingsController>();
    final name = _name.text.trim();
    final email = _email.text.trim().toLowerCase();
    final phone = _phone.text.trim();
    final v = evaluateExpression(_amount.text);
    setState(() {
      _nameError = _fixed || _person != null || name.isNotEmpty ? null : (_settling ? 'Choose who' : 'Enter a name');
      _emailError = email.isNotEmpty && !looksLikeEmail(email) ? 'That does not look like an email address' : null;
      _amountError = v == null || v <= 0 ? 'Enter an amount greater than zero' : null;
    });
    if (_nameError != null || _emailError != null || _amountError != null) return;
    final amount = double.parse(v!.toStringAsFixed(2));

    setState(() => _saving = true);
    try {
      final entry = widget.entry;
      if (entry != null) {
        await ledger.updateDebt(
          entry.copyWith(amount: amount, occurredAt: _date, note: _note.text.trim(), dueOn: _due, clearDue: _due == null),
        );
      } else {
        var person = _person ?? _known(name);
        if (person == null) {
          person = await ledger.addPerson(name: name, email: email, phone: phone);
        } else if (!_fixed && !_settling && (person.email != email || person.phone != phone)) {
          person = person.copyWith(email: email, phone: phone);
          await ledger.updatePerson(person);
        }
        await ledger.addDebt(
          person: person,
          kind: _kind,
          amount: amount,
          at: _date,
          dueOn: _settling ? null : _due,
          note: _note.text.trim(),
        );
      }
      // Asked here, after a tap, which is when a browser shows its question.
      if (_due != null && !_settling && settings.remindMe) unawaited(Notifier.requestPermission());
      if (mounted) Navigator.pop(context);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _delete() async {
    final ledger = context.read<LedgerController>();
    final ok = await confirm(context, title: 'Delete this line?', message: 'What is owed changes to match.');
    if (!ok || !mounted) return;
    await ledger.deleteDebt(widget.entry!);
    if (mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final (account, canEdit, people) = context.select<LedgerController, (String, bool, List<Person>)>(
      (l) => (l.current?.name ?? '', l.canEditDebts, l.people),
    );
    final t = Theme.of(context).textTheme;
    final c = context.cash;
    final colors = debtColors(context);
    final owed = _owed;
    // Money out is red, money in green; a settle follows the way it moves.
    final isOut = switch (_kind) {
      DebtKind.give => true,
      DebtKind.take => false,
      DebtKind.settle => _editing ? !widget.entry!.isIn : owed < 0,
    };
    final color = isOut ? c.outText : c.inText;
    final button = switch (_kind) {
      DebtKind.give => colors.give,
      DebtKind.take => colors.take,
      DebtKind.settle => colors.settle,
    };
    final who = _name.text.trim().isEmpty ? 'they' : _name.text.trim();
    final amount = evaluateExpression(_amount.text);
    final side = context.isPhone ? 16.0 : 24.0;

    final title = switch (_kind) {
      DebtKind.give => _editing ? 'Edit money given' : 'Give money',
      DebtKind.take => _editing ? 'Edit money taken' : 'Take money',
      DebtKind.settle => _editing ? 'Edit payment' : 'Settle',
    };

    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [Text(title), Text(account, style: t.labelSmall)],
        ),
        actions: [
          if (_editing && canEdit)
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
          if (!_editing && !_settling) ...[
            SegmentedButton<DebtKind>(
              showSelectedIcon: false,
              style: SegmentedButton.styleFrom(
                selectedBackgroundColor: button,
                selectedForegroundColor: Colors.white,
                textStyle: const TextStyle(fontWeight: FontWeight.w600, fontSize: 15),
              ),
              segments: const [
                ButtonSegment(value: DebtKind.give, icon: Icon(giveIcon, size: 18), label: Text('I gave')),
                ButtonSegment(value: DebtKind.take, icon: Icon(takeIcon, size: 18), label: Text('I took')),
              ],
              selected: {_kind},
              onSelectionChanged: (s) => setState(() => _kind = s.first),
            ),
            const SizedBox(height: 18),
          ],
          if (_fixed)
            _PersonLine(person: _person, hint: _standing(owed, who))
          else if (_settling)
            _SettleWho(selected: _person, error: _nameError, onChanged: _choose)
          else
            PersonNameField(
              controller: _name,
              focusNode: _nameFocus,
              people: people,
              autofocus: true,
              error: _nameError,
              onPicked: _choose,
              onChanged: _typed,
              onContacts: _pickContact,
            ),
          if (!_fixed && _person != null) ...[
            const SizedBox(height: 6),
            Padding(
              padding: const EdgeInsets.only(left: 12),
              child: Text(_standing(owed, who), style: t.bodySmall),
            ),
          ],
          const SizedBox(height: 16),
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
              helperText: _amountHelp(owed, amount),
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
          if (!_settling) ...[
            const SizedBox(height: 18),
            Text(_kind == DebtKind.give ? 'Due back on' : 'You will return it by', style: t.labelLarge),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final (label, day) in [
                  ('1 week', _after(days: 7)),
                  ('2 weeks', _after(days: 14)),
                  ('1 month', _after(months: 1)),
                ])
                  ChoiceChip(
                    label: Text(label),
                    selected: _due == day,
                    showCheckmark: false,
                    onSelected: (on) => setState(() => _due = on ? day : null),
                  ),
                InputChip(
                  avatar: const Icon(Icons.event_rounded, size: 18),
                  label: Text(_due == null ? 'Pick a date' : Fmt.dayShort(_due!)),
                  selected: _due != null,
                  showCheckmark: false,
                  onPressed: _pickDue,
                  onDeleted: _due == null ? null : () => setState(() => _due = null),
                  deleteButtonTooltipMessage: 'No due date',
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              _due == null
                  ? 'With a date you are reminded the day before, on the day, and while it is overdue.'
                  : '${dueIn(daysBetween(DateTime.now(), _due!))}. You will be reminded the day before, on the day, and while it is overdue.',
              style: t.bodySmall,
            ),
          ],
          if (!_fixed && !_settling) ...[
            const SizedBox(height: 18),
            PersonContactFields(
              email: _email,
              phone: _phone,
              emailError: _emailError,
              emailHelp: debtEmailHelp,
              onEmailChanged: () => _emailError == null ? null : setState(() => _emailError = null),
              onEmailContacts: () => _pickContact(email: true),
            ),
          ],
          const SizedBox(height: 18),
          InkWell(
            onTap: _pickDate,
            borderRadius: BorderRadius.circular(AppTheme.radius),
            child: InputDecorator(
              decoration: InputDecoration(
                labelText: _settling ? 'Paid on' : (_kind == DebtKind.give ? 'Given on' : 'Taken on'),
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
            icon: switch (_kind) {
              DebtKind.give => giveIcon,
              DebtKind.take => takeIcon,
              DebtKind.settle => settleIcon,
            },
            color: button,
            onTap: _saving || !canEdit ? null : _save,
          ),
        ),
      ),
    );
  }

  String _standing(double owed, String who) {
    if (owed.abs() < 0.005) return _settling ? 'Nothing is owed either way.' : 'Nothing owed yet.';
    return owed > 0 ? '$who owes you ${Fmt.money(owed)}' : 'You owe $who ${Fmt.money(-owed)}';
  }

  String? _amountHelp(double owed, double? amount) {
    if (_amount.text.contains(RegExp(r'[+\-*/×÷−]')) && amount != null) return '= ${Fmt.number(amount)}';
    if (!_settling || _editing || amount == null || owed.abs() < 0.005) return null;
    final left = owed.abs() - amount;
    if (left.abs() < 0.005) return 'Settles it in full';
    return left > 0 ? '${Fmt.money(left)} will still be owed' : '${Fmt.money(-left)} more than is owed';
  }
}

class _PersonLine extends StatelessWidget {
  final Person? person;
  final String hint;

  const _PersonLine({required this.person, required this.hint});

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final p = person;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.primary.withValues(alpha: 0.06),
        borderRadius: BorderRadius.circular(AppTheme.radius),
      ),
      child: Row(
        children: [
          if (p != null) PersonAvatar(p, radius: 18),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(p?.name ?? 'Removed person', style: t.titleMedium, overflow: TextOverflow.ellipsis),
                Text(hint, style: t.bodySmall),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _SettleWho extends StatelessWidget {
  final Person? selected;
  final String? error;
  final ValueChanged<Person> onChanged;

  const _SettleWho({required this.selected, required this.error, required this.onChanged});

  @override
  Widget build(BuildContext context) {
    final book = context.select<LedgerController, DebtBook>((l) => l.debts);
    final open = book.people.where((p) => !p.isSettled).toList();
    return DropdownButtonFormField<String>(
      initialValue: selected?.id,
      isExpanded: true,
      decoration: InputDecoration(
        labelText: 'Who',
        errorText: error,
        prefixIcon: const Icon(Icons.person_outline_rounded),
      ),
      items: [
        for (final p in open)
          DropdownMenuItem(
            value: p.person.id,
            child: Text(
              '${p.person.name}: ${p.theyOwe ? 'owes you' : 'you owe'} ${Fmt.money(p.balance.abs())}',
              overflow: TextOverflow.ellipsis,
            ),
          ),
      ],
      onChanged: (id) {
        final p = open.where((p) => p.person.id == id).firstOrNull;
        if (p != null) onChanged(p.person);
      },
    );
  }
}
