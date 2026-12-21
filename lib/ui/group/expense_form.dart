import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';

import '../../core/theme/app_theme.dart';
import '../../core/utils/formatters.dart';
import '../../core/utils/responsive.dart';
import '../../data/models/models.dart';
import '../../state/group_controller.dart';
import '../debt/debt_widgets.dart' show DebtButton;
import '../entry/attachments.dart';
import '../entry/calculator_sheet.dart';
import '../shop/shop_widgets.dart' show amountFormatter, moneyStyle, qtyFormatter, readAmount;
import '../widgets/common.dart';
import '../widgets/note_field.dart';
import 'group_widgets.dart';

Future<void> openExpenseForm(BuildContext context, {ExpenseLine? line}) {
  final c = context.read<GroupController>();
  if (!c.canEdit) {
    toast(context, 'You can only view this account.');
    return Future.value();
  }
  return openAdaptive<void>(
    context,
    ChangeNotifierProvider.value(value: c, child: ExpenseFormPage(line: line)),
    width: 640,
    height: 960,
  );
}

class ExpenseFormPage extends StatefulWidget {
  final ExpenseLine? line;

  const ExpenseFormPage({super.key, this.line});

  @override
  State<ExpenseFormPage> createState() => _ExpenseFormPageState();
}

class _ExpenseFormPageState extends State<ExpenseFormPage> {
  late final GroupController _c = context.read<GroupController>();
  late final GroupBook _book = _c.book;
  late final GroupExpense? _old = widget.line?.expense;

  late final List<GroupPerson> _people = [
    for (final p in _book.people)
      if (!p.left || (widget.line?.payers.containsKey(p.id) ?? false) || (widget.line?.shares.containsKey(p.id) ?? false))
        p,
  ];

  late final _amount = TextEditingController(text: _old == null ? '' : plain(_old.amount));
  late final _what = TextEditingController(text: _old?.what ?? '');
  late final _note = TextEditingController(text: _old?.note ?? '');
  final _whatFocus = FocusNode();
  late DateTime _day = dayOf(_old?.occurredAt ?? DateTime.now());
  late String? _photo = _old?.photo;

  late String? _payer;
  bool _several = false;
  final _paid = <String, TextEditingController>{};

  late GroupSplit _split = _old?.split ?? GroupSplit.equal;
  late final Set<String> _equal;
  final _exact = <String, TextEditingController>{};
  final _shares = <String, TextEditingController>{};
  final _percent = <String, TextEditingController>{};

  String? _amountError, _whatError;
  bool _tried = false;
  bool _saving = false;

  bool get _editing => _old != null;

  @override
  void initState() {
    super.initState();
    for (final p in _people) {
      _paid[p.id] = TextEditingController();
      _exact[p.id] = TextEditingController();
      _shares[p.id] = TextEditingController(text: '1');
      _percent[p.id] = TextEditingController();
    }
    final line = widget.line;
    if (line == null) {
      final first = _book.me != null && !_book.me!.left ? _book.me!.id : _people.firstOrNull?.id;
      _payer = first;
      _equal = {for (final p in _people) p.id};
      return;
    }
    if (line.payers.length == 1) {
      _payer = line.payers.keys.single;
    } else {
      _payer = null;
      _several = true;
      for (final MapEntry(key: id, value: cents) in line.payers.entries) {
        _paid[id]?.text = plain(fromCents(cents));
      }
    }
    _equal = {...line.shares.keys};
    for (final MapEntry(key: id, value: cents) in line.shares.entries) {
      _exact[id]?.text = plain(fromCents(cents));
      final w = line.weights[id];
      if (line.expense.split == GroupSplit.shares) _shares[id]?.text = w == null ? '1' : plain(w);
      if (line.expense.split == GroupSplit.percent && w != null) _percent[id]?.text = plain(w);
    }
    if (line.expense.split == GroupSplit.shares) {
      for (final p in _people) {
        if (!line.shares.containsKey(p.id)) _shares[p.id]!.text = '0';
      }
    }
  }

  @override
  void dispose() {
    for (final ctrl in [_amount, _what, _note, ..._paid.values, ..._exact.values, ..._shares.values, ..._percent.values]) {
      ctrl.dispose();
    }
    _whatFocus.dispose();
    super.dispose();
  }

  double get _amountValue {
    final v = readAmount(_amount.text);
    return v == null || v <= 0 ? 0 : v;
  }

  static double _read(TextEditingController? c) => readAmount(c?.text ?? '') ?? 0;

  List<SplitInput> get _inputs => [
    for (final p in _people)
      (
        personId: p.id,
        value: switch (_split) {
          GroupSplit.equal => _equal.contains(p.id) ? 1 : 0,
          GroupSplit.exact => _read(_exact[p.id]),
          GroupSplit.shares => _read(_shares[p.id]),
          GroupSplit.percent => _read(_percent[p.id]),
        },
      ),
  ];

  List<SplitInput> get _payers => _several
      ? [for (final p in _people) (personId: p.id, value: _read(_paid[p.id]))]
      : [if (_payer != null) (personId: _payer!, value: _amountValue)];

  ExpenseDraft get _draft => ExpenseDraft(
    what: _what.text.trim(),
    amount: _amountValue,
    at: _at,
    split: _split,
    payers: _payers,
    inputs: _inputs,
    note: _note.text.trim(),
    photo: _photo,
  );

  /// Today's expenses keep the time, so the newest is first; an earlier day is its middle. An edit that keeps the day keeps its time.
  DateTime get _at {
    final old = _old;
    if (old != null && dayOf(old.occurredAt) == _day) return old.occurredAt;
    if (_day == dayOf(DateTime.now())) return DateTime.now();
    return _day.add(const Duration(hours: 12));
  }

  /// Fills a way of splitting that is still empty with the equal split, so it starts from something that adds up.
  void _setSplit(GroupSplit how) {
    setState(() => _split = how);
    final inIt = [
      for (final p in _people)
        if (_equal.contains(p.id)) p.id,
    ];
    if (inIt.isEmpty) return;
    if (how == GroupSplit.percent && _percent.values.every((c) => c.text.trim().isEmpty)) {
      final parts = apportion(10000, [for (final _ in inIt) 1]);
      for (final (i, id) in inIt.indexed) {
        _percent[id]!.text = plain(fromCents(parts[i]));
      }
    }
    if (how == GroupSplit.exact && _exact.values.every((c) => c.text.trim().isEmpty) && _amountValue > 0) {
      final parts = apportion(toCents(_amountValue), [for (final _ in inIt) 1]);
      for (final (i, id) in inIt.indexed) {
        _exact[id]!.text = plain(fromCents(parts[i]));
      }
    }
  }

  Future<void> _calculator() async {
    final v = await showCalculator(context, initial: _amount.text);
    if (v != null) {
      _amount.text = plain(fromCents(toCents(v)));
      setState(() => _amountError = null);
    }
  }

  Future<void> _pickDay() async {
    final d = await showDatePicker(
      context: context,
      initialDate: _day,
      firstDate: DateTime(2000),
      lastDate: DateTime(DateTime.now().year + 2),
    );
    if (d != null) setState(() => _day = dayOf(d));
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
    final d = _draft;
    setState(() {
      _tried = true;
      _amountError = d.amount <= 0 ? 'Enter an amount greater than zero' : null;
      _whatError = d.what.isEmpty ? 'Say what it was' : null;
    });
    if (_amountError != null || _whatError != null || !d.paid.ok || !d.parts.ok) return;
    setState(() => _saving = true);
    try {
      await _c.saveExpense(d, old: _old);
      if (mounted) Navigator.pop(context);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _delete() async {
    final old = _old!;
    final ok = await confirm(
      context,
      title: 'Delete this expense?',
      message: 'Its amount comes off everyone\'s balance. This cannot be undone.',
    );
    if (!ok || !mounted) return;
    await _c.deleteExpense(old);
    if (mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.watch<GroupController>();
    final t = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    final cash = context.cash;
    final side = context.isPhone ? 16.0 : 24.0;
    final draft = _draft;
    final parts = draft.amount > 0 ? draft.parts : null;
    final paid = draft.amount > 0 ? draft.paid : null;
    final today = dayOf(DateTime.now());
    final yesterday = dayAfter(today, -1);

    Widget label(String text, {Widget? trailing}) => Padding(
      padding: const EdgeInsets.only(top: 22, bottom: 8),
      child: Row(
        children: [
          Expanded(child: Text(text, style: t.labelLarge)),
          ?trailing,
        ],
      ),
    );

    Widget small(TextEditingController ctrl, {String? suffix, bool money = false}) => SizedBox(
      width: money ? 120 : 92,
      child: TextField(
        controller: ctrl,
        keyboardType: const TextInputType.numberWithOptions(decimal: true),
        inputFormatters: [money ? amountFormatter : qtyFormatter],
        textAlign: TextAlign.end,
        style: moneyStyle(t.bodyLarge, weight: FontWeight.w600),
        onChanged: (_) => setState(() {}),
        decoration: InputDecoration(
          isDense: true,
          contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
          suffixText: suffix,
          prefixText: money && Fmt.currency.isNotEmpty ? '${Fmt.currency} ' : null,
        ),
      ),
    );

    Widget status(SplitResult? r, String ok) {
      final good = r?.ok ?? false;
      final text = r == null ? 'Enter the amount to see each part' : (r.error ?? ok);
      final color = r == null ? cash.muted : (good ? cash.inText : (_tried ? scheme.error : cash.outText));
      return Padding(
        padding: const EdgeInsets.only(top: 8),
        child: Row(
          children: [
            Icon(
              r == null ? Icons.info_outline_rounded : (good ? Icons.check_circle_rounded : Icons.error_outline_rounded),
              size: 18,
              color: color,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(text, style: t.bodySmall?.copyWith(color: color, fontWeight: FontWeight.w600)),
            ),
          ],
        ),
      );
    }

    Widget personRow(GroupPerson p, {required Widget trailing, VoidCallback? onTap, Widget? lead}) => InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 5),
        child: Row(
          children: [
            ?lead,
            GroupAvatar(p, radius: 15),
            const SizedBox(width: 10),
            Expanded(
              child: Text(p.isMe ? '${p.name} (you)' : p.name, maxLines: 1, overflow: TextOverflow.ellipsis),
            ),
            trailing,
          ],
        ),
      ),
    );

    String part(String id) {
      final cents = parts?.ok ?? false ? parts!.parts[id] : null;
      return cents == null ? '' : money(cents);
    }

    final total = money(toCents(draft.amount));

    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(_editing ? 'Edit expense' : 'Add expense'),
            Text(c.title, style: t.labelSmall),
          ],
        ),
        actions: [
          if (_editing)
            IconButton(tooltip: 'Delete', icon: const Icon(Icons.delete_outline_rounded), onPressed: _delete),
          const SizedBox(width: 4),
        ],
      ),
      body: ListView(
        padding: EdgeInsets.fromLTRB(side, 12, side, 16),
        children: [
          TextField(
            controller: _amount,
            autofocus: !_editing,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            inputFormatters: [amountFormatter],
            style: moneyStyle(t.headlineSmall),
            textInputAction: TextInputAction.next,
            onChanged: (_) => setState(() => _amountError = null),
            onSubmitted: (_) => _whatFocus.requestFocus(),
            decoration: InputDecoration(
              labelText: 'Amount',
              prefixText: Fmt.currency.isEmpty ? null : '${Fmt.currency}  ',
              errorText: _amountError,
              suffixIcon: IconButton(
                tooltip: 'Calculator',
                icon: const Icon(Icons.calculate_outlined),
                onPressed: _calculator,
              ),
            ),
          ),
          const SizedBox(height: 14),
          NoteField(
            controller: _what,
            focusNode: _whatFocus,
            notes: _book.titles,
            label: 'What was it',
            hint: 'Dinner, fuel, the hotel',
          ),
          if (_whatError != null)
            Padding(
              padding: const EdgeInsets.only(left: 12, top: 6),
              child: Text(_whatError!, style: t.bodySmall?.copyWith(color: scheme.error)),
            ),
          label('When'),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              ChoiceChip(
                label: const Text('Today'),
                selected: _day == today,
                showCheckmark: false,
                onSelected: (_) => setState(() => _day = today),
              ),
              ChoiceChip(
                label: const Text('Yesterday'),
                selected: _day == yesterday,
                showCheckmark: false,
                onSelected: (_) => setState(() => _day = yesterday),
              ),
              InputChip(
                avatar: const Icon(Icons.event_rounded, size: 18),
                label: Text(_day == today || _day == yesterday ? 'Another day' : Fmt.day(_day)),
                selected: _day != today && _day != yesterday,
                showCheckmark: false,
                onPressed: _pickDay,
              ),
            ],
          ),
          label('Paid by'),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final p in _people)
                ChoiceChip(
                  avatar: GroupAvatar(p, radius: 10),
                  label: Text(p.label),
                  selected: !_several && _payer == p.id,
                  showCheckmark: false,
                  onSelected: (_) => setState(() {
                    _several = false;
                    _payer = p.id;
                  }),
                ),
              ChoiceChip(
                avatar: const Icon(Icons.groups_outlined, size: 18),
                label: const Text('Several people'),
                selected: _several,
                showCheckmark: false,
                onSelected: (_) => setState(() {
                  _several = true;
                  final payer = _payer;
                  if (payer != null && _paid.values.every((c) => c.text.trim().isEmpty) && _amountValue > 0) {
                    _paid[payer]!.text = plain(fromCents(toCents(_amountValue)));
                  }
                }),
              ),
            ],
          ),
          if (_several) ...[
            const SizedBox(height: 8),
            for (final p in _people) personRow(p, trailing: small(_paid[p.id]!, money: true)),
            status(paid, 'Paid in full: $total'),
          ],
          label('Split'),
          SegmentedButton<GroupSplit>(
            showSelectedIcon: false,
            segments: const [
              ButtonSegment(value: GroupSplit.equal, label: Text('Equally')),
              ButtonSegment(value: GroupSplit.exact, label: Text('Amounts')),
              ButtonSegment(value: GroupSplit.shares, label: Text('Shares')),
              ButtonSegment(value: GroupSplit.percent, label: Text('%')),
            ],
            selected: {_split},
            onSelectionChanged: (s) => _setSplit(s.first),
          ),
          const SizedBox(height: 10),
          if (_split == GroupSplit.equal)
            Align(
              alignment: Alignment.centerRight,
              child: TextButton(
                onPressed: () => setState(() {
                  if (_equal.length == _people.length) {
                    _equal.clear();
                  } else {
                    _equal.addAll([for (final p in _people) p.id]);
                  }
                }),
                child: Text(_equal.length == _people.length ? 'Clear all' : 'Everyone'),
              ),
            ),
          for (final p in _people)
            switch (_split) {
              GroupSplit.equal => personRow(
                p,
                onTap: () => setState(() => _equal.contains(p.id) ? _equal.remove(p.id) : _equal.add(p.id)),
                lead: Checkbox(
                  value: _equal.contains(p.id),
                  onChanged: (v) => setState(() => v ?? false ? _equal.add(p.id) : _equal.remove(p.id)),
                ),
                trailing: Text(part(p.id), style: moneyStyle(t.bodyLarge, color: cash.muted)),
              ),
              GroupSplit.exact => personRow(p, trailing: small(_exact[p.id]!, money: true)),
              GroupSplit.shares => personRow(
                p,
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(part(p.id), style: moneyStyle(t.bodyMedium, color: cash.muted)),
                    const SizedBox(width: 10),
                    small(_shares[p.id]!, suffix: 'x'),
                  ],
                ),
              ),
              GroupSplit.percent => personRow(
                p,
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(part(p.id), style: moneyStyle(t.bodyMedium, color: cash.muted)),
                    const SizedBox(width: 10),
                    small(_percent[p.id]!, suffix: '%'),
                  ],
                ),
              ),
            },
          status(parts, parts?.ok ?? false ? 'Adds up to $total' : ''),
          label('Note (optional)'),
          TextField(
            controller: _note,
            maxLines: 2,
            minLines: 1,
            textCapitalization: TextCapitalization.sentences,
            decoration: InputDecoration(
              hintText: 'Anything to remember about it',
              suffixIcon: Attachments.supported
                  ? IconButton(
                      tooltip: 'Photo of the bill',
                      icon: const Icon(Icons.photo_camera_outlined),
                      onPressed: _attach,
                    )
                  : null,
            ),
          ),
          if (_photo != null && Attachments.supported) ...[
            const SizedBox(height: 12),
            Stack(
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(AppTheme.radius),
                  child: SizedBox(height: 140, width: double.infinity, child: Attachments.image(_photo!)),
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
        ],
      ),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: EdgeInsets.fromLTRB(side, 8, side, 12 + MediaQuery.viewInsetsOf(context).bottom),
          child: DebtButton(
            label: _editing ? 'Save changes' : 'Save expense',
            icon: Icons.check_rounded,
            color: groupColors(context).settle,
            onTap: _saving || !c.canEdit ? null : _save,
          ),
        ),
      ),
    );
  }
}
