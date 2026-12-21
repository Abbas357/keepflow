import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../core/theme/app_theme.dart';
import '../../core/utils/formatters.dart';
import '../../core/utils/responsive.dart';
import '../../services/ads/ads.dart';
import '../../services/cloud_sync.dart';
import '../../state/ledger_controller.dart';
import '../../state/settings_controller.dart';
import '../../state/staff_controller.dart';
import '../dues/dues_bar.dart';
import '../home/widgets/account_switcher.dart';
import '../navigation/app_menu.dart';
import '../sharing/invite_widgets.dart';
import '../sharing/notifications_page.dart';
import '../widgets/common.dart';
import '../widgets/lazy_rows.dart';
import 'employee_form.dart';
import 'employee_pane.dart';
import 'staff_forms.dart';
import 'staff_widgets.dart';

// Its reports come in the same download as the type (lib/ui/parts.dart).
export 'staff_reports.dart' show staffReport;

class StaffHome extends StatelessWidget {
  const StaffHome({super.key});

  @override
  Widget build(BuildContext context) {
    final id = context.select<LedgerController, String?>((l) => l.current?.id);
    return ChangeNotifierProvider(
      key: ValueKey(id),
      create: (_) => StaffController(context.read<LedgerController>())..load(),
      child: const _StaffView(),
    );
  }
}

class _StaffView extends StatefulWidget {
  const _StaffView();

  @override
  State<_StaffView> createState() => _StaffViewState();
}

class _StaffViewState extends State<_StaffView> {
  static const _beside = 900.0;

  String? _selected;
  DateTime? _month;
  StaffShow _show = StaffShow.all;
  final _search = TextEditingController();
  bool _wide = false;

  StaffController get _staff => context.read<StaffController>();

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  DateTime _monthOf(StaffBook book) {
    final m = _month;
    return m != null && book.monthRange.contains(m) ? m : book.payMonth;
  }

  void _open(StaffState s) {
    if (_wide) {
      setState(() => _selected = s.id);
      return;
    }
    final staff = _staff;
    final month = _monthOf(staff.book);
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => ChangeNotifierProvider.value(
          value: staff,
          child: EmployeePage(memberId: s.id, month: month),
        ),
      ),
    );
  }

  bool _writable() {
    if (_staff.canEdit) return true;
    toast(context, 'You can only view this account.');
    return false;
  }

  Future<void> _add() async {
    if (!_writable()) return;
    final added = await openEmployeeForm(context);
    if (added != null && mounted) setState(() => _selected = added.id);
  }

  String? get _chosen => _wide && _selected != null && _staff.member(_selected!) != null ? _selected : null;

  void _pay() {
    if (!_writable()) return;
    if (_staff.book.members.isEmpty) {
      _add();
      return;
    }
    openPaySalary(context, memberId: _chosen, month: _monthOf(_staff.book));
  }

  void _advance() {
    if (!_writable()) return;
    if (_staff.book.members.isEmpty) {
      _add();
      return;
    }
    openAdvance(context, memberId: _chosen, month: _monthOf(_staff.book));
  }

  @override
  Widget build(BuildContext context) {
    final staff = context.watch<StaffController>();
    final settings = context.watch<SettingsController>();
    final dark = settings.isDark(context);
    final menuButton = MediaQuery.sizeOf(context).width < Breakpoints.desktop;
    final book = staff.book;
    final month = _monthOf(book);
    final totals = book.totals(month);
    final colors = staffColors(context);

    final appBar = AppBar(
      automaticallyImplyLeading: false,
      leading: menuButton ? const MenuButton() : null,
      titleSpacing: menuButton ? 0 : 20,
      title: const AccountTitle(),
      actions: [
        if (context.watch<CloudSync?>()?.signedIn ?? false) const NotificationBell(),
        IconButton(
          tooltip: dark ? 'Light mode' : 'Dark mode',
          icon: Icon(dark ? Icons.light_mode_outlined : Icons.dark_mode_outlined),
          onPressed: () => settings.toggleDark(context),
        ),
        if (staff.canEdit) ...[
          IconButton(
            tooltip: 'Pay day: ${payDayText(book.settings.payDay)}',
            icon: const Icon(Icons.event_repeat_outlined),
            onPressed: () => openPayDay(context),
          ),
          IconButton(tooltip: 'Add employee (Ctrl+M)', icon: const Icon(addStaffIcon), onPressed: _add),
        ],
        const SizedBox(width: 4),
      ],
    );

    final body = staff.loading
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
                    if (book.members.isEmpty) {
                      return EmptyState(
                        icon: Icons.badge_outlined,
                        title: 'Salaries without the sums',
                        message:
                            'Add the people who work for you, on a monthly salary or a daily wage. Give advances, add '
                            'bonuses, deductions and days absent, and see what each is owed on pay day. Pay one by one '
                            'or everyone at once, and give a salary slip.',
                        action: staff.canEdit
                            ? FilledButton.icon(onPressed: _add, icon: const Icon(addStaffIcon), label: const Text('Add an employee'))
                            : null,
                      );
                    }
                    final shown = book.list(month, show: _show, query: _search.text);
                    final selected = wide
                        ? (_selected != null && book.member(_selected!) != null ? _selected : shown.firstOrNull?.id)
                        : null;
                    final list = _StaffList(
                      book: book,
                      month: month,
                      onMonth: (m) => setState(() => _month = m),
                      show: _show,
                      onShow: (s) => setState(() => _show = s),
                      search: _search,
                      onSearch: () => setState(() {}),
                      shown: shown,
                      onOpen: _open,
                      selected: selected,
                      onPayAll: staff.canEdit ? () => openPayAll(context, month) : null,
                      onAdd: staff.canEdit ? _add : null,
                    );
                    if (!wide) return list;
                    final divider = VerticalDivider(width: 1, color: Theme.of(context).dividerTheme.color);
                    return Row(
                      children: [
                        SizedBox(width: box.maxWidth >= 1300 ? 440 : 400, child: ClipRect(child: list)),
                        divider,
                        Expanded(
                          child: Align(
                            alignment: Alignment.topLeft,
                            child: ConstrainedBox(
                              constraints: const BoxConstraints(maxWidth: 760),
                              child: selected == null
                                  ? const EmptyState(
                                      icon: Icons.person_search_outlined,
                                      title: 'No employee chosen',
                                      message: 'Choose an employee on the list to see their month and history.',
                                    )
                                  : EmployeePane(
                                      key: ValueKey(selected),
                                      memberId: selected,
                                      month: month,
                                      onMonth: (m) => setState(() => _month = m),
                                      onGone: () => setState(() => _selected = null),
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
                canEdit: staff.canEdit,
                collect: (
                  label: 'Pay salary',
                  tip: 'Record a salary paid (Ctrl+O)',
                  icon: paySalaryIcon,
                  color: colors.pay,
                  onTap: _pay,
                ),
                add: (
                  label: 'Give advance',
                  tip: 'Money given now, taken off pay later (Ctrl+G)',
                  icon: advanceIcon,
                  color: colors.advance,
                  onTap: _advance,
                ),
                expected: totals.payable,
                collected: totals.paid,
                outstanding: totals.left,
                arrears: totals.advances,
                labels: ('Payable', 'Paid', 'To pay', 'Advances out'),
                footer: const AdBanner(),
              ),
            ],
          );

    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.keyO, control: true): _pay,
        const SingleActivator(LogicalKeyboardKey.keyG, control: true): _advance,
        const SingleActivator(LogicalKeyboardKey.keyM, control: true): _add,
      },
      child: Focus(
        autofocus: true,
        child: Scaffold(appBar: appBar, drawer: menuButton ? const AppMenu() : null, body: body),
      ),
    );
  }
}

class _StaffList extends StatelessWidget {
  final StaffBook book;
  final DateTime month;
  final ValueChanged<DateTime> onMonth;
  final StaffShow show;
  final ValueChanged<StaffShow> onShow;
  final TextEditingController search;
  final VoidCallback onSearch;
  final List<StaffState> shown;
  final ValueChanged<StaffState> onOpen;
  final String? selected;
  final VoidCallback? onPayAll;
  final VoidCallback? onAdd;

  const _StaffList({
    required this.book,
    required this.month,
    required this.onMonth,
    required this.show,
    required this.onShow,
    required this.search,
    required this.onSearch,
    required this.shown,
    required this.onOpen,
    required this.selected,
    required this.onPayAll,
    required this.onAdd,
  });

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final c = context.cash;
    final side = context.isPhone ? 12.0 : 16.0;
    final listed = book.list(month);
    final counts = StaffBook.counts(listed, month);
    final left = book.list(month, show: StaffShow.left).length;
    final filters = [
      (StaffShow.all, 'All ${listed.length}'),
      for (final (s, n, label) in [
        (StaffShow.notPaid, (counts[DueStatus.notPaid] ?? 0) + (counts[DueStatus.overdue] ?? 0), 'Not paid'),
        (StaffShow.partPaid, counts[DueStatus.partPaid] ?? 0, 'Part paid'),
        (StaffShow.paid, counts[DueStatus.paid] ?? 0, 'Paid'),
      ])
        if (n > 0 || show == s) (s, '$label $n'),
      if (left > 0 || show == StaffShow.left) (StaffShow.left, 'Left $left'),
    ];

    return LazyList(
      padding: EdgeInsets.fromLTRB(side, 6, side, 16).clearOfSystemBars(context),
      head: [
        MonthBar(month: month, months: book.monthRange, onChanged: onMonth),
        _MonthCard(book: book, month: month, onPayAll: onPayAll),
        const SizedBox(height: 12),
        if (book.members.length > 3) ...[
          TextField(
            controller: search,
            onChanged: (_) => onSearch(),
            textInputAction: TextInputAction.search,
            decoration: InputDecoration(
              hintText: 'Search by name, role or phone',
              prefixIcon: const Icon(Icons.search_rounded),
              isDense: true,
              suffixIcon: search.text.isEmpty
                  ? null
                  : IconButton(
                      tooltip: 'Clear',
                      icon: const Icon(Icons.close_rounded),
                      onPressed: () {
                        search.clear();
                        onSearch();
                      },
                    ),
            ),
          ),
          const SizedBox(height: 10),
        ],
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          clipBehavior: Clip.none,
          child: Row(
            children: [
              for (final (i, (s, label)) in filters.indexed) ...[
                if (i > 0) const SizedBox(width: 8),
                ChoiceChip(label: Text(label), selected: show == s, showCheckmark: false, onSelected: (_) => onShow(s)),
              ],
            ],
          ),
        ),
        const SizedBox(height: 12),
        if (shown.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 24),
            child: Text('No employees here.', style: t.bodyMedium?.copyWith(color: c.muted), textAlign: TextAlign.center),
          ),
      ],
      count: shown.length,
      row: (context, i) {
        final s = shown[i];
        return CardRow(
          index: i,
          count: shown.length,
          divider: Divider(height: 1, indent: 66, color: c.hairline),
          child: _StaffTile(staff: s, month: month, selected: s.id == selected, onTap: () => onOpen(s)),
        );
      },
      tail: [
        if (onAdd != null)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: TextButton.icon(
              style: TextButton.styleFrom(minimumSize: const Size.fromHeight(44)),
              onPressed: onAdd,
              icon: const Icon(addStaffIcon, size: 18),
              label: const Text('Add employee'),
            ),
          ),
      ],
    );
  }
}

class _MonthCard extends StatelessWidget {
  final StaffBook book;
  final DateTime month;
  final VoidCallback? onPayAll;

  const _MonthCard({required this.book, required this.month, required this.onPayAll});

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final c = context.cash;
    final totals = book.totals(month);
    final settled = totals.payable - totals.left;
    final share = totals.payable < 0.005 ? 0.0 : (settled / totals.payable).clamp(0.0, 1.0);
    final paying = [
      for (final s in book.list(month))
        if (s.at(month) != null && !s.after(month) && (s.payableIn(month) >= 0.005 || s.paidIn(month) >= 0.005)) s,
    ];
    final paid = paying.where((s) => s.balanceIn(month) < 0.005 && s.paidIn(month) >= 0.005).length;
    final owed = book.toPay(month);
    final payDay = book.settings.payDayOf(month);
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Pay day ${Fmt.dayShort(payDay)}', style: t.labelLarge?.copyWith(color: c.muted)),
            const SizedBox(height: 6),
            Wrap(
              crossAxisAlignment: WrapCrossAlignment.end,
              spacing: 6,
              children: [
                Text(Fmt.money(settled), style: moneyStyle(t.headlineSmall, weight: FontWeight.w800, color: c.inText)),
                Padding(
                  padding: const EdgeInsets.only(bottom: 3),
                  child: Text('of ${Fmt.money(totals.payable)} paid', style: t.bodyMedium?.copyWith(color: c.muted)),
                ),
              ],
            ),
            const SizedBox(height: 10),
            ClipRRect(
              borderRadius: BorderRadius.circular(6),
              child: LinearProgressIndicator(value: share, minHeight: 10, color: c.inText, backgroundColor: c.hairline),
            ),
            const SizedBox(height: 8),
            Text(
              paying.isEmpty
                  ? 'Nothing to pay for ${Fmt.month(month)} yet.'
                  : '$paid of ${paying.length} ${paying.length == 1 ? 'employee is' : 'employees are'} paid for ${Fmt.month(month)}.',
              style: t.bodySmall,
            ),
            if (onPayAll != null && owed.length > 1) ...[
              const SizedBox(height: 10),
              OutlinedButton.icon(
                style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(42)),
                onPressed: onPayAll,
                icon: const Icon(paySalaryIcon, size: 18),
                label: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text('Pay everyone: ${owed.length}, ${Fmt.money(totals.left)}'),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _StaffTile extends StatelessWidget {
  final StaffState staff;
  final DateTime month;
  final bool selected;
  final VoidCallback onTap;

  const _StaffTile({required this.staff, required this.month, required this.selected, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final c = context.cash;
    final scheme = Theme.of(context).colorScheme;
    final s = staff;
    final status = s.statusIn(month);
    final balance = s.balanceIn(month);
    final detail = [
      if (s.member.role.isNotEmpty) s.member.role,
      if (s.member.role.isEmpty && (s.person?.phone ?? '').isNotEmpty) s.person!.phone,
      if (s.daily) 'Daily wage',
    ].join('  ·  ');
    final (amount, under) = balance >= 0.005
        ? (Fmt.money(balance), status == DueStatus.partPaid ? 'left' : 'to pay')
        : balance <= -0.005
        ? (Fmt.money(-balance), 'they owe')
        : status == DueStatus.paid
        ? (Fmt.money(s.paidIn(month)), 'paid')
        : status == DueStatus.notStarted
        ? (Fmt.money(s.salaryIn(month)), s.daily ? 'a day' : 'a month')
        : ('', '');
    final amountColor = switch (status) {
      DueStatus.overdue => c.outText,
      DueStatus.partPaid => warnColor(context),
      DueStatus.paid => c.inText,
      DueStatus.settled when balance <= -0.005 => warnColor(context),
      _ => null,
    };
    return Material(
      color: selected ? scheme.primary.withValues(alpha: 0.08) : Colors.transparent,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          child: Row(
            children: [
              StaffAvatar(s, month),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(s.name, style: t.bodyLarge?.copyWith(fontWeight: FontWeight.w600), maxLines: 1, overflow: TextOverflow.ellipsis),
                    if (detail.isNotEmpty)
                      Text(detail, style: t.bodySmall?.copyWith(color: c.muted), maxLines: 1, overflow: TextOverflow.ellipsis),
                    const SizedBox(height: 4),
                    ConstrainedBox(constraints: const BoxConstraints(maxWidth: 200), child: StaffStatusPill(s, month)),
                  ],
                ),
              ),
              const SizedBox(width: 10),
              if (amount.isNotEmpty)
                Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text(amount, style: moneyStyle(t.titleMedium, color: amountColor)),
                    Text(under, style: t.labelSmall?.copyWith(color: c.muted)),
                  ],
                ),
            ],
          ),
        ),
      ),
    );
  }
}
