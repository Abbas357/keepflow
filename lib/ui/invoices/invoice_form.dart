import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../core/theme/app_theme.dart';
import '../../core/utils/calculator.dart';
import '../../core/utils/formatters.dart';
import '../../core/utils/responsive.dart';
import '../../data/models/models.dart';
import '../../services/contact_picker.dart';
import '../../state/invoice_controller.dart';
import '../people/person_fields.dart';
import '../widgets/common.dart';
import 'invoice_widgets.dart';

/// A new invoice for [personId], or [invoiceId] changed. Returns what was saved.
Future<Invoice?> openInvoiceForm(BuildContext context, {String? invoiceId, String? personId}) {
  final c = context.read<InvoiceController>();
  return openAdaptive<Invoice>(
    context,
    ChangeNotifierProvider.value(value: c, child: InvoiceFormPage(invoiceId: invoiceId, personId: personId)),
    width: 680,
    height: 900,
  );
}

class _Line {
  final what = TextEditingController();
  final quantity = TextEditingController(text: '1');
  final price = TextEditingController();
  final focus = FocusNode();

  void dispose() {
    what.dispose();
    quantity.dispose();
    price.dispose();
    focus.dispose();
  }
}

class InvoiceFormPage extends StatefulWidget {
  final String? invoiceId;
  final String? personId;

  const InvoiceFormPage({super.key, this.invoiceId, this.personId});

  @override
  State<InvoiceFormPage> createState() => _InvoiceFormPageState();
}

class _InvoiceFormPageState extends State<InvoiceFormPage> {
  final _name = TextEditingController();
  final _nameFocus = FocusNode();
  final _phone = TextEditingController();
  final _email = TextEditingController();
  final _discount = TextEditingController();
  final _tax = TextEditingController();
  final _note = TextEditingController();
  final _lines = <_Line>[];
  Person? _person;
  late DateTime _date;
  late DateTime _due;
  DiscountKind _kind = DiscountKind.amount;
  Map<String, double> _used = const {};
  String? _nameError, _linesError;
  bool _saving = false;

  InvoiceController get _c => context.read<InvoiceController>();

  InvoiceState? get _editing => widget.invoiceId == null ? null : _c.invoice(widget.invoiceId!);

  static String _plain(double v) => v == v.roundToDouble() ? v.toStringAsFixed(0) : v.toStringAsFixed(2);

  @override
  void initState() {
    super.initState();
    final s = _c.book.settings;
    final today = DateTime.now();
    final e = _editing;
    if (e != null) {
      final i = e.invoice;
      _person = e.person;
      _name.text = e.name;
      _date = i.issuedOn;
      _due = i.dueOn;
      _kind = i.discountKind;
      if (i.discount > 0) _discount.text = _plain(i.discount);
      if (i.taxPercent > 0) _tax.text = qtyText(i.taxPercent);
      _note.text = i.note;
      for (final l in e.lines) {
        _lines.add(
          _Line()
            ..what.text = l.what
            ..quantity.text = qtyText(l.quantity)
            ..price.text = _plain(l.price),
        );
      }
    } else {
      _date = DateTime(today.year, today.month, today.day);
      _due = dayAfter(_date, s.dueDays);
      if (s.taxPercent > 0) _tax.text = qtyText(s.taxPercent);
      final p = widget.personId == null ? null : _c.book.people.where((p) => p.id == widget.personId).firstOrNull;
      if (p != null) {
        _person = p;
        _name.text = p.name;
      }
    }
    if (_lines.isEmpty) _lines.add(_Line());
    _c.usedLines().then((u) {
      if (mounted) setState(() => _used = u);
    });
  }

  @override
  void dispose() {
    for (final c in [_name, _phone, _email, _discount, _tax, _note]) {
      c.dispose();
    }
    _nameFocus.dispose();
    for (final l in _lines) {
      l.dispose();
    }
    super.dispose();
  }

  double _num(TextEditingController c) => evaluateExpression(c.text) ?? 0;

  List<InvoiceLineDraft> get _drafts => [
    for (final l in _lines)
      if (l.what.text.trim().isNotEmpty) (what: l.what.text.trim(), quantity: _num(l.quantity), price: _num(l.price)),
  ];

  InvoiceSums get _sums => InvoiceSums.of(_drafts, discount: _num(_discount), kind: _kind, taxPercent: _num(_tax));

  /// Saved items first, then anything billed before, each with its price.
  List<(String, double)> get _options {
    final out = <String, double>{for (final i in _c.book.items) i.name: i.price};
    for (final MapEntry(:key, :value) in _used.entries) {
      out.putIfAbsent(key, () => value);
    }
    return [for (final MapEntry(:key, :value) in out.entries) (key, value)];
  }

  Future<void> _contacts() async {
    final picked = await ContactPicker.pick();
    if (picked == null || !mounted) return;
    setState(() {
      _person = null;
      if (picked.name.isNotEmpty) _name.text = picked.name;
      if (picked.phone.isNotEmpty) _phone.text = picked.phone;
      if (picked.email.isNotEmpty) _email.text = picked.email;
      _nameError = null;
    });
  }

  /// An invoice is dated today or earlier; only its due day can be ahead.
  Future<DateTime?> _pick(DateTime initial, String help, {bool ahead = false}) {
    final today = dayOf(DateTime.now());
    final last = ahead ? dayAfter(today, 3660) : today;
    return showDatePicker(
      context: context,
      initialDate: initial.isAfter(last) ? last : initial,
      firstDate: DateTime(2000),
      lastDate: last,
      helpText: help,
    );
  }

  Future<void> _save({required bool issue}) async {
    if (_saving) return;
    final name = _name.text.trim();
    final drafts = _drafts;
    setState(() {
      _nameError = name.isEmpty ? 'Enter the customer\'s name' : null;
      _linesError = drafts.isEmpty
          ? 'Add at least one line'
          : drafts.any((d) => d.quantity <= 0)
          ? 'Each line needs a quantity above zero'
          : null;
    });
    if (_nameError != null || _linesError != null) return;
    setState(() => _saving = true);
    try {
      final known = _person != null && _person!.name.toLowerCase() == name.toLowerCase()
          ? _person
          : _c.book.people.where((p) => p.name.toLowerCase() == name.toLowerCase()).firstOrNull;
      final saved = await _c.save(
        id: widget.invoiceId,
        personId: known?.id,
        newPerson: known == null ? (name: name, phone: _phone.text.trim(), email: _email.text.trim()) : null,
        issuedOn: _date,
        dueOn: _due,
        lines: drafts,
        discount: _num(_discount),
        discountKind: _kind,
        taxPercent: _num(_tax),
        note: _note.text,
        issue: issue,
      );
      if (mounted) Navigator.pop(context, saved);
    } on InvoiceLocked catch (e) {
      if (mounted) toast(context, e.message);
    } on ArgumentError catch (e) {
      if (mounted) toast(context, '${e.message}.');
    } on StateError catch (e) {
      if (mounted) toast(context, '${e.message}.');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Widget _moneyField(TextEditingController c, String label, {String? prefix, String? suffix}) => TextField(
    controller: c,
    keyboardType: const TextInputType.numberWithOptions(decimal: true),
    inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.+\-*/×÷−]'))],
    onChanged: (_) => setState(() {}),
    decoration: InputDecoration(labelText: label, prefixText: prefix, suffixText: suffix, isDense: true),
  );

  Widget _lineCard(int index) {
    final l = _lines[index];
    final t = Theme.of(context).textTheme;
    final c = context.cash;
    final amount = _num(l.quantity) * _num(l.price);
    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 12, 4, 12),
        child: Column(
          children: [
            Row(
              children: [
                Expanded(
                  child: RawAutocomplete<(String, double)>(
                    textEditingController: l.what,
                    focusNode: l.focus,
                    displayStringForOption: (o) => o.$1,
                    optionsBuilder: (v) {
                      final q = v.text.trim().toLowerCase();
                      if (q.isEmpty) return const [];
                      return _options.where((o) => o.$1.toLowerCase().contains(q) && o.$1.toLowerCase() != q).take(8);
                    },
                    onSelected: (o) => setState(() {
                      if (_num(l.price) <= 0) l.price.text = _plain(o.$2);
                      _linesError = null;
                    }),
                    fieldViewBuilder: (context, controller, focus, submit) => TextField(
                      controller: controller,
                      focusNode: focus,
                      textCapitalization: TextCapitalization.sentences,
                      onChanged: (_) => setState(() => _linesError = null),
                      decoration: InputDecoration(labelText: 'Line ${index + 1}: what', isDense: true),
                    ),
                    optionsViewBuilder: (context, select, options) => Align(
                      alignment: Alignment.topLeft,
                      child: Material(
                        elevation: 4,
                        borderRadius: BorderRadius.circular(AppTheme.radius),
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxHeight: 280, maxWidth: 420),
                          child: ListView(
                            padding: EdgeInsets.zero,
                            shrinkWrap: true,
                            children: [
                              for (final o in options)
                                ListTile(
                                  dense: true,
                                  title: Text(o.$1),
                                  trailing: Text(Fmt.money(o.$2), style: t.bodySmall),
                                  onTap: () => select(o),
                                ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                IconButton(
                  tooltip: 'Remove this line',
                  onPressed: _lines.length == 1
                      ? null
                      : () => setState(() {
                          _lines.removeAt(index).dispose();
                        }),
                  icon: const Icon(Icons.close_rounded),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Padding(
              padding: const EdgeInsets.only(right: 12),
              child: Row(
                children: [
                  SizedBox(width: 108, child: _moneyField(l.quantity, 'Quantity')),
                  const SizedBox(width: 10),
                  Expanded(child: _moneyField(l.price, 'Unit price', prefix: Fmt.currency.isEmpty ? null : '${Fmt.currency} ')),
                  const SizedBox(width: 12),
                  ConstrainedBox(
                    constraints: const BoxConstraints(minWidth: 90),
                    child: Text(
                      Fmt.money(amount),
                      textAlign: TextAlign.right,
                      style: moneyStyle(t.titleSmall, color: amount > 0 ? null : c.muted),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _dateBox(String label, DateTime value, ValueChanged<DateTime> onPicked, {bool ahead = false}) => InkWell(
    onTap: () async {
      final d = await _pick(value, label, ahead: ahead);
      if (d != null) onPicked(d);
    },
    borderRadius: BorderRadius.circular(AppTheme.radius),
    child: InputDecorator(
      decoration: InputDecoration(labelText: label, prefixIcon: const Icon(Icons.calendar_today_outlined), isDense: true),
      child: Text(Fmt.dayShort(value)),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final ic = context.watch<InvoiceController>();
    final t = Theme.of(context).textTheme;
    final c = context.cash;
    final side = context.isPhone ? 16.0 : 24.0;
    final editing = _editing;
    final estimate = editing == null || editing.invoice.estimate;
    final sums = _sums;
    final days = daysBetween(_date, _due);

    Widget section(String title) => Padding(
      padding: const EdgeInsets.only(top: 18, bottom: 10),
      child: Text(title, style: t.titleSmall?.copyWith(color: c.muted)),
    );

    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(editing == null ? 'New invoice' : (estimate ? 'Edit estimate' : 'Edit invoice ${editing.number}')),
            Text(
              estimate ? 'Next number ${ic.book.nextNumberText}' : ic.business,
              style: t.labelSmall,
            ),
          ],
        ),
      ),
      body: ListView(
        padding: EdgeInsets.fromLTRB(side, 4, side, 24),
        children: [
          section('Customer'),
          PersonNameField(
            controller: _name,
            focusNode: _nameFocus,
            people: ic.book.people,
            autofocus: editing == null && _person == null,
            error: _nameError,
            onPicked: (p) => setState(() {
              _person = p;
              _nameError = null;
            }),
            onChanged: (_) => setState(() {
              if (_person != null && _person!.name != _name.text.trim()) _person = null;
              _nameError = null;
            }),
            onContacts: _contacts,
          ),
          if (_person == null && _name.text.trim().isNotEmpty &&
              !ic.book.people.any((p) => p.name.toLowerCase() == _name.text.trim().toLowerCase())) ...[
            const SizedBox(height: 14),
            PersonContactFields(email: _email, phone: _phone, onEmailChanged: () {}, onEmailContacts: _contacts),
          ],
          section('Dates'),
          Row(
            children: [
              Expanded(
                child: _dateBox('Date', _date, (d) => setState(() {
                  final keep = daysBetween(_date, _due);
                  _date = d;
                  _due = dayAfter(d, keep < 0 ? 0 : keep);
                })),
              ),
              const SizedBox(width: 12),
              Expanded(child: _dateBox('Due', _due, (d) => setState(() => _due = d.isBefore(_date) ? _date : d), ahead: true)),
            ],
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final (n, label) in const [(0, 'On receipt'), (7, '7 days'), (15, '15 days'), (30, '30 days')])
                ChoiceChip(
                  label: Text(label),
                  selected: days == n,
                  showCheckmark: false,
                  onSelected: (_) => setState(() => _due = dayAfter(_date, n)),
                ),
            ],
          ),
          section('Lines'),
          for (var i = 0; i < _lines.length; i++) _lineCard(i),
          if (_linesError != null)
            Padding(
              padding: const EdgeInsets.only(left: 4, bottom: 8),
              child: Text(_linesError!, style: t.bodySmall?.copyWith(color: Theme.of(context).colorScheme.error)),
            ),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              onPressed: () => setState(() {
                final l = _Line();
                _lines.add(l);
                WidgetsBinding.instance.addPostFrameCallback((_) => l.focus.requestFocus());
              }),
              icon: const Icon(Icons.add_rounded),
              label: const Text('Add a line'),
            ),
          ),
          section('Discount and tax'),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: _moneyField(
                  _discount,
                  'Discount',
                  prefix: _kind == DiscountKind.amount && Fmt.currency.isNotEmpty ? '${Fmt.currency} ' : null,
                  suffix: _kind == DiscountKind.percent ? '%' : null,
                ),
              ),
              const SizedBox(width: 8),
              SegmentedButton<DiscountKind>(
                showSelectedIcon: false,
                segments: [
                  ButtonSegment(value: DiscountKind.amount, label: Text(Fmt.currency.isEmpty ? 'Amount' : Fmt.currency)),
                  const ButtonSegment(value: DiscountKind.percent, label: Text('%')),
                ],
                selected: {_kind},
                onSelectionChanged: (s) => setState(() => _kind = s.first),
              ),
            ],
          ),
          const SizedBox(height: 12),
          _moneyField(_tax, 'Tax percent (worked out after the discount)', suffix: '%'),
          section('Note for the customer'),
          TextField(
            controller: _note,
            minLines: 2,
            maxLines: 5,
            maxLength: 1000,
            textCapitalization: TextCapitalization.sentences,
            decoration: const InputDecoration(hintText: 'Thank you for your business', counterText: ''),
          ),
          const SizedBox(height: 16),
          Card(
            margin: EdgeInsets.zero,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
              child: Column(
                children: [
                  if (sums.discount > 0 || sums.tax > 0) SumLine('Subtotal', Fmt.money(sums.subtotalAmount)),
                  if (sums.discount > 0)
                    SumLine(
                      _kind == DiscountKind.percent ? 'Discount ${qtyText(_num(_discount))}%' : 'Discount',
                      '-${Fmt.money(sums.discountAmount)}',
                    ),
                  if (sums.tax > 0) SumLine('Tax ${qtyText(_num(_tax))}%', Fmt.money(sums.taxAmount)),
                  SumLine('Total', Fmt.money(sums.total), strong: true),
                ],
              ),
            ),
          ),
        ],
      ),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: EdgeInsets.fromLTRB(side, 8, side, 12 + MediaQuery.viewInsetsOf(context).bottom),
          child: Row(
            children: [
              if (estimate) ...[
                Expanded(
                  child: OutlinedButton(
                    style: OutlinedButton.styleFrom(minimumSize: const Size(0, 52)),
                    onPressed: _saving || !ic.canEdit ? null : () => _save(issue: false),
                    child: const Text('Save as estimate'),
                  ),
                ),
                const SizedBox(width: 12),
              ],
              Expanded(
                child: FilledButton.icon(
                  style: FilledButton.styleFrom(minimumSize: const Size(0, 52), backgroundColor: invoiceColors(context).add),
                  onPressed: _saving || !ic.canEdit ? null : () => _save(issue: true),
                  icon: Icon(estimate ? Icons.send_rounded : Icons.check_rounded),
                  label: Text(estimate ? 'Issue invoice' : 'Save changes'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
