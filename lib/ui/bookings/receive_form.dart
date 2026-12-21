import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../core/theme/app_theme.dart';
import '../../core/utils/calculator.dart';
import '../../core/utils/formatters.dart';
import '../../core/utils/responsive.dart';
import '../../data/models/models.dart';
import '../../state/booking_controller.dart';
import '../../state/settings_controller.dart';
import '../debt/debt_widgets.dart' show DebtButton;
import '../dues/cash_book_choice.dart';
import '../dues/receipt_card.dart';
import '../entry/calculator_sheet.dart';
import '../widgets/common.dart';
import '../widgets/note_field.dart';
import 'booking_widgets.dart';

List<String> issuerLines(BuildContext context) {
  final s = context.read<SettingsController>();
  return [s.name, s.address, s.phone];
}

/// Money in on [bookingId], or on a booking chosen from those owing. Then its receipt.
Future<void> openReceiveForm(BuildContext context, {String? bookingId}) async {
  final c = context.read<BookingController>();
  final receipt = await openAdaptive<String>(
    context,
    ChangeNotifierProvider.value(value: c, child: _ReceiveForm(bookingId: bookingId)),
    height: 820,
  );
  if (receipt == null || !context.mounted) return;
  await showBookingReceipt(context, receipt, fresh: true);
}

/// Live bookings with money or a deposit still to come, soonest first.
List<BookingState> openToPay(BookingBook book) => [
  for (final b in book.bookings)
    if (b.live && (b.owing || b.depositDue >= 0.005)) b,
];

class _ReceiveForm extends StatefulWidget {
  final String? bookingId;

  const _ReceiveForm({this.bookingId});

  @override
  State<_ReceiveForm> createState() => _ReceiveFormState();
}

class _ReceiveFormState extends State<_ReceiveForm> {
  final _amount = TextEditingController();
  final _deposit = TextEditingController();
  final _note = TextEditingController();
  final _noteFocus = FocusNode();
  String? _bookingId;
  DateTime _date = DateTime.now();
  PayMethod _method = PayMethod.cash;
  List<String> _notes = const [];
  bool _record = false;
  Account? _book;
  String? _error;
  bool _saving = false;

  BookingController get _c => context.read<BookingController>();

  static String _plain(double v) => v == v.roundToDouble() ? v.toStringAsFixed(0) : v.toStringAsFixed(2);

  BookingState? get _booking => _bookingId == null ? null : _c.booking(_bookingId!);

  @override
  void initState() {
    super.initState();
    _bookingId = widget.bookingId ?? openToPay(_c.book).firstOrNull?.id;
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
    _error = null;
    final b = _booking;
    _amount.text = b == null || !b.owing ? '' : _plain(b.balance);
    _deposit.text = b == null || b.depositDue < 0.005 ? '' : _plain(b.depositDue);
  }

  @override
  void dispose() {
    for (final c in [_amount, _deposit, _note]) {
      c.dispose();
    }
    _noteFocus.dispose();
    super.dispose();
  }

  double _value(TextEditingController c) {
    final v = evaluateExpression(c.text);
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
    final b = _booking;
    if (_saving || b == null) return;
    final pay = _value(_amount), deposit = _value(_deposit);
    setState(() {
      _error = pay <= 0 && deposit <= 0
          ? 'Enter the amount received'
          : (pay * 100).round() > (b.balance * 100).round()
          ? 'More than the booking owes: at most ${Fmt.money(b.balance)}'
          : null;
    });
    if (_error != null) return;
    setState(() => _saving = true);
    try {
      final receipt = await _c.receive(
        bookingId: b.id,
        payment: pay,
        deposit: b.booking.returned ? 0 : deposit,
        at: _date,
        method: _method,
        note: _note.text,
        cashBook: _record ? (_book ?? _c.cashBooks.firstOrNull) : null,
      );
      if (mounted) Navigator.pop(context, receipt);
    } on BookingLocked catch (e) {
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
    final bc = context.watch<BookingController>();
    final t = Theme.of(context).textTheme;
    final c = context.cash;
    final side = context.isPhone ? 16.0 : 24.0;
    final b = _booking;
    final choices = openToPay(bc.book);
    final money = Fmt.currency.isEmpty ? null : '${Fmt.currency}  ';

    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Receive payment'),
            Text(b == null ? bc.name : '${b.name}, ${b.when}', style: t.labelSmall),
          ],
        ),
      ),
      body: ListView(
        padding: EdgeInsets.fromLTRB(side, 12, side, 16),
        children: [
          if (b == null)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 24),
              child: Text('No booking has money to collect.', style: t.bodyMedium, textAlign: TextAlign.center),
            )
          else ...[
            if (widget.bookingId == null && choices.length > 1) ...[
              Text('For', style: t.labelLarge),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final o in choices)
                    ChoiceChip(
                      label: Text('${o.name}, ${dayMonth(o.starts)}  ${Fmt.money(o.balance)}'),
                      selected: o.id == _bookingId,
                      showCheckmark: false,
                      onSelected: (_) => setState(() {
                        _bookingId = o.id;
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
              onChanged: (_) => setState(() => _error = null),
              onSubmitted: (_) => _save(),
              decoration: InputDecoration(
                labelText: 'Towards the booking',
                labelStyle: TextStyle(color: c.inText, fontWeight: FontWeight.w600),
                floatingLabelStyle: TextStyle(color: c.inText, fontWeight: FontWeight.w600),
                prefixText: money,
                errorText: _error,
                errorMaxLines: 2,
                helperText: 'Total ${Fmt.money(b.total)}, paid ${Fmt.money(b.paid)}, still to pay ${Fmt.money(b.balance)}',
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(AppTheme.radius),
                  borderSide: BorderSide(color: c.inText, width: 1.5),
                ),
                suffixIcon: IconButton(tooltip: 'Calculator', icon: const Icon(Icons.calculate_outlined), onPressed: _calculator),
              ),
            ),
            if (!b.booking.returned) ...[
              const SizedBox(height: 16),
              TextField(
                controller: _deposit,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.+\-*/×÷−]'))],
                onChanged: (_) => setState(() => _error = null),
                decoration: InputDecoration(
                  labelText: 'Security deposit',
                  prefixText: money,
                  prefixIcon: const Icon(Icons.lock_outline_rounded),
                  helperMaxLines: 2,
                  helperText: b.depositHeld >= 0.005
                      ? '${Fmt.money(b.depositHeld)} held already. Kept apart from income and given back on return.'
                      : 'Kept apart from income and given back on return, less any damage.',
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
              books: bc.cashBooks,
              cashIn: true,
              none: 'Add an Expense Tracker or a Shop to keep this money in a cash book too.',
              onRecord: (v) => setState(() => _record = v),
              onBook: (a) => setState(() => _book = a),
            ),
            if (_record && bc.cashBooks.isNotEmpty && _value(_deposit) >= 0.005)
              Padding(
                padding: const EdgeInsets.only(top: 6, left: 4),
                child: Text('Only the payment is written there: the deposit is not income.', style: t.bodySmall?.copyWith(color: c.muted)),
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
            color: bookingColors(context).collect,
            onTap: _saving || b == null || !bc.canEdit ? null : _save,
          ),
        ),
      ),
    );
  }
}

Future<void> showBookingReceipt(BuildContext context, String receiptId, {bool fresh = false}) {
  final c = context.read<BookingController>();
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
    final c = context.read<BookingController>();
    final r = c.book.receipt(receiptId);
    if (r == null) return;
    final line = c.canTakeLine(r.entryId) ? ' Its Cash In line in ${c.lines[r.entryId]!.$1} goes too.' : '';
    final ok = await confirm(
      context,
      title: 'Take back this payment?',
      message: '${Fmt.money(r.amount)} on ${Fmt.dayShort(r.at)} no longer counts.$line',
      confirmLabel: 'Take back',
    );
    if (!ok || !context.mounted) return;
    try {
      await c.deleteReceipt(receiptId);
      if (context.mounted) Navigator.pop(context);
    } on BookingLocked catch (e) {
      if (context.mounted) toast(context, e.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.watch<BookingController>();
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
    final receipt = bookingReceipt(r, issuer: c.name, issuerLines: issuerLines(context));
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
            ReceiptButtons(receipt: receipt, person: r.booking.person, color: bookingColors(context).add, country: settings.country),
            if (c.canEdit && !fresh && !r.booking.booking.cancelled)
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
