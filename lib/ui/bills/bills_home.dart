import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../core/theme/app_theme.dart';
import '../../core/utils/formatters.dart';
import '../../core/utils/responsive.dart';
import '../../data/models/models.dart';
import '../../services/ads/ads.dart';
import '../../services/cloud_sync.dart';
import '../../state/bills_controller.dart';
import '../../state/ledger_controller.dart';
import '../../state/settings_controller.dart';
import '../debt/debt_widgets.dart' show DebtButton;
import '../home/widgets/account_switcher.dart';
import '../navigation/app_menu.dart';
import '../reports/charts.dart' show RankBar;
import '../sharing/invite_widgets.dart';
import '../sharing/notifications_page.dart';
import '../widgets/common.dart';
import 'bill_form.dart';
import 'bill_pane.dart';
import 'bills_widgets.dart';
import 'month_view.dart';
import 'pay_form.dart';

// Its reports come in the same download as the type (lib/ui/parts.dart).
export 'bills_reports.dart' show billsReport;

class BillsHome extends StatelessWidget {
  const BillsHome({super.key});

  @override
  Widget build(BuildContext context) {
    final id = context.select<LedgerController, String?>((l) => l.current?.id);
    return ChangeNotifierProvider(
      key: ValueKey(id),
      create: (_) => BillsController(context.read<LedgerController>())..load(),
      child: const _BillsView(),
    );
  }
}

class _BillsView extends StatefulWidget {
  const _BillsView();

  @override
  State<_BillsView> createState() => _BillsViewState();
}

class _BillsViewState extends State<_BillsView> {
  static const _beside = 900.0;

  String? _selected;
  bool _wide = false;
  DateTime _month = DateTime.now();
  DateTime? _day;

  BillsController get _bills => context.read<BillsController>();

  void _open(BillState s) {
    if (_wide) {
      setState(() => _selected = s.bill.id);
      return;
    }
    final bills = _bills;
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => ChangeNotifierProvider.value(
          value: bills,
          child: BillPage(billId: s.bill.id),
        ),
      ),
    );
  }

  void _add() {
    if (!_bills.canEdit) {
      toast(context, 'You can only view this account.');
      return;
    }
    openBillForm(context);
  }

  void _pay() {
    final bills = _bills;
    if (!bills.canEdit) {
      toast(context, 'You can only view this account.');
      return;
    }
    if (bills.book.bills.isEmpty) {
      openBillForm(context);
      return;
    }
    if (bills.book.payable.isEmpty) {
      toast(context, 'Nothing is due right now.');
      return;
    }
    final chosen = _wide && _selected != null ? bills.bill(_selected!) : null;
    openPayForm(context, bill: chosen != null && chosen.payable ? chosen : null);
  }

  void _openMonth() {
    final bills = _bills;
    final week = context.read<SettingsController>().weekStart;
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => ChangeNotifierProvider.value(
          value: bills,
          child: _MonthPage(weekStart: week),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final bills = context.watch<BillsController>();
    final settings = context.watch<SettingsController>();
    final dark = settings.isDark(context);
    final menuButton = MediaQuery.sizeOf(context).width < Breakpoints.desktop;
    final book = bills.book;

    final appBar = AppBar(
      automaticallyImplyLeading: false,
      leading: menuButton ? const MenuButton() : null,
      titleSpacing: menuButton ? 0 : 20,
      title: const AccountTitle(),
      actions: [
        if (context.watch<CloudSync?>()?.signedIn ?? false) const NotificationBell(),
        if (!_wide && book.bills.isNotEmpty)
          IconButton(tooltip: 'Month view', icon: const Icon(Icons.calendar_month_outlined), onPressed: _openMonth),
        IconButton(
          tooltip: dark ? 'Light mode' : 'Dark mode',
          icon: Icon(dark ? Icons.light_mode_outlined : Icons.dark_mode_outlined),
          onPressed: () => settings.toggleDark(context),
        ),
        if (bills.canEdit) IconButton(tooltip: 'New bill', icon: const Icon(Icons.add_rounded), onPressed: _add),
        const SizedBox(width: 4),
      ],
    );

    final body = bills.loading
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
                    if (book.bills.isEmpty) {
                      return EmptyState(
                        icon: Icons.receipt_long_outlined,
                        title: 'Never miss a bill',
                        message:
                            'Add your bills and subscriptions with the day each is due. You are reminded before '
                            'each one, see what they all cost, and can keep every payment in your cash book too.',
                        action: bills.canEdit
                            ? FilledButton.icon(
                                onPressed: _add,
                                icon: const Icon(addBillIcon),
                                label: const Text('Add a bill'),
                              )
                            : null,
                      );
                    }
                    if (!wide) {
                      return _BillList(
                        book: book,
                        onOpen: _open,
                        header: _CostCard(book: book),
                      );
                    }
                    final chosen = (_selected == null ? null : book.bill(_selected!)) ?? book.bills.first;
                    final pane = box.maxWidth >= 1340 ? 520.0 : 460.0;
                    final left = box.maxWidth - pane - 1;
                    final month = Card(
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(8, 8, 8, 14),
                        child: MonthView(
                          book: book,
                          month: _month,
                          selected: _day,
                          weekStart: settings.weekStart,
                          onDay: (d) => setState(() => _day = d),
                          onMonth: (m) => setState(() {
                            _month = m;
                            _day = null;
                          }),
                        ),
                      ),
                    );
                    final cost = _CostCard(book: book, categories: true);
                    return Row(
                      children: [
                        Expanded(
                          child: _BillList(
                            book: book,
                            onOpen: _open,
                            selected: chosen.bill.id,
                            day: _day,
                            onClearDay: () => setState(() => _day = null),
                            header: left >= 720
                                ? Row(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Expanded(flex: 11, child: month),
                                      const SizedBox(width: 12),
                                      Expanded(flex: 9, child: cost),
                                    ],
                                  )
                                : Column(children: [month, const SizedBox(height: 12), cost]),
                          ),
                        ),
                        VerticalDivider(width: 1, color: Theme.of(context).dividerTheme.color),
                        SizedBox(
                          width: pane,
                          child: BillPane(
                            key: ValueKey(chosen.bill.id),
                            billId: chosen.bill.id,
                            onGone: () => setState(() => _selected = null),
                          ),
                        ),
                      ],
                    );
                  },
                ),
              ),
              _BillsBar(book: book, canEdit: bills.canEdit, onAdd: _add, onPay: _pay, footer: const AdBanner()),
            ],
          );

    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.keyI, control: true): _add,
        const SingleActivator(LogicalKeyboardKey.keyO, control: true): _pay,
      },
      child: Focus(
        autofocus: true,
        child: Scaffold(appBar: appBar, drawer: menuButton ? const AppMenu() : null, body: body),
      ),
    );
  }
}

class _BillList extends StatelessWidget {
  final BillsBook book;
  final ValueChanged<BillState> onOpen;
  final String? selected;
  final DateTime? day;
  final VoidCallback? onClearDay;
  final Widget header;

  const _BillList({
    required this.book,
    required this.onOpen,
    required this.header,
    this.selected,
    this.day,
    this.onClearDay,
  });

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final c = context.cash;
    final side = context.isPhone ? 12.0 : 20.0;
    final d = day;
    final onDay = d == null ? null : {for (final m in book.marks(d, d)) m.$1.bill.id};
    final shown = onDay == null ? book.bills : book.bills.where((b) => onDay.contains(b.bill.id)).toList();
    final running = shown.where((b) => b.bill.active).toList();
    final paused = shown.where((b) => b.bill.paused && !b.bill.ended).toList();
    final ended = shown.where((b) => b.bill.ended).toList();

    Widget group(String? title, List<BillState> list) => Padding(
      padding: const EdgeInsets.only(top: 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (title != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
              child: Text(title, style: t.titleSmall?.copyWith(color: c.muted)),
            ),
          Card(
            margin: EdgeInsets.zero,
            clipBehavior: Clip.antiAlias,
            child: Column(
              children: [
                for (final (i, b) in list.indexed) ...[
                  if (i > 0) Divider(height: 1, indent: 66, color: c.hairline),
                  _BillTile(bill: b, selected: b.bill.id == selected, onTap: () => onOpen(b)),
                ],
              ],
            ),
          ),
        ],
      ),
    );

    return ListView(
      padding: EdgeInsets.fromLTRB(side, 14, side, 16).clearOfSystemBars(context),
      children: [
        header,
        if (d != null)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Row(
              children: [
                Expanded(child: Text('Falling on ${Fmt.day(d)}', style: t.titleSmall)),
                TextButton.icon(
                  onPressed: onClearDay,
                  icon: const Icon(Icons.close_rounded, size: 18),
                  label: const Text('All bills'),
                ),
              ],
            ),
          ),
        if (running.isNotEmpty) group(null, running),
        if (paused.isNotEmpty) group('Paused', paused),
        if (ended.isNotEmpty) group('Ended', ended),
      ],
    );
  }
}

class _BillTile extends StatelessWidget {
  final BillState bill;
  final bool selected;
  final VoidCallback onTap;

  const _BillTile({required this.bill, required this.selected, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final c = context.cash;
    final scheme = Theme.of(context).colorScheme;
    final s = bill;
    final due = s.nextDue;
    final when = switch (s.status) {
      BillStatus.overdue || BillStatus.dueToday => '',
      BillStatus.due => Fmt.dayShort(due!),
      BillStatus.paid => due == null ? 'Done' : 'next ${Fmt.dayShort(due)}',
      BillStatus.paused || BillStatus.ended => everyShort(s.bill),
    };
    final late = s.overdueDays.length;
    return Material(
      color: selected ? scheme.primary.withValues(alpha: 0.08) : Colors.transparent,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
          child: Row(
            children: [
              BillBadge(s.bill),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      s.bill.name,
                      style: t.bodyLarge?.copyWith(fontWeight: FontWeight.w600),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: 4),
                    Row(
                      children: [
                        ConstrainedBox(constraints: const BoxConstraints(maxWidth: 180), child: BillStatusPill(s)),
                        const SizedBox(width: 8),
                        Flexible(
                          child: Text(
                            late > 1 ? '$late unpaid' : when,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: t.bodySmall?.copyWith(
                              color: late > 1 ? c.outText : c.muted,
                              fontWeight: late > 1 ? FontWeight.w600 : null,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 10),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text(
                    s.bill.varies && s.expected < 0.005 ? 'Varies' : Fmt.money(s.expected),
                    style: moneyStyle(t.titleMedium, color: s.bill.active ? null : c.muted),
                  ),
                  Text(
                    s.bill.varies ? '${everyShort(s.bill)}, varies' : everyShort(s.bill),
                    style: t.labelSmall?.copyWith(color: c.muted),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _CostCard extends StatelessWidget {
  final BillsBook book;
  final bool categories;

  const _CostCard({required this.book, this.categories = false});

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final c = context.cash;
    final running = book.current.where((b) => b.bill.every != BillEvery.once).length;
    final paused = book.paused.length;
    final split = book.perMonthByCategory;
    final top = split.isEmpty ? 0.0 : split.first.$2;
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Your bills cost', style: t.labelLarge?.copyWith(color: c.muted)),
            const SizedBox(height: 6),
            Wrap(
              crossAxisAlignment: WrapCrossAlignment.end,
              spacing: 6,
              children: [
                Text(Fmt.money(book.perMonth), style: moneyStyle(t.headlineSmall, weight: FontWeight.w800)),
                Padding(
                  padding: const EdgeInsets.only(bottom: 3),
                  child: Text('a month', style: t.bodyMedium?.copyWith(color: c.muted)),
                ),
              ],
            ),
            const SizedBox(height: 2),
            Text(
              [
                '${Fmt.money(book.perYear)} a year',
                '$running repeating',
                if (paused > 0) '$paused paused',
              ].join('  ·  '),
              style: t.bodySmall,
            ),
            if (categories && split.isNotEmpty) ...[
              const SizedBox(height: 12),
              for (final (code, amount) in split.take(5))
                RankBar(
                  label: code.isEmpty ? 'No category' : billCategory(code).$2,
                  value: amount,
                  max: top,
                  trailing: Fmt.money(amount),
                  color: tint(context, billCategory(code).$3),
                ),
            ],
          ],
        ),
      ),
    );
  }
}

class _MonthPage extends StatefulWidget {
  final int weekStart;

  const _MonthPage({required this.weekStart});

  @override
  State<_MonthPage> createState() => _MonthPageState();
}

class _MonthPageState extends State<_MonthPage> {
  DateTime _month = DateTime.now();
  DateTime? _day;

  @override
  Widget build(BuildContext context) {
    final bills = context.watch<BillsController>();
    final book = bills.book;
    final t = Theme.of(context).textTheme;
    final c = context.cash;
    final first = DateTime(_month.year, _month.month);
    final from = _day ?? first;
    final to = _day ?? DateTime(_month.year, _month.month + 1, 0);
    final marks = book.marks(from, to);
    return Scaffold(
      appBar: AppBar(title: const Text('Month view')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 24).clearOfSystemBars(context),
        children: [
          Card(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(6, 6, 6, 14),
              child: MonthView(
                book: book,
                month: _month,
                selected: _day,
                weekStart: widget.weekStart,
                onDay: (d) => setState(() => _day = d),
                onMonth: (m) => setState(() {
                  _month = m;
                  _day = null;
                }),
              ),
            ),
          ),
          const SizedBox(height: 8),
          if (marks.isNotEmpty)
            Card(
              clipBehavior: Clip.antiAlias,
              child: Column(
                children: [
                  for (final (i, (s, day, mark, amount)) in marks.indexed) ...[
                    if (i > 0) Divider(height: 1, indent: 66, color: c.hairline),
                    ListTile(
                      leading: BillBadge(s.bill, size: 36),
                      title: Text(s.bill.name, maxLines: 1, overflow: TextOverflow.ellipsis),
                      subtitle: Text(
                        '${Fmt.day(day)}  ·  ${switch (mark) {
                          DayMark.paid => 'Paid',
                          DayMark.skipped => 'Skipped',
                          DayMark.overdue => 'Late',
                          DayMark.due => 'To pay',
                        }}',
                      ),
                      trailing: Text(
                        mark == DayMark.skipped ? '' : Fmt.money(amount),
                        style: moneyStyle(t.titleSmall, color: dayMarkColor(context, mark)),
                      ),
                      onTap: () => Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => ChangeNotifierProvider.value(
                            value: bills,
                            child: BillPage(billId: s.bill.id),
                          ),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
        ],
      ),
    );
  }
}

class _BillsBar extends StatelessWidget {
  final BillsBook book;
  final bool canEdit;
  final VoidCallback onAdd;
  final VoidCallback onPay;
  final Widget? footer;

  const _BillsBar({required this.book, required this.canEdit, required this.onAdd, required this.onPay, this.footer});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final c = context.cash;
    final colors = billColors(context);
    final side = context.isPhone ? 12.0 : 20.0;
    final overdue = book.overdue;

    return Material(
      color: scheme.surface,
      child: Container(
        decoration: BoxDecoration(
          border: Border(top: BorderSide(color: c.hairline)),
        ),
        child: SafeArea(
          top: false,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              MaxWidth(
                maxWidth: 940,
                child: Padding(
                  padding: EdgeInsets.fromLTRB(side, 12, side, 10),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (canEdit)
                        Row(
                          children: [
                            Expanded(
                              child: Tooltip(
                                message: 'Add a bill or subscription (Ctrl+I)',
                                waitDuration: const Duration(milliseconds: 600),
                                child: DebtButton(
                                  label: 'Add bill',
                                  icon: addBillIcon,
                                  color: colors.add,
                                  onTap: onAdd,
                                ),
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Tooltip(
                                message: 'Record a bill as paid (Ctrl+O)',
                                waitDuration: const Duration(milliseconds: 600),
                                child: DebtButton(
                                  label: 'Mark paid',
                                  icon: markPaidIcon,
                                  color: colors.pay,
                                  onTap: onPay,
                                ),
                              ),
                            ),
                          ],
                        )
                      else
                        Container(
                          height: 48,
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            color: scheme.surfaceContainerHighest,
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(Icons.visibility_outlined, size: 18, color: c.muted),
                              const SizedBox(width: 8),
                              Text('View only: shared with you', style: TextStyle(color: c.muted)),
                            ],
                          ),
                        ),
                      const SizedBox(height: 10),
                      IntrinsicHeight(
                        child: Row(
                          children: [
                            _Total('Overdue', Fmt.money(overdue), overdue >= 0.005 ? c.outText : scheme.onSurface),
                            VerticalDivider(width: 1, color: c.hairline),
                            _Total('Due this month', Fmt.money(book.dueThisMonth), scheme.onSurface),
                            VerticalDivider(width: 1, color: c.hairline),
                            _Total('Paid this month', Fmt.money(book.paidThisMonth), c.inText),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              ?footer,
            ],
          ),
        ),
      ),
    );
  }
}

class _Total extends StatelessWidget {
  final String label;
  final String value;
  final Color color;

  const _Total(this.label, this.value, this.color);

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return Expanded(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
        child: Column(
          children: [
            Text(label, style: t.labelSmall, maxLines: 1, overflow: TextOverflow.ellipsis),
            const SizedBox(height: 4),
            FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(value, style: moneyStyle(t.titleMedium, color: color)),
            ),
          ],
        ),
      ),
    );
  }
}
