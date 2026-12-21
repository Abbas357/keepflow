import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../core/theme/app_theme.dart';
import '../../core/utils/formatters.dart';
import '../../core/utils/responsive.dart';
import '../../data/models/models.dart';
import '../../services/ads/ads.dart';
import '../../services/cloud_sync.dart';
import '../../state/committee_controller.dart';
import '../../state/ledger_controller.dart';
import '../../state/settings_controller.dart';
import '../debt/debt_widgets.dart' show DebtButton;
import '../home/widgets/account_switcher.dart';
import '../navigation/app_menu.dart';
import '../people/send_reminder.dart';
import '../sharing/invite_widgets.dart';
import '../sharing/notifications_page.dart';
import '../widgets/common.dart';
import 'collect_form.dart';
import 'committee_form.dart';
import 'committee_views.dart';
import 'committee_widgets.dart';
import 'draw_wheel.dart';
import 'order_page.dart';
import 'round_page.dart';

// Its reports come in the same download as the type (lib/ui/parts.dart).
export 'committee_reports.dart' show committeeReport;

class CommitteeHome extends StatelessWidget {
  const CommitteeHome({super.key});

  @override
  Widget build(BuildContext context) {
    final id = context.select<LedgerController, String?>((l) => l.current?.id);
    return ChangeNotifierProvider(
      key: ValueKey(id),
      create: (_) => CommitteeController(context.read<LedgerController>())..load(),
      child: const _CommitteeView(),
    );
  }
}

class _CommitteeView extends StatefulWidget {
  const _CommitteeView();

  @override
  State<_CommitteeView> createState() => _CommitteeViewState();
}

class _CommitteeViewState extends State<_CommitteeView> {
  static const _beside = 900.0;

  late final CommitteeController _c = context.read<CommitteeController>();

  @override
  void initState() {
    super.initState();
    _c.addListener(_onChange);
  }

  @override
  void dispose() {
    _c.removeListener(_onChange);
    super.dispose();
  }

  void _onChange() {
    final d = _c.live;
    if (d == null || !mounted) return;
    _c.clearLive();
    if (!(ModalRoute.of(context)?.isCurrent ?? false) || d.round > _c.book.roundCount) return;
    showDrawWheel(context, round: d.round, watch: d);
  }

  Future<void> _setUp() async {
    final made = await openCommitteeForm(context);
    if (!made || !mounted) return;
    switch (_c.book.committee?.orderBy) {
      case CommitteeOrder.hand:
        await openOrder(context);
      case CommitteeOrder.drawAll:
        if (_c.book.canDraw(1)) await showDrawWheel(context, round: 1);
      case CommitteeOrder.drawEach || null:
    }
  }

  void _collect() {
    if (!_c.canEdit) return toast(context, 'You can only view this account.');
    final r = _c.book.current;
    if (r == null) return toast(context, 'The committee is finished.');
    openCollect(context, round: r.number);
  }

  void _payOut() {
    if (!_c.canEdit) return toast(context, 'You can only view this account.');
    final r = _c.book.current;
    if (r == null) return toast(context, 'The committee is finished.');
    payOutRound(context, r.number);
  }

  Future<void> _menu(String action) async {
    switch (action) {
      case 'edit':
        await openCommitteeForm(context);
      case 'order':
        await openOrder(context);
      case 'send':
        final book = _c.book;
        final lines = [
          for (final r in book.rounds)
            '${r.number}. ${Fmt.dayShort(r.day)}: ${r.taker == null ? 'to be drawn' : book.memberOf(r.taker!)!.person.name}',
        ];
        if (!mounted) return;
        await showSendReminder(
          context,
          message: '${_c.title}: who takes the pot of ${Fmt.money(book.pot)}\n${lines.join('\n')}',
          title: 'Send the order',
          subject: '${_c.title}: the order',
        );
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.watch<CommitteeController>();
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
        IconButton(
          tooltip: dark ? 'Light mode' : 'Dark mode',
          icon: Icon(dark ? Icons.light_mode_outlined : Icons.dark_mode_outlined),
          onPressed: () => settings.toggleDark(context),
        ),
        if (book.setUp)
          PopupMenuButton<String>(
            tooltip: 'More',
            onSelected: _menu,
            itemBuilder: (_) => [
              if (c.canEdit)
                const PopupMenuItem(
                  value: 'edit',
                  height: menuRowHeight,
                  child: MoreRow(leading: Icon(Icons.tune_rounded), title: Text('Edit the committee')),
                ),
              const PopupMenuItem(
                value: 'order',
                height: menuRowHeight,
                child: MoreRow(leading: Icon(Icons.format_list_numbered_rounded), title: Text('Order of taking the pot')),
              ),
              const PopupMenuItem(
                value: 'send',
                height: menuRowHeight,
                child: MoreRow(leading: Icon(Icons.send_rounded), title: Text('Send the order')),
              ),
            ],
          ),
        const SizedBox(width: 4),
      ],
    );

    Widget section(String title) => Padding(
      padding: const EdgeInsets.fromLTRB(4, 18, 4, 8),
      child: Text(title, style: Theme.of(context).textTheme.titleSmall?.copyWith(color: context.cash.muted)),
    );

    final body = c.loading
        ? const Center(child: CircularProgressIndicator())
        : Column(
            children: [
              const InvitationBanner(),
              Expanded(
                child: !book.setUp || book.shares.isEmpty
                    ? EmptyState(
                        icon: Icons.groups_outlined,
                        title: 'Run a committee',
                        message: c.canEdit
                            ? 'Everyone pays each round and one member takes the pot. Set the amount, add the members, '
                                  'and decide who takes it when: by hand, or by spinning the wheel.'
                            : 'The committee is not set up yet. It shows here once the owner sets it up.',
                        action: c.canEdit
                            ? FilledButton.icon(
                                onPressed: _setUp,
                                icon: const Icon(Icons.groups_rounded),
                                label: const Text('Set up the committee'),
                              )
                            : null,
                      )
                    : LayoutBuilder(
                        builder: (context, box) {
                          final side = context.isPhone ? 12.0 : 20.0;
                          if (box.maxWidth < _beside) {
                            return ListView(
                              padding: EdgeInsets.fromLTRB(side, 14, side, 16).clearOfSystemBars(context),
                              children: [
                                const CurrentRoundCard(),
                                section('Rounds'),
                                const RoundTimeline(),
                                section('Members'),
                                const MemberList(),
                              ],
                            );
                          }
                          return Row(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              SizedBox(
                                width: box.maxWidth >= 1340 ? 440 : 400,
                                child: ListView(
                                  padding: EdgeInsets.fromLTRB(side, 14, 12, 16),
                                  children: [const CurrentRoundCard(), section('Members'), const MemberList()],
                                ),
                              ),
                              VerticalDivider(width: 1, color: Theme.of(context).dividerTheme.color),
                              Expanded(
                                child: ListView(
                                  padding: EdgeInsets.fromLTRB(12, 14, side, 16),
                                  children: const [RoundGrid()],
                                ),
                              ),
                            ],
                          );
                        },
                      ),
              ),
              if (book.setUp && book.shares.isNotEmpty)
                _CommitteeBar(onCollect: _collect, onPayOut: _payOut, footer: const AdBanner()),
            ],
          );

    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.keyI, control: true): _collect,
        const SingleActivator(LogicalKeyboardKey.keyO, control: true): _payOut,
      },
      child: Focus(
        autofocus: true,
        child: Scaffold(appBar: appBar, drawer: menuButton ? const AppMenu() : null, body: body),
      ),
    );
  }
}

class _CommitteeBar extends StatelessWidget {
  final VoidCallback onCollect;
  final VoidCallback onPayOut;
  final Widget? footer;

  const _CommitteeBar({required this.onCollect, required this.onPayOut, this.footer});

  @override
  Widget build(BuildContext context) {
    final c = context.watch<CommitteeController>();
    final book = c.book;
    final scheme = Theme.of(context).colorScheme;
    final cash = context.cash;
    final colors = committeeColors(context);
    final side = context.isPhone ? 12.0 : 20.0;
    final r = book.current;
    final payLabel = r == null || r.taker != null
        ? 'Pay out'
        : (book.committee!.orderBy.draws ? 'Spin the wheel' : 'Set the order');

    Widget note(IconData icon, String text) => Container(
      height: 48,
      alignment: Alignment.center,
      decoration: BoxDecoration(color: scheme.surfaceContainerHighest, borderRadius: BorderRadius.circular(12)),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 18, color: cash.muted),
          const SizedBox(width: 8),
          Flexible(
            child: Text(text, style: TextStyle(color: cash.muted)),
          ),
        ],
      ),
    );

    return Material(
      color: scheme.surface,
      child: Container(
        decoration: BoxDecoration(
          border: Border(top: BorderSide(color: cash.hairline)),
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
                      if (!c.canEdit)
                        note(Icons.visibility_outlined, 'View only: shared with you')
                      else if (r == null)
                        note(potIcon, 'Finished: every share has taken the pot')
                      else
                        Row(
                          children: [
                            Expanded(
                              child: Tooltip(
                                message: 'Mark a member paid for round ${r.number} (Ctrl+I)',
                                waitDuration: const Duration(milliseconds: 600),
                                child: DebtButton(
                                  label: 'Collect',
                                  icon: collectIcon,
                                  color: colors.collect,
                                  onTap: onCollect,
                                ),
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Tooltip(
                                message: 'Hand over the pot of round ${r.number} (Ctrl+O)',
                                waitDuration: const Duration(milliseconds: 600),
                                child: DebtButton(
                                  label: payLabel,
                                  icon: payLabel == 'Pay out'
                                      ? payOutIcon
                                      : (payLabel == 'Spin the wheel' ? wheelIcon : Icons.drag_indicator_rounded),
                                  color: payLabel == 'Pay out'
                                      ? colors.payOut
                                      : (Theme.of(context).brightness == Brightness.dark
                                            ? const Color(0xFF0E8A50)
                                            : AppTheme.brandColor),
                                  onTap: onPayOut,
                                ),
                              ),
                            ),
                          ],
                        ),
                      const SizedBox(height: 10),
                      IntrinsicHeight(
                        child: Row(
                          children: [
                            _Total('Pot each round', Fmt.money(book.pot), scheme.onSurface),
                            VerticalDivider(width: 1, color: cash.hairline),
                            _Total('Collected', Fmt.money(book.collected), cash.inText),
                            VerticalDivider(width: 1, color: cash.hairline),
                            _Total('Rounds paid out', '${book.roundsDone} of ${book.roundCount}', scheme.onSurface),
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
              child: Text(
                value,
                style: t.titleMedium?.copyWith(color: color, fontWeight: FontWeight.w700),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
