import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../core/theme/app_theme.dart';
import '../../core/utils/calculator.dart';
import '../../core/utils/formatters.dart';
import '../../core/utils/responsive.dart';
import '../../data/models/models.dart';
import '../../state/clinic_controller.dart';
import '../widgets/common.dart';
import 'clinic_widgets.dart';

String _plain(double v) => v == v.roundToDouble() ? v.toStringAsFixed(0) : v.toStringAsFixed(2);

double _num(TextEditingController c) => evaluateExpression(c.text) ?? 0;

List<TextInputFormatter> get clinicMoneyInput => [FilteringTextInputFormatter.allow(RegExp(r'[0-9.+\-*/×÷−]'))];

String? get clinicMoneyPrefix => Fmt.currency.isEmpty ? null : '${Fmt.currency} ';

Widget clinicSaveBar(BuildContext context, {required String label, required VoidCallback? onTap, IconData icon = Icons.check_rounded}) {
  final side = context.isPhone ? 16.0 : 24.0;
  return SafeArea(
    child: Padding(
      padding: EdgeInsets.fromLTRB(side, 8, side, 12 + MediaQuery.viewInsetsOf(context).bottom),
      child: FilledButton.icon(
        style: FilledButton.styleFrom(minimumSize: const Size(0, 52), backgroundColor: clinicColors(context).add),
        onPressed: onTap,
        icon: Icon(icon),
        label: Text(label),
      ),
    ),
  );
}

/// The services a new clinic starts with; every fee is typed by the person.
const clinicStarter = <ServiceSetup>[
  (name: 'Consultation', fee: 0, shareApplies: true, kind: ServiceKind.consultation),
  (name: 'Follow up', fee: 0, shareApplies: true, kind: ServiceKind.followUp),
  (name: 'Dressing', fee: 0, shareApplies: false, kind: ServiceKind.other),
  (name: 'Injection', fee: 0, shareApplies: false, kind: ServiceKind.other),
  (name: 'Test', fee: 0, shareApplies: false, kind: ServiceKind.other),
];

Future<void> openClinicSetup(BuildContext context) {
  final c = context.read<ClinicController>();
  return openAdaptive<void>(
    context,
    ChangeNotifierProvider.value(value: c, child: const ClinicSetupPage()),
    width: 680,
    height: 940,
  );
}

class _DoctorRow {
  final name = TextEditingController();
  final value = TextEditingController();
  ShareKind kind = ShareKind.percent;

  void dispose() {
    name.dispose();
    value.dispose();
  }
}

class _ServiceRow {
  final name = TextEditingController();
  final fee = TextEditingController();
  bool share;
  final ServiceKind kind;

  _ServiceRow(ServiceSetup s) : share = s.shareApplies, kind = s.kind {
    name.text = s.name;
  }

  void dispose() {
    name.dispose();
    fee.dispose();
  }
}

/// The clinic, its doctors and its services, on one page the first time.
class ClinicSetupPage extends StatefulWidget {
  const ClinicSetupPage({super.key});

  @override
  State<ClinicSetupPage> createState() => _ClinicSetupPageState();
}

class _ClinicSetupPageState extends State<ClinicSetupPage> {
  final _name = TextEditingController();
  final _address = TextEditingController();
  final _phone = TextEditingController();
  final _days = TextEditingController(text: '7');
  final _doctors = [_DoctorRow()..kind = ShareKind.none];
  final _services = [for (final s in clinicStarter) _ServiceRow(s)];
  String? _error;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    final c = context.read<ClinicController>();
    _name.text = c.name;
    _doctors.first.name.text = 'Me';
  }

  @override
  void dispose() {
    for (final c in [_name, _address, _phone, _days]) {
      c.dispose();
    }
    for (final d in _doctors) {
      d.dispose();
    }
    for (final s in _services) {
      s.dispose();
    }
    super.dispose();
  }

  Future<void> _save() async {
    if (_saving) return;
    final c = context.read<ClinicController>();
    final doctors = [for (final d in _doctors) if (d.name.text.trim().isNotEmpty) d];
    setState(() => _error = doctors.isEmpty ? 'Add at least one doctor' : null);
    if (_error != null) return;
    setState(() => _saving = true);
    try {
      await c.setUp(
        ClinicDetails(
          accountId: c.accountId,
          name: _name.text,
          address: _address.text,
          phone: _phone.text,
          followUpDays: int.tryParse(_days.text.trim()) ?? 7,
        ),
        [for (final d in doctors) (name: d.name.text, kind: d.kind, value: _num(d.value))],
        [for (final s in _services) if (s.name.text.trim().isNotEmpty) (name: s.name.text, fee: _num(s.fee), shareApplies: s.share, kind: s.kind)],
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
    final side = context.isPhone ? 16.0 : 24.0;
    Widget section(String title, [String? under]) => Padding(
      padding: const EdgeInsets.only(top: 22, bottom: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: t.titleSmall?.copyWith(color: c.muted)),
          if (under != null) Text(under, style: t.bodySmall?.copyWith(color: c.muted)),
        ],
      ),
    );

    return Scaffold(
      appBar: AppBar(title: const Text('Set up the clinic')),
      body: ListView(
        padding: EdgeInsets.fromLTRB(side, 4, side, 24),
        children: [
          section('The clinic', 'Printed at the top of every receipt.'),
          DetailsFields(name: _name, address: _address, phone: _phone, days: _days),
          section('Doctors', 'How each doctor\'s share is worked out. The owner usually takes no share.'),
          for (final (i, d) in _doctors.indexed)
            Card(
              margin: const EdgeInsets.only(bottom: 10),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(14, 12, 6, 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: d.name,
                            textCapitalization: TextCapitalization.words,
                            onChanged: (_) => setState(() => _error = null),
                            decoration: const InputDecoration(labelText: 'Doctor\'s name', isDense: true),
                          ),
                        ),
                        IconButton(
                          tooltip: 'Remove',
                          onPressed: _doctors.length == 1 ? null : () => setState(() => _doctors.removeAt(i).dispose()),
                          icon: const Icon(Icons.close_rounded),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: ShareFields(kind: d.kind, value: d.value, onKind: (k) => setState(() => d.kind = k)),
                    ),
                  ],
                ),
              ),
            ),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              onPressed: () => setState(() => _doctors.add(_DoctorRow())),
              icon: const Icon(Icons.add_rounded),
              label: const Text('Add a doctor'),
            ),
          ),
          if (_error != null) Text(_error!, style: t.bodySmall?.copyWith(color: Theme.of(context).colorScheme.error)),
          section('Services and fees', 'Change the names and fees, or clear a name to leave it out. More can be added later.'),
          for (final s in _services)
            Card(
              margin: const EdgeInsets.only(bottom: 8),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(14, 10, 14, 4),
                child: Column(
                  children: [
                    Row(
                      children: [
                        Expanded(
                          flex: 3,
                          child: TextField(
                            controller: s.name,
                            textCapitalization: TextCapitalization.sentences,
                            decoration: InputDecoration(labelText: s.kind == ServiceKind.other ? 'Service' : s.kind.label, isDense: true),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          flex: 2,
                          child: TextField(
                            controller: s.fee,
                            keyboardType: const TextInputType.numberWithOptions(decimal: true),
                            inputFormatters: clinicMoneyInput,
                            decoration: InputDecoration(labelText: 'Fee', prefixText: clinicMoneyPrefix, isDense: true),
                          ),
                        ),
                      ],
                    ),
                    CheckboxListTile(
                      contentPadding: EdgeInsets.zero,
                      dense: true,
                      controlAffinity: ListTileControlAffinity.leading,
                      value: s.share,
                      onChanged: (v) => setState(() => s.share = v ?? false),
                      title: const Text('The doctor\'s share applies'),
                    ),
                  ],
                ),
              ),
            ),
          const SizedBox(height: 8),
          Text(
            'This account keeps money only: patients\' names, phone numbers, ages and visits. It has no place for a diagnosis, '
            'a prescription or a test result.',
            style: t.bodySmall?.copyWith(color: c.muted),
          ),
        ],
      ),
      bottomNavigationBar: clinicSaveBar(context, label: 'Start', onTap: _saving ? null : _save),
    );
  }
}

class DetailsFields extends StatelessWidget {
  final TextEditingController name;
  final TextEditingController address;
  final TextEditingController phone;
  final TextEditingController days;

  const DetailsFields({super.key, required this.name, required this.address, required this.phone, required this.days});

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      TextField(
        controller: name,
        textCapitalization: TextCapitalization.words,
        decoration: const InputDecoration(labelText: 'Clinic name', prefixIcon: Icon(Icons.local_hospital_outlined)),
      ),
      const SizedBox(height: 12),
      TextField(
        controller: address,
        textCapitalization: TextCapitalization.sentences,
        decoration: const InputDecoration(labelText: 'Address', prefixIcon: Icon(Icons.place_outlined)),
      ),
      const SizedBox(height: 12),
      TextField(
        controller: phone,
        keyboardType: TextInputType.phone,
        decoration: const InputDecoration(labelText: 'Phone', prefixIcon: Icon(Icons.phone_outlined)),
      ),
      const SizedBox(height: 12),
      TextField(
        controller: days,
        keyboardType: TextInputType.number,
        inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(3)],
        decoration: const InputDecoration(
          labelText: 'Follow up days',
          prefixIcon: Icon(Icons.update_rounded),
          helperText: 'A patient seen again within these days is offered the follow up fee. 0 for never.',
          helperMaxLines: 2,
        ),
      ),
    ],
  );
}

/// How a doctor's share is worked out: the kind, and the percent or the amount.
class ShareFields extends StatelessWidget {
  final ShareKind kind;
  final TextEditingController value;
  final ValueChanged<ShareKind> onKind;
  final String? error;

  const ShareFields({super.key, required this.kind, required this.value, required this.onKind, this.error});

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      SegmentedButton<ShareKind>(
        showSelectedIcon: false,
        segments: const [
          ButtonSegment(value: ShareKind.percent, label: Text('Percent')),
          ButtonSegment(value: ShareKind.fixed, label: Text('Per patient')),
          ButtonSegment(value: ShareKind.none, label: Text('No share')),
        ],
        selected: {kind},
        onSelectionChanged: (s) => onKind(s.first),
      ),
      if (kind != ShareKind.none) ...[
        const SizedBox(height: 10),
        TextField(
          controller: value,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          inputFormatters: clinicMoneyInput,
          decoration: InputDecoration(
            labelText: kind == ShareKind.percent ? 'Percent of the fees' : 'Amount per patient',
            suffixText: kind == ShareKind.percent ? '%' : null,
            prefixText: kind == ShareKind.fixed ? clinicMoneyPrefix : null,
            helperText: kind == ShareKind.percent
                ? 'Of what each patient is charged after the discount, on the services the share applies to.'
                : 'For each patient charged anything, never more than was charged.',
            helperMaxLines: 2,
            errorText: error,
            isDense: true,
          ),
        ),
      ],
    ],
  );
}

Future<void> openDetailsForm(BuildContext context) {
  final c = context.read<ClinicController>();
  return openAdaptive<void>(context, ChangeNotifierProvider.value(value: c, child: const _DetailsForm()), height: 620);
}

class _DetailsForm extends StatefulWidget {
  const _DetailsForm();

  @override
  State<_DetailsForm> createState() => _DetailsFormState();
}

class _DetailsFormState extends State<_DetailsForm> {
  late final ClinicDetails _d = context.read<ClinicController>().book.details;
  late final _name = TextEditingController(text: _d.name.isEmpty ? context.read<ClinicController>().name : _d.name);
  late final _address = TextEditingController(text: _d.address);
  late final _phone = TextEditingController(text: _d.phone);
  late final _days = TextEditingController(text: '${_d.followUpDays}');
  bool _saving = false;

  @override
  void dispose() {
    for (final c in [_name, _address, _phone, _days]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _save() async {
    final c = context.read<ClinicController>();
    setState(() => _saving = true);
    try {
      await c.saveDetails(
        ClinicDetails(
          accountId: c.accountId,
          name: _name.text,
          address: _address.text,
          phone: _phone.text,
          followUpDays: int.tryParse(_days.text.trim()) ?? 7,
          createdAt: _d.createdAt,
        ),
      );
      if (mounted) Navigator.pop(context);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final side = context.isPhone ? 16.0 : 24.0;
    return Scaffold(
      appBar: AppBar(title: const Text('Clinic details')),
      body: ListView(
        padding: EdgeInsets.fromLTRB(side, 12, side, 24),
        children: [DetailsFields(name: _name, address: _address, phone: _phone, days: _days)],
      ),
      bottomNavigationBar: clinicSaveBar(context, label: 'Save', onTap: _saving || !context.watch<ClinicController>().canEdit ? null : _save),
    );
  }
}

Future<ClinicDoctor?> openDoctorForm(BuildContext context, {ClinicDoctor? doctor}) {
  final c = context.read<ClinicController>();
  return openAdaptive<ClinicDoctor>(
    context,
    ChangeNotifierProvider.value(value: c, child: _DoctorForm(doctor: doctor)),
    height: 560,
  );
}

class _DoctorForm extends StatefulWidget {
  final ClinicDoctor? doctor;

  const _DoctorForm({this.doctor});

  @override
  State<_DoctorForm> createState() => _DoctorFormState();
}

class _DoctorFormState extends State<_DoctorForm> {
  late final _name = TextEditingController(text: widget.doctor?.name ?? '');
  late final _value = TextEditingController(
    text: widget.doctor == null || widget.doctor!.shareKind == ShareKind.none ? '' : _plain(widget.doctor!.shareValue),
  );
  late ShareKind _kind = widget.doctor?.shareKind ?? ShareKind.percent;
  String? _nameError, _valueError;
  bool _saving = false;

  @override
  void dispose() {
    _name.dispose();
    _value.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_saving) return;
    final v = _num(_value);
    setState(() {
      _nameError = _name.text.trim().isEmpty ? 'Enter the doctor\'s name' : null;
      _valueError = _kind == ShareKind.none
          ? null
          : v <= 0
          ? 'Enter the share'
          : (_kind == ShareKind.percent && v > 100 ? 'At most 100%' : null);
    });
    if (_nameError != null || _valueError != null) return;
    setState(() => _saving = true);
    try {
      final saved = await context.read<ClinicController>().saveDoctor(id: widget.doctor?.id, name: _name.text, kind: _kind, value: v);
      if (mounted) Navigator.pop(context, saved);
    } on ArgumentError catch (e) {
      if (mounted) toast(context, '${e.message}.');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _remove() async {
    final c = context.read<ClinicController>();
    final d = widget.doctor!;
    final ok = await confirm(context, title: 'Remove ${d.name}?', message: 'They are no longer offered for a visit.', confirmLabel: 'Remove');
    if (!ok || !mounted) return;
    try {
      await c.deleteDoctor(d);
      if (mounted) Navigator.pop(context);
    } on ClinicLocked catch (e) {
      if (mounted) toast(context, e.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final side = context.isPhone ? 16.0 : 24.0;
    final d = widget.doctor;
    return Scaffold(
      appBar: AppBar(
        title: Text(d == null ? 'Add a doctor' : 'Edit ${d.name}'),
        actions: [if (d != null) IconButton(tooltip: 'Remove', icon: const Icon(Icons.delete_outline_rounded), onPressed: _remove)],
      ),
      body: ListView(
        padding: EdgeInsets.fromLTRB(side, 12, side, 24),
        children: [
          TextField(
            controller: _name,
            autofocus: d == null,
            textCapitalization: TextCapitalization.words,
            onChanged: (_) => setState(() => _nameError = null),
            decoration: InputDecoration(labelText: 'Name', hintText: 'Dr Ayesha Khan', errorText: _nameError),
          ),
          const SizedBox(height: 18),
          Text('Their share', style: t.labelLarge),
          const SizedBox(height: 8),
          ShareFields(kind: _kind, value: _value, error: _valueError, onKind: (k) => setState(() {
            _kind = k;
            _valueError = null;
          })),
          if (d != null) ...[
            const SizedBox(height: 18),
            Text(
              'A new share counts for visits from now on. Visits already taken keep the share they were taken with.',
              style: t.bodySmall?.copyWith(color: context.cash.muted),
            ),
            const SizedBox(height: 8),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              value: !d.active,
              onChanged: (left) async {
                await context.read<ClinicController>().setDoctorLeft(d, left: left);
                if (context.mounted) Navigator.pop(context);
              },
              title: const Text('No longer here'),
              subtitle: const Text('Not offered for new visits. Their visits and share stay.'),
            ),
          ],
        ],
      ),
      bottomNavigationBar: clinicSaveBar(context, label: d == null ? 'Add' : 'Save', onTap: _saving ? null : _save),
    );
  }
}

void openServices(BuildContext context) {
  final c = context.read<ClinicController>();
  Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => ChangeNotifierProvider.value(value: c, child: const ServicesPage())));
}

class ServicesPage extends StatelessWidget {
  const ServicesPage({super.key});

  @override
  Widget build(BuildContext context) {
    final c = context.watch<ClinicController>();
    final t = Theme.of(context).textTheme;
    final cash = context.cash;
    final services = c.book.services;
    return Scaffold(
      appBar: AppBar(title: const Text('Services and fees')),
      floatingActionButton: c.canEdit
          ? FloatingActionButton.extended(onPressed: () => openServiceForm(context), icon: const Icon(Icons.add_rounded), label: const Text('Add a service'))
          : null,
      body: services.isEmpty
          ? const EmptyState(icon: Icons.medical_services_outlined, title: 'No services', message: 'Add each service you charge for, with its fee.')
          : PageBody(
              maxWidth: 720,
              children: [
                for (final s in services)
                  Card(
                    margin: const EdgeInsets.only(bottom: 10),
                    child: ListTile(
                      contentPadding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
                      title: Text(s.name, style: t.titleMedium?.copyWith(fontWeight: FontWeight.w600)),
                      subtitle: Text(
                        [if (s.kind != ServiceKind.other) s.kind.label, s.shareApplies ? 'doctor\'s share applies' : 'no doctor\'s share'].join('  ·  '),
                        style: t.bodySmall?.copyWith(color: cash.muted),
                      ),
                      trailing: Text(Fmt.money(s.fee), style: moneyStyle(t.titleMedium)),
                      onTap: c.canEdit ? () => openServiceForm(context, service: s) : null,
                    ),
                  ),
                const SizedBox(height: 72),
              ],
            ),
    );
  }
}

Future<ClinicService?> openServiceForm(BuildContext context, {ClinicService? service}) {
  final c = context.read<ClinicController>();
  return openAdaptive<ClinicService>(
    context,
    ChangeNotifierProvider.value(value: c, child: _ServiceForm(service: service)),
    height: 600,
  );
}

class _ServiceForm extends StatefulWidget {
  final ClinicService? service;

  const _ServiceForm({this.service});

  @override
  State<_ServiceForm> createState() => _ServiceFormState();
}

class _ServiceFormState extends State<_ServiceForm> {
  late final _name = TextEditingController(text: widget.service?.name ?? '');
  late final _fee = TextEditingController(text: widget.service == null ? '' : _plain(widget.service!.fee));
  late bool _share = widget.service?.shareApplies ?? true;
  late ServiceKind _kind = widget.service?.kind ?? ServiceKind.other;
  String? _nameError;
  bool _saving = false;

  @override
  void dispose() {
    _name.dispose();
    _fee.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_saving) return;
    setState(() => _nameError = _name.text.trim().isEmpty ? 'Enter its name' : null);
    if (_nameError != null) return;
    setState(() => _saving = true);
    try {
      final saved = await context.read<ClinicController>().saveService(
        id: widget.service?.id,
        name: _name.text,
        fee: _num(_fee),
        shareApplies: _share,
        kind: _kind,
      );
      if (mounted) Navigator.pop(context, saved);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _remove() async {
    final c = context.read<ClinicController>();
    final ok = await confirm(
      context,
      title: 'Remove ${widget.service!.name}?',
      message: 'It is no longer offered. Earlier visits keep it with its fee.',
      confirmLabel: 'Remove',
    );
    if (!ok || !mounted) return;
    await c.deleteService(widget.service!);
    if (mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final side = context.isPhone ? 16.0 : 24.0;
    final s = widget.service;
    return Scaffold(
      appBar: AppBar(
        title: Text(s == null ? 'Add a service' : 'Edit ${s.name}'),
        actions: [if (s != null) IconButton(tooltip: 'Remove', icon: const Icon(Icons.delete_outline_rounded), onPressed: _remove)],
      ),
      body: ListView(
        padding: EdgeInsets.fromLTRB(side, 12, side, 24),
        children: [
          TextField(
            controller: _name,
            autofocus: s == null,
            textCapitalization: TextCapitalization.sentences,
            onChanged: (_) => setState(() => _nameError = null),
            decoration: InputDecoration(labelText: 'Name', hintText: 'Consultation, dressing, ECG', errorText: _nameError),
          ),
          const SizedBox(height: 14),
          TextField(
            controller: _fee,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            inputFormatters: clinicMoneyInput,
            decoration: InputDecoration(labelText: 'Fee', prefixText: clinicMoneyPrefix, helperText: 'It can be changed on each visit'),
          ),
          const SizedBox(height: 8),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            value: _share,
            onChanged: (v) => setState(() => _share = v),
            title: const Text('The doctor\'s share applies'),
            subtitle: const Text('Off for a test or supplies the clinic keeps whole'),
          ),
          const SizedBox(height: 12),
          Text('Offered', style: t.labelLarge),
          const SizedBox(height: 8),
          SegmentedButton<ServiceKind>(
            showSelectedIcon: false,
            segments: [for (final k in ServiceKind.values) ButtonSegment(value: k, label: Text(k == ServiceKind.other ? 'When chosen' : k.label))],
            selected: {_kind},
            onSelectionChanged: (v) => setState(() => _kind = v.first),
          ),
          const SizedBox(height: 6),
          Text(
            'The consultation is filled in on every new visit, and the follow up in its place for a patient seen within the follow up days.',
            style: t.bodySmall?.copyWith(color: context.cash.muted),
          ),
        ],
      ),
      bottomNavigationBar: clinicSaveBar(context, label: s == null ? 'Add' : 'Save', onTap: _saving ? null : _save),
    );
  }
}
