import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/theme/app_theme.dart';
import '../../core/utils/calculator.dart';
import '../../core/utils/formatters.dart';
import '../../core/utils/responsive.dart';
import '../../data/models/models.dart';
import '../../services/contact_picker.dart';
import '../../state/project_controller.dart';
import '../debt/debt_widgets.dart' show DebtButton;
import '../people/person_fields.dart';
import '../shop/shop_widgets.dart' show amountFormatter, moneyStyle;
import '../widgets/common.dart';
import 'project_widgets.dart';

Future<void> openProjectForm(BuildContext context) {
  final project = context.read<ProjectController>();
  if (!project.canEdit) {
    toast(context, 'You can only view this account.');
    return Future.value();
  }
  if (project.book.finished) {
    toast(context, 'This project is finished. Reopen it to change anything.');
    return Future.value();
  }
  return openAdaptive<void>(
    context,
    ChangeNotifierProvider.value(value: project, child: const ProjectFormPage()),
    width: 600,
    height: 920,
  );
}

class _Row {
  final String? id;
  final TextEditingController name;
  final TextEditingController planned;

  _Row(this.id, String name, double planned)
    : name = TextEditingController(text: name),
      planned = TextEditingController(text: planned < 0.005 ? '' : _plain(planned));

  void dispose() {
    name.dispose();
    planned.dispose();
  }
}

String _plain(double v) => v == v.roundToDouble() ? v.toStringAsFixed(0) : v.toStringAsFixed(2);

double _read(String text) {
  final v = evaluateExpression(text);
  return v == null || v < 0 ? 0 : double.parse(v.toStringAsFixed(2));
}

class ProjectFormPage extends StatefulWidget {
  const ProjectFormPage({super.key});

  @override
  State<ProjectFormPage> createState() => _ProjectFormPageState();
}

class _ProjectFormPageState extends State<ProjectFormPage> {
  late final ProjectController _c = context.read<ProjectController>();
  late final ProjectBook _book = _c.book;
  late final Project? _old = _book.project;
  bool get _editing => _old != null;

  late Person? _person = _book.client;
  late final _name = TextEditingController(text: _person?.name ?? '');
  late final _phone = TextEditingController(text: _person?.phone ?? '');
  late final _price = TextEditingController(text: _old == null ? '' : _plain(_old.price));
  final _nameFocus = FocusNode();
  late DateTime _start = _old?.startOn ?? dayOf(DateTime.now());
  late DateTime? _end = _old?.endOn;

  late final List<_Row> _rows = _editing
      ? [for (final h in _book.headings) _Row(h.id, h.name, h.planned)]
      : [for (final h in _c.startingBudget) _Row(h.id, h.name, h.planned)];
  final _removed = <String>[];
  String? _priceError, _budgetError;
  bool _saving = false;

  @override
  void dispose() {
    for (final c in [_name, _phone, _price]) {
      c.dispose();
    }
    for (final r in _rows) {
      r.dispose();
    }
    _nameFocus.dispose();
    super.dispose();
  }

  Future<void> _contacts() async {
    final picked = await ContactPicker.pick();
    if (picked == null || !mounted) return;
    setState(() {
      _person = null;
      if (picked.name.isNotEmpty) _name.text = picked.name;
      if (picked.phone.isNotEmpty) _phone.text = picked.phone;
    });
  }

  Future<void> _pickDay({required bool end}) async {
    final d = await showDatePicker(
      context: context,
      initialDate: end ? (_end ?? _start) : _start,
      firstDate: end ? _start : DateTime(2000),
      lastDate: DateTime(DateTime.now().year + 10),
      helpText: end ? 'End day' : 'Started on',
    );
    if (d == null) return;
    setState(() {
      if (end) {
        _end = dayOf(d);
      } else {
        _start = dayOf(d);
        if (_end != null && _end!.isBefore(_start)) _end = null;
      }
    });
  }

  double get _budget => [for (final r in _rows) _read(r.planned.text)].fold(0.0, (a, b) => a + b);

  void _add() => setState(() => _rows.add(_Row(null, '', 0)));

  void _remove(_Row r) => setState(() {
    _rows.remove(r);
    if (r.id != null) _removed.add(r.id!);
    r.dispose();
  });

  Future<void> _save() async {
    if (_saving) return;
    final price = evaluateExpression(_price.text);
    // A heading with costs is kept even when emptied, so it asks for a name.
    final used = {for (final h in _book.byHeading) if (h.costs > 0) h.id};
    final named = [
      for (final r in _rows)
        if (r.name.text.trim().isNotEmpty || _read(r.planned.text) > 0 || used.contains(r.id)) r,
    ];
    final changed = _book.agreed - _book.firstPrice;
    setState(() {
      _priceError = price == null || price < 0
          ? 'Enter the price agreed with the client'
          : (price + changed < -0.005 ? 'With the changes since, the price would be below nothing' : null);
      final unnamed = named.where((r) => r.name.text.trim().isEmpty);
      _budgetError = unnamed.isEmpty
          ? null
          : (unnamed.any((r) => used.contains(r.id)) ? 'A heading with costs needs a name' : 'Name every heading, or clear its amount');
    });
    if (_priceError != null || _budgetError != null) return;
    setState(() => _saving = true);
    try {
      final name = _name.text.trim();
      final phone = _phone.text.trim();
      var person = _person ?? _c.people.where((p) => p.name.toLowerCase() == name.toLowerCase()).firstOrNull;
      if (person != null && name.isNotEmpty && (person.name != name || (phone.isNotEmpty && person.phone != phone))) {
        await _c.updatePerson(person.copyWith(name: name, phone: phone));
      }
      if (name.isEmpty) person = null;
      final removed = [
        ..._removed,
        for (final r in _rows)
          if (r.id != null && !named.contains(r)) r.id!,
      ];
      await _c.save(
        clientId: person?.id,
        newClient: person == null && name.isNotEmpty ? (name: name, phone: phone) : null,
        price: double.parse(price!.toStringAsFixed(2)),
        startOn: _start,
        endOn: _end,
        budget: [for (final r in named) (id: r.id, name: r.name.text.trim(), planned: _read(r.planned.text))],
        removed: removed,
      );
      if (mounted) Navigator.pop(context);
    } on ProjectFinished catch (e) {
      if (mounted) toast(context, '$e');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.watch<ProjectController>();
    final t = Theme.of(context).textTheme;
    final cash = context.cash;
    final side = context.isPhone ? 16.0 : 24.0;
    final changes = _book.changes.length;
    final price = evaluateExpression(_price.text) ?? 0;
    final agreed = price + (_book.agreed - _book.firstPrice);
    final budget = _budget;
    final used = {for (final h in _book.byHeading) h.id: h.costs};

    Widget section(String title, {String? help}) => Padding(
      padding: const EdgeInsets.only(top: 20, bottom: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: t.titleSmall?.copyWith(color: cash.muted)),
          if (help != null) ...[const SizedBox(height: 2), Text(help, style: t.bodySmall?.copyWith(color: cash.muted))],
        ],
      ),
    );

    Widget day(String label, IconData icon, DateTime? value, {required bool end}) => InkWell(
      onTap: () => _pickDay(end: end),
      borderRadius: BorderRadius.circular(AppTheme.radius),
      child: InputDecorator(
        decoration: InputDecoration(
          labelText: label,
          prefixIcon: Icon(icon),
          suffixIcon: end && value != null
              ? IconButton(tooltip: 'No end day', icon: const Icon(Icons.close_rounded), onPressed: () => setState(() => _end = null))
              : null,
        ),
        child: Text(value == null ? 'None' : Fmt.dayShort(value), style: value == null ? TextStyle(color: cash.muted) : null),
      ),
    );

    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [Text(_editing ? 'Project details' : 'Set up the project'), Text(c.name, style: t.labelSmall)],
        ),
      ),
      body: ListView(
        padding: EdgeInsets.fromLTRB(side, 0, side, 16),
        children: [
          section('Client'),
          PersonNameField(
            controller: _name,
            focusNode: _nameFocus,
            people: c.people,
            autofocus: !_editing,
            onChanged: (_) => setState(() => _person = null),
            onPicked: (p) => setState(() {
              _person = p;
              _phone.text = p.phone;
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
              helperText: 'For sending the statement and receipts on WhatsApp or by text message',
              helperMaxLines: 2,
              counterText: '',
              prefixIcon: Icon(Icons.phone_outlined),
            ),
          ),
          section('Price and days'),
          TextField(
            controller: _price,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            inputFormatters: [amountFormatter],
            textInputAction: TextInputAction.next,
            style: moneyStyle(t.titleMedium),
            onChanged: (_) => setState(() => _priceError = null),
            decoration: InputDecoration(
              labelText: changes == 0 ? 'Price agreed with the client' : 'Price first agreed',
              prefixText: Fmt.currency.isEmpty ? null : '${Fmt.currency}  ',
              errorText: _priceError,
              helperText: changes == 0
                  ? 'Extra work agreed later is added with Change the price, so each change is kept.'
                  : 'With the $changes ${changes == 1 ? 'change' : 'changes'} since, the price is ${Fmt.money(agreed)}.',
              helperMaxLines: 2,
            ),
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              Expanded(child: day('Started on', Icons.play_arrow_rounded, _start, end: false)),
              const SizedBox(width: 12),
              Expanded(child: day('End day (optional)', Icons.flag_outlined, _end, end: true)),
            ],
          ),
          section('Budget (optional)', help: 'What you plan to spend under each heading. Leave it empty to only keep costs.'),
          for (final r in _rows)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    flex: 5,
                    child: TextField(
                      controller: r.name,
                      maxLength: 60,
                      textCapitalization: TextCapitalization.sentences,
                      textInputAction: TextInputAction.next,
                      onChanged: (_) => setState(() => _budgetError = null),
                      decoration: const InputDecoration(labelText: 'Heading', counterText: '', isDense: true),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    flex: 4,
                    child: TextField(
                      controller: r.planned,
                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                      inputFormatters: [amountFormatter],
                      textAlign: TextAlign.end,
                      textInputAction: TextInputAction.next,
                      style: moneyStyle(t.bodyLarge, weight: FontWeight.w600),
                      onChanged: (_) => setState(() => _budgetError = null),
                      decoration: InputDecoration(
                        labelText: 'Planned',
                        isDense: true,
                        prefixText: Fmt.currency.isEmpty ? null : '${Fmt.currency} ',
                      ),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: (used[r.id] ?? 0) > 0
                        ? Tooltip(
                            message: 'Has costs, so it stays',
                            child: IconButton(onPressed: null, icon: Icon(Icons.lock_outline_rounded, color: cash.muted, size: 20)),
                          )
                        : IconButton(tooltip: 'Remove heading', icon: const Icon(Icons.close_rounded), onPressed: () => _remove(r)),
                  ),
                ],
              ),
            ),
          if (_budgetError != null)
            Padding(
              padding: const EdgeInsets.only(left: 4, bottom: 8),
              child: Text(_budgetError!, style: t.bodySmall?.copyWith(color: Theme.of(context).colorScheme.error)),
            ),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(onPressed: _add, icon: const Icon(Icons.add_rounded), label: const Text('Add a heading')),
          ),
          if (budget >= 0.005) ...[
            const SizedBox(height: 8),
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: Theme.of(context).colorScheme.surfaceContainerHighest.withValues(alpha: 0.5),
                borderRadius: BorderRadius.circular(AppTheme.radius),
              ),
              child: Column(
                children: [
                  _Figure('Budget', Fmt.money(budget)),
                  const SizedBox(height: 6),
                  _Figure(
                    'Expected profit',
                    Fmt.money(agreed - budget),
                    color: agreed - budget <= -0.005 ? cash.outText : cash.inText,
                    note: 'The price less the budget',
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
            label: _editing ? 'Save' : 'Start the project',
            icon: _editing ? Icons.check_rounded : priceIcon,
            color: Theme.of(context).colorScheme.primary,
            onTap: _saving || !c.canEdit ? null : _save,
          ),
        ),
      ),
    );
  }
}

class _Figure extends StatelessWidget {
  final String label;
  final String value;
  final Color? color;
  final String? note;

  const _Figure(this.label, this.value, {this.color, this.note});

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(label, style: t.bodyMedium),
              if (note != null) Text(note!, style: t.bodySmall?.copyWith(color: context.cash.muted)),
            ],
          ),
        ),
        Text(value, style: moneyStyle(t.titleMedium, color: color)),
      ],
    );
  }
}
