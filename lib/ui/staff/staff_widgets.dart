import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/theme/app_theme.dart';
import '../../core/utils/formatters.dart';
import '../../data/models/models.dart';
import '../../state/staff_controller.dart';
import '../../state/settings_controller.dart';
import '../dues/due_widgets.dart';
import '../people/person_fields.dart';
import '../widgets/note_field.dart';
import '../dues/cash_book_choice.dart';

export '../dues/due_widgets.dart';
export '../fees/fee_dialogs.dart' show feeAmountField, feeMoney, plainMoney;
export '../fees/fee_widgets.dart' show FactChip;

const paySalaryIcon = Icons.payments_outlined;
const advanceIcon = Icons.north_east_rounded;
const addStaffIcon = Icons.person_add_alt_1_rounded;

({Color pay, Color advance}) staffColors(BuildContext context) {
  final dark = Theme.of(context).brightness == Brightness.dark;
  return (pay: context.cash.outButton, advance: dark ? const Color(0xFF0E8A50) : AppTheme.brandColor);
}

String payText(bool daily, double amount) => '${Fmt.money(amount)} ${daily ? 'a day' : 'a month'}';

String payDayText(int payDay) =>
    payDay == StaffSettings.lastDay ? 'the last day of the month' : '${dueDayText(payDay)} of the next month';

class StaffStatusPill extends StatelessWidget {
  final StaffState staff;
  final DateTime month;

  const StaffStatusPill(this.staff, this.month, {super.key});

  @override
  Widget build(BuildContext context) => DueStatusPill(staff.statusIn(month), staff.statusLabelIn(month));
}

class StaffAvatar extends StatelessWidget {
  final StaffState staff;
  final DateTime month;
  final double radius;

  const StaffAvatar(this.staff, this.month, {super.key, this.radius = 20});

  @override
  Widget build(BuildContext context) {
    final p = staff.person;
    final ring = staff.statusIn(month) == DueStatus.overdue ? dueStatusColor(context, DueStatus.overdue) : null;
    if (p != null) return PersonAvatar(p, radius: radius, ring: ring);
    return Padding(
      padding: const EdgeInsets.all(2),
      child: CircleAvatar(radius: radius, child: Icon(Icons.person_outline, size: radius)),
    );
  }
}

class MonthBar extends StatelessWidget {
  final DateTime month;
  final List<DateTime> months;
  final ValueChanged<DateTime> onChanged;

  const MonthBar({super.key, required this.month, required this.months, required this.onChanged});

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final i = months.indexOf(month);
    return Row(
      children: [
        IconButton(
          tooltip: 'Month before',
          onPressed: i > 0 ? () => onChanged(months[i - 1]) : null,
          icon: const Icon(Icons.chevron_left_rounded),
        ),
        Expanded(
          child: PopupMenuButton<DateTime>(
            tooltip: 'Choose a month',
            initialValue: month,
            onSelected: onChanged,
            itemBuilder: (_) => [
              for (final m in months.reversed) PopupMenuItem(value: m, child: Text(Fmt.month(m))),
            ],
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Flexible(child: Text(Fmt.month(month), style: t.titleMedium, overflow: TextOverflow.ellipsis)),
                  const Icon(Icons.arrow_drop_down_rounded),
                ],
              ),
            ),
          ),
        ),
        IconButton(
          tooltip: 'Month after',
          onPressed: i >= 0 && i < months.length - 1 ? () => onChanged(months[i + 1]) : null,
          icon: const Icon(Icons.chevron_right_rounded),
        ),
      ],
    );
  }
}

class PayLine extends StatelessWidget {
  final String label;
  final double amount;
  final bool signed;
  final TextStyle? style;
  final VoidCallback? onRemove;
  final String? removeTip;

  const PayLine(this.label, this.amount, {super.key, this.signed = true, this.style, this.onRemove, this.removeTip});

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final c = context.cash;
    final base = style ?? t.bodyMedium;
    final color = !signed || amount.abs() < 0.005 ? null : (amount < 0 ? c.outText : c.inText);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        children: [
          Expanded(child: Text(label, style: base, maxLines: 2, overflow: TextOverflow.ellipsis)),
          const SizedBox(width: 10),
          Text(Fmt.money(amount, signed: signed), style: moneyStyle(base, color: color ?? base?.color, weight: base?.fontWeight ?? FontWeight.w500)),
          if (onRemove != null)
            SizedBox(
              width: 32,
              height: 32,
              child: IconButton(
                tooltip: removeTip ?? 'Take back',
                padding: EdgeInsets.zero,
                iconSize: 16,
                onPressed: onRemove,
                icon: const Icon(Icons.close_rounded),
              ),
            ),
        ],
      ),
    );
  }
}

class CashOutChoice extends StatelessWidget {
  final bool record;
  final Account? book;
  final List<Account> books;
  final ValueChanged<bool> onRecord;
  final ValueChanged<Account> onBook;

  const CashOutChoice({
    super.key,
    required this.record,
    required this.book,
    required this.books,
    required this.onRecord,
    required this.onBook,
  });

  @override
  Widget build(BuildContext context) => CashBookChoice(
    record: record,
    book: book,
    books: books,
    onRecord: onRecord,
    onBook: onBook,
    none: 'Add an Expense Tracker or a Shop to keep salaries in a cash book too.',
  );
}

/// On with the cash book used last, off when the last one was not recorded.
mixin CashOutMemory<T extends StatefulWidget> on State<T> {
  bool record = false;
  Account? chosenBook;

  StaffController get staffOf => context.read<StaffController>();

  Account? get cashBook {
    final books = staffOf.cashBooks;
    return books.where((a) => a.id == chosenBook?.id).firstOrNull ?? books.firstOrNull;
  }

  void loadCashBook() {
    staffOf.lastCashBook().then((last) {
      if (!mounted) return;
      setState(() {
        chosenBook = last ?? staffOf.cashBooks.firstOrNull;
        record = last != null;
      });
    });
  }

  Widget cashOutChoice() => CashOutChoice(
    record: record,
    book: cashBook,
    books: staffOf.cashBooks,
    onRecord: (v) => setState(() => record = v),
    onBook: (a) => setState(() => chosenBook = a),
  );
}

class DayField extends StatelessWidget {
  final String label;
  final DateTime value;
  final ValueChanged<DateTime> onChanged;
  final DateTime? first;
  final DateTime? last;
  final IconData icon;

  const DayField({
    super.key,
    required this.label,
    required this.value,
    required this.onChanged,
    this.first,
    this.last,
    this.icon = Icons.calendar_today_outlined,
  });

  @override
  Widget build(BuildContext context) => InkWell(
    onTap: () async {
      final now = DateTime.now();
      final d = await showDatePicker(
        context: context,
        initialDate: value,
        firstDate: first ?? DateTime(2000),
        lastDate: last ?? DateTime(now.year + 2, 12, 31),
        helpText: label,
      );
      if (d != null) onChanged(DateTime(d.year, d.month, d.day, now.hour, now.minute));
    },
    borderRadius: BorderRadius.circular(AppTheme.radius),
    child: InputDecorator(
      decoration: InputDecoration(labelText: label, prefixIcon: Icon(icon)),
      child: Text(Fmt.day(value)),
    ),
  );
}

class MonthField extends StatelessWidget {
  final String label;
  final DateTime value;
  final List<DateTime> months;
  final ValueChanged<DateTime> onChanged;
  final String? helper;

  const MonthField({super.key, required this.label, required this.value, required this.months, required this.onChanged, this.helper});

  @override
  Widget build(BuildContext context) => DropdownButtonFormField<DateTime>(
    key: ValueKey(value),
    initialValue: months.contains(value) ? value : null,
    isExpanded: true,
    menuMaxHeight: 360,
    decoration: InputDecoration(labelText: label, prefixIcon: const Icon(Icons.event_outlined), helperText: helper, helperMaxLines: 2),
    items: [for (final m in months.reversed) DropdownMenuItem(value: m, child: Text(Fmt.month(m)))],
    onChanged: (m) => onChanged(m ?? value),
  );
}

List<DateTime> monthsFor(StaffState s) {
  final last = s.lastMonth;
  var end = monthAfter(s.thisMonth, 1);
  if (last != null && last.isBefore(end)) end = last;
  if (end.isBefore(s.firstMonth)) end = s.firstMonth;
  return [for (var m = s.firstMonth; !m.isAfter(end); m = monthAfter(m, 1)) m];
}

class ReasonField extends StatefulWidget {
  final TextEditingController controller;
  final StaffKind kind;
  final String hint;

  const ReasonField({super.key, required this.controller, required this.kind, required this.hint});

  @override
  State<ReasonField> createState() => _ReasonFieldState();
}

class _ReasonFieldState extends State<ReasonField> {
  final _focus = FocusNode();
  List<String> _used = const [];

  @override
  void initState() {
    super.initState();
    context.read<StaffController>().reasonSuggestions(widget.kind).then((r) {
      if (mounted) setState(() => _used = r);
    });
  }

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      NoteField(controller: widget.controller, focusNode: _focus, notes: _used, label: 'Reason (optional)', hint: widget.hint);
}

({String issuer, List<String> lines}) slipIssuer(BuildContext context) {
  final staff = context.read<StaffController>();
  final settings = context.read<SettingsController>();
  return (issuer: staff.ledger.current?.name ?? 'Salary slip', lines: [settings.name, settings.address, settings.phone]);
}
