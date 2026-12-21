import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../core/theme/app_theme.dart';
import '../../core/utils/formatters.dart';
import '../../core/utils/responsive.dart';
import '../../data/models/models.dart';
import '../../services/ads/ads.dart';
import '../../services/cloud_sync.dart';
import '../../state/debts.dart';
import '../../state/ledger_controller.dart';
import '../../state/settings_controller.dart';
import '../home/widgets/account_switcher.dart';
import '../navigation/app_menu.dart';
import '../sharing/invite_widgets.dart';
import '../sharing/notifications_page.dart';
import '../widgets/common.dart';
import 'debt_form.dart';
import 'debt_widgets.dart';
import 'person_pane.dart';

// Its reports come in the same download as the type (lib/ui/parts.dart).
export 'debt_reports.dart' show debtReport;

enum DebtFilter {
  all('All'),
  overdue('Overdue'),
  dueSoon('Due soon'),
  owing('Owing'),
  settled('Settled');

  final String label;
  const DebtFilter(this.label);

  bool matches(PersonDebt p, DateTime now) {
    final status = p.status(now);
    return switch (this) {
      DebtFilter.all => true,
      DebtFilter.overdue => status == DebtStatus.overdue,
      DebtFilter.dueSoon => status == DebtStatus.dueToday || status == DebtStatus.dueSoon,
      DebtFilter.owing => !p.isSettled,
      DebtFilter.settled => p.isSettled,
    };
  }
}

class DebtHome extends StatefulWidget {
  const DebtHome({super.key});

  @override
  State<DebtHome> createState() => _DebtHomeState();
}

class _DebtHomeState extends State<DebtHome> {
  static const _beside = 900.0;

  final _search = TextEditingController();
  bool _searching = false;
  DebtFilter _filter = DebtFilter.all;
  String? _selected;

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  void _open(PersonDebt p, {required bool beside}) {
    if (beside) {
      setState(() => _selected = p.person.id);
    } else {
      Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => PersonPage(personId: p.person.id)));
    }
  }

  void _add(DebtKind kind) {
    final ledger = context.read<LedgerController>();
    if (!ledger.canEditDebts) {
      toast(context, 'You can only view this account.');
      return;
    }
    if (kind == DebtKind.settle && ledger.debts.people.every((p) => p.isSettled)) {
      toast(context, 'Nothing is owed either way.');
      return;
    }
    openDebtForm(context, kind: kind);
  }

  void _closeSearch() => setState(() {
    _search.clear();
    _searching = false;
  });

  @override
  Widget build(BuildContext context) {
    final (book, loading, canEdit) = context.select<LedgerController, (DebtBook, bool, bool)>(
      (l) => (l.debts, l.loading, l.canEditDebts),
    );
    final settings = context.watch<SettingsController>();
    final dark = settings.isDark(context);
    final menuButton = MediaQuery.sizeOf(context).width < Breakpoints.desktop;
    final now = DateTime.now();
    final q = _search.text.trim().toLowerCase();
    final people = [
      for (final p in book.people)
        if (_filter.matches(p, now) &&
            (q.isEmpty ||
                p.person.name.toLowerCase().contains(q) ||
                p.person.phone.contains(q) ||
                p.person.email.contains(q)))
          p,
    ];

    final appBar = AppBar(
      automaticallyImplyLeading: false,
      leading: menuButton ? const MenuButton() : null,
      titleSpacing: menuButton ? 0 : 20,
      title: _searching
          ? TextField(
              controller: _search,
              autofocus: true,
              decoration: const InputDecoration(
                hintText: 'Search people',
                border: InputBorder.none,
                enabledBorder: InputBorder.none,
                focusedBorder: InputBorder.none,
                filled: false,
                contentPadding: EdgeInsets.zero,
              ),
              onChanged: (_) => setState(() {}),
            )
          : const AccountTitle(),
      actions: [
        if (_searching)
          IconButton(tooltip: 'Close search', icon: const Icon(Icons.close_rounded), onPressed: _closeSearch)
        else ...[
          if (context.watch<CloudSync?>()?.signedIn ?? false) const NotificationBell(),
          IconButton(
            tooltip: dark ? 'Light mode' : 'Dark mode',
            icon: Icon(dark ? Icons.light_mode_outlined : Icons.dark_mode_outlined),
            onPressed: () => settings.toggleDark(context),
          ),
          IconButton(
            tooltip: 'Search',
            icon: const Icon(Icons.search_rounded),
            onPressed: () => setState(() => _searching = true),
          ),
        ],
        const SizedBox(width: 4),
      ],
    );

    final body = loading
        ? const Center(child: CircularProgressIndicator())
        : Column(
            children: [
              const InvitationBanner(),
              Expanded(
                child: LayoutBuilder(
                  builder: (context, box) {
                    final beside = box.maxWidth >= _beside;
                    final chosen = beside
                        ? (_selected == null ? null : book.person(_selected!)) ?? people.firstOrNull
                        : null;
                    final list = _PeopleList(
                      people: people,
                      book: book,
                      filter: _filter,
                      onFilter: (f) => setState(() => _filter = f),
                      selected: chosen?.person.id,
                      onOpen: (p) => _open(p, beside: beside),
                      searching: q.isNotEmpty,
                      canEdit: canEdit,
                      onGive: () => _add(DebtKind.give),
                      onTake: () => _add(DebtKind.take),
                    );
                    if (!beside) return list;
                    return Row(
                      children: [
                        SizedBox(width: box.maxWidth >= 1200 ? 440 : 380, child: list),
                        VerticalDivider(width: 1, color: Theme.of(context).dividerTheme.color),
                        Expanded(
                          child: chosen == null
                              ? const EmptyState(
                                  icon: Icons.handshake_outlined,
                                  title: 'Pick a person',
                                  message: 'What they owe, when it is due and every line show here.',
                                )
                              : MaxWidth(
                                  maxWidth: 720,
                                  child: PersonPane(
                                    key: ValueKey(chosen.person.id),
                                    personId: chosen.person.id,
                                    onGone: () => setState(() => _selected = null),
                                  ),
                                ),
                        ),
                      ],
                    );
                  },
                ),
              ),
              _DebtBar(
                book: book,
                canEdit: canEdit,
                onGive: () => _add(DebtKind.give),
                onTake: () => _add(DebtKind.take),
                onSettle: () => _add(DebtKind.settle),
                footer: _searching ? null : const AdBanner(),
              ),
            ],
          );

    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.keyG, control: true): () => _add(DebtKind.give),
        const SingleActivator(LogicalKeyboardKey.keyT, control: true): () => _add(DebtKind.take),
        const SingleActivator(LogicalKeyboardKey.keyF, control: true): () => setState(() => _searching = true),
      },
      child: Focus(
        autofocus: true,
        child: Scaffold(appBar: appBar, drawer: menuButton ? const AppMenu() : null, body: body),
      ),
    );
  }
}

class _PeopleList extends StatelessWidget {
  final List<PersonDebt> people;
  final DebtBook book;
  final DebtFilter filter;
  final ValueChanged<DebtFilter> onFilter;
  final String? selected;
  final ValueChanged<PersonDebt> onOpen;
  final bool searching;
  final bool canEdit;
  final VoidCallback onGive;
  final VoidCallback onTake;

  const _PeopleList({
    required this.people,
    required this.book,
    required this.filter,
    required this.onFilter,
    required this.selected,
    required this.onOpen,
    required this.searching,
    required this.canEdit,
    required this.onGive,
    required this.onTake,
  });

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final scheme = Theme.of(context).colorScheme;
    final t = Theme.of(context).textTheme;
    final c = context.cash;

    if (book.people.isEmpty) {
      return EmptyState(
        icon: Icons.handshake_outlined,
        title: 'Who owes what',
        message:
            'Use Give when you lend money and Take when you borrow it. '
            'Add the day it is due back and you will be reminded.',
        action: canEdit
            ? Wrap(
                spacing: 10,
                runSpacing: 10,
                alignment: WrapAlignment.center,
                children: [
                  FilledButton.icon(onPressed: onGive, icon: const Icon(giveIcon), label: const Text('I gave money')),
                  OutlinedButton.icon(onPressed: onTake, icon: const Icon(takeIcon), label: const Text('I took money')),
                ],
              )
            : null,
      );
    }

    int count(DebtFilter f) => book.people.where((p) => f.matches(p, now)).length;

    return Column(
      children: [
        SizedBox(
          height: 52,
          child: ListView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            children: [
              for (final f in DebtFilter.values)
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: ChoiceChip(
                    label: Text(f == DebtFilter.all ? f.label : '${f.label}  ${count(f)}'),
                    selected: f == filter,
                    showCheckmark: false,
                    visualDensity: VisualDensity.compact,
                    onSelected: (_) => onFilter(f),
                  ),
                ),
            ],
          ),
        ),
        Divider(height: 1, color: c.hairline),
        Expanded(
          child: people.isEmpty
              ? EmptyState(
                  icon: Icons.search_off_rounded,
                  title: 'No one here',
                  message: searching ? 'Try another name.' : 'No one is in "${filter.label}" right now.',
                )
              : ListView.separated(
                  padding: const EdgeInsets.only(bottom: 12).clearOfSystemBars(context),
                  itemCount: people.length,
                  separatorBuilder: (_, _) => Divider(height: 1, indent: 72, color: c.hairline),
                  itemBuilder: (context, i) {
                    final p = people[i];
                    return Material(
                      color: p.person.id == selected ? scheme.primary.withValues(alpha: 0.08) : Colors.transparent,
                      child: InkWell(
                        onTap: () => onOpen(p),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                          child: Row(
                            children: [
                              DebtAvatar(p),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      p.person.name,
                                      style: t.bodyLarge?.copyWith(fontWeight: FontWeight.w600),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                    const SizedBox(height: 4),
                                    Align(alignment: Alignment.centerLeft, child: DueChip(p)),
                                  ],
                                ),
                              ),
                              const SizedBox(width: 10),
                              OwedAmount(p),
                            ],
                          ),
                        ),
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }
}

class _DebtBar extends StatelessWidget {
  final DebtBook book;
  final bool canEdit;
  final VoidCallback onGive;
  final VoidCallback onTake;
  final VoidCallback onSettle;
  final Widget? footer;

  const _DebtBar({
    required this.book,
    required this.canEdit,
    required this.onGive,
    required this.onTake,
    required this.onSettle,
    this.footer,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final c = context.cash;
    final colors = debtColors(context);
    final side = context.isPhone ? 12.0 : 20.0;

    return Material(
      color: scheme.surface,
      child: Container(
        decoration: BoxDecoration(border: Border(top: BorderSide(color: c.hairline))),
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
                                message: 'I lent money (Ctrl+G)',
                                waitDuration: const Duration(milliseconds: 600),
                                child: DebtButton(label: 'Give', icon: giveIcon, color: colors.give, onTap: onGive),
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Tooltip(
                                message: 'I borrowed money (Ctrl+T)',
                                waitDuration: const Duration(milliseconds: 600),
                                child: DebtButton(label: 'Take', icon: takeIcon, color: colors.take, onTap: onTake),
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Tooltip(
                                message: 'Money came back',
                                waitDuration: const Duration(milliseconds: 600),
                                child: DebtButton(
                                  label: 'Settle',
                                  icon: settleIcon,
                                  color: colors.settle,
                                  onTap: onSettle,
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
                            _Total('You will get', Fmt.money(book.toGet), c.inText),
                            VerticalDivider(width: 1, color: c.hairline),
                            _Total('You will give', Fmt.money(book.toGive), c.outText),
                            VerticalDivider(width: 1, color: c.hairline),
                            _Total('Net', Fmt.money(book.net), book.net < 0 ? c.outText : scheme.onSurface),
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
                style: t.titleMedium?.copyWith(
                  color: color,
                  fontWeight: FontWeight.w700,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
