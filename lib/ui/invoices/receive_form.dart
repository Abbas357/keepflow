import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../core/theme/app_theme.dart';
import '../../core/utils/calculator.dart';
import '../../core/utils/formatters.dart';
import '../../core/utils/responsive.dart';
import '../../data/models/models.dart';
import '../../state/invoice_controller.dart';
import '../../state/settings_controller.dart';
import '../debt/debt_widgets.dart' show DebtButton;
import '../dues/cash_book_choice.dart';
import '../dues/receipt_card.dart';
import '../entry/calculator_sheet.dart';
import '../widgets/common.dart';
import '../widgets/note_field.dart';
import 'invoice_widgets.dart';

/// Money in on [invoiceId], or from a customer, which pays their oldest invoice first. Then its receipt.
Future<void> openReceiveForm(BuildContext context, {String? invoiceId, String? personId}) async {
  final c = context.read<InvoiceController>();
  final receipt = await openAdaptive<String>(
    context,
    ChangeNotifierProvider.value(value: c, child: ReceiveFormPage(invoiceId: invoiceId, personId: personId)),
    height: 820,
  );
  if (receipt == null || !context.mounted) return;
  await showInvoiceReceipt(context, receipt, fresh: true);
}

class ReceiveFormPage extends StatefulWidget {
  final String? invoiceId;
  final String? personId;

  const ReceiveFormPage({super.key, this.invoiceId, this.personId});

  @override
  State<ReceiveFormPage> createState() => _ReceiveFormPageState();
}

class _ReceiveFormPageState extends State<ReceiveFormPage> {
  final _amount = TextEditingController();
  final _note = TextEditingController();
  final _noteFocus = FocusNode();
  late String? _personId;
  late final String? _invoiceId = widget.invoiceId;
  DateTime _date = DateTime.now();
  PayMethod _method = PayMethod.cash;
  List<String> _notes = const [];
  bool _record = false;
  Account? _book;
  String? _amountError;
  bool _saving = false;

  InvoiceController get _c => context.read<InvoiceController>();

  static String _plain(double v) => v == v.roundToDouble() ? v.toStringAsFixed(0) : v.toStringAsFixed(2);

  List<CustomerState> get _owing => [for (final c in _c.book.customers) if (c.owing) c];

  InvoiceState? get _invoice => _invoiceId == null ? null : _c.invoice(_invoiceId);

  /// The most this payment can be: the invoice's balance, or all the customer owes.
  double get _most => _invoice?.balance ?? (_personId == null ? 0 : _c.book.customer(_personId!)?.owed ?? 0);

  @override
  void initState() {
    super.initState();
    _personId = _invoice?.invoice.personId ?? widget.personId ?? _owing.firstOrNull?.person.id;
    _fill();
    _c.notes().then((n) {
      if (mounted) setState(() => _notes = n);
    });
    _c.lastCashBook().then((last) {
      if (!mounted) return;
      setState(() {
        _book = last ?? _c.cashBooks.firstOrNull;
        _record = last != null;
      });
    });
  }

  void _fill() {
    _amountError = null;
    _amount.text = _most < 0.005 ? '' : _plain(_most);
  }

  @override
  void dispose() {
    _amount.dispose();
    _note.dispose();
    _noteFocus.dispose();
    super.dispose();
  }

  double? get _value {
    final v = evaluateExpression(_amount.text);
    return v == null ? null : double.parse(v.toStringAsFixed(2));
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
    final d = await showDatePicker(context: context, initialDate: _date, firstDate: DateTime(2000), lastDate: now);
    if (d != null) setState(() => _date = DateTime(d.year, d.month, d.day, now.hour, now.minute));
  }

  Future<void> _save() async {
    if (_saving || _personId == null) return;
    final amount = _value ?? 0;
    setState(() {
      _amountError = amount <= 0
          ? 'Enter the amount received'
          : (amount * 100).round() > (_most * 100).round()
          ? 'More than the ${_invoice == null ? 'customer owes' : 'invoice owes'}: at most ${Fmt.money(_most)}'
          : null;
    });
    if (_amountError != null) return;
    setState(() => _saving = true);
    try {
      final receipt = await _c.receive(
        personId: _personId!,
        invoiceId: _invoiceId,
        amount: amount,
        at: _date,
        method: _method,
        note: _note.text,
        cashBook: _record ? (_book ?? _c.cashBooks.firstOrNull) : null,
      );
      if (mounted) Navigator.pop(context, receipt);
    } on InvoiceLocked catch (e) {
      if (mounted) toast(context, e.message);
    } on ArgumentError catch (e) {
      if (mounted) toast(context, '${e.message}. Check the amount and try again.');
    } on StateError catch (e) {
      if (mounted) toast(context, '${e.message}.');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final ic = context.watch<InvoiceController>();
    final t = Theme.of(context).textTheme;
    final c = context.cash;
    final side = context.isPhone ? 16.0 : 24.0;
    final owing = _owing;
    final invoice = _invoice;
    final customer = _personId == null ? null : ic.book.customer(_personId!);
    final amount = _value ?? 0;
    List<(InvoiceState, double)> parts = const [];
    if (invoice != null) {
      parts = [(invoice, amount)];
    } else if (customer != null && amount > 0 && (amount * 100).round() <= (customer.owed * 100).round()) {
      parts = ic.book.allocate(customer.person.id, amount);
    }

    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Receive payment'),
            Text(invoice == null ? ic.name : 'Invoice ${invoice.number}, ${invoice.name}', style: t.labelSmall),
          ],
        ),
      ),
      body: ListView(
        padding: EdgeInsets.fromLTRB(side, 12, side, 16),
        children: [
          if (invoice == null && owing.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 24),
              child: Text('No customer owes anything.', style: t.bodyMedium, textAlign: TextAlign.center),
            )
          else ...[
            if (invoice == null) ...[
              Text('From', style: t.labelLarge),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final o in owing)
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
            TextField(
              controller: _amount,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.+\-*/×÷−]'))],
              style: t.headlineMedium?.copyWith(color: c.inText),
              onChanged: (_) => setState(() => _amountError = null),
              onSubmitted: (_) => _save(),
              decoration: InputDecoration(
                labelText: 'Amount received',
                labelStyle: TextStyle(color: c.inText, fontWeight: FontWeight.w600),
                floatingLabelStyle: TextStyle(color: c.inText, fontWeight: FontWeight.w600),
                prefixText: Fmt.currency.isEmpty ? null : '${Fmt.currency}  ',
                errorText: _amountError,
                errorMaxLines: 2,
                helperText: 'Owed: ${Fmt.money(_most)}',
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(AppTheme.radius),
                  borderSide: BorderSide(color: c.inText, width: 1.5),
                ),
                suffixIcon: IconButton(tooltip: 'Calculator', icon: const Icon(Icons.calculate_outlined), onPressed: _calculator),
              ),
            ),
            if (parts.isNotEmpty && amount > 0) ...[
              const SizedBox(height: 10),
              Container(
                padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
                decoration: BoxDecoration(border: Border.all(color: c.hairline), borderRadius: BorderRadius.circular(AppTheme.radius)),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text('This pays', style: t.labelMedium?.copyWith(color: c.muted)),
                    const SizedBox(height: 4),
                    for (final (i, part) in parts)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 2),
                        child: Row(
                          children: [
                            Icon(Icons.check_rounded, size: 16, color: c.inText),
                            const SizedBox(width: 6),
                            Expanded(
                              child: Text(
                                'Invoice ${i.number}${(part - i.balance).abs() < 0.005 ? ', in full' : ', part'}',
                                style: t.bodyMedium,
                              ),
                            ),
                            Text(Fmt.money(part), style: moneyStyle(t.bodyMedium, weight: FontWeight.w600)),
                          ],
                        ),
                      ),
                  ],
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
                  ChoiceChip(
                    label: Text(m.label),
                    selected: _method == m,
                    showCheckmark: false,
                    onSelected: (_) => setState(() => _method = m),
                  ),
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
            NoteField(controller: _note, focusNode: _noteFocus, notes: _notes, label: 'Notes', hint: 'A cheque number or a reference'),
            const SizedBox(height: 14),
            CashBookChoice(
              record: _record,
              book: _book,
              books: ic.cashBooks,
              cashIn: true,
              none: 'Add an Expense Tracker or a Shop to keep this money in a cash book too.',
              onRecord: (v) => setState(() => _record = v),
              onBook: (a) => setState(() => _book = a),
            ),
          ],
        ],
      ),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: EdgeInsets.fromLTRB(side, 8, side, 12 + MediaQuery.viewInsetsOf(context).bottom),
          child: DebtButton(
            label: 'Receive payment',
            icon: collectIcon,
            color: invoiceColors(context).collect,
            onTap: _saving || _personId == null || _most < 0.005 || !ic.canEdit ? null : _save,
          ),
        ),
      ),
    );
  }
}

Future<void> showInvoiceReceipt(BuildContext context, String receiptId, {bool fresh = false}) {
  final c = context.read<InvoiceController>();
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
      child: _ReceiptSheet(receiptId: receiptId, fresh: fresh),
    ),
  );
}

class _ReceiptSheet extends StatelessWidget {
  final String receiptId;
  final bool fresh;

  const _ReceiptSheet({required this.receiptId, required this.fresh});

  Future<void> _delete(BuildContext context) async {
    final c = context.read<InvoiceController>();
    final r = c.book.receipt(receiptId);
    if (r == null) return;
    final line = c.canTakeLine(r.entryId) ? ' Its Cash In line in ${c.lines[r.entryId]!.$1} goes too.' : '';
    final ok = await confirm(
      context,
      title: 'Take back this payment?',
      message: '${Fmt.money(r.amount)} on ${Fmt.dayShort(r.at)} no longer counts, and the invoices it paid are owed again.$line',
      confirmLabel: 'Take back',
    );
    if (!ok || !context.mounted) return;
    Navigator.pop(context);
    await c.deleteReceipt(receiptId);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.watch<InvoiceController>();
    final settings = context.read<SettingsController>();
    final t = Theme.of(context).textTheme;
    final cash = context.cash;
    final r = c.book.receipt(receiptId);
    if (r == null) {
      return const Padding(
        padding: EdgeInsets.all(24),
        child: EmptyState(icon: Icons.receipt_outlined, title: 'Payment taken back', message: 'This payment no longer counts.'),
      );
    }
    final receipt = invoiceReceipt(
      r,
      c.book.customer(r.personId),
      issuer: c.business,
      issuerLines: [c.book.settings.address, c.book.settings.phone],
    );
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
                    Expanded(child: Text('Payment received: ${Fmt.money(r.amount)}', style: t.titleMedium)),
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
            ReceiptButtons(
              receipt: receipt,
              person: r.rows.first.$1.person,
              color: invoiceColors(context).add,
              country: settings.country,
            ),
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
