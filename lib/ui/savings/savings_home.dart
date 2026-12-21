import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../core/theme/app_theme.dart';
import '../../core/utils/formatters.dart';
import '../../core/utils/responsive.dart';
import '../../services/ads/ads.dart';
import '../../services/cloud_sync.dart';
import '../../state/ledger_controller.dart';
import '../../data/models/models.dart';
import '../../state/savings_controller.dart';
import '../../state/settings_controller.dart';
import '../debt/debt_widgets.dart' show DebtButton;
import '../home/widgets/account_switcher.dart';
import '../navigation/app_menu.dart';
import '../sharing/invite_widgets.dart';
import '../sharing/notifications_page.dart';
import '../widgets/common.dart';
import 'goal_form.dart';
import 'goal_pane.dart';
import 'savings_form.dart';
import 'savings_widgets.dart';

// Its reports come in the same download as the type (lib/ui/parts.dart).
export 'savings_reports.dart' show savingsReport;

class SavingsHome extends StatelessWidget {
  const SavingsHome({super.key});

  @override
  Widget build(BuildContext context) {
    final id = context.select<LedgerController, String?>((l) => l.current?.id);
    return ChangeNotifierProvider(
      key: ValueKey(id),
      create: (_) => SavingsController(context.read<LedgerController>())..load(),
      child: const _SavingsView(),
    );
  }
}

class _SavingsView extends StatefulWidget {
  const _SavingsView();

  @override
  State<_SavingsView> createState() => _SavingsViewState();
}

class _SavingsViewState extends State<_SavingsView> {
  static const _beside = 900.0;

  String? _selected;
  bool _wide = false;

  SavingsController get _savings => context.read<SavingsController>();

  void _open(GoalProgress g) {
    if (_wide) {
      setState(() => _selected = g.goal.id);
    } else {
      final savings = _savings;
      Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => ChangeNotifierProvider.value(
            value: savings,
            child: GoalPage(goalId: g.goal.id),
          ),
        ),
      );
    }
  }

  SavingsGoal? get _current {
    final book = _savings.book;
    final chosen = _wide && _selected != null ? book.goal(_selected!) : null;
    if (chosen != null && !chosen.goal.finished) return chosen.goal;
    final open = book.open.toList();
    if (_wide && _selected == null && open.isNotEmpty) return open.first.goal;
    return open.length == 1 ? open.single.goal : null;
  }

  void _move(SavingsKind kind) {
    final savings = _savings;
    if (!savings.canEdit) {
      toast(context, 'You can only view this account.');
      return;
    }
    if (savings.book.open.isEmpty) {
      openGoalForm(context);
      return;
    }
    if (kind == SavingsKind.withdraw && savings.book.open.every((g) => g.saved < 0.005)) {
      toast(context, 'Nothing is saved yet.');
      return;
    }
    var goal = _current;
    if (kind == SavingsKind.withdraw && goal != null && (savings.book.goal(goal.id)?.saved ?? 0) < 0.005) goal = null;
    openSavingsForm(context, kind: kind, goal: goal);
  }

  @override
  Widget build(BuildContext context) {
    final savings = context.watch<SavingsController>();
    final settings = context.watch<SettingsController>();
    final dark = settings.isDark(context);
    final menuButton = MediaQuery.sizeOf(context).width < Breakpoints.desktop;
    final book = savings.book;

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
        if (savings.canEdit)
          IconButton(tooltip: 'New goal', icon: const Icon(Icons.add_rounded), onPressed: () => openGoalForm(context)),
        const SizedBox(width: 4),
      ],
    );

    final body = savings.loading
        ? const Center(child: CircularProgressIndicator())
        : Column(
            children: [
              const InvitationBanner(),
              Expanded(
                child: LayoutBuilder(
                  builder: (context, box) {
                    _wide = box.maxWidth >= _beside;
                    if (book.goals.isEmpty) {
                      return EmptyState(
                        icon: Icons.savings_outlined,
                        title: 'Save towards something',
                        message:
                            'Add a goal with a target amount and, if you like, a date. '
                            'You will see how far you have come and what to put aside each month.',
                        action: savings.canEdit
                            ? FilledButton.icon(
                                onPressed: () => openGoalForm(context),
                                icon: const Icon(Icons.flag_outlined),
                                label: const Text('Add a goal'),
                              )
                            : null,
                      );
                    }
                    if (!_wide) return _GoalList(book: book, canEdit: savings.canEdit, onOpen: _open);
                    final chosen = (_selected == null ? null : book.goal(_selected!)) ?? book.goals.first;
                    return Row(
                      children: [
                        Expanded(
                          child: _GoalList(
                            book: book,
                            canEdit: savings.canEdit,
                            onOpen: _open,
                            selected: chosen.goal.id,
                            columns: box.maxWidth >= 1340 ? 2 : 1,
                          ),
                        ),
                        VerticalDivider(width: 1, color: Theme.of(context).dividerTheme.color),
                        SizedBox(
                          width: box.maxWidth >= 1340 ? 520 : 460,
                          child: GoalPane(
                            key: ValueKey(chosen.goal.id),
                            goalId: chosen.goal.id,
                            onGone: () => setState(() => _selected = null),
                          ),
                        ),
                      ],
                    );
                  },
                ),
              ),
              _SavingsBar(
                book: book,
                canEdit: savings.canEdit,
                onAdd: () => _move(SavingsKind.add),
                onWithdraw: () => _move(SavingsKind.withdraw),
                footer: const AdBanner(),
              ),
            ],
          );

    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.keyI, control: true): () => _move(SavingsKind.add),
        const SingleActivator(LogicalKeyboardKey.keyO, control: true): () => _move(SavingsKind.withdraw),
      },
      child: Focus(
        autofocus: true,
        child: Scaffold(appBar: appBar, drawer: menuButton ? const AppMenu() : null, body: body),
      ),
    );
  }
}

class _GoalList extends StatelessWidget {
  final SavingsBook book;
  final bool canEdit;
  final ValueChanged<GoalProgress> onOpen;
  final String? selected;
  final int columns;

  const _GoalList({required this.book, required this.canEdit, required this.onOpen, this.selected, this.columns = 1});

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final side = context.isPhone ? 12.0 : 20.0;

    Widget card(GoalProgress g) => GoalCard(goal: g, selected: g.goal.id == selected, onTap: () => onOpen(g));

    List<Widget> grid(List<Widget> tiles) => [
      for (var i = 0; i < tiles.length; i += columns)
        Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (var j = i; j < i + columns; j++) ...[
                  if (j > i) const SizedBox(width: 12),
                  Expanded(child: j < tiles.length ? tiles[j] : const SizedBox()),
                ],
              ],
            ),
          ),
        ),
    ];

    final finished = book.finished.toList();
    return ListView(
      padding: EdgeInsets.fromLTRB(side, 14, side, 16).clearOfSystemBars(context),
      children: [
        ...grid([for (final g in book.open) card(g), if (canEdit) const _NewGoalTile()]),
        if (finished.isNotEmpty) ...[
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 8, 4, 10),
            child: Text('Finished', style: t.titleSmall?.copyWith(color: context.cash.muted)),
          ),
          ...grid([for (final g in finished) card(g)]),
        ],
      ],
    );
  }
}

class _NewGoalTile extends StatelessWidget {
  const _NewGoalTile();

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppTheme.radius),
        side: BorderSide(color: scheme.primary.withValues(alpha: 0.4)),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => openGoalForm(context),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 18, horizontal: 16),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(Icons.add_rounded, color: scheme.primary),
              const SizedBox(width: 8),
              Text(
                'New goal',
                style: TextStyle(color: scheme.primary, fontWeight: FontWeight.w600),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SavingsBar extends StatelessWidget {
  final SavingsBook book;
  final bool canEdit;
  final VoidCallback onAdd;
  final VoidCallback onWithdraw;
  final Widget? footer;

  const _SavingsBar({
    required this.book,
    required this.canEdit,
    required this.onAdd,
    required this.onWithdraw,
    this.footer,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final c = context.cash;
    final colors = savingsColors(context);
    final side = context.isPhone ? 12.0 : 20.0;
    final month = book.addedThisMonth(DateTime.now());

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
                                message: 'Put money towards a goal (Ctrl+I)',
                                waitDuration: const Duration(milliseconds: 600),
                                child: DebtButton(label: 'Add', icon: addIcon, color: colors.add, onTap: onAdd),
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Tooltip(
                                message: 'Take money out of a goal (Ctrl+O)',
                                waitDuration: const Duration(milliseconds: 600),
                                child: DebtButton(
                                  label: 'Withdraw',
                                  icon: withdrawIcon,
                                  color: colors.withdraw,
                                  onTap: onWithdraw,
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
                            _Total('Total saved', Fmt.money(book.saved), scheme.onSurface),
                            VerticalDivider(width: 1, color: c.hairline),
                            _Total('Still to save', Fmt.money(book.left), scheme.onSurface),
                            VerticalDivider(width: 1, color: c.hairline),
                            _Total(
                              'This month',
                              Fmt.money(month, signed: true),
                              month < 0 ? c.outText : (month > 0 ? c.inText : scheme.onSurface),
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
              child: Text(value, style: moneyStyle(t.titleMedium, color: color)),
            ),
          ],
        ),
      ),
    );
  }
}
