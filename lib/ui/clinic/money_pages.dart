import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../core/theme/app_theme.dart';
import '../../core/utils/calculator.dart';
import '../../core/utils/formatters.dart';
import '../../core/utils/responsive.dart';
import '../../data/models/models.dart';
import '../../state/clinic_controller.dart';
import '../../state/settings_controller.dart';
import '../people/send_reminder.dart';
import '../reports/type_report.dart';
import '../widgets/common.dart';
import 'clinic_widgets.dart';
import 'receive_form.dart';
import 'setup_forms.dart';
import 'visit_pane.dart';

void _push(BuildContext context, Widget page) {
  final c = context.read<ClinicController>();
  Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => ChangeNotifierProvider.value(value: c, child: page)));
}

double _num(TextEditingController c) => evaluateExpression(c.text) ?? 0;

String _plain(double v) => v == v.roundToDouble() ? v.toStringAsFixed(0) : v.toStringAsFixed(2);

class _DateBox extends StatelessWidget {
  final String label;
  final DateTime date;
  final ValueChanged<DateTime> onDate;

  const _DateBox({required this.label, required this.date, required this.onDate});

  @override
  Widget build(BuildContext context) => InkWell(
    onTap: () async {
      final now = DateTime.now();
      final d = await showDatePicker(context: context, initialDate: date.isAfter(now) ? now : date, firstDate: DateTime(2000), lastDate: now);
      if (d != null) onDate(DateTime(d.year, d.month, d.day, now.hour, now.minute));
    },
    borderRadius: BorderRadius.circular(AppTheme.radius),
    child: InputDecorator(
      decoration: InputDecoration(labelText: label, prefixIcon: const Icon(Icons.calendar_today_outlined)),
      child: Text(Fmt.day(date)),
    ),
  );
}

Widget _figure(BuildContext context, String value, String label, {Color? color}) {
  final t = Theme.of(context).textTheme;
  return Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(value, style: moneyStyle(t.titleMedium, weight: FontWeight.w800, color: color)),
      Text(label, style: t.labelSmall?.copyWith(color: context.cash.muted)),
    ],
  );
}

// Doctors and their shares

void openDoctorsPage(BuildContext context) => _push(context, const DoctorsPage());

class DoctorsPage extends StatefulWidget {
  const DoctorsPage({super.key});

  @override
  State<DoctorsPage> createState() => _DoctorsPageState();
}

class _DoctorsPageState extends State<DoctorsPage> {
  Period _period = Period(kind: PeriodKind.monthly, anchor: DateTime.now());

  Future<void> _takeBack(ClinicPayout p, String name) async {
    final c = context.read<ClinicController>();
    final ok = await confirm(
      context,
      title: 'Take back this payment?',
      message: '${Fmt.money(p.amount)} paid to $name on ${Fmt.dayShort(p.occurredAt)}. What is owed to them goes up again.',
      confirmLabel: 'Take back',
    );
    if (ok) await c.deletePayout(p);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.watch<ClinicController>();
    final t = Theme.of(context).textTheme;
    final cash = context.cash;
    final (from, to) = _period.bounds!;
    final shares = [
      for (final s in c.book.shares(from, to))
        if (s.doctor.active || s.patients > 0 || s.owed.abs() >= 0.005) s,
    ];
    final paid = [for (final p in c.book.payouts) if (!p.occurredAt.isBefore(from) && p.occurredAt.isBefore(to)) p];
    return Scaffold(
      appBar: AppBar(title: const Text('Doctors and shares')),
      floatingActionButton: c.canEdit
          ? FloatingActionButton.extended(
              onPressed: () => openDoctorForm(context),
              icon: const Icon(Icons.add_rounded),
              label: const Text('Add a doctor'),
            )
          : null,
      body: PageBody(
        maxWidth: 760,
        children: [
          ReportPeriodBar(
            period: _period,
            kinds: const [PeriodKind.monthly, PeriodKind.yearly],
            onChanged: (p) => setState(() => _period = p),
          ),
          const SizedBox(height: 8),
          if (shares.isEmpty)
            const EmptyState(icon: Icons.medical_services_outlined, title: 'No doctors yet', message: 'Add each doctor who sees patients, with their share.'),
          for (final s in shares)
            Card(
              margin: const EdgeInsets.only(bottom: 10),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 12, 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(s.doctor.active ? s.doctor.name : '${s.doctor.name} (left)', style: t.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
                              Text(shareText(s.doctor.rule), style: t.bodySmall?.copyWith(color: cash.muted)),
                            ],
                          ),
                        ),
                        if (c.canEdit)
                          IconButton(tooltip: 'Edit', icon: const Icon(Icons.edit_outlined), onPressed: () => openDoctorForm(context, doctor: s.doctor)),
                      ],
                    ),
                    const SizedBox(height: 10),
                    Wrap(
                      spacing: 22,
                      runSpacing: 10,
                      children: [
                        _figure(context, '${s.patients}', 'patients'),
                        _figure(context, Fmt.money(s.charged), 'charged'),
                        _figure(context, Fmt.money(s.share), 'their share'),
                        _figure(context, Fmt.money(s.paidInPeriod), 'paid to them', color: cash.inText),
                      ],
                    ),
                    Divider(height: 22, color: cash.hairline),
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            s.owed >= 0.005
                                ? 'Owed to them now: ${Fmt.money(s.owed)}'
                                : s.owed <= -0.005
                                ? 'Paid ahead by ${Fmt.money(-s.owed)}'
                                : 'Nothing owed to them',
                            style: t.bodyMedium?.copyWith(fontWeight: FontWeight.w600, color: s.owed >= 0.005 ? cash.outText : null),
                          ),
                        ),
                        if (s.doctor.rule.kind != ShareKind.none || s.owed >= 0.005)
                          FilledButton.icon(
                            onPressed: c.canEdit ? () => openPayDoctor(context, s.doctor, owed: s.owed) : null,
                            style: FilledButton.styleFrom(backgroundColor: cash.outButton),
                            icon: const Icon(Icons.payments_outlined, size: 18),
                            label: const Text('Pay doctor'),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          if (paid.isNotEmpty) ...[
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 14, 4, 8),
              child: Text('Paid to doctors in ${_period.label}', style: t.titleSmall?.copyWith(color: cash.muted)),
            ),
            Card(
              margin: EdgeInsets.zero,
              child: Column(
                children: [
                  for (final p in paid)
                    ListTile(
                      title: Text(c.book.doctor(p.doctorId)?.name ?? 'Doctor'),
                      subtitle: Text([Fmt.dayShort(p.occurredAt), if (p.fromCash) 'from the cash', if (p.note.isNotEmpty) p.note].join(', ')),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(Fmt.money(p.amount), style: moneyStyle(t.titleSmall, color: cash.outText)),
                          if (c.canEdit)
                            IconButton(
                              tooltip: 'Take back',
                              icon: const Icon(Icons.undo_rounded),
                              onPressed: () => _takeBack(p, c.book.doctor(p.doctorId)?.name ?? 'the doctor'),
                            ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
          ],
          const SizedBox(height: 80),
        ],
      ),
    );
  }
}

Future<void> openPayDoctor(BuildContext context, ClinicDoctor doctor, {double owed = 0}) {
  final c = context.read<ClinicController>();
  return openAdaptive<void>(context, ChangeNotifierProvider.value(value: c, child: _PayForm(doctor: doctor, owed: owed)), height: 560);
}

class _PayForm extends StatefulWidget {
  final ClinicDoctor doctor;
  final double owed;

  const _PayForm({required this.doctor, required this.owed});

  @override
  State<_PayForm> createState() => _PayFormState();
}

class _PayFormState extends State<_PayForm> {
  late final _amount = TextEditingController(text: widget.owed >= 0.005 ? _plain(widget.owed) : '');
  final _note = TextEditingController();
  DateTime _date = DateTime.now();
  bool _fromCash = true;
  String? _error;
  bool _saving = false;

  @override
  void dispose() {
    _amount.dispose();
    _note.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_saving) return;
    final amount = _num(_amount);
    setState(() => _error = amount <= 0 ? 'Enter the amount paid' : null);
    if (_error != null) return;
    setState(() => _saving = true);
    try {
      await context.read<ClinicController>().payDoctor(doctorId: widget.doctor.id, amount: amount, at: _date, fromCash: _fromCash, note: _note.text.trim());
      if (mounted) Navigator.pop(context);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final side = context.isPhone ? 16.0 : 24.0;
    final over = _num(_amount) - widget.owed;
    return Scaffold(
      appBar: AppBar(title: Text('Pay ${widget.doctor.name}')),
      body: ListView(
        padding: EdgeInsets.fromLTRB(side, 12, side, 24),
        children: [
          Text(
            widget.owed >= 0.005 ? 'Owed to them now: ${Fmt.money(widget.owed)}' : 'Nothing is owed to them now.',
            style: t.bodyMedium?.copyWith(fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 14),
          TextField(
            controller: _amount,
            autofocus: true,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            inputFormatters: clinicMoneyInput,
            onChanged: (_) => setState(() => _error = null),
            decoration: InputDecoration(
              labelText: 'Amount paid',
              prefixText: clinicMoneyPrefix,
              errorText: _error,
              helperText: over >= 0.005 && widget.owed > -0.005 ? '${Fmt.money(over)} more than owed: it counts ahead.' : null,
            ),
          ),
          const SizedBox(height: 14),
          _DateBox(label: 'Paid on', date: _date, onDate: (d) => setState(() => _date = d)),
          const SizedBox(height: 6),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            value: _fromCash,
            onChanged: (v) => setState(() => _fromCash = v),
            title: const Text('Paid from the cash drawer'),
            subtitle: const Text('Taken off the cash when the day is closed.'),
          ),
          TextField(
            controller: _note,
            textCapitalization: TextCapitalization.sentences,
            decoration: const InputDecoration(labelText: 'Note (optional)', hintText: 'For the first half of the month'),
          ),
        ],
      ),
      bottomNavigationBar: clinicSaveBar(context, label: 'Pay', icon: Icons.payments_outlined, onTap: _saving ? null : _save),
    );
  }
}

// Costs

void openCostsPage(BuildContext context) => _push(context, const CostsPage());

class CostsPage extends StatefulWidget {
  const CostsPage({super.key});

  @override
  State<CostsPage> createState() => _CostsPageState();
}

class _CostsPageState extends State<CostsPage> {
  Period _period = Period(kind: PeriodKind.monthly, anchor: DateTime.now());

  @override
  Widget build(BuildContext context) {
    final c = context.watch<ClinicController>();
    final t = Theme.of(context).textTheme;
    final cash = context.cash;
    final (from, to) = _period.bounds!;
    final book = c.book;
    final costs = [for (final x in book.costs) if (!x.occurredAt.isBefore(from) && x.occurredAt.isBefore(to)) x];
    final collected = book.collectedIn(from, to), spent = book.costsIn(from, to), doctors = book.payoutsIn(from, to);
    final left = collected - spent - doctors;
    return Scaffold(
      appBar: AppBar(title: const Text('Costs')),
      floatingActionButton: c.canEdit
          ? FloatingActionButton.extended(
              onPressed: () => openCostForm(context),
              backgroundColor: cash.outButton,
              foregroundColor: Colors.white,
              icon: const Icon(Icons.remove_rounded),
              label: const Text('Add a cost'),
            )
          : null,
      body: PageBody(
        maxWidth: 720,
        children: [
          ReportPeriodBar(
            period: _period,
            kinds: const [PeriodKind.monthly, PeriodKind.yearly],
            onChanged: (p) => setState(() => _period = p),
          ),
          const SizedBox(height: 8),
          Card(
            margin: EdgeInsets.zero,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
              child: Column(
                children: [
                  ClinicSum('Collected from patients', Fmt.money(collected), color: cash.inText),
                  ClinicSum('Costs', '-${Fmt.money(spent)}', color: cash.outText),
                  ClinicSum('Paid to doctors', '-${Fmt.money(doctors)}', color: cash.outText),
                  Divider(height: 18, color: cash.hairline),
                  ClinicSum(left < 0 ? 'Short by' : 'Left for the clinic', Fmt.money(left.abs()), strong: true, color: left < 0 ? cash.outText : null),
                ],
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 16, 4, 8),
            child: Text(costs.isEmpty ? 'No costs in ${_period.label}' : 'Costs  ${costs.length}', style: t.titleSmall?.copyWith(color: cash.muted)),
          ),
          if (costs.isNotEmpty)
            Card(
              margin: EdgeInsets.zero,
              child: Column(
                children: [
                  for (final x in costs)
                    ListTile(
                      title: Text(x.what),
                      subtitle: Text([Fmt.dayShort(x.occurredAt), if (x.fromCash) 'from the cash'].join(', ')),
                      trailing: Text(Fmt.money(x.amount), style: moneyStyle(t.titleSmall, color: cash.outText)),
                      onTap: c.canEdit ? () => openCostForm(context, cost: x) : null,
                    ),
                ],
              ),
            ),
          const SizedBox(height: 80),
        ],
      ),
    );
  }
}

Future<void> openCostForm(BuildContext context, {ClinicCost? cost}) {
  final c = context.read<ClinicController>();
  return openAdaptive<void>(context, ChangeNotifierProvider.value(value: c, child: _CostForm(cost: cost)), height: 520);
}

class _CostForm extends StatefulWidget {
  final ClinicCost? cost;

  const _CostForm({this.cost});

  @override
  State<_CostForm> createState() => _CostFormState();
}

class _CostFormState extends State<_CostForm> {
  late final _what = TextEditingController(text: widget.cost?.what ?? '');
  late final _amount = TextEditingController(text: widget.cost == null ? '' : _plain(widget.cost!.amount));
  late DateTime _date = widget.cost?.occurredAt ?? DateTime.now();
  late bool _fromCash = widget.cost?.fromCash ?? true;
  List<String> _names = const ['Rent', 'Staff', 'Supplies', 'Power'];
  String? _whatError, _amountError;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    context.read<ClinicController>().costNames().then((n) {
      if (mounted && n.isNotEmpty) setState(() => _names = {...n, ..._names}.toList());
    });
  }

  @override
  void dispose() {
    _what.dispose();
    _amount.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_saving) return;
    final amount = _num(_amount);
    setState(() {
      _whatError = _what.text.trim().isEmpty ? 'Say what it was for' : null;
      _amountError = amount <= 0 ? 'Enter the amount' : null;
    });
    if (_whatError != null || _amountError != null) return;
    setState(() => _saving = true);
    try {
      await context.read<ClinicController>().addCost(id: widget.cost?.id, what: _what.text.trim(), amount: amount, at: _date, fromCash: _fromCash);
      if (mounted) Navigator.pop(context);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _delete() async {
    final c = context.read<ClinicController>();
    final x = widget.cost!;
    final ok = await confirm(context, title: 'Delete this cost?', message: '${x.what}, ${Fmt.money(x.amount)} on ${Fmt.dayShort(x.occurredAt)}.');
    if (!ok) return;
    await c.deleteCost(x);
    if (mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final side = context.isPhone ? 16.0 : 24.0;
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.cost == null ? 'Add a cost' : 'Edit cost'),
        actions: [if (widget.cost != null) IconButton(tooltip: 'Delete', icon: const Icon(Icons.delete_outline_rounded), onPressed: _delete)],
      ),
      body: ListView(
        padding: EdgeInsets.fromLTRB(side, 12, side, 24),
        children: [
          TextField(
            controller: _what,
            autofocus: widget.cost == null,
            textCapitalization: TextCapitalization.sentences,
            onChanged: (_) => setState(() => _whatError = null),
            decoration: InputDecoration(labelText: 'What for', hintText: 'Rent', errorText: _whatError),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 4,
            children: [
              for (final n in _names.take(8))
                ActionChip(
                  label: Text(n),
                  onPressed: () => setState(() {
                    _what.text = n;
                    _whatError = null;
                  }),
                ),
            ],
          ),
          const SizedBox(height: 14),
          TextField(
            controller: _amount,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            inputFormatters: clinicMoneyInput,
            onChanged: (_) => setState(() => _amountError = null),
            decoration: InputDecoration(labelText: 'Amount', prefixText: clinicMoneyPrefix, errorText: _amountError),
          ),
          const SizedBox(height: 14),
          _DateBox(label: 'Paid on', date: _date, onDate: (d) => setState(() => _date = d)),
          const SizedBox(height: 6),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            value: _fromCash,
            onChanged: (v) => setState(() => _fromCash = v),
            title: const Text('Paid from the cash drawer'),
            subtitle: const Text('Taken off the cash when the day is closed.'),
          ),
        ],
      ),
      bottomNavigationBar: clinicSaveBar(context, label: 'Save', onTap: _saving ? null : _save),
    );
  }
}

// Closing the day

Future<void> showCloseDay(BuildContext context, DateTime day) {
  final c = context.read<ClinicController>();
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    constraints: const BoxConstraints(maxWidth: 560),
    builder: (_) => ChangeNotifierProvider.value(value: c, child: _CloseDay(day: day)),
  );
}

class _CloseDay extends StatefulWidget {
  final DateTime day;

  const _CloseDay({required this.day});

  @override
  State<_CloseDay> createState() => _CloseDayState();
}

class _CloseDayState extends State<_CloseDay> {
  final _counted = TextEditingController();

  @override
  void dispose() {
    _counted.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.watch<ClinicController>();
    final d = c.book.day(widget.day);
    final t = Theme.of(context).textTheme;
    final cash = context.cash;
    final counted = _counted.text.trim().isEmpty ? null : _num(_counted);
    final diff = counted == null ? 0.0 : counted - d.drawer;
    return Padding(
      padding: EdgeInsets.fromLTRB(20, 0, 20, 20 + MediaQuery.viewInsetsOf(context).bottom),
      child: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('Close the day', style: t.titleLarge?.copyWith(fontWeight: FontWeight.w700)),
            Text(
              '${Fmt.day(widget.day)}  ·  ${d.patients} ${d.patients == 1 ? 'patient' : 'patients'}',
              style: t.bodySmall?.copyWith(color: cash.muted),
            ),
            const SizedBox(height: 16),
            Text('Collected', style: t.labelLarge?.copyWith(color: cash.muted)),
            const SizedBox(height: 4),
            if (d.byMethod.isEmpty) ClinicSum('Nothing collected', Fmt.money(0)),
            for (final MapEntry(key: m, value: v) in d.byMethod.entries) ClinicSum(m.label, Fmt.money(v)),
            if (d.byMethod.length > 1) ClinicSum('All collected', Fmt.money(d.collected), strong: true),
            Divider(height: 24, color: cash.hairline),
            ClinicSum('Cash collected', Fmt.money(d.cashIn), color: cash.inText),
            ClinicSum('Less costs paid from the cash', '-${Fmt.money(d.cashCosts)}', color: cash.outText),
            if (d.cashPayouts >= 0.005) ClinicSum('Less paid to doctors from the cash', '-${Fmt.money(d.cashPayouts)}', color: cash.outText),
            Divider(height: 18, color: cash.hairline),
            ClinicSum('Cash in the drawer', Fmt.money(d.drawer), strong: true),
            const SizedBox(height: 18),
            TextField(
              controller: _counted,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.+\-*/×÷−]'))],
              onChanged: (_) => setState(() {}),
              decoration: InputDecoration(
                labelText: 'Counted in the drawer (optional)',
                prefixText: clinicMoneyPrefix,
                helperText: counted == null
                    ? 'Count the cash to check it.'
                    : diff.abs() < 0.005
                    ? 'It matches.'
                    : diff > 0
                    ? '${Fmt.money(diff)} more than it should be.'
                    : '${Fmt.money(-diff)} short.',
              ),
            ),
            const SizedBox(height: 10),
            Text(
              'Owed for this day\'s visits: ${Fmt.money(d.owed)}. Discounts given: ${Fmt.money(d.discounts)}.',
              style: t.bodySmall?.copyWith(color: cash.muted),
            ),
          ],
        ),
      ),
    );
  }
}

// Patients who owe

void openDuesPage(BuildContext context) => _push(context, const DuesPage());

class DuesPage extends StatelessWidget {
  const DuesPage({super.key});

  @override
  Widget build(BuildContext context) {
    final c = context.watch<ClinicController>();
    final t = Theme.of(context).textTheme;
    final cash = context.cash;
    final dues = c.book.dues;
    return Scaffold(
      appBar: AppBar(title: const Text('Patients who owe')),
      body: dues.isEmpty
          ? const EmptyState(icon: Icons.check_circle_outline_rounded, title: 'Nobody owes', message: 'Every visit is paid for.')
          : PageBody(
              maxWidth: 720,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(4, 0, 4, 10),
                  child: Text(
                    '${dues.length} ${dues.length == 1 ? 'patient owes' : 'patients owe'} ${Fmt.money(c.book.owedTotal)}. The longest owing first.',
                    style: t.bodyMedium?.copyWith(color: cash.muted),
                  ),
                ),
                for (final d in dues)
                  Card(
                    margin: const EdgeInsets.only(bottom: 10),
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(16, 10, 8, 8),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          InkWell(
                            onTap: () => openVisitPage(context, d.visits.first.id),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(d.person.name, style: t.titleMedium?.copyWith(fontWeight: FontWeight.w600)),
                                      Text(
                                        [
                                          if (d.person.phone.isNotEmpty) d.person.phone,
                                          '${d.visits.length} ${d.visits.length == 1 ? 'visit' : 'visits'}',
                                          'since ${Fmt.dayShort(d.since)}',
                                        ].join('  ·  '),
                                        style: t.bodySmall?.copyWith(color: cash.muted),
                                      ),
                                    ],
                                  ),
                                ),
                                Padding(
                                  padding: const EdgeInsets.only(right: 8),
                                  child: Text(Fmt.money(d.owed), style: moneyStyle(t.titleMedium, weight: FontWeight.w800, color: cash.outText)),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(height: 6),
                          Wrap(
                            alignment: WrapAlignment.end,
                            spacing: 4,
                            children: [
                              TextButton.icon(
                                onPressed: () => showSendReminder(
                                  context,
                                  person: d.person,
                                  message: duesAskText(d, c.issuer),
                                  country: context.read<SettingsController>().country,
                                ),
                                icon: const Icon(Icons.notifications_active_outlined, size: 18),
                                label: const Text('Send a reminder'),
                              ),
                              if (c.canEdit)
                                TextButton.icon(
                                  onPressed: () => openReceiveForm(context, personId: d.person.id),
                                  icon: const Icon(collectIcon, size: 18),
                                  label: const Text('Receive payment'),
                                ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
    );
  }
}
