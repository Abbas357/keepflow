import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';

import '../../core/theme/app_theme.dart';
import '../../core/utils/formatters.dart';
import '../../core/utils/responsive.dart';
import '../../data/models/models.dart';
import '../../state/project_controller.dart';
import '../debt/debt_widgets.dart' show DebtButton;
import '../entry/attachments.dart';
import '../entry/calculator_sheet.dart';
import '../shop/shop_widgets.dart' show amountFormatter, moneyStyle, readAmount, warnColor;
import '../widgets/common.dart';
import '../widgets/note_field.dart';
import 'project_sheets.dart';
import 'project_widgets.dart';

String _plain(double v) => v == v.roundToDouble() ? v.toStringAsFixed(0) : v.toStringAsFixed(2);

Future<T?> _open<T>(BuildContext context, Widget page, {double height = 760}) {
  final p = context.read<ProjectController>();
  if (!p.canEdit) {
    toast(context, 'You can only view this account.');
    return Future.value();
  }
  if (p.book.finished) {
    toast(context, 'This project is finished. Reopen it to add or change anything.');
    return Future.value();
  }
  return openAdaptive<T>(context, ChangeNotifierProvider.value(value: p, child: page), width: 560, height: height);
}

Future<void> openCostForm(BuildContext context, {ProjectCost? cost, String? headingId}) =>
    _open<void>(context, CostFormPage(cost: cost, headingId: headingId), height: 860);

Future<void> openReceiveForm(BuildContext context, {ProjectReceipt? receipt}) =>
    _open<void>(context, ReceiveFormPage(receipt: receipt), height: 640);

Future<void> openPriceForm(BuildContext context, {ProjectPriceChange? change}) =>
    _open<void>(context, PriceFormPage(change: change), height: 720);

class _AmountField extends StatelessWidget {
  final TextEditingController controller;
  final String label;
  final String? error;
  final bool autofocus;
  final VoidCallback onChanged;

  const _AmountField({required this.controller, required this.label, this.error, this.autofocus = false, required this.onChanged});

  @override
  Widget build(BuildContext context) => TextField(
    controller: controller,
    autofocus: autofocus,
    keyboardType: const TextInputType.numberWithOptions(decimal: true),
    inputFormatters: [amountFormatter],
    style: moneyStyle(Theme.of(context).textTheme.headlineSmall),
    textInputAction: TextInputAction.next,
    onChanged: (_) => onChanged(),
    decoration: InputDecoration(
      labelText: label,
      prefixText: Fmt.currency.isEmpty ? null : '${Fmt.currency}  ',
      errorText: error,
      suffixIcon: IconButton(
        tooltip: 'Calculator',
        icon: const Icon(Icons.calculate_outlined),
        onPressed: () async {
          final v = await showCalculator(context, initial: controller.text);
          if (v != null) {
            controller.text = _plain(double.parse(v.toStringAsFixed(2)));
            onChanged();
          }
        },
      ),
    ),
  );
}

class _DayChips extends StatelessWidget {
  final DateTime day;
  final ValueChanged<DateTime> onChanged;

  const _DayChips({required this.day, required this.onChanged});

  @override
  Widget build(BuildContext context) {
    final today = dayOf(DateTime.now());
    final yesterday = dayAfter(today, -1);
    final other = day != today && day != yesterday;
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        ChoiceChip(label: const Text('Today'), selected: day == today, showCheckmark: false, onSelected: (_) => onChanged(today)),
        ChoiceChip(
          label: const Text('Yesterday'),
          selected: day == yesterday,
          showCheckmark: false,
          onSelected: (_) => onChanged(yesterday),
        ),
        InputChip(
          avatar: const Icon(Icons.event_rounded, size: 18),
          label: Text(other ? Fmt.day(day) : 'Another day'),
          selected: other,
          showCheckmark: false,
          onPressed: () async {
            final d = await showDatePicker(
              context: context,
              initialDate: day,
              firstDate: DateTime(2000),
              lastDate: DateTime(DateTime.now().year + 2),
            );
            if (d != null) onChanged(dayOf(d));
          },
        ),
      ],
    );
  }
}

/// Today's lines keep the time, so the newest is first; an earlier day is its middle. An edit that keeps the day keeps its time.
DateTime _at(DateTime day, DateTime? old) {
  if (old != null && dayOf(old) == day) return old;
  if (day == dayOf(DateTime.now())) return DateTime.now();
  return day.add(const Duration(hours: 12));
}

class _FormPage extends StatelessWidget {
  final String title;
  final VoidCallback? onDelete;
  final List<Widget> children;
  final String button;
  final IconData icon;
  final Color color;
  final VoidCallback? onSave;

  const _FormPage({
    required this.title,
    this.onDelete,
    required this.children,
    required this.button,
    required this.icon,
    required this.color,
    required this.onSave,
  });

  @override
  Widget build(BuildContext context) {
    final p = context.watch<ProjectController>();
    final side = context.isPhone ? 16.0 : 24.0;
    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [Text(title), Text(p.name, style: Theme.of(context).textTheme.labelSmall)],
        ),
        actions: [
          if (onDelete != null) IconButton(tooltip: 'Delete', icon: const Icon(Icons.delete_outline_rounded), onPressed: onDelete),
          const SizedBox(width: 4),
        ],
      ),
      body: ListView(padding: EdgeInsets.fromLTRB(side, 12, side, 16), children: children),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: EdgeInsets.fromLTRB(side, 8, side, 12 + MediaQuery.viewInsetsOf(context).bottom),
          child: DebtButton(label: button, icon: icon, color: color, onTap: p.canWrite ? onSave : null),
        ),
      ),
    );
  }
}

Widget _label(BuildContext context, String text) => Padding(
  padding: const EdgeInsets.only(top: 22, bottom: 8),
  child: Text(text, style: Theme.of(context).textTheme.labelLarge),
);

Widget _effect(BuildContext context, IconData icon, String text, Color color) => Padding(
  padding: const EdgeInsets.only(top: 10),
  child: Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Icon(icon, size: 18, color: color),
      const SizedBox(width: 8),
      Expanded(
        child: Text(text, style: Theme.of(context).textTheme.bodySmall?.copyWith(color: color, fontWeight: FontWeight.w600)),
      ),
    ],
  ),
);

class CostFormPage extends StatefulWidget {
  final ProjectCost? cost;
  final String? headingId;

  const CostFormPage({super.key, this.cost, this.headingId});

  @override
  State<CostFormPage> createState() => _CostFormPageState();
}

class _CostFormPageState extends State<CostFormPage> {
  late final ProjectController _c = context.read<ProjectController>();
  late final ProjectCost? _old = widget.cost;
  late final _amount = TextEditingController(text: _old == null ? '' : _plain(_old.amount));
  late final _note = TextEditingController(text: _old?.note ?? '');
  final _noteFocus = FocusNode();
  late DateTime _day = dayOf(_old?.occurredAt ?? DateTime.now());
  late String? _heading = _old != null ? _old.headingId : (widget.headingId ?? _c.book.headings.firstOrNull?.id);
  late String? _photo = _old?.photo;
  List<String> _notes = const [];
  String? _amountError;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _c.costNotes().then((n) {
      if (mounted) setState(() => _notes = n);
    });
  }

  @override
  void dispose() {
    _amount.dispose();
    _note.dispose();
    _noteFocus.dispose();
    super.dispose();
  }

  double get _value {
    final v = readAmount(_amount.text);
    return v == null || v <= 0 ? 0 : double.parse(v.toStringAsFixed(2));
  }

  Future<void> _newHeading() async {
    final name = await promptText(context, title: 'New heading', label: 'Heading', action: 'Add');
    if (name == null || !mounted) return;
    final h = await _c.addHeading(name);
    if (mounted) setState(() => _heading = h.id);
  }

  Future<void> _attach() async {
    ImageSource? source = ImageSource.gallery;
    if (Attachments.hasCamera) {
      source = await showModalBottomSheet<ImageSource>(
        context: context,
        builder: (ctx) => SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                leading: const Icon(Icons.photo_camera_outlined),
                title: const Text('Take a photo'),
                onTap: () => Navigator.pop(ctx, ImageSource.camera),
              ),
              ListTile(
                leading: const Icon(Icons.photo_library_outlined),
                title: const Text('Choose from gallery'),
                onTap: () => Navigator.pop(ctx, ImageSource.gallery),
              ),
            ],
          ),
        ),
      );
    }
    if (source == null) return;
    try {
      final path = await Attachments.pick(source);
      if (path != null) setState(() => _photo = path);
    } catch (_) {
      if (mounted) toast(context, 'Could not attach the photo.');
    }
  }

  Future<void> _save() async {
    final amount = _value;
    setState(() => _amountError = amount <= 0 ? 'Enter an amount greater than zero' : null);
    if (_amountError != null || _saving) return;
    setState(() => _saving = true);
    try {
      final old = _old;
      if (old == null) {
        await _c.addCost(headingId: _heading, amount: amount, at: _at(_day, null), note: _note.text, photo: _photo);
      } else {
        await _c.updateCost(
          old.copyWith(headingId: _heading, noHeading: _heading == null, amount: amount, occurredAt: _at(_day, old.occurredAt), note: _note.text, photo: _photo, noPhoto: _photo == null),
        );
      }
      if (mounted) Navigator.pop(context);
    } on ProjectFinished catch (e) {
      if (mounted) toast(context, '$e');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _delete() async {
    final old = _old!;
    final ok = await confirm(
      context,
      title: 'Delete this cost?',
      message: '${Fmt.money(old.amount)} on ${Fmt.dayShort(old.occurredAt)} no longer counts as spent.',
    );
    if (!ok || !mounted) return;
    await guardFinished(context, () => _c.deleteCost(old));
    if (mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final p = context.watch<ProjectController>();
    final t = Theme.of(context).textTheme;
    final cash = context.cash;
    final book = p.book;
    final h = _heading == null ? null : book.headingState(_heading!);
    final before = (h?.spent ?? 0) - (_old != null && _old.headingId == _heading ? _old.amount : 0);
    final after = before + _value;

    Widget? effect;
    if (h != null && h.budgeted && _value > 0) {
      final over = after - h.planned;
      effect = over >= 0.005
          ? _effect(
              context,
              Icons.warning_amber_rounded,
              '${h.name} goes over its budget by ${Fmt.money(over)}: ${Fmt.money(after)} of ${Fmt.money(h.planned)}.',
              cash.outText,
            )
          : _effect(
              context,
              Icons.pie_chart_outline_rounded,
              '${h.name}: ${Fmt.money(after)} of ${Fmt.money(h.planned)}, ${Fmt.money(h.planned - after)} left.',
              after / h.planned >= 0.9 ? warnColor(context) : cash.muted,
            );
    }

    return _FormPage(
      title: _old == null ? 'Add cost' : 'Edit cost',
      onDelete: _old == null ? null : _delete,
      button: _old == null ? 'Save cost' : 'Save changes',
      icon: Icons.check_rounded,
      color: projectColors(context).cost,
      onSave: _saving ? null : _save,
      children: [
        _AmountField(
          controller: _amount,
          label: 'Amount spent',
          error: _amountError,
          autofocus: _old == null,
          onChanged: () => setState(() => _amountError = null),
        ),
        ?effect,
        _label(context, 'Heading'),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final h in book.headings)
              ChoiceChip(label: Text(h.name), selected: _heading == h.id, showCheckmark: false, onSelected: (_) => setState(() => _heading = h.id)),
            ChoiceChip(
              label: const Text('No heading'),
              selected: _heading == null || book.heading(_heading) == null,
              showCheckmark: false,
              onSelected: (_) => setState(() => _heading = null),
            ),
            ActionChip(avatar: const Icon(Icons.add_rounded, size: 18), label: const Text('New heading'), onPressed: _newHeading),
          ],
        ),
        _label(context, 'When'),
        _DayChips(day: _day, onChanged: (d) => setState(() => _day = d)),
        const SizedBox(height: 18),
        NoteField(
          controller: _note,
          focusNode: _noteFocus,
          notes: _notes,
          label: 'Note (optional)',
          hint: 'Cement 50 bags, two masons for a day',
          suffixIcon: Attachments.supported
              ? IconButton(tooltip: 'Photo of the bill', icon: const Icon(Icons.photo_camera_outlined), onPressed: _attach)
              : null,
        ),
        if (_photo != null && Attachments.supported) ...[
          const SizedBox(height: 12),
          Stack(
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(AppTheme.radius),
                child: SizedBox(height: 160, width: double.infinity, child: Attachments.image(_photo!)),
              ),
              Positioned(
                top: 6,
                right: 6,
                child: IconButton.filledTonal(
                  tooltip: 'Remove photo',
                  icon: const Icon(Icons.close_rounded),
                  onPressed: () => setState(() => _photo = null),
                ),
              ),
            ],
          ),
        ],
        if (!Attachments.supported)
          Padding(
            padding: const EdgeInsets.only(top: 8, left: 4),
            child: Text('A photo of the bill can be added from the Android app.', style: t.bodySmall?.copyWith(color: cash.muted)),
          ),
      ],
    );
  }
}

class ReceiveFormPage extends StatefulWidget {
  final ProjectReceipt? receipt;

  const ReceiveFormPage({super.key, this.receipt});

  @override
  State<ReceiveFormPage> createState() => _ReceiveFormPageState();
}

class _ReceiveFormPageState extends State<ReceiveFormPage> {
  late final ProjectController _c = context.read<ProjectController>();
  late final ProjectReceipt? _old = widget.receipt;
  late final _amount = TextEditingController(text: _old == null ? '' : _plain(_old.amount));
  late final _note = TextEditingController(text: _old?.note ?? '');
  final _noteFocus = FocusNode();
  late DateTime _day = dayOf(_old?.occurredAt ?? DateTime.now());
  List<String> _notes = const [];
  String? _amountError;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _c.receiptNotes().then((n) {
      if (mounted) setState(() => _notes = [...n, for (final u in const ['Advance', 'Part payment', 'Final payment']) if (!n.contains(u)) u]);
    });
  }

  @override
  void dispose() {
    _amount.dispose();
    _note.dispose();
    _noteFocus.dispose();
    super.dispose();
  }

  double get _value {
    final v = readAmount(_amount.text);
    return v == null || v <= 0 ? 0 : double.parse(v.toStringAsFixed(2));
  }

  Future<void> _save() async {
    final amount = _value;
    setState(() => _amountError = amount <= 0 ? 'Enter an amount greater than zero' : null);
    if (_amountError != null || _saving) return;
    setState(() => _saving = true);
    try {
      final old = _old;
      if (old != null) {
        await _c.updateReceipt(old.copyWith(amount: amount, occurredAt: _at(_day, old.occurredAt), note: _note.text));
        if (mounted) Navigator.pop(context);
        return;
      }
      final r = await _c.receive(amount: amount, at: _at(_day, null), note: _note.text);
      if (!mounted) return;
      final nav = Navigator.of(context);
      final parent = nav.context;
      nav.pop();
      if (parent.mounted) await showProjectReceipt(parent, _c, r.id, fresh: true);
    } on ProjectFinished catch (e) {
      if (mounted) toast(context, '$e');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _delete() async {
    final old = _old!;
    final ok = await confirm(
      context,
      title: 'Delete this payment?',
      message: '${Fmt.money(old.amount)} on ${Fmt.dayShort(old.occurredAt)} no longer counts as received.',
    );
    if (!ok || !mounted) return;
    await guardFinished(context, () => _c.deleteReceipt(old));
    if (mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final p = context.watch<ProjectController>();
    final cash = context.cash;
    final book = p.book;
    final due = book.toCome + (_old?.amount ?? 0);
    final after = due - _value;
    return _FormPage(
      title: _old == null ? 'Receive payment' : 'Edit payment',
      onDelete: _old == null ? null : _delete,
      button: _old == null ? 'Save payment' : 'Save changes',
      icon: Icons.check_rounded,
      color: projectColors(context).receive,
      onSave: _saving ? null : _save,
      children: [
        _AmountField(
          controller: _amount,
          label: book.clientName.isEmpty ? 'Amount received' : 'Received from ${book.clientName}',
          error: _amountError,
          autofocus: _old == null,
          onChanged: () => setState(() => _amountError = null),
        ),
        if (due >= 0.005) ...[
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            children: [
              ActionChip(
                label: Text('All still to come: ${Fmt.money(due)}'),
                onPressed: () => setState(() {
                  _amount.text = _plain(due);
                  _amountError = null;
                }),
              ),
            ],
          ),
        ],
        if (_value > 0)
          after <= -0.005
              ? _effect(context, Icons.info_outline_rounded, 'That is ${Fmt.money(-after)} more than the agreed price.', warnColor(context))
              : _effect(
                  context,
                  Icons.check_circle_outline_rounded,
                  after < 0.005 ? 'The agreed price is then paid in full.' : '${Fmt.money(after)} still to come after this.',
                  cash.inText,
                ),
        _label(context, 'When'),
        _DayChips(day: _day, onChanged: (d) => setState(() => _day = d)),
        const SizedBox(height: 18),
        NoteField(controller: _note, focusNode: _noteFocus, notes: _notes, label: 'Note (optional)', hint: 'Advance, second part'),
      ],
    );
  }
}

class PriceFormPage extends StatefulWidget {
  final ProjectPriceChange? change;

  const PriceFormPage({super.key, this.change});

  @override
  State<PriceFormPage> createState() => _PriceFormPageState();
}

class _PriceFormPageState extends State<PriceFormPage> {
  late final ProjectController _c = context.read<ProjectController>();
  late final ProjectPriceChange? _old = widget.change;
  late bool _raise = (_old?.amount ?? 1) > 0;
  late final _amount = TextEditingController(text: _old == null ? '' : _plain(_old.amount.abs()));
  late final _reason = TextEditingController(text: _old?.reason ?? '');
  final _reasonFocus = FocusNode();
  late DateTime _day = dayOf(_old?.occurredAt ?? DateTime.now());
  List<String> _reasons = const [];
  String? _amountError, _reasonError;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _c.reasons().then((n) {
      if (mounted) setState(() => _reasons = n);
    });
  }

  @override
  void dispose() {
    _amount.dispose();
    _reason.dispose();
    _reasonFocus.dispose();
    super.dispose();
  }

  double get _value {
    final v = readAmount(_amount.text);
    return v == null || v <= 0 ? 0 : double.parse(v.toStringAsFixed(2));
  }

  double get _base => _c.book.agreed - (_old?.amount ?? 0);

  Future<void> _save() async {
    final amount = _raise ? _value : -_value;
    setState(() {
      _amountError = _value <= 0
          ? 'Enter how much it changes by'
          : (_base + amount <= -0.005 ? 'The price cannot go below nothing' : null);
      _reasonError = _reason.text.trim().isEmpty ? 'Say why, such as the extra work agreed' : null;
    });
    if (_amountError != null || _reasonError != null || _saving) return;
    setState(() => _saving = true);
    try {
      final old = _old;
      if (old == null) {
        await _c.changePrice(amount: amount, reason: _reason.text, at: _at(_day, null));
      } else {
        await _c.updatePriceChange(old.copyWith(amount: amount, reason: _reason.text, occurredAt: _at(_day, old.occurredAt)));
      }
      if (mounted) Navigator.pop(context);
    } on ProjectFinished catch (e) {
      if (mounted) toast(context, '$e');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _delete() async {
    final old = _old!;
    final ok = await confirm(
      context,
      title: 'Delete this price change?',
      message: 'The agreed price goes back to ${Fmt.money(_base)}.',
    );
    if (!ok || !mounted) return;
    await guardFinished(context, () => _c.deletePriceChange(old));
    if (mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final p = context.watch<ProjectController>();
    final t = Theme.of(context).textTheme;
    final cash = context.cash;
    final book = p.book;
    final change = _raise ? _value : -_value;
    final price = _base + change;
    final received = book.received;
    final expected = book.budgeted ? price - book.budget : null;

    Widget row(String label, String from, String to, {Color? color}) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        children: [
          Expanded(child: Text(label, style: t.bodyMedium)),
          Text(from, style: moneyStyle(t.bodyMedium, color: cash.muted, weight: FontWeight.w500)),
          Padding(padding: const EdgeInsets.symmetric(horizontal: 6), child: Icon(Icons.arrow_forward_rounded, size: 16, color: cash.muted)),
          Text(to, style: moneyStyle(t.bodyMedium, color: color)),
        ],
      ),
    );

    return _FormPage(
      title: _old == null ? 'Change the price' : 'Edit price change',
      onDelete: _old == null ? null : _delete,
      button: _old == null ? 'Save the new price' : 'Save changes',
      icon: priceIcon,
      color: Theme.of(context).colorScheme.primary,
      onSave: _saving ? null : _save,
      children: [
        SegmentedButton<bool>(
          showSelectedIcon: false,
          segments: const [
            ButtonSegment(value: true, icon: Icon(Icons.add_rounded), label: Text('Extra work: raise')),
            ButtonSegment(value: false, icon: Icon(Icons.remove_rounded), label: Text('Less work: lower')),
          ],
          selected: {_raise},
          onSelectionChanged: (s) => setState(() => _raise = s.first),
        ),
        const SizedBox(height: 16),
        _AmountField(
          controller: _amount,
          label: _raise ? 'The price goes up by' : 'The price comes down by',
          error: _amountError,
          autofocus: _old == null,
          onChanged: () => setState(() => _amountError = null),
        ),
        const SizedBox(height: 16),
        NoteField(
          controller: _reason,
          focusNode: _reasonFocus,
          notes: _reasons,
          label: 'Reason',
          hint: 'An extra room, a second coat of paint',
        ),
        if (_reasonError != null)
          Padding(
            padding: const EdgeInsets.only(left: 12, top: 6),
            child: Text(_reasonError!, style: t.bodySmall?.copyWith(color: Theme.of(context).colorScheme.error)),
          ),
        _label(context, 'Agreed with the client on'),
        _DayChips(day: _day, onChanged: (d) => setState(() => _day = d)),
        const SizedBox(height: 20),
        Container(
          padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
          decoration: BoxDecoration(
            color: Theme.of(context).colorScheme.surfaceContainerHighest.withValues(alpha: 0.5),
            borderRadius: BorderRadius.circular(AppTheme.radius),
          ),
          child: Column(
            children: [
              row('Agreed price', Fmt.money(_base), Fmt.money(price)),
              row('Still to come', Fmt.money(_base - received), Fmt.money(price - received), color: warnColor(context)),
              if (expected != null)
                row(
                  'Expected profit',
                  Fmt.money(_base - book.budget),
                  Fmt.money(expected),
                  color: expected <= -0.005 ? cash.outText : cash.inText,
                ),
            ],
          ),
        ),
      ],
    );
  }
}
