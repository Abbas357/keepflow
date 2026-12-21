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
import '../debt/debt_widgets.dart' show DebtButton;
import '../dues/cash_book_choice.dart';
import '../dues/receipt_card.dart';
import '../entry/calculator_sheet.dart';
import '../widgets/common.dart';
import 'clinic_widgets.dart';

/// Money from a patient who owes, on their oldest visit first. Then its receipt.
Future<void> openReceiveForm(BuildContext context, {String? personId}) async {
  final c = context.read<ClinicController>();
  final receipt = await openAdaptive<String>(
    context,
    ChangeNotifierProvider.value(value: c, child: _ReceiveForm(personId: personId)),
    height: 820,
  );
  if (receipt == null || !context.mounted) return;
  await showClinicReceipt(context, receipt, fresh: true);
}

class _ReceiveForm extends StatefulWidget {
  final String? personId;

  const _ReceiveForm({this.personId});

  @override
  State<_ReceiveForm> createState() => _ReceiveFormState();
}

class _ReceiveFormState extends State<_ReceiveForm> {
  final _amount = TextEditingController();
  final _note = TextEditingController();
  final _search = TextEditingController();
  String? _personId;
  DateTime _date = DateTime.now();
  PayMethod _method = PayMethod.cash;
  bool _record = false;
  Account? _book;
  String? _error;
  bool _saving = false;

  ClinicController get _c => context.read<ClinicController>();

  static String _plain(double v) => v == v.roundToDouble() ? v.toStringAsFixed(0) : v.toStringAsFixed(2);

  PatientDue? get _due => _personId == null ? null : _c.book.dueOf(_personId!);

  @override
  void initState() {
    super.initState();
    final dues = _c.book.dues;
    _personId = dues.any((d) => d.person.id == widget.personId) ? widget.personId : (dues.length == 1 ? dues.first.person.id : null);
    _fill();
    _c.lastCashBook().then((last) {
      if (!mounted) return;
      setState(() {
        _book = last ?? _c.cashBooks.firstOrNull;
        _record = last != null;
      });
    });
  }

  void _fill() {
    _error = null;
    final d = _due;
    _amount.text = d == null ? '' : _plain(d.owed);
  }

  @override
  void dispose() {
    for (final c in [_amount, _note, _search]) {
      c.dispose();
    }
    super.dispose();
  }

  double get _value {
    final v = evaluateExpression(_amount.text);
    return v == null ? 0 : double.parse(v.toStringAsFixed(2));
  }

  Future<void> _calculator() async {
    final v = await showCalculator(context, initial: _amount.text);
    if (v != null) {
      _amount.text = _plain(double.parse(v.toStringAsFixed(2)));
      setState(() => _error = null);
    }
  }

  Future<void> _pickDate() async {
    final now = DateTime.now();
    final d = await showDatePicker(context: context, initialDate: _date, firstDate: DateTime(2000), lastDate: now);
    if (d != null) setState(() => _date = DateTime(d.year, d.month, d.day, now.hour, now.minute));
  }

  Future<void> _save() async {
    final d = _due;
    if (_saving || d == null) return;
    final amount = _value;
    setState(() {
      _error = amount <= 0
          ? 'Enter the amount received'
          : (amount * 100).round() > (d.owed * 100).round()
          ? 'More than ${d.person.name} owes: at most ${Fmt.money(d.owed)}'
          : null;
    });
    if (_error != null) return;
    setState(() => _saving = true);
    try {
      final receipt = await _c.receive(
        personId: d.person.id,
        amount: amount,
        at: _date,
        method: _method,
        note: _note.text,
        cashBook: _record ? (_book ?? _c.cashBooks.firstOrNull) : null,
      );
      if (mounted) Navigator.pop(context, receipt);
    } on ArgumentError catch (e) {
      if (mounted) toast(context, '${e.message}. Check the amount and try again.');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final cc = context.watch<ClinicController>();
    final t = Theme.of(context).textTheme;
    final c = context.cash;
    final side = context.isPhone ? 16.0 : 24.0;
    final dues = cc.book.dues;
    final d = _due;
    final q = _search.text.trim().toLowerCase();
    final digits = q.replaceAll(RegExp(r'[^0-9]'), '');
    final shown = [
      for (final o in dues)
        if (q.isEmpty || o.person.name.toLowerCase().contains(q) || (digits.length >= 3 && o.person.phone.replaceAll(RegExp(r'[^0-9]'), '').contains(digits)))
          o,
    ];
    final amount = _value;
    List<(VisitState, double)> split = const [];
    if (d != null && amount > 0 && (amount * 100).round() <= (d.owed * 100).round()) split = cc.book.allocate(d.person.id, amount);

    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Receive payment'),
            Text(d == null ? cc.issuer : d.person.name, style: t.labelSmall),
          ],
        ),
      ),
      body: ListView(
        padding: EdgeInsets.fromLTRB(side, 12, side, 16),
        children: [
          if (dues.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 24),
              child: Text('No patient owes anything.', style: t.bodyMedium, textAlign: TextAlign.center),
            )
          else ...[
            if (widget.personId == null || d == null) ...[
              Text('From', style: t.labelLarge),
              const SizedBox(height: 8),
              if (dues.length > 6) ...[
                TextField(
                  controller: _search,
                  onChanged: (_) => setState(() {}),
                  decoration: const InputDecoration(hintText: 'Find by name or phone', prefixIcon: Icon(Icons.search_rounded), isDense: true),
                ),
                const SizedBox(height: 8),
              ],
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final o in shown.take(24))
                    ChoiceChip(
                      label: Text('${o.person.name}  ${Fmt.money(o.owed)}'),
                      selected: o.person.id == _personId,
                      showCheckmark: false,
                      onSelected: (_) => setState(() {
                        _personId = o.person.id;
                        _fill();
                      }),
                    ),
                ],
              ),
              const SizedBox(height: 18),
            ],
            if (d != null) ...[
              TextField(
                controller: _amount,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.+\-*/×÷−]'))],
                style: t.headlineMedium?.copyWith(color: c.inText),
                onChanged: (_) => setState(() => _error = null),
                onSubmitted: (_) => _save(),
                decoration: InputDecoration(
                  labelText: 'Amount received',
                  labelStyle: TextStyle(color: c.inText, fontWeight: FontWeight.w600),
                  floatingLabelStyle: TextStyle(color: c.inText, fontWeight: FontWeight.w600),
                  prefixText: Fmt.currency.isEmpty ? null : '${Fmt.currency}  ',
                  errorText: _error,
                  errorMaxLines: 2,
                  helperText: 'Owes ${Fmt.money(d.owed)} for ${d.visits.length == 1 ? '1 visit' : '${d.visits.length} visits'} since ${Fmt.dayShort(d.since)}',
                  focusedBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(AppTheme.radius),
                    borderSide: BorderSide(color: c.inText, width: 1.5),
                  ),
                  suffixIcon: IconButton(tooltip: 'Calculator', icon: const Icon(Icons.calculate_outlined), onPressed: _calculator),
                ),
              ),
              if (split.isNotEmpty) ...[
                const SizedBox(height: 12),
                Card(
                  margin: EdgeInsets.zero,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text('Oldest visit first', style: t.labelMedium?.copyWith(color: c.muted)),
                        const SizedBox(height: 4),
                        for (final (v, part) in split)
                          ClinicSum(
                            '${Fmt.dayShort(v.at)}, ${v.doctorName}${(part * 100).round() < (v.owed * 100).round() ? ' (part)' : ''}',
                            Fmt.money(part),
                          ),
                        if ((d.owed - amount) >= 0.005) ClinicSum('Still owed after this', Fmt.money(d.owed - amount), color: c.outText),
                      ],
                    ),
                  ),
                ),
              ],
              const SizedBox(height: 16),
              Text('Paid by', style: t.labelLarge),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final m in PayMethod.values)
                    ChoiceChip(label: Text(m.label), selected: _method == m, showCheckmark: false, onSelected: (_) => setState(() => _method = m)),
                ],
              ),
              const SizedBox(height: 16),
              InkWell(
                onTap: _pickDate,
                borderRadius: BorderRadius.circular(AppTheme.radius),
                child: InputDecorator(
                  decoration: const InputDecoration(labelText: 'Received on', prefixIcon: Icon(Icons.calendar_today_outlined)),
                  child: Text(Fmt.day(_date)),
                ),
              ),
              const SizedBox(height: 14),
              TextField(
                controller: _note,
                textCapitalization: TextCapitalization.sentences,
                decoration: const InputDecoration(labelText: 'Note (optional)', hintText: 'A reference'),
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
        ],
      ),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: EdgeInsets.fromLTRB(side, 8, side, 12 + MediaQuery.viewInsetsOf(context).bottom),
          child: DebtButton(
            label: 'Receive payment',
            icon: collectIcon,
            color: clinicColors(context).collect,
            onTap: _saving || d == null || !cc.canEdit ? null : _save,
          ),
        ),
      ),
    );
  }
}

Future<void> showClinicReceipt(BuildContext context, String receiptId, {bool fresh = false}) => _sheet(context, _ReceiptSheet(receiptId: receiptId, fresh: fresh));

/// The receipt of a visit: the token, the services, the discount, paid and owed.
Future<void> showVisitReceipt(BuildContext context, String visitId) => _sheet(context, _VisitReceiptSheet(visitId: visitId));

Future<void> _sheet(BuildContext context, Widget child) {
  final c = context.read<ClinicController>();
  final settings = context.read<SettingsController>();
  return showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    constraints: const BoxConstraints(maxWidth: 560),
    builder: (_) => MultiProvider(
      providers: [
        ChangeNotifierProvider.value(value: c),
        ChangeNotifierProvider.value(value: settings),
      ],
      child: child,
    ),
  );
}

class _VisitReceiptSheet extends StatelessWidget {
  final String visitId;

  const _VisitReceiptSheet({required this.visitId});

  @override
  Widget build(BuildContext context) {
    final c = context.watch<ClinicController>();
    final v = c.visit(visitId);
    if (v == null) {
      return const Padding(
        padding: EdgeInsets.all(24),
        child: EmptyState(icon: Icons.receipt_outlined, title: 'Not here', message: 'This visit is no longer here.'),
      );
    }
    final receipt = visitReceipt(v, issuer: c.issuer, issuerLines: c.issuerLines);
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ReceiptCard(receipt: receipt),
            const SizedBox(height: 14),
            ReceiptButtons(
              receipt: receipt,
              person: v.person,
              color: clinicColors(context).add,
              country: context.read<SettingsController>().country,
            ),
          ],
        ),
      ),
    );
  }
}

class _ReceiptSheet extends StatelessWidget {
  final String receiptId;
  final bool fresh;

  const _ReceiptSheet({required this.receiptId, required this.fresh});

  Future<void> _delete(BuildContext context) async {
    final c = context.read<ClinicController>();
    final r = c.book.receipt(receiptId);
    if (r == null) return;
    final line = c.canTakeLine(r.entryId) ? ' Its Cash In line in ${c.lines[r.entryId]!.$1} goes too.' : '';
    final ok = await confirm(
      context,
      title: 'Take back this payment?',
      message: '${Fmt.money(r.amount)} on ${Fmt.dayShort(r.at)} no longer counts, and ${r.name} owes it again.$line',
      confirmLabel: 'Take back',
    );
    if (!ok || !context.mounted) return;
    await c.deleteReceipt(receiptId);
    if (context.mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.watch<ClinicController>();
    final t = Theme.of(context).textTheme;
    final cash = context.cash;
    final r = c.book.receipt(receiptId);
    if (r == null) {
      return const Padding(
        padding: EdgeInsets.all(24),
        child: EmptyState(icon: Icons.receipt_outlined, title: 'Payment taken back', message: 'This payment no longer counts.'),
      );
    }
    final receipt = paymentReceipt(r, c.book, issuer: c.issuer, issuerLines: c.issuerLines);
    final line = r.entryId == null ? null : c.lines[r.entryId];
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (fresh)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Row(
                  children: [
                    Icon(Icons.check_circle_rounded, color: cash.inText),
                    const SizedBox(width: 8),
                    Expanded(child: Text('Received: ${Fmt.money(r.amount)}', style: t.titleMedium)),
                  ],
                ),
              ),
            ReceiptCard(receipt: receipt),
            if (line != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  line.$2 ? 'Its Cash In line was deleted in ${line.$1}.' : 'Also a Cash In line in ${line.$1}.',
                  style: t.bodySmall?.copyWith(color: cash.muted),
                ),
              ),
            const SizedBox(height: 14),
            ReceiptButtons(receipt: receipt, person: r.person, color: clinicColors(context).add, country: context.read<SettingsController>().country),
            if (c.canEdit && !fresh)
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  onPressed: () => _delete(context),
                  style: TextButton.styleFrom(foregroundColor: AppTheme.errorColor),
                  icon: const Icon(Icons.undo_rounded, size: 18),
                  label: const Text('Take back this payment'),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
