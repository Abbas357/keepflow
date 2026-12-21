import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../core/theme/app_theme.dart';
import '../../core/utils/calculator.dart';
import '../../core/utils/formatters.dart';
import '../../core/utils/responsive.dart';
import '../../data/models/models.dart';
import '../../services/contact_picker.dart';
import '../../state/committee_controller.dart';
import '../debt/debt_widgets.dart' show DebtButton;
import '../entry/calculator_sheet.dart';
import '../people/person_fields.dart';
import '../shop/shop_widgets.dart' show moneyStyle;
import '../widgets/common.dart';

Future<bool> openCommitteeForm(BuildContext context) async {
  final committee = context.read<CommitteeController>();
  final made = await openAdaptive<bool>(
    context,
    ChangeNotifierProvider.value(value: committee, child: const CommitteeFormPage()),
    width: 620,
    height: 900,
  );
  return made ?? false;
}

class _Draft {
  final CommitteeMember? member;
  final Person? person;
  String name;
  String phone;
  String email;
  int shares;

  _Draft({this.member, this.person, required this.name, this.phone = '', this.email = '', this.shares = 1});

  NewMember get asNew => (name: name, phone: phone, email: email, shares: shares, person: person);
}

class CommitteeFormPage extends StatefulWidget {
  const CommitteeFormPage({super.key});

  @override
  State<CommitteeFormPage> createState() => _CommitteeFormPageState();
}

class _CommitteeFormPageState extends State<CommitteeFormPage> {
  late final CommitteeBook _book = context.read<CommitteeController>().book;
  late final Committee? _old = _book.committee;
  late final _amount = TextEditingController(text: _old == null ? '' : _plain(_old.amount));
  late final _days = TextEditingController(text: '${_old?.everyDays ?? 15}');
  late CommitteeEvery _every = _old?.every ?? CommitteeEvery.monthly;
  late DateTime _start = _old?.startOn ?? dayOf(DateTime.now());
  late CommitteeOrder _order = _old?.orderBy ?? CommitteeOrder.drawEach;
  late final List<_Draft> _members = [
    for (final m in _book.members)
      _Draft(
        member: m,
        person: m.person,
        name: m.person.name,
        phone: m.person.phone,
        email: m.person.email,
        shares: m.shares.length,
      ),
  ];
  final _name = TextEditingController();
  final _phone = TextEditingController();
  final _nameFocus = FocusNode();
  String? _amountError, _daysError, _membersError, _nameError;
  bool _saving = false;

  bool get _editing => _old != null;

  /// Members and the amount stay as they are once money has moved.
  bool get _locked => _book.started;

  static String _plain(double v) => v == v.roundToDouble() ? v.toStringAsFixed(0) : v.toString();

  @override
  void dispose() {
    _amount.dispose();
    _days.dispose();
    _name.dispose();
    _phone.dispose();
    _nameFocus.dispose();
    super.dispose();
  }

  int get _shareCount => _members.fold(0, (t, m) => t + m.shares);

  double? get _amountValue {
    final v = evaluateExpression(_amount.text);
    return v == null || v <= 0 ? null : double.parse(v.toStringAsFixed(2));
  }

  void _add({Person? person, String? name, String? phone}) {
    final n = (name ?? person?.name ?? _name.text).trim();
    if (n.isEmpty) {
      setState(() => _nameError = 'Enter a name');
      return;
    }
    setState(() {
      _members.add(
        _Draft(
          person: person,
          name: n,
          phone: (phone ?? person?.phone ?? _phone.text).trim(),
          email: person?.email ?? '',
        ),
      );
      _name.clear();
      _phone.clear();
      _nameError = null;
      _membersError = null;
    });
    _nameFocus.requestFocus();
  }

  Future<void> _pickContact() async {
    final picked = await ContactPicker.pick();
    if (picked == null || picked.name.trim().isEmpty || !mounted) return;
    _add(name: picked.name, phone: picked.phone);
  }

  Future<void> _calculator() async {
    final v = await showCalculator(context, initial: _amount.text);
    if (v != null) {
      _amount.text = _plain(double.parse(v.toStringAsFixed(2)));
      setState(() => _amountError = null);
    }
  }

  Future<void> _pickStart() async {
    final d = await showDatePicker(
      context: context,
      helpText: 'First collection day',
      initialDate: _start,
      firstDate: DateTime(2000),
      lastDate: DateTime(DateTime.now().year + 10),
    );
    if (d != null) setState(() => _start = dayOf(d));
  }

  Committee? _draft() {
    final amount = _amountValue;
    if (amount == null) return null;
    return Committee(
      accountId: context.read<CommitteeController>().accountId,
      amount: amount,
      every: _every,
      everyDays: _every == CommitteeEvery.days ? int.tryParse(_days.text.trim()) ?? 0 : _old?.everyDays ?? 15,
      startOn: _start,
      orderBy: _order,
      createdAt: _old?.createdAt ?? DateTime.now(),
      updatedAt: DateTime.now(),
    );
  }

  Future<void> _save() async {
    final c = context.read<CommitteeController>();
    final draft = _draft();
    setState(() {
      _amountError = draft == null ? 'Enter an amount greater than zero' : null;
      _daysError = _every == CommitteeEvery.days && (draft?.everyDays ?? 0) < 1
          ? 'Enter the days between rounds'
          : null;
      _membersError = _shareCount < 2 ? 'Add at least two members' : null;
    });
    if (draft == null || _amountError != null || _daysError != null || _membersError != null) return;
    // Set up or started on another device while this was open: saving now would add the members twice, or change members who have paid.
    if ((_old == null && c.book.setUp) || (!_locked && c.book.started)) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('The committee changed while this was open. Close it and open it again to see it.'),
        ),
      );
      return;
    }
    setState(() => _saving = true);
    try {
      final old = _old;
      if (old == null) {
        await c.setUp(draft, [for (final m in _members) m.asNew]);
      } else {
        await c.updateCommittee(draft);
        if (!_locked) await _saveMembers(c);
        for (final m in _members) {
          final p = m.member?.person;
          if (p != null && (p.name != m.name || p.phone != m.phone || p.email != m.email)) {
            await c.updatePerson(p.copyWith(name: m.name, phone: m.phone, email: m.email));
          }
        }
      }
      if (mounted) Navigator.pop(context, old == null);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _saveMembers(CommitteeController c) async {
    final kept = {for (final m in _members) ?m.member?.id};
    for (final m in c.book.members.where((m) => !kept.contains(m.id)).toList()) {
      await c.removeMember(m);
    }
    for (final d in _members) {
      final m = d.member == null ? null : c.book.member(d.member!.id);
      if (m == null) {
        await c.addMember(d.asNew);
      } else if (m.shares.length != d.shares) {
        await c.setShares(m, d.shares);
      }
    }
  }

  Future<void> _editDraft(_Draft d) async {
    final now = DateTime.now();
    final edited = await editPerson(
      context,
      (d.person ?? Person(id: '', accountId: '', name: d.name, createdAt: now, updatedAt: now)).copyWith(
        name: d.name,
        phone: d.phone,
        email: d.email,
      ),
    );
    if (edited != null) {
      setState(() {
        d.name = edited.name;
        d.phone = edited.phone;
        d.email = edited.email;
      });
    }
  }

  String _summary(Committee? c) {
    final n = _shareCount;
    if (c == null || n == 0) return 'Enter the amount and add the members to see the pot and the rounds.';
    final last = collectionDay(c, n);
    final every = switch (c.every) {
      CommitteeEvery.weekly => 'weekly',
      CommitteeEvery.monthly => 'monthly',
      CommitteeEvery.days => 'every ${c.everyDays} days',
    };
    final shares = n == 1 ? '1 share' : '$n shares';
    return '$shares of ${Fmt.money(c.amount)} $every: a pot of ${Fmt.money(c.amount * n)} each round, '
        '$n ${n == 1 ? 'round' : 'rounds'} from ${Fmt.dayShort(c.startOn)} to ${Fmt.dayShort(last)}.';
  }

  @override
  Widget build(BuildContext context) {
    final c = context.watch<CommitteeController>();
    final t = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    final cash = context.cash;
    final side = context.isPhone ? 16.0 : 24.0;
    final draft = _every == CommitteeEvery.days && (int.tryParse(_days.text.trim()) ?? 0) < 1 ? null : _draft();
    final known = {for (final m in _members) ?m.person?.id};
    final others = [
      for (final p in c.people)
        if (!known.contains(p.id)) p,
    ];

    Widget label(String text, {String? help}) => Padding(
      padding: const EdgeInsets.only(top: 22, bottom: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(text, style: t.labelLarge),
          if (help != null) ...[const SizedBox(height: 2), Text(help, style: t.bodySmall)],
        ],
      ),
    );

    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(_editing ? 'Edit the committee' : 'Set up the committee'),
            Text(c.title, style: t.labelSmall),
          ],
        ),
      ),
      body: ListView(
        padding: EdgeInsets.fromLTRB(side, 12, side, 16),
        children: [
          TextField(
            controller: _amount,
            autofocus: !_editing,
            enabled: !_locked,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.+\-*/×÷−]'))],
            style: moneyStyle(t.headlineSmall),
            onChanged: (_) => setState(() => _amountError = null),
            decoration: InputDecoration(
              labelText: 'Each share pays a round',
              prefixText: Fmt.currency.isEmpty ? null : '${Fmt.currency}  ',
              errorText: _amountError,
              helperText: _locked ? 'Fixed once money has been collected' : null,
              suffixIcon: _locked
                  ? null
                  : IconButton(
                      tooltip: 'Calculator',
                      icon: const Icon(Icons.calculate_outlined),
                      onPressed: _calculator,
                    ),
            ),
          ),
          label('How often'),
          SegmentedButton<CommitteeEvery>(
            showSelectedIcon: false,
            segments: const [
              ButtonSegment(value: CommitteeEvery.weekly, label: Text('Weekly')),
              ButtonSegment(value: CommitteeEvery.monthly, label: Text('Monthly')),
              ButtonSegment(value: CommitteeEvery.days, label: Text('Every N days')),
            ],
            selected: {_every},
            onSelectionChanged: (s) => setState(() {
              _every = s.first;
              _daysError = null;
            }),
          ),
          if (_every == CommitteeEvery.days) ...[
            const SizedBox(height: 12),
            TextField(
              controller: _days,
              keyboardType: TextInputType.number,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(3)],
              onChanged: (_) => setState(() => _daysError = null),
              decoration: InputDecoration(
                labelText: 'Days between rounds',
                errorText: _daysError,
                prefixIcon: const Icon(Icons.event_repeat_rounded),
              ),
            ),
          ],
          label('First collection day'),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              ChoiceChip(
                label: const Text('Today'),
                selected: _start == dayOf(DateTime.now()),
                showCheckmark: false,
                onSelected: (_) => setState(() => _start = dayOf(DateTime.now())),
              ),
              InputChip(
                avatar: const Icon(Icons.event_rounded, size: 18),
                label: Text(Fmt.day(_start)),
                selected: _start != dayOf(DateTime.now()),
                showCheckmark: false,
                onPressed: _pickStart,
              ),
            ],
          ),
          label('Who takes the pot when'),
          RadioGroup<CommitteeOrder>(
            groupValue: _order,
            onChanged: (v) => setState(() => _order = v ?? _order),
            child: Column(
              children: [
                for (final o in CommitteeOrder.values)
                  RadioListTile<CommitteeOrder>(
                    value: o,
                    contentPadding: EdgeInsets.zero,
                    title: Text(o.label),
                    subtitle: Text(o.description),
                    secondary: Icon(switch (o) {
                      CommitteeOrder.hand => Icons.drag_indicator_rounded,
                      CommitteeOrder.drawAll => Icons.casino_outlined,
                      CommitteeOrder.drawEach => Icons.autorenew_rounded,
                    }),
                  ),
              ],
            ),
          ),
          label(
            'Members',
            help: _locked
                ? 'Members are fixed once money has been collected. Tap a name to change it or the phone.'
                : 'A member can hold more than one share: they pay and take the pot once for each.',
          ),
          for (final (i, m) in _members.indexed)
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: CircleAvatar(
                radius: 16,
                backgroundColor: scheme.primary.withValues(alpha: 0.12),
                foregroundColor: scheme.primary,
                child: Text('${i + 1}', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13)),
              ),
              title: Text(m.name, maxLines: 1, overflow: TextOverflow.ellipsis),
              subtitle: m.phone.isEmpty ? null : Text(m.phone),
              onTap: () => _editDraft(m),
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  IconButton(
                    tooltip: 'One share less',
                    icon: const Icon(Icons.remove_circle_outline_rounded),
                    onPressed: _locked || m.shares <= 1 ? null : () => setState(() => m.shares--),
                  ),
                  SizedBox(
                    width: 64,
                    child: Text(
                      m.shares == 1 ? '1 share' : '${m.shares} shares',
                      textAlign: TextAlign.center,
                      style: t.labelMedium,
                    ),
                  ),
                  IconButton(
                    tooltip: 'One share more',
                    icon: const Icon(Icons.add_circle_outline_rounded),
                    onPressed: _locked || m.shares >= 9 ? null : () => setState(() => m.shares++),
                  ),
                  IconButton(
                    tooltip: 'Remove',
                    icon: const Icon(Icons.close_rounded),
                    onPressed: _locked ? null : () => setState(() => _members.removeAt(i)),
                  ),
                ],
              ),
            ),
          if (!_locked) ...[
            const SizedBox(height: 8),
            PersonNameField(
              controller: _name,
              focusNode: _nameFocus,
              people: others,
              error: _nameError,
              onPicked: (p) => _add(person: p),
              onChanged: (_) => _nameError == null ? null : setState(() => _nameError = null),
              onContacts: _pickContact,
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _phone,
                    keyboardType: TextInputType.phone,
                    maxLength: 30,
                    onSubmitted: (_) => _add(),
                    decoration: const InputDecoration(
                      labelText: 'Phone (optional)',
                      counterText: '',
                      prefixIcon: Icon(Icons.phone_outlined),
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                FilledButton.tonalIcon(
                  style: FilledButton.styleFrom(minimumSize: const Size(0, 52)),
                  onPressed: _add,
                  icon: const Icon(Icons.person_add_alt_1_rounded),
                  label: const Text('Add'),
                ),
              ],
            ),
          ],
          if (_membersError != null) ...[
            const SizedBox(height: 8),
            Text(_membersError!, style: t.bodySmall?.copyWith(color: scheme.error)),
          ],
          const SizedBox(height: 20),
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: scheme.primary.withValues(alpha: 0.08),
              borderRadius: BorderRadius.circular(AppTheme.radius),
            ),
            child: Row(
              children: [
                Icon(Icons.info_outline_rounded, color: scheme.primary),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(_summary(draft), style: t.bodyMedium?.copyWith(color: cash.inText)),
                ),
              ],
            ),
          ),
        ],
      ),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: EdgeInsets.fromLTRB(side, 8, side, 12 + MediaQuery.viewInsetsOf(context).bottom),
          child: DebtButton(
            label: _editing ? 'Save changes' : 'Start the committee',
            icon: _editing ? Icons.check_rounded : Icons.groups_rounded,
            color: Theme.of(context).brightness == Brightness.dark ? const Color(0xFF0E8A50) : AppTheme.brandColor,
            onTap: _saving || !c.canEdit ? null : _save,
          ),
        ),
      ),
    );
  }
}
