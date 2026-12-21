import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../core/theme/app_theme.dart';
import '../../core/utils/formatters.dart';
import '../../core/utils/responsive.dart';
import '../../services/ads/ads.dart';
import '../../services/cloud_sync.dart';
import '../../state/fee_controller.dart';
import '../../state/ledger_controller.dart';
import '../../state/settings_controller.dart';
import '../dues/dues_bar.dart';
import '../home/widgets/account_switcher.dart';
import '../navigation/app_menu.dart';
import '../people/send_reminder.dart';
import '../sharing/invite_widgets.dart';
import '../sharing/notifications_page.dart';
import '../widgets/common.dart';
import '../widgets/lazy_rows.dart';
import 'collect_form.dart';
import 'fee_widgets.dart';
import 'group_pane.dart';
import 'member_form.dart';
import 'member_pane.dart';

// Its reports come in the same download as the type (lib/ui/parts.dart).
export 'fee_reports.dart' show feeReport;

class FeesHome extends StatelessWidget {
  const FeesHome({super.key});

  @override
  Widget build(BuildContext context) {
    final id = context.select<LedgerController, String?>((l) => l.current?.id);
    return ChangeNotifierProvider(
      key: ValueKey(id),
      create: (_) => FeeController(context.read<LedgerController>())..load(),
      child: const _FeesView(),
    );
  }
}

class _FeesView extends StatefulWidget {
  const _FeesView();

  @override
  State<_FeesView> createState() => _FeesViewState();
}

class _FeesViewState extends State<_FeesView> {
  static const _beside = 900.0;
  static const _three = 1150.0;

  String? _selected;
  String? _groupId;
  FeeShow _show = FeeShow.all;
  final _search = TextEditingController();
  bool _wide = false;

  bool _threePane = false;

  FeeController get _fees => context.read<FeeController>();

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  void _open(MemberState m) {
    if (_wide) {
      setState(() => _selected = m.id);
      return;
    }
    final fees = _fees;
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => ChangeNotifierProvider.value(value: fees, child: MemberPage(memberId: m.id)),
      ),
    );
  }

  bool _writable() {
    if (_fees.canEdit) return true;
    toast(context, 'You can only view this account.');
    return false;
  }

  Future<void> _addMember() async {
    if (!_writable()) return;
    final added = await openMemberForm(context, groupId: _groupId);
    if (added != null && added.isNotEmpty && mounted) setState(() => _selected = added.first.id);
  }

  void _collect() {
    if (!_writable()) return;
    final fees = _fees;
    if (fees.book.active.isEmpty) {
      _addMember();
      return;
    }
    final chosen = _wide && _selected != null ? fees.member(_selected!) : null;
    openFeeCollect(context, memberId: chosen?.id, groupId: _groupId);
  }

  void _remindAll() {
    final fees = _fees;
    final from = fees.ledger.current?.name ?? '';
    final list = fees.book.toRemind(_groupId);
    if (list.isEmpty) return;
    showSendReminders(
      context,
      to: [for (final m in list) (person: m.person, name: m.name, message: feeAskText(m, from: from))],
      subject: 'Fee reminder',
      country: context.read<SettingsController>().country,
    );
  }

  @override
  Widget build(BuildContext context) {
    final fees = context.watch<FeeController>();
    final settings = context.watch<SettingsController>();
    final dark = settings.isDark(context);
    final menuButton = MediaQuery.sizeOf(context).width < Breakpoints.desktop;
    final book = fees.book;
    if (_groupId != null && book.group(_groupId!) == null) _groupId = null;
    final totals = book.totals(_groupId);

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
        if (!_threePane && book.groups.isNotEmpty)
          IconButton(tooltip: 'Groups', icon: const Icon(groupIcon), onPressed: () => openGroups(context)),
        const SizedBox(width: 4),
      ],
    );

    final body = fees.loading
        ? const Center(child: CircularProgressIndicator())
        : Column(
            children: [
              const InvitationBanner(),
              Expanded(
                child: LayoutBuilder(
                  builder: (context, box) {
                    final wide = box.maxWidth >= _beside;
                    final three = box.maxWidth >= _three;
                    if (wide != _wide || three != _threePane) {
                      WidgetsBinding.instance.addPostFrameCallback((_) {
                        if (mounted) {
                          setState(() {
                            _wide = wide;
                            _threePane = three;
                          });
                        }
                      });
                    }
                    if (book.members.isEmpty && book.groups.isEmpty) {
                      return EmptyState(
                        icon: Icons.school_outlined,
                        title: 'Every fee, month by month',
                        message:
                            'Add your classes, batches or plans and the members in each. See at a glance who has paid '
                            'this month and who has not, collect one month or several, give a receipt, and remind '
                            'everyone who is late in a few taps.',
                        action: fees.canEdit
                            ? FilledButton.icon(
                                onPressed: _addMember,
                                icon: const Icon(addMemberIcon),
                                label: const Text('Add a member'),
                              )
                            : null,
                      );
                    }
                    final shown = book.list(groupId: _groupId, show: _show, query: _search.text);
                    final selected = wide
                        ? (_selected != null && book.member(_selected!) != null ? _selected : shown.firstOrNull?.id)
                        : null;
                    final list = _MemberList(
                      book: book,
                      groupId: _groupId,
                      onGroup: three ? null : (g) => setState(() => _groupId = g),
                      show: _show,
                      onShow: (s) => setState(() => _show = s),
                      search: _search,
                      onSearch: () => setState(() {}),
                      shown: shown,
                      onOpen: _open,
                      selected: selected,
                      onRemind: fees.canEdit ? _remindAll : null,
                    );
                    if (!wide) return list;
                    final divider = VerticalDivider(width: 1, color: Theme.of(context).dividerTheme.color);
                    return Row(
                      children: [
                        if (three) ...[
                          SizedBox(
                            width: 270,
                            child: GroupPane(groupId: _groupId, onGroup: (g) => setState(() => _groupId = g)),
                          ),
                          divider,
                        ],
                        SizedBox(width: box.maxWidth >= 1400 ? 440 : 400, child: ClipRect(child: list)),
                        divider,
                        Expanded(
                          child: Align(
                            alignment: Alignment.topLeft,
                            child: ConstrainedBox(
                              constraints: const BoxConstraints(maxWidth: 760),
                              child: selected == null
                                  ? const EmptyState(
                                      icon: Icons.person_search_outlined,
                                      title: 'No member chosen',
                                      message: 'Choose a member on the list to see their months and payments.',
                                    )
                                  : MemberPane(
                                      key: ValueKey(selected),
                                      memberId: selected,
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
                canEdit: fees.canEdit,
                collect: (
                  label: 'Collect fee',
                  tip: 'Record a fee received (Ctrl+I)',
                  icon: collectIcon,
                  color: dueColors(context).collect,
                  onTap: _collect,
                ),
                add: (
                  label: 'Add member',
                  tip: 'Add a member or student (Ctrl+M)',
                  icon: addMemberIcon,
                  color: dueColors(context).add,
                  onTap: _addMember,
                ),
                expected: totals.expected,
                collected: totals.collected,
                outstanding: totals.outstanding,
                arrears: totals.arrears,
                footer: const AdBanner(),
              ),
            ],
          );

    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.keyI, control: true): _collect,
        const SingleActivator(LogicalKeyboardKey.keyM, control: true): _addMember,
      },
      child: Focus(
        autofocus: true,
        child: Scaffold(appBar: appBar, drawer: menuButton ? const AppMenu() : null, body: body),
      ),
    );
  }
}

class _MemberList extends StatelessWidget {
  final FeeBook book;
  final String? groupId;

  final ValueChanged<String?>? onGroup;
  final FeeShow show;
  final ValueChanged<FeeShow> onShow;
  final TextEditingController search;
  final VoidCallback onSearch;
  final List<MemberState> shown;
  final ValueChanged<MemberState> onOpen;
  final String? selected;
  final VoidCallback? onRemind;

  const _MemberList({
    required this.book,
    required this.groupId,
    required this.onGroup,
    required this.show,
    required this.onShow,
    required this.search,
    required this.onSearch,
    required this.shown,
    required this.onOpen,
    required this.selected,
    required this.onRemind,
  });

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final c = context.cash;
    final side = context.isPhone ? 12.0 : 16.0;
    final listed = book.list(groupId: groupId);
    final counts = FeeBook.counts(listed);
    final left = book.list(groupId: groupId, show: FeeShow.left).length;
    final filters = [
      (FeeShow.all, 'All ${listed.length}'),
      for (final (s, status, label) in [
        (FeeShow.overdue, DueStatus.overdue, 'Overdue'),
        (FeeShow.notPaid, DueStatus.notPaid, 'Not paid'),
        (FeeShow.partPaid, DueStatus.partPaid, 'Part paid'),
        (FeeShow.paid, DueStatus.paid, 'Paid'),
      ])
        if ((counts[status] ?? 0) > 0 || show == s) (s, '$label ${counts[status] ?? 0}'),
      if (left > 0 || show == FeeShow.left) (FeeShow.left, 'Left $left'),
    ];
    final onGroup = this.onGroup;

    Widget chips(List<Widget> items) => SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      clipBehavior: Clip.none,
      child: Row(
        children: [
          for (final (i, chip) in items.indexed) ...[if (i > 0) const SizedBox(width: 8), chip],
        ],
      ),
    );

    return LazyList(
      padding: EdgeInsets.fromLTRB(side, 14, side, 16).clearOfSystemBars(context),
      head: [
        _MonthCard(book: book, groupId: groupId, onRemind: onRemind),
        const SizedBox(height: 12),
        TextField(
          controller: search,
          onChanged: (_) => onSearch(),
          textInputAction: TextInputAction.search,
          decoration: InputDecoration(
            hintText: 'Search by name or phone',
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
        if (onGroup != null && book.groups.length > 1) ...[
          const SizedBox(height: 12),
          chips([
            ChoiceChip(
              avatar: const Icon(groupIcon, size: 18),
              label: const Text('All groups'),
              selected: groupId == null,
              showCheckmark: false,
              onSelected: (_) => onGroup(null),
            ),
            for (final g in book.groups)
              ChoiceChip(
                label: Text('${g.name} ${book.countIn(g.id)}'),
                selected: groupId == g.id,
                showCheckmark: false,
                onSelected: (_) => onGroup(g.id),
              ),
          ]),
        ],
        const SizedBox(height: 10),
        chips([
          for (final (s, label) in filters)
            ChoiceChip(
              label: Text(label),
              selected: show == s,
              showCheckmark: false,
              onSelected: (_) => onShow(s),
            ),
        ]),
        const SizedBox(height: 12),
        if (shown.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 24),
            child: Text(
              book.members.isEmpty ? 'No members yet. Add one, or paste a list of names.' : 'No members here.',
              style: t.bodyMedium?.copyWith(color: c.muted),
              textAlign: TextAlign.center,
            ),
          ),
      ],
      count: shown.length,
      row: (context, i) {
        final m = shown[i];
        return CardRow(
          index: i,
          count: shown.length,
          divider: Divider(height: 1, indent: 66, color: c.hairline),
          child: _MemberTile(member: m, showGroup: groupId == null, selected: m.id == selected, onTap: () => onOpen(m)),
        );
      },
    );
  }
}

class _MonthCard extends StatelessWidget {
  final FeeBook book;
  final String? groupId;
  final VoidCallback? onRemind;

  const _MonthCard({required this.book, required this.groupId, required this.onRemind});

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final c = context.cash;
    final totals = book.totals(groupId);
    final settled = totals.expected - totals.outstanding;
    final share = totals.expected < 0.005 ? 0.0 : (settled / totals.expected).clamp(0.0, 1.0);
    final paying = [for (final m in book.list(groupId: groupId)) if (m.started && !m.left) m];
    final paid = paying.where((m) => m.status == DueStatus.paid).length;
    final owing = book.toRemind(groupId).length;
    final group = groupId == null ? null : book.group(groupId!);
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              [Fmt.month(book.today), ?group?.name].join('  ·  '),
              style: t.labelLarge?.copyWith(color: c.muted),
              overflow: TextOverflow.ellipsis,
            ),
            const SizedBox(height: 6),
            Wrap(
              crossAxisAlignment: WrapCrossAlignment.end,
              spacing: 6,
              children: [
                Text(Fmt.money(settled), style: moneyStyle(t.headlineSmall, weight: FontWeight.w800, color: c.inText)),
                Padding(
                  padding: const EdgeInsets.only(bottom: 3),
                  child: Text('of ${Fmt.money(totals.expected)} in', style: t.bodyMedium?.copyWith(color: c.muted)),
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
                  ? 'No member pays this month yet.'
                  : '$paid of ${paying.length} ${paying.length == 1 ? 'member has' : 'members have'} paid this month.',
              style: t.bodySmall,
            ),
            if (onRemind != null && owing > 0) ...[
              const SizedBox(height: 10),
              OutlinedButton.icon(
                style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(42)),
                onPressed: onRemind,
                icon: const Icon(Icons.send_outlined, size: 18),
                label: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(owing == 1 ? 'Send a reminder to the 1 who owes' : 'Send a reminder to all $owing who owe'),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _MemberTile extends StatelessWidget {
  final MemberState member;
  final bool showGroup;
  final bool selected;
  final VoidCallback onTap;

  const _MemberTile({required this.member, required this.showGroup, required this.selected, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final c = context.cash;
    final scheme = Theme.of(context).colorScheme;
    final m = member;
    final status = m.status;
    final current = m.dues.current;
    final charges = m.chargesOwing;
    final detail = [
      if (showGroup && m.group != null) m.group!.name,
      if (charges.isNotEmpty) '${charges.map((x) => x.charge.what).join(', ')} owed',
      if (!showGroup || m.group == null)
        if ((m.person?.phone ?? '').isNotEmpty) m.person!.phone,
    ].join('  ·  ');
    final (amount, under) = switch (status) {
      DueStatus.overdue => (Fmt.money(m.owed), 'owed'),
      DueStatus.partPaid => (Fmt.money(m.owed), 'left'),
      DueStatus.notPaid => (Fmt.money(m.owed), current == null || m.dues.owed < 0.005 ? 'owed' : 'due ${dayMonth(current.dueOn)}'),
      DueStatus.paid || DueStatus.notStarted => (Fmt.money(m.feeNow), 'a month'),
      DueStatus.settled => ('', ''),
    };
    final amountColor = switch (status) {
      DueStatus.overdue => c.outText,
      DueStatus.partPaid => warnColor(context),
      DueStatus.paid => c.inText,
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
              MemberAvatar(m),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(m.name, style: t.bodyLarge?.copyWith(fontWeight: FontWeight.w600), maxLines: 1, overflow: TextOverflow.ellipsis),
                    if (detail.isNotEmpty)
                      Text(
                        detail,
                        style: t.bodySmall?.copyWith(color: charges.isNotEmpty ? warnColor(context) : c.muted),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    const SizedBox(height: 4),
                    ConstrainedBox(constraints: const BoxConstraints(maxWidth: 200), child: FeeStatusPill(m)),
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
