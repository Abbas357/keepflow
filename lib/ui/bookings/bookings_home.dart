import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../core/theme/app_theme.dart';
import '../../core/utils/formatters.dart';
import '../../core/utils/responsive.dart';
import '../../services/ads/ads.dart';
import '../../services/cloud_sync.dart';
import '../../state/booking_controller.dart';
import '../../state/ledger_controller.dart';
import '../../state/settings_controller.dart';
import '../dues/dues_bar.dart';
import '../home/widgets/account_switcher.dart';
import '../navigation/app_menu.dart';
import '../sharing/invite_widgets.dart';
import '../sharing/notifications_page.dart';
import '../widgets/common.dart';
import '../widgets/lazy_rows.dart';
import 'booking_form.dart';
import 'booking_pane.dart';
import 'booking_widgets.dart';
import 'items_page.dart';
import 'receive_form.dart';

// Its reports come in the same download as the type (lib/ui/parts.dart).
export 'booking_reports.dart' show bookingReport;

class BookingsHome extends StatelessWidget {
  const BookingsHome({super.key});

  @override
  Widget build(BuildContext context) {
    final id = context.select<LedgerController, String?>((l) => l.current?.id);
    return ChangeNotifierProvider(
      key: ValueKey(id),
      create: (_) => BookingController(context.read<LedgerController>())..load(),
      child: const _BookingsView(),
    );
  }
}

class _BookingsView extends StatefulWidget {
  const _BookingsView();

  @override
  State<_BookingsView> createState() => _BookingsViewState();
}

class _BookingsViewState extends State<_BookingsView> {
  static const _beside = 900.0;

  String? _selected;
  bool _wide = false;
  DateTime _day = dayOf(DateTime.now());
  DateTime _month = DateTime(DateTime.now().year, DateTime.now().month);

  BookingController get _c => context.read<BookingController>();

  bool _writable() {
    if (_c.canEdit) return true;
    toast(context, 'You can only view this account.');
    return false;
  }

  void _open(BookingState b) {
    if (_wide) {
      setState(() {
        _selected = b.id;
        if (!b.onDay(_day)) {
          _day = dayOf(b.starts);
          _month = DateTime(_day.year, _day.month);
        }
      });
      return;
    }
    openBookingPage(context, b.id);
  }

  Future<void> _new() async {
    if (!_writable()) return;
    if (_c.book.items.isEmpty) {
      await openBookingItemForm(context);
      if (!mounted || _c.book.items.isEmpty) return;
    }
    final saved = await openBookingForm(context, day: _wide && !_day.isBefore(_c.book.today) ? _day : null);
    if (saved != null && mounted) {
      setState(() {
        _selected = saved.id;
        _day = dayOf(saved.startsAt);
        _month = DateTime(_day.year, _day.month);
      });
    }
  }

  void _receive() {
    if (!_writable()) return;
    final chosen = _wide && _selected != null ? _c.booking(_selected!) : null;
    if (openToPay(_c.book).isEmpty) {
      toast(context, 'No booking has money to collect.');
      return;
    }
    openReceiveForm(context, bookingId: chosen != null && chosen.live && (chosen.owing || chosen.depositDue >= 0.005) ? chosen.id : null);
  }

  void _calendar() {
    final c = _c;
    Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => ChangeNotifierProvider.value(value: c, child: const _CalendarPage())),
    );
  }

  void _menu(String v) => switch (v) {
    'items' => openBookingItems(context),
    'calendar' => _calendar(),
    _ => null,
  };

  @override
  Widget build(BuildContext context) {
    final c = context.watch<BookingController>();
    final settings = context.watch<SettingsController>();
    final dark = settings.isDark(context);
    final menuButton = MediaQuery.sizeOf(context).width < Breakpoints.desktop;
    final book = c.book;

    final appBar = AppBar(
      automaticallyImplyLeading: false,
      leading: menuButton ? const MenuButton() : null,
      titleSpacing: menuButton ? 0 : 20,
      title: const AccountTitle(),
      actions: [
        if (context.watch<CloudSync?>()?.signedIn ?? false) const NotificationBell(),
        if (!_wide && book.items.isNotEmpty)
          IconButton(tooltip: 'Calendar', icon: const Icon(Icons.calendar_month_outlined), onPressed: _calendar),
        IconButton(
          tooltip: dark ? 'Light mode' : 'Dark mode',
          icon: Icon(dark ? Icons.light_mode_outlined : Icons.dark_mode_outlined),
          onPressed: () => settings.toggleDark(context),
        ),
        PopupMenuButton<String>(
          tooltip: 'More',
          onSelected: _menu,
          itemBuilder: (_) => [
            const PopupMenuItem(
              value: 'items',
              height: menuRowHeight,
              child: MoreRow(leading: Icon(Icons.inventory_2_outlined), title: Text('Things you hire out')),
            ),
            if (!_wide)
              const PopupMenuItem(
                value: 'calendar',
                height: menuRowHeight,
                child: MoreRow(leading: Icon(Icons.calendar_month_outlined), title: Text('Calendar')),
              ),
          ],
        ),
        const SizedBox(width: 4),
      ],
    );

    final body = c.loading
        ? const Center(child: CircularProgressIndicator())
        : Column(
            children: [
              const InvitationBanner(),
              Expanded(
                child: LayoutBuilder(
                  builder: (context, box) {
                    final wide = box.maxWidth >= _beside;
                    if (wide != _wide) {
                      WidgetsBinding.instance.addPostFrameCallback((_) {
                        if (mounted) setState(() => _wide = wide);
                      });
                    }
                    if (book.items.isEmpty) {
                      return EmptyState(
                        icon: Icons.event_available_outlined,
                        title: 'Hire out by date',
                        message:
                            'Add what you hire out, a hall, chairs, tents or a car, with its rate by the day, the hour or the booking. '
                            'Then book it, take an advance and a deposit, and see what is out and what is owed.',
                        action: c.canEdit
                            ? FilledButton.icon(
                                onPressed: () => openBookingItemForm(context),
                                icon: const Icon(Icons.add_rounded),
                                label: const Text('Add what you hire out'),
                              )
                            : null,
                      );
                    }
                    if (!wide) return _Today(book: book, onOpen: _open, canEdit: c.canEdit, onNew: _new);
                    final onDay = book.onDay(_day);
                    final selected = _selected != null && book.booking(_selected!) != null && onDay.any((b) => b.id == _selected)
                        ? _selected
                        : onDay.firstOrNull?.id;
                    final left = box.maxWidth >= 1340 ? 440.0 : 390.0;
                    return Row(
                      children: [
                        SizedBox(
                          width: left,
                          child: ListView(
                            padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
                            children: [
                              Card(
                                margin: EdgeInsets.zero,
                                child: Padding(
                                  padding: const EdgeInsets.fromLTRB(8, 6, 8, 10),
                                  child: BookingCalendar(
                                    month: _month,
                                    selected: _day,
                                    today: book.today,
                                    marks: book.marks(_month),
                                    clashes: clashDays(book, _month),
                                    onDay: (d) => setState(() {
                                      _day = d;
                                      _selected = null;
                                    }),
                                    onMonth: (m) => setState(() => _month = m),
                                  ),
                                ),
                              ),
                              const SizedBox(height: 12),
                              _TodayCard(book: book),
                              for (final b in book.overbooked.take(3)) ...[
                                const SizedBox(height: 10),
                                _ClashNotice(booking: b, onTap: () => _open(b)),
                              ],
                            ],
                          ),
                        ),
                        VerticalDivider(width: 1, color: Theme.of(context).dividerTheme.color),
                        Expanded(
                          child: Align(
                            alignment: Alignment.topLeft,
                            child: ConstrainedBox(
                              constraints: const BoxConstraints(maxWidth: 780),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  _DayHead(day: _day, count: onDay.length, canEdit: c.canEdit, onNew: _new),
                                  if (onDay.isNotEmpty)
                                    ConstrainedBox(
                                      constraints: BoxConstraints(maxHeight: box.maxHeight * 0.36),
                                      child: ListView(
                                        shrinkWrap: true,
                                        padding: const EdgeInsets.symmetric(horizontal: 16),
                                        children: [
                                          for (final (i, b) in onDay.indexed)
                                            CardRow(
                                              index: i,
                                              count: onDay.length,
                                              divider: Divider(height: 1, indent: 70, color: context.cash.hairline),
                                              child: BookingTile(booking: b, selected: b.id == selected, onTap: () => _open(b)),
                                            ),
                                        ],
                                      ),
                                    ),
                                  const SizedBox(height: 8),
                                  Divider(height: 1, color: Theme.of(context).dividerTheme.color),
                                  Expanded(
                                    child: selected == null
                                        ? EmptyState(
                                            icon: Icons.event_outlined,
                                            title: 'Free',
                                            message: 'Nothing is booked on ${Fmt.dayShort(_day)}.',
                                          )
                                        : BookingPane(
                                            key: ValueKey(selected),
                                            bookingId: selected,
                                            onGone: () => setState(() => _selected = null),
                                          ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ],
                    );
                  },
                ),
              ),
              DuesBar(
                canEdit: c.canEdit,
                collect: (
                  label: 'Receive payment',
                  tip: 'Record money received (Ctrl+I)',
                  icon: collectIcon,
                  color: bookingColors(context).collect,
                  onTap: _receive,
                ),
                add: (
                  label: 'New booking',
                  tip: 'Book something out (Ctrl+N)',
                  icon: newBookingIcon,
                  color: bookingColors(context).add,
                  onTap: _new,
                ),
                labels: const ('This month', 'Received', 'To collect', 'Deposits held'),
                expected: book.valueThisMonth,
                collected: book.receivedThisMonth,
                outstanding: book.toCollect,
                arrears: book.depositsHeld,
                lastColor: Theme.of(context).colorScheme.onSurface,
                footer: const AdBanner(),
              ),
            ],
          );

    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.keyI, control: true): _receive,
        const SingleActivator(LogicalKeyboardKey.keyN, control: true): _new,
      },
      child: Focus(
        autofocus: true,
        child: Scaffold(appBar: appBar, drawer: menuButton ? const AppMenu() : null, body: body),
      ),
    );
  }
}

class _DayHead extends StatelessWidget {
  final DateTime day;
  final int count;
  final bool canEdit;
  final VoidCallback onNew;

  const _DayHead({required this.day, required this.count, required this.canEdit, required this.onNew});

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 14, 12, 10),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(Fmt.day(day), style: t.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
                Text(
                  count == 0 ? 'Nothing booked' : '$count ${count == 1 ? 'booking' : 'bookings'}',
                  style: t.bodySmall?.copyWith(color: context.cash.muted),
                ),
              ],
            ),
          ),
          if (canEdit && !day.isBefore(dayOf(DateTime.now())))
            TextButton.icon(onPressed: onNew, icon: const Icon(Icons.add_rounded), label: const Text('Book this day')),
        ],
      ),
    );
  }
}

class _TodayCard extends StatelessWidget {
  final BookingBook book;

  const _TodayCard({required this.book});

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final c = context.cash;
    final going = book.goingOut.length, back = book.comingBack.length;
    final late = book.comingBack.where((b) => b.late).length;
    final due = book.dueNow.fold(0.0, (s, b) => s + b.balance);

    Widget figure(String value, String label, Color? color) => Expanded(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(value, style: moneyStyle(t.titleLarge, weight: FontWeight.w800, color: color)),
          Text(label, style: t.labelSmall?.copyWith(color: c.muted)),
        ],
      ),
    );

    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Today, ${Fmt.dayShort(book.today)}', style: t.labelLarge?.copyWith(color: c.muted)),
            const SizedBox(height: 10),
            Row(
              children: [
                figure('$going', 'going out', null),
                figure('$back', late > 0 ? 'back, $late late' : 'coming back', late > 0 ? c.outText : null),
                figure(Fmt.compact(due), 'to collect', due >= 0.005 ? c.outText : null),
              ],
            ),
            if (book.depositsHeld >= 0.005) ...[
              const SizedBox(height: 10),
              Text('${Fmt.money(book.depositsHeld)} in deposits held, to give back on return.', style: t.bodySmall),
            ],
          ],
        ),
      ),
    );
  }
}

class _ClashNotice extends StatelessWidget {
  final BookingState booking;
  final VoidCallback onTap;

  const _ClashNotice({required this.booking, required this.onTap});

  @override
  Widget build(BuildContext context) => InkWell(
    onTap: onTap,
    borderRadius: BorderRadius.circular(AppTheme.radius),
    child: BookingNotice(
      'Overbooked by ${booking.overBy}: ${booking.overWhat} for ${booking.name}, ${booking.when}.',
      color: context.cash.outText,
    ),
  );
}

/// On a phone: today, then what is out and what is coming.
class _Today extends StatelessWidget {
  final BookingBook book;
  final ValueChanged<BookingState> onOpen;
  final bool canEdit;
  final VoidCallback onNew;

  const _Today({required this.book, required this.onOpen, required this.canEdit, required this.onNew});

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final c = context.cash;
    final side = context.isPhone ? 12.0 : 16.0;
    final shown = <String>{};
    List<BookingState> fresh(Iterable<BookingState> list) => [for (final b in list) if (shown.add(b.id)) b];
    final today = book.today;
    final going = fresh(book.goingOut);
    final back = fresh(book.comingBack);
    final collect = fresh(book.dueNow);
    final out = fresh(book.bookings.where((b) => b.status == BookingStatus.out));
    final coming = fresh(book.upcoming);

    String goingText(BookingState b) =>
        dayOf(b.starts) == today ? 'Goes out today${b.timed ? ' at ${Fmt.time(b.starts)}' : ''}' : 'Was to go out ${dayMonth(b.starts)}';
    String backText(BookingState b) => b.late ? 'Was due back ${dayMonth(b.ends)}' : 'Due back today${b.timed ? ' at ${Fmt.time(b.ends)}' : ''}';

    Widget group(String title, List<BookingState> list, {String Function(BookingState)? under}) {
      if (list.isEmpty) return const SizedBox.shrink();
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 18, 4, 8),
            child: Text('$title  ${list.length}', style: t.titleSmall?.copyWith(color: c.muted)),
          ),
          for (final (i, b) in list.indexed)
            CardRow(
              index: i,
              count: list.length,
              divider: Divider(height: 1, indent: 70, color: c.hairline),
              child: BookingTile(booking: b, under: under?.call(b), onTap: () => onOpen(b)),
            ),
        ],
      );
    }

    final nothing = going.isEmpty && back.isEmpty && collect.isEmpty && out.isEmpty && coming.isEmpty;
    return ListView(
      padding: EdgeInsets.fromLTRB(side, 14, side, 16).clearOfSystemBars(context),
      children: [
        _TodayCard(book: book),
        for (final b in book.overbooked.take(3)) ...[
          const SizedBox(height: 10),
          _ClashNotice(booking: b, onTap: () => onOpen(b)),
        ],
        group('Going out', going, under: goingText),
        group('Coming back', back, under: backText),
        group('To collect', collect),
        group('Out now', out, under: (b) => 'Due back ${b.timed ? '${dayMonth(b.ends)} ${Fmt.time(b.ends)}' : dayMonth(b.ends)}'),
        group('Coming up', coming),
        if (nothing)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 32),
            child: Column(
              children: [
                Text('Nothing booked ahead.', style: t.bodyMedium?.copyWith(color: c.muted), textAlign: TextAlign.center),
                if (canEdit) ...[
                  const SizedBox(height: 12),
                  FilledButton.icon(onPressed: onNew, icon: const Icon(newBookingIcon), label: const Text('New booking')),
                ],
              ],
            ),
          ),
      ],
    );
  }
}

/// On a phone: the month, and the bookings of the chosen day under it.
class _CalendarPage extends StatefulWidget {
  const _CalendarPage();

  @override
  State<_CalendarPage> createState() => _CalendarPageState();
}

class _CalendarPageState extends State<_CalendarPage> {
  DateTime _day = dayOf(DateTime.now());
  DateTime _month = DateTime(DateTime.now().year, DateTime.now().month);

  Future<void> _new() async {
    final saved = await openBookingForm(context, day: _day.isBefore(dayOf(DateTime.now())) ? null : _day);
    if (saved != null && mounted) setState(() => _day = dayOf(saved.startsAt));
  }

  @override
  Widget build(BuildContext context) {
    final c = context.watch<BookingController>();
    final book = c.book;
    final t = Theme.of(context).textTheme;
    final cash = context.cash;
    final onDay = book.onDay(_day);
    return Scaffold(
      appBar: AppBar(title: const Text('Calendar')),
      floatingActionButton: c.canEdit && !_day.isBefore(book.today)
          ? FloatingActionButton.extended(
              onPressed: _new,
              backgroundColor: bookingColors(context).add,
              foregroundColor: Colors.white,
              icon: const Icon(newBookingIcon),
              label: const Text('Book this day'),
            )
          : null,
      body: ListView(
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 96).clearOfSystemBars(context),
        children: [
          Card(
            margin: EdgeInsets.zero,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(4, 4, 4, 8),
              child: BookingCalendar(
                month: _month,
                selected: _day,
                today: book.today,
                marks: book.marks(_month),
                clashes: clashDays(book, _month),
                onDay: (d) => setState(() => _day = d),
                onMonth: (m) => setState(() => _month = m),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 18, 4, 8),
            child: Text(Fmt.day(_day), style: t.titleSmall?.copyWith(color: cash.muted)),
          ),
          if (onDay.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 24),
              child: Text('Nothing booked on this day.', style: t.bodyMedium?.copyWith(color: cash.muted), textAlign: TextAlign.center),
            )
          else
            for (final (i, b) in onDay.indexed)
              CardRow(
                index: i,
                count: onDay.length,
                divider: Divider(height: 1, indent: 70, color: cash.hairline),
                child: BookingTile(booking: b, onTap: () => openBookingPage(context, b.id)),
              ),
        ],
      ),
    );
  }
}
