import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../core/theme/app_theme.dart';
import '../../core/utils/calculator.dart';
import '../../core/utils/formatters.dart';
import '../../core/utils/responsive.dart';
import '../../data/models/models.dart';
import '../../services/contact_picker.dart';
import '../../state/clinic_controller.dart';
import '../dues/cash_book_choice.dart';
import '../people/person_fields.dart';
import '../widgets/common.dart';
import 'clinic_widgets.dart';
import 'setup_forms.dart';

/// A new visit, on [day] when given and for [doctorId] when given, or [visitId] changed. Returns what was saved.
Future<ClinicVisit?> openVisitForm(BuildContext context, {String? visitId, DateTime? day, String? doctorId}) {
  final c = context.read<ClinicController>();
  return openAdaptive<ClinicVisit>(
    context,
    ChangeNotifierProvider.value(value: c, child: VisitFormPage(visitId: visitId, day: day, doctorId: doctorId)),
    width: 680,
    height: 940,
  );
}

String plainMoney(double v) => v == v.roundToDouble() ? v.toStringAsFixed(0) : v.toStringAsFixed(2);

class VisitFormPage extends StatefulWidget {
  final String? visitId;
  final DateTime? day;
  final String? doctorId;

  const VisitFormPage({super.key, this.visitId, this.day, this.doctorId});

  @override
  State<VisitFormPage> createState() => _VisitFormPageState();
}

class _VisitFormPageState extends State<VisitFormPage> {
  final _name = TextEditingController();
  final _nameFocus = FocusNode();
  final _phone = TextEditingController();
  final _email = TextEditingController();
  final _age = TextEditingController();
  final _discount = TextEditingController();
  final _reason = TextEditingController();
  final _paid = TextEditingController();

  /// The services chosen, each with its fee for this visit.
  final _fees = <String, TextEditingController>{};

  /// A service on the visit being changed that has since been removed: its name and whether the share applied.
  final _old = <String, (String, bool)>{};

  /// Each line of the visit being changed as it was taken: its name and whether the share applied, kept when it is saved again.
  final _taken = <String, (String, bool)>{};

  Person? _person;
  String? _doctorId;
  late DateTime _at;
  bool _free = false;
  DateTime? _next;
  bool _servicesTouched = false;
  bool _paidTyped = false;
  PayMethod _method = PayMethod.cash;
  bool _record = false;
  Account? _book;
  List<String> _reasons = const [];
  String? _nameError, _servicesError, _doctorError, _paidError;
  bool _saving = false;

  ClinicController get _c => context.read<ClinicController>();

  VisitState? get _editing => widget.visitId == null ? null : _c.visit(widget.visitId!);

  @override
  void initState() {
    super.initState();
    final e = _editing;
    final book = _c.book;
    if (e != null) {
      final v = e.visit;
      _person = e.person;
      _name.text = e.name;
      if (v.age != null) _age.text = '${v.age}';
      _doctorId = v.doctorId;
      _at = v.occurredAt;
      _free = v.free;
      if (v.discount >= 0.005) _discount.text = plainMoney(v.discount);
      _reason.text = v.reason;
      _next = v.nextOn;
      for (final l in e.lines) {
        _fees[l.serviceId] = TextEditingController(text: plainMoney(l.fee));
        _taken[l.serviceId] = (l.name, l.shareApplies);
        if (book.service(l.serviceId) == null) _old[l.serviceId] = (l.name, l.shareApplies);
      }
      _servicesTouched = true;
    } else {
      final now = DateTime.now();
      final day = widget.day == null || dayOf(widget.day!) == dayOf(now) ? now : DateTime(widget.day!.year, widget.day!.month, widget.day!.day, 12);
      _at = day;
      final doctors = book.activeDoctors;
      _doctorId = doctors.any((d) => d.id == widget.doctorId) ? widget.doctorId : (doctors.length == 1 ? doctors.first.id : null);
      _offerFees();
      _fillPaid(book);
      _c.lastCashBook().then((last) {
        if (!mounted) return;
        setState(() {
          _book = last ?? _c.cashBooks.firstOrNull;
          _record = last != null;
        });
      });
    }
    _c.reasons().then((r) {
      if (mounted) setState(() => _reasons = r);
    });
  }

  @override
  void dispose() {
    for (final c in [_name, _phone, _email, _age, _discount, _reason, _paid, ..._fees.values]) {
      c.dispose();
    }
    _nameFocus.dispose();
    super.dispose();
  }

  double _num(TextEditingController c) => evaluateExpression(c.text) ?? 0;

  bool get _followUp {
    final p = _person;
    return p != null && _c.book.followUp(p.id, _at, except: widget.visitId);
  }

  /// The consultation, or the follow up in its place for a patient seen within the follow up days, until services are chosen by hand.
  void _offerFees() {
    if (_servicesTouched) return;
    final book = _c.book;
    final consult = book.consultation, follow = book.followUpService;
    for (final s in [consult, follow]) {
      if (s != null) _fees.remove(s.id)?.dispose();
    }
    final pick = _followUp && follow != null ? follow : consult;
    if (pick != null) _fees[pick.id] = TextEditingController(text: plainMoney(pick.fee));
  }

  void _swap(ClinicService from, ClinicService to) {
    setState(() {
      _fees.remove(from.id)?.dispose();
      _fees[to.id] = TextEditingController(text: plainMoney(to.fee));
      _servicesTouched = true;
      _servicesError = null;
      _fillPaid(_c.book);
    });
  }

  void _toggle(ClinicService s, bool on) {
    setState(() {
      if (on) {
        _fees[s.id] = TextEditingController(text: plainMoney(s.fee));
      } else {
        _fees.remove(s.id)?.dispose();
      }
      _servicesTouched = true;
      _servicesError = null;
      _fillPaid(_c.book);
    });
  }

  List<ServiceDraft> _drafts(ClinicBook book) => [
    for (final s in book.services)
      if (_fees[s.id] case final fee?)
        (serviceId: s.id, name: _taken[s.id]?.$1 ?? s.name, fee: _num(fee), shareApplies: _taken[s.id]?.$2 ?? s.shareApplies),
    for (final MapEntry(key: id, value: (name, share)) in _old.entries)
      if (_fees[id] case final fee?) (serviceId: id, name: name, fee: _num(fee), shareApplies: share),
  ];

  VisitSums _sums(ClinicBook book) => VisitSums.of(_drafts(book), discount: _num(_discount), free: _free);

  double get _paidBefore => _editing?.paid ?? 0;

  double _dueNow(ClinicBook book) => (_sums(book).charged - (_paidBefore * 100).round()) / 100;

  void _fillPaid(ClinicBook book) {
    if (_paidTyped || _editing != null) return;
    final due = _dueNow(book);
    _paid.text = due < 0.005 ? '' : plainMoney(due);
  }

  void _pickPerson(Person p) {
    setState(() {
      _person = p;
      _nameError = null;
      final age = _c.book.ageOf(p.id);
      if (age != null && _age.text.trim().isEmpty) _age.text = '$age';
      _offerFees();
      _fillPaid(_c.book);
    });
  }

  Future<void> _contacts() async {
    final picked = await ContactPicker.pick();
    if (picked == null || !mounted) return;
    setState(() {
      _person = null;
      if (picked.name.isNotEmpty) _name.text = picked.name;
      if (picked.phone.isNotEmpty) _phone.text = picked.phone;
      _nameError = null;
    });
  }

  Future<void> _pickDay() async {
    final now = DateTime.now();
    final d = await showDatePicker(context: context, initialDate: _at, firstDate: DateTime(2000), lastDate: now);
    if (d == null || !mounted) return;
    setState(() {
      _at = DateTime(d.year, d.month, d.day, _at.hour, _at.minute);
      _offerFees();
      _fillPaid(_c.book);
    });
  }

  Future<void> _pickTime() async {
    final t = await showTimePicker(context: context, initialTime: TimeOfDay.fromDateTime(_at));
    if (t == null || !mounted) return;
    setState(() => _at = DateTime(_at.year, _at.month, _at.day, t.hour, t.minute));
  }

  Future<void> _pickNext() async {
    final first = dayAfter(dayOf(DateTime.now()), 1);
    final d = await showDatePicker(
      context: context,
      initialDate: _next != null && !_next!.isBefore(first) ? _next! : dayAfter(first, 6),
      firstDate: first,
      lastDate: DateTime(DateTime.now().year + 3),
      helpText: 'Next visit',
    );
    if (d != null && mounted) setState(() => _next = dayOf(d));
  }

  Future<void> _addService() async {
    final s = await openServiceForm(context);
    if (s != null && mounted) _toggle(s, true);
  }

  Future<void> _save() async {
    if (_saving) return;
    final book = _c.book;
    final name = _name.text.trim();
    final drafts = _drafts(book);
    final sums = _sums(book);
    final paid = _editing == null ? _num(_paid) : 0.0;
    // A number typed in "Name or phone" that found nobody is a new patient's phone, not their name.
    final number = _person == null && RegExp(r'^\+?[\d\s-]{5,}$').hasMatch(name);
    setState(() {
      if (number) {
        if (_phone.text.trim().isEmpty) _phone.text = name;
        _name.clear();
      }
      _nameError = name.isEmpty || number ? 'Enter the patient\'s name' : null;
      _doctorError = _doctorId == null ? 'Choose the doctor' : null;
      _servicesError = drafts.isEmpty && !_free ? 'Choose at least one service' : null;
      _paidError = (paid * 100).round() > sums.charged - (_paidBefore * 100).round()
          ? 'More than the visit charges: at most ${Fmt.money(_dueNow(book))}'
          : null;
    });
    if (_nameError != null || _doctorError != null || _servicesError != null || _paidError != null) return;
    setState(() => _saving = true);
    try {
      final known = _person != null && _person!.name.toLowerCase() == name.toLowerCase()
          ? _person
          : book.people.where((p) => p.name.toLowerCase() == name.toLowerCase()).firstOrNull;
      // A patient who has not reached this device yet stays the patient while the name is left as it was.
      final e = _editing;
      final waiting = known == null && e != null && e.person == null && name == e.name ? e.visit.personId : null;
      final saved = await _c.saveVisit(
        id: widget.visitId,
        personId: known?.id ?? waiting,
        newPerson: known == null && waiting == null ? (name: name, phone: _phone.text.trim(), email: _email.text.trim()) : null,
        doctorId: _doctorId!,
        at: _at,
        age: int.tryParse(_age.text.trim()),
        lines: drafts,
        discount: _num(_discount),
        free: _free,
        reason: _reason.text,
        nextOn: _next,
        paidNow: paid,
        method: _method,
        cashBook: _record && paid >= 0.005 ? (_book ?? _c.cashBooks.firstOrNull) : null,
      );
      if (mounted) Navigator.pop(context, saved);
    } on ClinicLocked catch (e) {
      if (mounted) toast(context, e.message);
    } on ArgumentError catch (e) {
      if (mounted) toast(context, '${e.message}.');
    } on StateError catch (e) {
      if (mounted) toast(context, '${e.message}.');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Widget _money(TextEditingController c, String label, {String? error, String? helper, VoidCallback? onChanged, bool dense = false}) =>
      TextField(
        controller: c,
        keyboardType: const TextInputType.numberWithOptions(decimal: true),
        inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.+\-*/×÷−]'))],
        onChanged: (_) => setState(() => onChanged?.call()),
        decoration: InputDecoration(
          labelText: label,
          prefixText: Fmt.currency.isEmpty ? null : '${Fmt.currency} ',
          errorText: error,
          helperText: helper,
          helperMaxLines: 2,
          isDense: dense,
        ),
      );

  Widget _box(String label, String value, VoidCallback onTap, IconData icon) => InkWell(
    onTap: onTap,
    borderRadius: BorderRadius.circular(AppTheme.radius),
    child: InputDecorator(
      decoration: InputDecoration(labelText: label, prefixIcon: Icon(icon), isDense: true),
      child: Text(value, maxLines: 1, overflow: TextOverflow.ellipsis),
    ),
  );

  Widget _service(ClinicBook book, String id, String name, double fee, bool share) {
    final t = Theme.of(context).textTheme;
    final c = context.cash;
    final on = _fees.containsKey(id);
    final s = book.service(id);
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(4, 2, 12, 2),
        child: Row(
          children: [
            Checkbox(value: on, onChanged: s == null && !on ? null : (v) => s == null ? _toggleOld(id, v ?? false) : _toggle(s, v ?? false)),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(name, style: t.bodyLarge?.copyWith(fontWeight: on ? FontWeight.w600 : null)),
                  Text(
                    [Fmt.money(fee), if (!share) 'no doctor\'s share', if (s == null) 'removed'].join('  ·  '),
                    style: t.bodySmall?.copyWith(color: c.muted),
                  ),
                ],
              ),
            ),
            if (on)
              SizedBox(
                width: 130,
                child: TextField(
                  controller: _fees[id],
                  textAlign: TextAlign.end,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.+\-*/×÷−]'))],
                  onChanged: (_) => setState(() {
                    _servicesTouched = true;
                    _fillPaid(book);
                  }),
                  decoration: InputDecoration(
                    isDense: true,
                    labelText: 'Fee',
                    prefixText: Fmt.currency.isEmpty ? null : '${Fmt.currency} ',
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  void _toggleOld(String id, bool on) {
    if (on) return;
    setState(() {
      _fees.remove(id)?.dispose();
      _servicesTouched = true;
    });
  }

  @override
  Widget build(BuildContext context) {
    final cc = context.watch<ClinicController>();
    final book = cc.book;
    final t = Theme.of(context).textTheme;
    final c = context.cash;
    final side = context.isPhone ? 16.0 : 24.0;
    final editing = _editing;
    final sums = _sums(book);
    final known = _person ?? book.people.where((p) => p.name.toLowerCase() == _name.text.trim().toLowerCase()).firstOrNull;
    final last = known == null ? null : book.lastVisit(known.id, _at, except: widget.visitId);
    final follow = known != null && book.followUp(known.id, _at, except: widget.visitId);
    final consult = book.consultation, followService = book.followUpService;
    final doctors = [
      for (final d in book.doctors)
        if (d.active || d.id == _doctorId) d,
    ];
    final paidNow = editing == null ? _num(_paid) : 0.0;
    final owedAfter = (sums.charged - (_paidBefore * 100).round() - (paidNow * 100).round()) / 100;

    Widget section(String title) => Padding(
      padding: const EdgeInsets.only(top: 18, bottom: 10),
      child: Text(title, style: t.titleSmall?.copyWith(color: c.muted)),
    );

    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(editing == null ? 'New visit' : 'Edit visit'),
            Text(editing == null ? cc.issuer : '${editing.tokenText}, ${Fmt.dayShort(editing.at)}', style: t.labelSmall),
          ],
        ),
      ),
      body: ListView(
        padding: EdgeInsets.fromLTRB(side, 4, side, 24),
        children: [
          section('Patient'),
          PersonNameField(
            controller: _name,
            focusNode: _nameFocus,
            people: book.people,
            autofocus: editing == null,
            byPhone: true,
            error: _nameError,
            onPicked: _pickPerson,
            onChanged: (_) => setState(() {
              if (_person != null && _person!.name != _name.text.trim()) {
                _person = null;
                _offerFees();
                _fillPaid(book);
              }
              _nameError = null;
            }),
            onContacts: _contacts,
          ),
          if (known == null && _name.text.trim().isNotEmpty) ...[
            const SizedBox(height: 14),
            TextField(
              controller: _phone,
              keyboardType: TextInputType.phone,
              maxLength: 30,
              decoration: const InputDecoration(labelText: 'Phone (optional)', counterText: '', prefixIcon: Icon(Icons.phone_outlined)),
            ),
          ],
          const SizedBox(height: 14),
          SizedBox(
            width: 160,
            child: TextField(
              controller: _age,
              keyboardType: TextInputType.number,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(3)],
              decoration: const InputDecoration(labelText: 'Age (optional)', isDense: true),
            ),
          ),
          if (last != null) ...[
            const SizedBox(height: 12),
            ClinicNotice(
              'Last seen ${Fmt.dayShort(last.at)} by ${last.doctorName}${last.owing ? ', still owes ${Fmt.money(last.owed)}' : ''}.'
              '${follow ? ' Within ${book.details.followUpDays} days, so the follow up fee is offered.' : ''}',
              icon: Icons.history_rounded,
              action: follow && consult != null && followService != null && _fees.containsKey(consult.id) && !_fees.containsKey(followService.id)
                  ? TextButton(onPressed: () => _swap(consult, followService), child: const Text('Follow up fee'))
                  : (follow && consult != null && followService != null && _fees.containsKey(followService.id)
                        ? TextButton(onPressed: () => _swap(followService, consult), child: const Text('Full fee'))
                        : null),
            ),
          ],
          section('Doctor and time'),
          if (doctors.isEmpty)
            Card(
              margin: EdgeInsets.zero,
              child: ListTile(
                leading: const Icon(Icons.medical_services_outlined),
                title: const Text('Add a doctor first'),
                trailing: const Icon(Icons.add_rounded),
                onTap: () => openDoctorForm(context),
              ),
            )
          else
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final d in doctors)
                  ChoiceChip(
                    label: Text(d.name),
                    selected: d.id == _doctorId,
                    showCheckmark: false,
                    onSelected: (_) => setState(() {
                      _doctorId = d.id;
                      _doctorError = null;
                    }),
                  ),
              ],
            ),
          if (_doctorError != null)
            Padding(
              padding: const EdgeInsets.only(top: 6, left: 4),
              child: Text(_doctorError!, style: t.bodySmall?.copyWith(color: Theme.of(context).colorScheme.error)),
            ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(child: _box('Day', Fmt.dayShort(_at), _pickDay, Icons.event_outlined)),
              const SizedBox(width: 8),
              SizedBox(width: 150, child: _box('Time', Fmt.time(_at), _pickTime, Icons.schedule_rounded)),
            ],
          ),
          const SizedBox(height: 6),
          Text('The token comes from the order of the day\'s patients for this doctor.', style: t.bodySmall?.copyWith(color: c.muted)),
          section('Services'),
          for (final s in book.services) _service(book, s.id, s.name, s.fee, s.shareApplies),
          for (final MapEntry(key: id, value: (name, share)) in _old.entries)
            if (_fees.containsKey(id)) _service(book, id, name, _num(_fees[id]!), share),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(onPressed: _addService, icon: const Icon(Icons.add_rounded), label: const Text('Add a service')),
          ),
          if (_servicesError != null)
            Padding(
              padding: const EdgeInsets.only(left: 4, bottom: 8),
              child: Text(_servicesError!, style: t.bodySmall?.copyWith(color: Theme.of(context).colorScheme.error)),
            ),
          const SizedBox(height: 8),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            value: _free,
            onChanged: (v) => setState(() {
              _free = v;
              _fillPaid(book);
            }),
            title: const Text('Free visit'),
            subtitle: const Text('Counts as a patient, charges nothing and gives no share'),
          ),
          if (!_free) ...[
            const SizedBox(height: 4),
            _money(_discount, 'Discount (optional)', onChanged: () => _fillPaid(book)),
          ],
          if (_free || _num(_discount) >= 0.005) ...[
            const SizedBox(height: 12),
            Autocomplete<String>(
              initialValue: TextEditingValue(text: _reason.text),
              optionsBuilder: (v) {
                final q = v.text.trim().toLowerCase();
                if (q.isEmpty) return _reasons.take(6);
                return _reasons.where((r) => r.toLowerCase().contains(q) && r.toLowerCase() != q).take(6);
              },
              onSelected: (r) => _reason.text = r,
              fieldViewBuilder: (context, controller, focus, submit) => TextField(
                controller: controller,
                focusNode: focus,
                onChanged: (v) => _reason.text = v,
                textCapitalization: TextCapitalization.sentences,
                decoration: InputDecoration(
                  labelText: _free ? 'Why it is free' : 'Reason for the discount',
                  hintText: 'Staff, family, poor patient',
                  isDense: true,
                ),
              ),
            ),
          ],
          section('Next visit'),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              ChoiceChip(label: const Text('None'), selected: _next == null, showCheckmark: false, onSelected: (_) => setState(() => _next = null)),
              for (final (label, days) in [('3 days', 3), ('1 week', 7), ('2 weeks', 14), ('1 month', 30)])
                ChoiceChip(
                  label: Text(label),
                  selected: _next != null && _next == dayAfter(dayOf(_at), days),
                  showCheckmark: false,
                  onSelected: (_) => setState(() => _next = dayAfter(dayOf(_at), days)),
                ),
              ActionChip(
                avatar: const Icon(Icons.event_outlined, size: 18),
                label: Text(_next == null || [3, 7, 14, 30].any((n) => _next == dayAfter(dayOf(_at), n)) ? 'Pick a day' : Fmt.dayShort(_next!)),
                onPressed: _pickNext,
              ),
            ],
          ),
          if (_next != null)
            Padding(
              padding: const EdgeInsets.only(top: 6, left: 4),
              child: Text('You are reminded that morning: ${Fmt.day(_next!)}.', style: t.bodySmall?.copyWith(color: c.muted)),
            ),
          if (editing == null) ...[
            section('Paid now'),
            _money(
              _paid,
              'Paid now',
              error: _paidError,
              helper: 'Leave it empty if the patient pays later: it is kept as owed.',
              onChanged: () {
                _paidTyped = true;
                _paidError = null;
              },
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              children: [
                ActionChip(
                  label: const Text('All of it'),
                  onPressed: () => setState(() {
                    _paidTyped = true;
                    _paid.text = sums.charged <= 0 ? '' : plainMoney(sums.chargedAmount);
                    _paidError = null;
                  }),
                ),
                ActionChip(
                  label: const Text('Pays later'),
                  onPressed: () => setState(() {
                    _paidTyped = true;
                    _paid.clear();
                    _paidError = null;
                  }),
                ),
              ],
            ),
            if (paidNow >= 0.005) ...[
              const SizedBox(height: 14),
              Text('Paid by', style: t.labelLarge),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final m in PayMethod.values)
                    ChoiceChip(
                      label: Text(m.label),
                      selected: _method == m,
                      showCheckmark: false,
                      onSelected: (_) => setState(() => _method = m),
                    ),
                ],
              ),
              const SizedBox(height: 14),
              CashBookChoice(
                record: _record,
                book: _book,
                books: cc.cashBooks,
                cashIn: true,
                none: 'Add an Expense Tracker or a Shop to keep this money in a cash book too.',
                onRecord: (v) => setState(() => _record = v),
                onBook: (a) => setState(() => _book = a),
              ),
            ],
          ],
          const SizedBox(height: 16),
          Card(
            margin: EdgeInsets.zero,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
              child: Column(
                children: [
                  ClinicSum('Fees', Fmt.money(sums.feesAmount)),
                  if (sums.discount > 0) ClinicSum(_free ? 'Free visit' : 'Discount', '-${Fmt.money(sums.discountAmount)}'),
                  ClinicSum('Charged', Fmt.money(sums.chargedAmount), strong: true),
                  if (_paidBefore >= 0.005) ClinicSum('Paid before', '-${Fmt.money(_paidBefore)}', color: c.inText),
                  if (paidNow >= 0.005) ClinicSum('Paid now', '-${Fmt.money(paidNow)}', color: c.inText),
                  ClinicSum('Owed', Fmt.money(owedAfter < 0 ? 0 : owedAfter), strong: true, color: owedAfter >= 0.005 ? c.outText : null),
                ],
              ),
            ),
          ),
          const SizedBox(height: 10),
          Text(
            'A visit keeps money only: no diagnosis, prescription or test result is written here.',
            style: t.bodySmall?.copyWith(color: c.muted),
          ),
        ],
      ),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: EdgeInsets.fromLTRB(side, 8, side, 12 + MediaQuery.viewInsetsOf(context).bottom),
          child: FilledButton.icon(
            style: FilledButton.styleFrom(minimumSize: const Size(0, 52), backgroundColor: clinicColors(context).add),
            onPressed: _saving || !cc.canEdit ? null : _save,
            icon: Icon(editing == null ? newVisitIcon : Icons.check_rounded),
            label: Text(editing == null ? 'Save visit' : 'Save changes'),
          ),
        ),
      ),
    );
  }
}
