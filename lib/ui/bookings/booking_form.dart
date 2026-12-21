import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../core/theme/app_theme.dart';
import '../../core/utils/calculator.dart';
import '../../core/utils/formatters.dart';
import '../../core/utils/responsive.dart';
import '../../data/models/models.dart';
import '../../services/contact_picker.dart';
import '../../state/booking_controller.dart';
import '../people/person_fields.dart';
import '../widgets/common.dart';
import 'booking_widgets.dart';
import 'items_page.dart';

/// A new booking, from [day] when given, or [bookingId] changed. Returns what was saved.
Future<Booking?> openBookingForm(BuildContext context, {String? bookingId, DateTime? day}) {
  final c = context.read<BookingController>();
  return openAdaptive<Booking>(
    context,
    ChangeNotifierProvider.value(value: c, child: BookingFormPage(bookingId: bookingId, day: day)),
    width: 700,
    height: 940,
  );
}

class _Pick {
  final quantity = TextEditingController();
  final rate = TextEditingController();

  /// On a booking being changed: how its line was charged and named, kept even if the thing has changed since.
  ChargeBy? by;
  String? name;

  void dispose() {
    quantity.dispose();
    rate.dispose();
  }
}

class _Extra {
  final what = TextEditingController();
  final amount = TextEditingController();

  void dispose() {
    what.dispose();
    amount.dispose();
  }
}

class BookingFormPage extends StatefulWidget {
  final String? bookingId;
  final DateTime? day;

  const BookingFormPage({super.key, this.bookingId, this.day});

  @override
  State<BookingFormPage> createState() => _BookingFormPageState();
}

class _BookingFormPageState extends State<BookingFormPage> {
  final _name = TextEditingController();
  final _nameFocus = FocusNode();
  final _phone = TextEditingController();
  final _email = TextEditingController();
  final _place = TextEditingController();
  final _placeFocus = FocusNode();
  final _discount = TextEditingController();
  final _deposit = TextEditingController();
  final _note = TextEditingController();
  final _picks = <String, _Pick>{};
  final _extras = <_Extra>[];
  Person? _person;
  late DateTime _from;
  late DateTime _to;
  bool _timed = false;
  bool _depositTyped = false;
  List<String> _places = const [];
  String? _nameError, _thingsError;
  bool _saving = false;

  BookingController get _c => context.read<BookingController>();

  BookingState? get _editing => widget.bookingId == null ? null : _c.booking(widget.bookingId!);

  static String _plain(double v) => v == v.roundToDouble() ? v.toStringAsFixed(0) : v.toStringAsFixed(2);

  _Pick _pick(String itemId) => _picks.putIfAbsent(itemId, _Pick.new);

  @override
  void initState() {
    super.initState();
    final e = _editing;
    if (e != null) {
      final b = e.booking;
      _person = e.person;
      _name.text = e.name;
      _from = b.startsAt;
      _to = b.endsAt;
      _timed = b.timed;
      _place.text = b.place;
      if (b.discount >= 0.005) _discount.text = _plain(b.discount);
      if (b.deposit >= 0.005) _deposit.text = _plain(b.deposit);
      _depositTyped = true;
      _note.text = b.note;
      for (final l in e.lines) {
        _pick(l.itemId)
          ..quantity.text = '${l.quantity}'
          ..rate.text = _plain(l.rate)
          ..by = l.charge
          ..name = l.name;
      }
      for (final x in e.charges.where((x) => x.kind == ChargeKind.extra)) {
        _extras.add(
          _Extra()
            ..what.text = x.what
            ..amount.text = _plain(x.amount),
        );
      }
    } else {
      final start = dayOf(widget.day ?? DateTime.now());
      _from = start;
      _to = start;
    }
    _c.places().then((p) {
      if (mounted) setState(() => _places = p);
    });
  }

  @override
  void dispose() {
    for (final c in [_name, _phone, _email, _place, _discount, _deposit, _note]) {
      c.dispose();
    }
    _nameFocus.dispose();
    _placeFocus.dispose();
    for (final p in _picks.values) {
      p.dispose();
    }
    for (final x in _extras) {
      x.dispose();
    }
    super.dispose();
  }

  double _num(TextEditingController c) => evaluateExpression(c.text) ?? 0;

  int _qty(String itemId) => int.tryParse(_picks[itemId]?.quantity.text.trim() ?? '') ?? 0;

  double _rateOf(BookingItem i) {
    final p = _picks[i.id];
    return p == null || p.rate.text.trim().isEmpty ? i.rate : _num(p.rate);
  }

  ChargeBy _by(BookingItem i) => _picks[i.id]?.by ?? i.charge;

  List<LineDraft> _drafts(BookingBook book) => [
    for (final i in book.items)
      if (_qty(i.id) > 0) (itemId: i.id, name: _picks[i.id]?.name ?? i.name, quantity: _qty(i.id), rate: _rateOf(i), by: _by(i)),
  ];

  List<(String, double)> get _extraList => [
    for (final x in _extras)
      if (_num(x.amount) > 0) (x.what.text.trim().isEmpty ? 'Extra' : x.what.text.trim(), _num(x.amount)),
  ];

  Span get _span => bookingSpan(_from, _to, timed: _timed);

  int _free(BookingBook book, String itemId) => book.free(itemId, _span, except: widget.bookingId);

  /// The deposits of the things chosen, until a deposit is typed.
  void _suggestDeposit(BookingBook book) {
    if (_depositTyped) return;
    final sum = book.items.where((i) => _qty(i.id) > 0).fold(0.0, (s, i) => s + i.deposit);
    _deposit.text = sum < 0.005 ? '' : _plain(sum);
  }

  void _setQty(BookingBook book, BookingItem i, int n) {
    setState(() {
      final p = _pick(i.id);
      p.quantity.text = n <= 0 ? '' : '$n';
      if (n > 0 && p.rate.text.trim().isEmpty) p.rate.text = _plain(i.rate);
      if (n > 0 && _by(i) == ChargeBy.hour && !_timed) _setTimed(true);
      _thingsError = null;
      _suggestDeposit(book);
    });
  }

  void _setTimed(bool on) {
    _timed = on;
    if (on) {
      _from = DateTime(_from.year, _from.month, _from.day, 10);
      _to = DateTime(_to.year, _to.month, _to.day, 18);
    } else {
      _from = dayOf(_from);
      _to = dayOf(_to);
    }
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

  Future<void> _pickDay({required bool start}) async {
    final current = start ? _from : _to;
    final first = start ? DateTime(2000) : dayOf(_from);
    final d = await showDatePicker(
      context: context,
      initialDate: current.isBefore(first) ? first : current,
      firstDate: first,
      lastDate: DateTime(DateTime.now().year + 10),
      helpText: start ? 'From' : 'To',
    );
    if (d == null || !mounted) return;
    setState(() {
      if (start) {
        final keep = _to.difference(_from);
        _from = DateTime(d.year, d.month, d.day, _from.hour, _from.minute);
        _to = _from.add(keep);
      } else {
        _to = DateTime(d.year, d.month, d.day, _to.hour, _to.minute);
      }
    });
  }

  Future<void> _pickTime({required bool start}) async {
    final current = start ? _from : _to;
    final t = await showTimePicker(context: context, initialTime: TimeOfDay.fromDateTime(current));
    if (t == null || !mounted) return;
    setState(() {
      if (start) {
        final keep = _to.difference(_from);
        _from = DateTime(_from.year, _from.month, _from.day, t.hour, t.minute);
        if (!_to.isAfter(_from)) _to = _from.add(keep.inMinutes > 0 ? keep : const Duration(hours: 1));
      } else {
        _to = DateTime(_to.year, _to.month, _to.day, t.hour, t.minute);
      }
    });
  }

  Future<void> _save() async {
    if (_saving) return;
    final book = _c.book;
    final name = _name.text.trim();
    final drafts = _drafts(book);
    final over = [for (final d in drafts) if (d.quantity > _free(book, d.itemId)) d];
    setState(() {
      _nameError = name.isEmpty ? 'Enter the customer\'s name' : null;
      _thingsError = drafts.isEmpty
          ? 'Choose at least one thing'
          : over.isNotEmpty
          ? 'More ${over.first.name} than are free on those dates'
          : (_timed && !_to.isAfter(_from))
          ? 'The end comes after the start'
          : null;
    });
    if (_nameError != null || _thingsError != null) return;
    setState(() => _saving = true);
    try {
      final known = _person != null && _person!.name.toLowerCase() == name.toLowerCase()
          ? _person
          : book.people.where((p) => p.name.toLowerCase() == name.toLowerCase()).firstOrNull;
      final saved = await _c.save(
        id: widget.bookingId,
        personId: known?.id,
        newPerson: known == null ? (name: name, phone: _phone.text.trim(), email: _email.text.trim()) : null,
        starts: _from,
        ends: _to,
        timed: _timed,
        place: _place.text,
        lines: drafts,
        extras: _extraList,
        discount: _num(_discount),
        deposit: _num(_deposit),
        note: _note.text,
      );
      if (mounted) Navigator.pop(context, saved);
    } on BookingFull catch (e) {
      if (mounted) {
        setState(() => _thingsError = e.message);
        toast(context, e.message);
      }
    } on BookingLocked catch (e) {
      if (mounted) toast(context, e.message);
    } on ArgumentError catch (e) {
      if (mounted) toast(context, '${e.message}.');
    } on StateError catch (e) {
      if (mounted) toast(context, '${e.message}.');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Widget _numberField(TextEditingController c, String label, {String? prefix, bool whole = false, VoidCallback? onChanged, bool dense = true}) =>
      TextField(
        controller: c,
        keyboardType: TextInputType.numberWithOptions(decimal: !whole),
        inputFormatters: [FilteringTextInputFormatter.allow(whole ? RegExp(r'[0-9]') : RegExp(r'[0-9.+\-*/×÷−]'))],
        onChanged: (_) => setState(() => onChanged?.call()),
        decoration: InputDecoration(labelText: label, prefixText: prefix, isDense: dense),
      );

  Widget _box(String label, String value, VoidCallback onTap, IconData icon) => InkWell(
    onTap: onTap,
    borderRadius: BorderRadius.circular(AppTheme.radius),
    child: InputDecorator(
      decoration: InputDecoration(labelText: label, prefixIcon: Icon(icon), isDense: true),
      child: Text(value, maxLines: 1, overflow: TextOverflow.ellipsis),
    ),
  );

  Widget _thing(BookingBook book, BookingItem i) {
    final t = Theme.of(context).textTheme;
    final c = context.cash;
    final n = _qty(i.id);
    final free = _free(book, i.id);
    final over = n > free;
    final money = Fmt.currency.isEmpty ? null : '${Fmt.currency} ';
    final length = bookingLength(_from, _to, timed: _timed);
    final amount = n == 0 ? 0.0 : lineCents((itemId: i.id, name: i.name, quantity: n, rate: _rateOf(i), by: _by(i)), length) / 100;
    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppTheme.radius),
        side: over ? BorderSide(color: c.outText, width: 1.2) : BorderSide.none,
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 10, 8, 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(i.name, style: t.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
                      Text(
                        '${itemRateText(i)}  ·  $free of ${i.quantity} free',
                        style: t.bodySmall?.copyWith(color: free == 0 ? c.outText : c.muted),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  tooltip: 'One fewer',
                  onPressed: n == 0 ? null : () => _setQty(book, i, n - 1),
                  icon: const Icon(Icons.remove_circle_outline_rounded),
                ),
                SizedBox(
                  width: 58,
                  child: TextField(
                    controller: _pick(i.id).quantity,
                    textAlign: TextAlign.center,
                    keyboardType: TextInputType.number,
                    inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                    onChanged: (v) => _setQty(book, i, int.tryParse(v) ?? 0),
                    decoration: const InputDecoration(hintText: '0', isDense: true),
                  ),
                ),
                IconButton(
                  tooltip: 'One more',
                  onPressed: () => _setQty(book, i, n + 1),
                  icon: const Icon(Icons.add_circle_outline_rounded),
                ),
              ],
            ),
            if (n > 0) ...[
              const SizedBox(height: 8),
              Padding(
                padding: const EdgeInsets.only(right: 6),
                child: Row(
                  children: [
                    Expanded(child: _numberField(_pick(i.id).rate, 'Rate ${_by(i).each}', prefix: money)),
                    const SizedBox(width: 12),
                    Text(Fmt.money(amount), style: moneyStyle(t.titleSmall)),
                  ],
                ),
              ),
            ],
            if (over)
              Padding(
                padding: const EdgeInsets.only(top: 6, right: 6),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        free == 0 ? 'None free on those dates.' : 'Only $free free on those dates.',
                        style: t.bodySmall?.copyWith(color: c.outText, fontWeight: FontWeight.w600),
                      ),
                    ),
                    if (free > 0) TextButton(onPressed: () => _setQty(book, i, free), child: Text('Book $free')),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final bc = context.watch<BookingController>();
    final book = bc.book;
    final t = Theme.of(context).textTheme;
    final c = context.cash;
    final side = context.isPhone ? 16.0 : 24.0;
    final editing = _editing;
    final length = bookingLength(_from, _to, timed: _timed);
    final sums = BookingSums.of(
      _drafts(book),
      length,
      charges: [
        for (final x in _extraList) x.$2,
        if (editing != null) ...[for (final x in editing.charges.where((x) => x.kind != ChargeKind.extra)) x.amount],
      ],
      discount: _num(_discount),
    );
    final money = Fmt.currency.isEmpty ? null : '${Fmt.currency} ';

    Widget section(String title) => Padding(
      padding: const EdgeInsets.only(top: 18, bottom: 10),
      child: Text(title, style: t.titleSmall?.copyWith(color: c.muted)),
    );

    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(editing == null ? 'New booking' : 'Edit booking'),
            Text(editing == null ? bc.name : bookingNumber(editing.id), style: t.labelSmall),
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
            people: book.people,
            autofocus: editing == null,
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
          if (_person == null &&
              _name.text.trim().isNotEmpty &&
              !book.people.any((p) => p.name.toLowerCase() == _name.text.trim().toLowerCase())) ...[
            const SizedBox(height: 14),
            PersonContactFields(email: _email, phone: _phone, onEmailChanged: () {}, onEmailContacts: _contacts),
          ],
          section('When'),
          SegmentedButton<bool>(
            showSelectedIcon: false,
            segments: const [
              ButtonSegment(value: false, label: Text('Whole days'), icon: Icon(Icons.calendar_month_outlined)),
              ButtonSegment(value: true, label: Text('With times'), icon: Icon(Icons.schedule_rounded)),
            ],
            selected: {_timed},
            onSelectionChanged: (s) => setState(() => _setTimed(s.first)),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(child: _box('From', Fmt.dayShort(_from), () => _pickDay(start: true), Icons.event_outlined)),
              if (_timed) ...[
                const SizedBox(width: 8),
                SizedBox(width: 120, child: _box('At', Fmt.time(_from), () => _pickTime(start: true), Icons.schedule_rounded)),
              ],
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(child: _box('To', Fmt.dayShort(_to), () => _pickDay(start: false), Icons.event_available_outlined)),
              if (_timed) ...[
                const SizedBox(width: 8),
                SizedBox(width: 120, child: _box('At', Fmt.time(_to), () => _pickTime(start: false), Icons.schedule_rounded)),
              ],
            ],
          ),
          const SizedBox(height: 6),
          Text(
            _timed && !_to.isAfter(_from) ? 'The end comes after the start.' : 'Charged for ${lengthText(length, timed: _timed)}.',
            style: t.bodySmall?.copyWith(color: _timed && !_to.isAfter(_from) ? c.outText : c.muted),
          ),
          const SizedBox(height: 12),
          RawAutocomplete<String>(
            textEditingController: _place,
            focusNode: _placeFocus,
            optionsBuilder: (v) {
              final q = v.text.trim().toLowerCase();
              if (q.isEmpty) return const [];
              return _places.where((p) => p.toLowerCase().contains(q) && p.toLowerCase() != q).take(6);
            },
            fieldViewBuilder: (context, controller, focus, submit) => TextField(
              controller: controller,
              focusNode: focus,
              textCapitalization: TextCapitalization.sentences,
              decoration: const InputDecoration(
                labelText: 'Place of the event (optional)',
                prefixIcon: Icon(Icons.place_outlined),
                isDense: true,
              ),
            ),
            optionsViewBuilder: (context, select, options) => Align(
              alignment: Alignment.topLeft,
              child: Material(
                elevation: 4,
                borderRadius: BorderRadius.circular(AppTheme.radius),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 240, maxWidth: 420),
                  child: ListView(
                    padding: EdgeInsets.zero,
                    shrinkWrap: true,
                    children: [for (final o in options) ListTile(dense: true, title: Text(o), onTap: () => select(o))],
                  ),
                ),
              ),
            ),
          ),
          section('Things'),
          if (book.items.isEmpty)
            Card(
              margin: EdgeInsets.zero,
              child: ListTile(
                leading: const Icon(Icons.inventory_2_outlined),
                title: const Text('Add the things you hire out first'),
                trailing: const Icon(Icons.add_rounded),
                onTap: () => openBookingItemForm(context),
              ),
            )
          else
            for (final i in book.items) _thing(book, i),
          if (_thingsError != null)
            Padding(
              padding: const EdgeInsets.only(left: 4, bottom: 8),
              child: Text(_thingsError!, style: t.bodySmall?.copyWith(color: Theme.of(context).colorScheme.error)),
            ),
          section('Extra charges'),
          for (final (n, x) in _extras.indexed)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Row(
                children: [
                  Expanded(
                    flex: 3,
                    child: TextField(
                      controller: x.what,
                      textCapitalization: TextCapitalization.sentences,
                      decoration: const InputDecoration(labelText: 'What', hintText: 'Delivery or decoration', isDense: true),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(flex: 2, child: _numberField(x.amount, 'Amount', prefix: money)),
                  IconButton(
                    tooltip: 'Remove this charge',
                    onPressed: () => setState(() => _extras.removeAt(n).dispose()),
                    icon: const Icon(Icons.close_rounded),
                  ),
                ],
              ),
            ),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              onPressed: () => setState(() => _extras.add(_Extra())),
              icon: const Icon(Icons.add_rounded),
              label: const Text('Add a charge'),
            ),
          ),
          const SizedBox(height: 8),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(child: _numberField(_discount, 'Discount', prefix: money, dense: false)),
              const SizedBox(width: 12),
              Expanded(
                child: _numberField(_deposit, 'Security deposit', prefix: money, dense: false, onChanged: () => _depositTyped = true),
              ),
            ],
          ),
          section('Note'),
          TextField(
            controller: _note,
            minLines: 2,
            maxLines: 5,
            maxLength: 1000,
            textCapitalization: TextCapitalization.sentences,
            decoration: const InputDecoration(hintText: 'Anything to remember, or for the customer', counterText: ''),
          ),
          const SizedBox(height: 16),
          Card(
            margin: EdgeInsets.zero,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
              child: Column(
                children: [
                  BookingSum('Things, ${lengthText(length, timed: _timed)}', Fmt.money(sums.thingsAmount)),
                  if (sums.charges > 0) BookingSum('Charges', Fmt.money(sums.chargesAmount)),
                  if (sums.discount > 0) BookingSum('Discount', '-${Fmt.money(sums.discountAmount)}'),
                  BookingSum('Total', Fmt.money(sums.total), strong: true),
                  if (_num(_deposit) >= 0.005)
                    BookingSum('Security deposit, held apart', Fmt.money(_num(_deposit)), color: c.muted),
                ],
              ),
            ),
          ),
        ],
      ),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: EdgeInsets.fromLTRB(side, 8, side, 12 + MediaQuery.viewInsetsOf(context).bottom),
          child: FilledButton.icon(
            style: FilledButton.styleFrom(minimumSize: const Size(0, 52), backgroundColor: bookingColors(context).add),
            onPressed: _saving || !bc.canEdit ? null : _save,
            icon: Icon(editing == null ? newBookingIcon : Icons.check_rounded),
            label: Text(editing == null ? 'Book' : 'Save changes'),
          ),
        ),
      ),
    );
  }
}
