import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../core/theme/app_theme.dart';
import '../../core/utils/responsive.dart';
import '../../services/ads/ads.dart';
import '../../services/cloud_sync.dart';
import '../../state/group_controller.dart';
import '../../state/ledger_controller.dart';
import '../../state/settings_controller.dart';
import '../accounts/sharing_page.dart';
import '../debt/debt_widgets.dart' show DebtButton;
import '../home/widgets/account_switcher.dart';
import '../navigation/app_menu.dart';
import '../people/send_reminder.dart';
import '../sharing/invite_widgets.dart';
import '../sharing/notifications_page.dart';
import '../widgets/common.dart';
import '../widgets/lazy_rows.dart';
import 'expense_form.dart';
import 'group_views.dart';
import 'group_widgets.dart';
import 'people_form.dart';
import 'settle_form.dart';

// Its reports come in the same download as the type (lib/ui/parts.dart).
export 'group_reports.dart' show groupReport;

class GroupHome extends StatelessWidget {
  const GroupHome({super.key});

  @override
  Widget build(BuildContext context) {
    final id = context.select<LedgerController, String?>((l) => l.current?.id);
    return ChangeNotifierProvider(
      key: ValueKey(id),
      create: (_) => GroupController(context.read<LedgerController>())..load(),
      child: const _GroupView(),
    );
  }
}

class _GroupView extends StatelessWidget {
  const _GroupView();

  static const _beside = 900.0;

  void _addExpense(BuildContext context) => openExpenseForm(context);

  void _settleUp(BuildContext context) => openSettleForm(context);

  Future<void> _menu(BuildContext context, String action) async {
    final c = context.read<GroupController>();
    switch (action) {
      case 'people':
        await openGroupPeople(context);
      case 'share':
        final account = c.ledger.current;
        if (account != null) await openSharing(context, account);
      case 'summary':
        await showSendReminder(
          context,
          message: groupSummary(c.title, c.book),
          title: 'Send a summary',
          subject: '${c.title}: who owes whom',
        );
      case 'me':
        await _pickMe(context);
    }
  }

  Future<void> _pickMe(BuildContext context) async {
    final c = context.read<GroupController>();
    final picked = await showDialog<GroupPerson>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: const Text('Which one are you?'),
        children: [
          for (final p in c.book.members)
            if (p.member!.userId == null || p.isMe)
              SimpleDialogOption(
                onPressed: () => Navigator.pop(ctx, p),
                child: Row(
                  children: [
                    GroupAvatar(p, radius: 14),
                    const SizedBox(width: 12),
                    Expanded(child: Text(p.name)),
                    if (p.isMe) Icon(Icons.check_rounded, color: Theme.of(ctx).colorScheme.primary),
                  ],
                ),
              ),
        ],
      ),
    );
    if (picked != null && !picked.isMe) await c.linkMe(picked);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.watch<GroupController>();
    final settings = context.watch<SettingsController>();
    final dark = settings.isDark(context);
    final menuButton = MediaQuery.sizeOf(context).width < Breakpoints.desktop;
    final book = c.book;
    final owner = c.ledger.current?.role.canManage ?? false;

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
            onSelected: (a) => _menu(context, a),
            itemBuilder: (_) => [
              const PopupMenuItem(
                value: 'people',
                height: menuRowHeight,
                child: MoreRow(leading: Icon(Icons.group_outlined), title: Text('People in the group')),
              ),
              if (owner)
                const PopupMenuItem(
                  value: 'share',
                  height: menuRowHeight,
                  child: MoreRow(leading: Icon(Icons.group_add_outlined), title: Text('Share with the group')),
                ),
              const PopupMenuItem(
                value: 'summary',
                height: menuRowHeight,
                child: MoreRow(leading: Icon(Icons.send_rounded), title: Text('Send a summary')),
              ),
              if (c.canEdit && book.me != null)
                const PopupMenuItem(
                  value: 'me',
                  height: menuRowHeight,
                  child: MoreRow(leading: Icon(Icons.person_search_outlined), title: Text('Which one are you?')),
                ),
            ],
          ),
        const SizedBox(width: 4),
      ],
    );

    final askMe = book.setUp && book.me == null && c.canEdit;

    final body = c.loading
        ? const Center(child: CircularProgressIndicator())
        : Column(
            children: [
              const InvitationBanner(),
              Expanded(
                child: !book.setUp
                    ? EmptyState(
                        icon: Icons.groups_2_outlined,
                        title: 'Split costs with a group',
                        message: c.canEdit
                            ? 'Add the people on the trip, in the flat or at the dinner, then each expense and who paid it. '
                                  'Everyone sees who owes whom, in as few payments as possible.'
                            : 'The group is not set up yet. It shows here once the owner adds the people.',
                        action: c.canEdit
                            ? FilledButton.icon(
                                onPressed: () => openGroupPeople(context),
                                icon: const Icon(Icons.group_add_rounded),
                                label: const Text('Set up the group'),
                              )
                            : null,
                      )
                    : LayoutBuilder(
                        builder: (context, box) {
                          final side = context.isPhone ? 12.0 : 20.0;
                          final activity = ActivityRows(book);
                          if (box.maxWidth < _beside) {
                            return LazyList(
                              padding: EdgeInsets.fromLTRB(side, 14, side, 16).clearOfSystemBars(context),
                              head: [
                                if (askMe) ...[const WhoAreYouCard(), const SizedBox(height: 8)],
                                const YourSideCard(),
                                const GroupSection('Who owes whom'),
                                const SettleCard(),
                                const GroupSection('Balances'),
                                const BalanceList(),
                                const GroupSection('Expenses and payments'),
                                if (activity.count == 0) const NoExpensesCard(),
                              ],
                              count: activity.count,
                              row: activity.row,
                            );
                          }
                          return Row(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Expanded(
                                child: LazyList(
                                  padding: EdgeInsets.fromLTRB(side, 0, 12, 16),
                                  head: [
                                    const GroupSection('Expenses and payments'),
                                    if (activity.count == 0) const NoExpensesCard(),
                                  ],
                                  count: activity.count,
                                  row: activity.row,
                                ),
                              ),
                              VerticalDivider(width: 1, color: Theme.of(context).dividerTheme.color),
                              SizedBox(
                                width: box.maxWidth >= 1340 ? 460 : 420,
                                child: ListView(
                                  padding: EdgeInsets.fromLTRB(12, 14, side, 16),
                                  children: [
                                    if (askMe) ...[const WhoAreYouCard(), const SizedBox(height: 8)],
                                    const YourSideCard(),
                                    const GroupSection('Who owes whom'),
                                    const SettleCard(),
                                    const GroupSection('Balances'),
                                    const BalanceList(),
                                  ],
                                ),
                              ),
                            ],
                          );
                        },
                      ),
              ),
              if (book.setUp)
                _GroupBar(
                  onAdd: () => _addExpense(context),
                  onSettle: () => _settleUp(context),
                  footer: const AdBanner(),
                ),
            ],
          );

    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.keyO, control: true): () => _addExpense(context),
        const SingleActivator(LogicalKeyboardKey.keyI, control: true): () => _settleUp(context),
      },
      child: Focus(
        autofocus: true,
        child: Scaffold(appBar: appBar, drawer: menuButton ? const AppMenu() : null, body: body),
      ),
    );
  }
}

class _GroupBar extends StatelessWidget {
  final VoidCallback onAdd;
  final VoidCallback onSettle;
  final Widget? footer;

  const _GroupBar({required this.onAdd, required this.onSettle, this.footer});

  @override
  Widget build(BuildContext context) {
    final c = context.watch<GroupController>();
    final book = c.book;
    final scheme = Theme.of(context).colorScheme;
    final cash = context.cash;
    final colors = groupColors(context);
    final side = context.isPhone ? 12.0 : 20.0;
    final me = book.me;
    final toMake = book.suggestions.length;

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
                              Icon(Icons.visibility_outlined, size: 18, color: cash.muted),
                              const SizedBox(width: 8),
                              Text('View only: shared with you', style: TextStyle(color: cash.muted)),
                            ],
                          ),
                        )
                      else
                        Row(
                          children: [
                            Expanded(
                              child: Tooltip(
                                message: 'What it was, who paid and who it is for (Ctrl+O)',
                                waitDuration: const Duration(milliseconds: 600),
                                child: DebtButton(
                                  label: 'Add expense',
                                  icon: addExpenseIcon,
                                  color: colors.spend,
                                  onTap: onAdd,
                                ),
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Tooltip(
                                message: 'Record a payment between two people (Ctrl+I)',
                                waitDuration: const Duration(milliseconds: 600),
                                child: DebtButton(
                                  label: 'Settle up',
                                  icon: settleUpIcon,
                                  color: colors.settle,
                                  onTap: onSettle,
                                ),
                              ),
                            ),
                          ],
                        ),
                      const SizedBox(height: 10),
                      IntrinsicHeight(
                        child: Row(
                          children: [
                            _Total('Total spent', money(book.spent), scheme.onSurface),
                            VerticalDivider(width: 1, color: cash.hairline),
                            me == null
                                ? _Total('People', '${book.members.length}', scheme.onSurface)
                                : _Total('Your share', money(book.balanceOf(me.id).share), cash.outText),
                            VerticalDivider(width: 1, color: cash.hairline),
                            _Total(
                              'To settle up',
                              toMake == 0 ? 'All even' : (toMake == 1 ? '1 payment' : '$toMake payments'),
                              toMake == 0 ? cash.inText : scheme.onSurface,
                            ),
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
