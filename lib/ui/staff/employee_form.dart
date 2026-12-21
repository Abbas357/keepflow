import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/theme/app_theme.dart';
import '../../core/utils/formatters.dart';
import '../../core/utils/responsive.dart';
import '../../data/models/models.dart';
import '../../services/contact_picker.dart';
import '../../state/staff_controller.dart';
import '../debt/debt_widgets.dart' show DebtButton;
import '../people/person_fields.dart';
import '../widgets/common.dart';
import 'staff_widgets.dart';

Future<StaffMember?> openEmployeeForm(BuildContext context, {String? memberId}) {
  final staff = context.read<StaffController>();
  return openAdaptive<StaffMember>(
    context,
    ChangeNotifierProvider.value(
      value: staff,
      child: EmployeeFormPage(memberId: memberId),
    ),
    height: 860,
  );
}

class EmployeeFormPage extends StatefulWidget {
  final String? memberId;

  const EmployeeFormPage({super.key, this.memberId});

  @override
  State<EmployeeFormPage> createState() => _EmployeeFormPageState();
}

class _EmployeeFormPageState extends State<EmployeeFormPage> {
  StaffController get _staff => context.read<StaffController>();

  late final StaffState? _editing = widget.memberId == null ? null : _staff.member(widget.memberId!);
  late Person? _person = _editing?.person;
  late final _name = TextEditingController(text: _person?.name ?? '');
  late final _phone = TextEditingController(text: _person?.phone ?? '');
  late final _role = TextEditingController(text: _editing?.member.role ?? '');
  final _salary = TextEditingController();
  late final _note = TextEditingController(text: _editing?.member.note ?? '');
  final _nameFocus = FocusNode();
  late bool _daily = _editing?.daily ?? false;
  late DateTime _joined = _editing?.member.joinedOn ?? _staff.book.today;

  late DateTime? _from = _editing?.member.payFrom;
  bool _fromSet = false;
  List<String> _roles = const [];
  String? _nameError, _salaryError;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _staff.roleSuggestions().then((r) {
      if (mounted) setState(() => _roles = r);
    });
  }

  @override
  void dispose() {
    for (final c in [_name, _phone, _role, _salary, _note]) {
      c.dispose();
    }
    _nameFocus.dispose();
    super.dispose();
  }

  DateTime get _joinMonth => monthOf(_joined);

  List<DateTime> get _fromMonths {
    final last = _staff.book.payMonth;
    if (!_joinMonth.isBefore(last)) return [_joinMonth];
    return [for (var m = _joinMonth; !m.isAfter(last); m = monthAfter(m, 1)) m];
  }

  DateTime get _firstPay {
    final months = _fromMonths;
    final from = _from;
    if (from != null && months.contains(from)) return from;
    return months.length > 1 && _editing == null && !_fromSet ? months.last : months.first;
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

  Future<void> _save() async {
    if (_saving) return;
    final editing = _editing;
    final name = _name.text.trim();
    final salary = feeMoney(_salary.text);
    setState(() {
      _nameError = name.isEmpty ? "Enter the employee's name" : null;
      _salaryError = editing == null && (salary == null || salary <= 0)
          ? (_daily ? 'Enter the pay for one day' : 'Enter the monthly salary')
          : null;
    });
    if (_nameError != null || _salaryError != null) return;
    final first = _firstPay;
    final payFrom = first.isAfter(_joinMonth) ? first : null;
    setState(() => _saving = true);
    try {
      if (editing != null) {
        final m = editing.member.copyWith(
          role: _role.text,
          joinedOn: DateTime(_joined.year, _joined.month, _joined.day),
          payFrom: payFrom,
          fromJoining: payFrom == null,
          note: _note.text,
        );
        await _staff.updateMember(m);
        final p = editing.person;
        if (p != null && (p.name != name || p.phone != _phone.text.trim())) {
          await _staff.updatePerson(p.copyWith(name: name, phone: _phone.text.trim()));
        }
        if (mounted) Navigator.pop(context, m);
        return;
      }
      final known = _person;
      if (known != null && _phone.text.trim().isNotEmpty && known.phone != _phone.text.trim()) {
        await _staff.updatePerson(known.copyWith(phone: _phone.text.trim()));
      }
      final added = await _staff.addMember(
        personId: known?.id,
        name: name,
        phone: _phone.text,
        role: _role.text,
        daily: _daily,
        salary: salary!,
        joinedOn: _joined,
        payFrom: payFrom,
        note: _note.text,
      );
      if (mounted) Navigator.pop(context, added);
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
    final editing = _editing;
    final months = _fromMonths;
    final first = _firstPay;
    final salary = feeMoney(_salary.text);
    final dim = DateTime(_joined.year, _joined.month + 1, 0).day;
    final partFirst = !_daily && first == _joinMonth && _joined.day > 1;

    Widget section(String title) => Padding(
      padding: const EdgeInsets.only(top: 18, bottom: 10),
      child: Text(title, style: t.titleSmall?.copyWith(color: c.muted)),
    );

    final roles = [for (final r in _roles) if (r.toLowerCase() != _role.text.trim().toLowerCase()) r].take(6).toList();

    return Scaffold(
      appBar: AppBar(title: Text(editing == null ? 'Add employee' : 'Edit employee')),
      body: ListView(
        padding: EdgeInsets.fromLTRB(side, 8, side, 16),
        children: [
          section('Employee'),
          PersonNameField(
            controller: _name,
            focusNode: _nameFocus,
            people: editing == null ? staff.free : const [],
            autofocus: editing == null,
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
              helperText: 'For sending salary slips on WhatsApp or by text message',
              counterText: '',
              prefixIcon: Icon(Icons.phone_outlined),
            ),
          ),
          const SizedBox(height: 14),
          TextField(
            controller: _role,
            maxLength: 60,
            textCapitalization: TextCapitalization.words,
            textInputAction: TextInputAction.next,
            onChanged: (_) => setState(() {}),
            decoration: const InputDecoration(
              labelText: 'Role (optional)',
              hintText: 'Cashier, Driver, Cook, Teacher',
              counterText: '',
              prefixIcon: Icon(Icons.badge_outlined),
            ),
          ),
          if (roles.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final r in roles)
                    ActionChip(label: Text(r), onPressed: () => setState(() => _role.text = r)),
                ],
              ),
            ),
          section('Pay'),
          if (editing == null) ...[
            SegmentedButton<bool>(
              segments: const [
                ButtonSegment(value: false, label: Text('Monthly salary'), icon: Icon(Icons.calendar_month_outlined)),
                ButtonSegment(value: true, label: Text('Daily wage'), icon: Icon(Icons.today_outlined)),
              ],
              selected: {_daily},
              onSelectionChanged: (v) => setState(() {
                _daily = v.first;
                _salaryError = null;
              }),
            ),
            const SizedBox(height: 14),
            feeAmountField(
              _salary,
              label: _daily ? 'Pay for one day' : 'Monthly salary',
              error: _salaryError,
              helper: _daily
                  ? 'Paid for the days worked. Add the days worked each month.'
                  : 'Advances, deductions, bonuses and days absent change what each month pays.',
              onChanged: (_) => setState(() => _salaryError = null),
            ),
          ] else
            Text(
              '${payText(editing.daily, editing.salaryNow)}. To change it from a month, use Raise salary.',
              style: t.bodySmall?.copyWith(color: c.muted),
            ),
          const SizedBox(height: 14),
          DayField(
            label: 'Joined on',
            value: _joined,
            icon: Icons.how_to_reg_outlined,
            last: DateTime.now().add(const Duration(days: 366)),
            onChanged: (d) => setState(() {
              _joined = DateTime(d.year, d.month, d.day);
              if (_from != null && !_fromMonths.contains(_from)) _from = null;
            }),
          ),
          if (months.length > 1) ...[
            const SizedBox(height: 14),
            MonthField(
              label: 'Count pay from',
              value: first,
              months: months,
              helper: first == months.first
                  ? 'Every month from joining is counted, and what was not paid is owed.'
                  : 'Months before ${Fmt.month(first)} are not counted: they were settled before this account.',
              onChanged: (m) => setState(() {
                _from = m;
                _fromSet = true;
              }),
            ),
          ],
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
            child: Text(
              partFirst
                  ? 'Joining on the ${_joined.day}: ${Fmt.month(_joined)} pays ${dim - _joined.day + 1} of its $dim days'
                        '${salary == null || salary <= 0 ? '' : ', ${Fmt.money((salary * (dim - _joined.day + 1) / dim * 100).round() / 100)}'}.'
                  : 'Pay is counted from ${Fmt.month(first)}${_daily ? ', for the days worked' : ', the whole month'}.',
              style: t.bodySmall?.copyWith(color: c.muted),
            ),
          ),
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
            label: editing == null ? 'Add employee' : 'Save',
            icon: editing == null ? addStaffIcon : Icons.check_rounded,
            color: staffColors(context).advance,
            onTap: _saving || !staff.canEdit ? null : _save,
          ),
        ),
      ),
    );
  }
}
