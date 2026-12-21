import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../core/theme/app_theme.dart';
import '../../core/utils/calculator.dart';
import '../../core/utils/formatters.dart';
import '../../core/utils/responsive.dart';
import '../../data/models/models.dart';
import '../../services/contact_picker.dart';
import '../../state/rent_controller.dart';
import '../debt/debt_widgets.dart' show DebtButton;
import '../people/person_fields.dart';
import '../widgets/common.dart';
import 'rent_widgets.dart';

Future<Tenancy?> openTenantForm(BuildContext context, {String? unitId, String? tenancyId}) {
  final rent = context.read<RentController>();
  return openAdaptive<Tenancy>(
    context,
    ChangeNotifierProvider.value(
      value: rent,
      child: TenantFormPage(unitId: unitId, tenancyId: tenancyId),
    ),
    height: 860,
  );
}

class TenantFormPage extends StatefulWidget {
  final String? unitId;
  final String? tenancyId;

  const TenantFormPage({super.key, this.unitId, this.tenancyId});

  @override
  State<TenantFormPage> createState() => _TenantFormPageState();
}

class _TenantFormPageState extends State<TenantFormPage> {
  RentController get _rent => context.read<RentController>();

  late final TenancyState? _editing = widget.tenancyId == null ? null : _rent.tenancy(widget.tenancyId!);

  late String? _unitId = widget.unitId ?? _emptyUnits.firstOrNull?.unit.id;
  late Person? _person = _editing?.person;

  late final _unitName = TextEditingController();
  late final _address = TextEditingController();
  late final _name = TextEditingController(text: _person?.name ?? '');
  late final _phone = TextEditingController(text: _person?.phone ?? '');
  late final _amount = TextEditingController(text: _plain(_editing?.tenancy.rent));
  late final _advance = TextEditingController(text: _plain(_editing?.tenancy.advance));
  late final _note = TextEditingController(text: _editing?.tenancy.note ?? '');
  final _nameFocus = FocusNode();
  late int _dueDay = _editing?.tenancy.dueDay ?? 1;
  late DateTime _start = _editing?.tenancy.startOn ?? DateTime.now();
  String? _unitError, _nameError, _amountError;
  bool _saving = false;

  static String _plain(double? v) {
    if (v == null || v < 0.005) return '';
    return v == v.roundToDouble() ? v.toStringAsFixed(0) : v.toStringAsFixed(2);
  }

  List<UnitState> get _emptyUnits => [for (final u in _rent.book.units) if (u.empty) u];

  List<Person> get _free {
    final busy = {for (final t in _rent.book.current) t.tenancy.personId};
    return [for (final p in _rent.people) if (!busy.contains(p.id)) p];
  }

  @override
  void dispose() {
    for (final c in [_unitName, _address, _name, _phone, _amount, _advance, _note]) {
      c.dispose();
    }
    _nameFocus.dispose();
    super.dispose();
  }

  Future<void> _contacts() async {
    final picked = await ContactPicker.pick();
    if (picked == null || !mounted) return;
    setState(() {
      if (_editing == null) _person = null;
      if (picked.name.isNotEmpty) _name.text = picked.name;
      if (picked.phone.isNotEmpty) _phone.text = picked.phone;
      _nameError = null;
    });
  }

  Future<void> _pickStart() async {
    final d = await showDatePicker(
      context: context,
      initialDate: _start,
      firstDate: DateTime(2000),
      lastDate: DateTime.now().add(const Duration(days: 366)),
      helpText: 'Moved in on',
    );
    if (d != null) setState(() => _start = d);
  }

  double? _money(TextEditingController c) {
    final v = evaluateExpression(c.text);
    return v == null ? null : double.parse(v.toStringAsFixed(2));
  }

  Future<void> _save() async {
    if (_saving) return;
    final name = _name.text.trim();
    final amount = _money(_amount) ?? 0;
    final newUnit = _editing == null && _unitId == null;
    setState(() {
      _unitError = newUnit && _unitName.text.trim().isEmpty ? 'Name the unit, such as Flat 2' : null;
      _nameError = name.isEmpty ? 'Enter the tenant\'s name' : null;
      _amountError = amount <= 0 ? 'Enter the monthly rent' : null;
    });
    if (_unitError != null || _nameError != null || _amountError != null) return;
    setState(() => _saving = true);
    try {
      final advance = _money(_advance) ?? 0;
      final editing = _editing;
      if (editing != null) {
        final t = editing.tenancy.copyWith(
          rent: amount,
          dueDay: _dueDay,
          advance: advance,
          startOn: DateTime(_start.year, _start.month, _start.day),
          note: _note.text,
        );
        await _rent.updateTenancy(t);
        final p = editing.person;
        if (p != null && (p.name != name || p.phone != _phone.text.trim())) {
          await _rent.updatePerson(p.copyWith(name: name, phone: _phone.text.trim()));
        }
        if (mounted) Navigator.pop(context, t);
        return;
      }
      final known = _person ?? _free.where((p) => p.name.toLowerCase() == name.toLowerCase()).firstOrNull;
      if (known != null && _phone.text.trim() != known.phone && _phone.text.trim().isNotEmpty) {
        await _rent.updatePerson(known.copyWith(phone: _phone.text.trim()));
      }
      final t = await _rent.addTenancy(
        unitId: _unitId,
        newUnit: newUnit ? (name: _unitName.text.trim(), address: _address.text.trim()) : null,
        personId: known?.id,
        newPerson: known == null ? (name: name, phone: _phone.text.trim()) : null,
        rent: amount,
        dueDay: _dueDay,
        advance: advance,
        startOn: _start,
        note: _note.text,
      );
      if (mounted) Navigator.pop(context, t);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Widget _moneyField(TextEditingController c, String label, {String? error, String? helper, bool autofocus = false}) =>
      TextField(
        controller: c,
        autofocus: autofocus,
        keyboardType: const TextInputType.numberWithOptions(decimal: true),
        inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.+\-*/×÷−]'))],
        textInputAction: TextInputAction.next,
        onChanged: (_) => setState(() => _amountError = null),
        decoration: InputDecoration(
          labelText: label,
          prefixText: Fmt.currency.isEmpty ? null : '${Fmt.currency}  ',
          errorText: error,
          helperText: helper,
          helperMaxLines: 2,
        ),
      );

  @override
  Widget build(BuildContext context) {
    final rent = context.watch<RentController>();
    final t = Theme.of(context).textTheme;
    final c = context.cash;
    final side = context.isPhone ? 16.0 : 24.0;
    final editing = _editing;
    final fixedUnit = widget.unitId == null ? null : rent.unit(widget.unitId!);
    final empty = _emptyUnits;
    final changes = editing?.changes.length ?? 0;

    Widget section(String title) => Padding(
      padding: const EdgeInsets.only(top: 18, bottom: 10),
      child: Text(title, style: t.titleSmall?.copyWith(color: c.muted)),
    );

    return Scaffold(
      appBar: AppBar(title: Text(editing == null ? 'Add tenant' : 'Edit tenant')),
      body: ListView(
        padding: EdgeInsets.fromLTRB(side, 4, side, 16),
        children: [
          if (editing == null) ...[
            section('Unit'),
            if (fixedUnit != null)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: UnitBadge(fixedUnit.unit, null),
                title: Text(fixedUnit.unit.name),
                subtitle: fixedUnit.unit.address.isEmpty ? null : Text(fixedUnit.unit.address),
              )
            else ...[
              if (empty.isNotEmpty)
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final u in empty)
                      ChoiceChip(
                        avatar: Icon(unitIcon(u.unit.name), size: 18),
                        label: Text(u.unit.name),
                        selected: _unitId == u.unit.id,
                        showCheckmark: false,
                        onSelected: (_) => setState(() => _unitId = u.unit.id),
                      ),
                    ChoiceChip(
                      avatar: const Icon(Icons.add_rounded, size: 18),
                      label: const Text('New unit'),
                      selected: _unitId == null,
                      showCheckmark: false,
                      onSelected: (_) => setState(() => _unitId = null),
                    ),
                  ],
                ),
              if (_unitId == null) ...[
                if (empty.isNotEmpty) const SizedBox(height: 14),
                TextField(
                  controller: _unitName,
                  autofocus: rent.book.units.isEmpty,
                  maxLength: 80,
                  textCapitalization: TextCapitalization.words,
                  textInputAction: TextInputAction.next,
                  onChanged: (_) => setState(() => _unitError = null),
                  decoration: InputDecoration(
                    labelText: 'Unit',
                    hintText: 'Flat 2, House 14, Shop 3',
                    counterText: '',
                    errorText: _unitError,
                    prefixIcon: Icon(unitIcon(_unitName.text)),
                  ),
                ),
                const SizedBox(height: 14),
                TextField(
                  controller: _address,
                  maxLength: 200,
                  textCapitalization: TextCapitalization.words,
                  textInputAction: TextInputAction.next,
                  decoration: const InputDecoration(
                    labelText: 'Address (optional)',
                    counterText: '',
                    prefixIcon: Icon(Icons.place_outlined),
                  ),
                ),
              ],
            ],
          ],
          section('Tenant'),
          PersonNameField(
            controller: _name,
            focusNode: _nameFocus,
            people: editing == null ? _free : const [],
            autofocus: editing == null && rent.book.units.isNotEmpty,
            error: _nameError,
            onChanged: (_) => setState(() {
              _nameError = null;
              if (editing == null) _person = null;
            }),
            onPicked: (p) => setState(() {
              _person = p;
              _phone.text = p.phone;
              _nameError = null;
            }),
            onContacts: _contacts,
          ),
          const SizedBox(height: 14),
          TextField(
            controller: _phone,
            keyboardType: TextInputType.phone,
            maxLength: 30,
            textInputAction: TextInputAction.next,
            decoration: const InputDecoration(
              labelText: 'Phone (optional)',
              helperText: 'For sending reminders and receipts on WhatsApp or by text message',
              helperMaxLines: 2,
              counterText: '',
              prefixIcon: Icon(Icons.phone_outlined),
            ),
          ),
          section('Rent'),
          _moneyField(
            _amount,
            editing == null || changes == 0 ? 'Monthly rent' : 'Monthly rent at the start',
            error: _amountError,
            helper: changes == 0 ? null : 'Later changes to the rent stay as they are.',
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              Expanded(
                child: DropdownButtonFormField<int>(
                  initialValue: _dueDay,
                  isExpanded: true,
                  decoration: const InputDecoration(labelText: 'Due every month on', prefixIcon: Icon(Icons.event_repeat_outlined)),
                  items: [
                    for (var d = 1; d <= 31; d++)
                      DropdownMenuItem(value: d, child: Text(d == 31 ? 'The last day' : dueDayText(d).replaceFirst('the', 'The'))),
                  ],
                  onChanged: (d) => setState(() => _dueDay = d ?? 1),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          InkWell(
            onTap: _pickStart,
            borderRadius: BorderRadius.circular(AppTheme.radius),
            child: InputDecorator(
              decoration: const InputDecoration(labelText: 'Moved in on', prefixIcon: Icon(Icons.key_outlined)),
              child: Text(Fmt.day(_start)),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 6, 12, 0),
            child: Text(
              'Rent is owed for every month from ${Fmt.month(_start)}, the first one in full.',
              style: t.bodySmall?.copyWith(color: c.muted),
            ),
          ),
          const SizedBox(height: 14),
          _moneyField(_advance, 'Advance or security held (optional)'),
          const SizedBox(height: 14),
          TextField(
            controller: _note,
            maxLength: 300,
            minLines: 1,
            maxLines: 3,
            textCapitalization: TextCapitalization.sentences,
            decoration: const InputDecoration(labelText: 'Notes (optional)', counterText: ''),
          ),
        ],
      ),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: EdgeInsets.fromLTRB(side, 8, side, 12 + MediaQuery.viewInsetsOf(context).bottom),
          child: DebtButton(
            label: editing == null ? 'Add tenant' : 'Save',
            icon: editing == null ? addTenantIcon : Icons.check_rounded,
            color: rentColors(context).add,
            onTap: _saving || !rent.canEdit ? null : _save,
          ),
        ),
      ),
    );
  }
}
