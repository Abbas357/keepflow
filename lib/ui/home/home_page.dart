import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import '../../core/routing/app_router.dart';
import '../../core/utils/responsive.dart';
import '../../data/models/models.dart';
import '../../services/ads/ads.dart';
import '../../services/cloud_sync.dart';
import '../../state/ledger_controller.dart';
import '../../state/settings_controller.dart';
import '../navigation/app_menu.dart';
import '../reports/report_actions.dart';
import '../sharing/invite_widgets.dart';
import '../sharing/notifications_page.dart';
import '../widgets/common.dart';
import 'widgets/account_switcher.dart';
import 'widgets/cash_bar.dart';
import 'widgets/entry_list.dart';
import 'widgets/period_bar.dart';
import 'widgets/summary_panel.dart';

class HomePage extends StatelessWidget {
  final PreferredSizeWidget? bottom;

  const HomePage({super.key, this.bottom});

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, box) {
        final phone = MediaQuery.sizeOf(context).width < Breakpoints.desktop;
        if (phone) return _Ledger(showMenuButton: true, bottom: bottom);
        if (box.maxWidth < Breakpoints.wide - 300) {
          return _Ledger(showMenuButton: false, bottom: bottom);
        }
        return Row(
          children: [
            Expanded(child: _Ledger(showMenuButton: false, bottom: bottom)),
            VerticalDivider(
              width: 1,
              color: Theme.of(context).dividerTheme.color,
            ),
            const SizedBox(width: 360, child: SummaryPanel()),
          ],
        );
      },
    );
  }
}

class _Ledger extends StatefulWidget {
  final bool showMenuButton;
  final PreferredSizeWidget? bottom;

  const _Ledger({required this.showMenuButton, this.bottom});

  @override
  State<_Ledger> createState() => _LedgerState();
}

class _LedgerState extends State<_Ledger> {
  late bool _searching;
  late final TextEditingController _search;

  @override
  void initState() {
    super.initState();
    final restored = context.read<LedgerController>().search;
    _searching = restored.isNotEmpty;
    _search = TextEditingController(text: restored);
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  void _closeSearch() {
    _search.clear();
    context.read<LedgerController>().setSearch('');
    setState(() => _searching = false);
  }

  void _newEntry(EntryType type) {
    final ledger = context.read<LedgerController>();
    if (!ledger.canEdit) {
      toast(context, 'You can only view this account.');
      return;
    }
    // A real address (/cash-in, /cash-out), so a refresh reopens the form.
    context.go(
      Routes.withQuery(
        Routes.newEntry(type, ledger.current!.id),
        ledger.viewQuery,
      ),
    );
  }

  Future<void> _pickRange() async {
    final ledger = context.read<LedgerController>();
    final now = DateTime.now();
    final r = await showDateRangePicker(
      context: context,
      firstDate: DateTime(2000),
      lastDate: DateTime(now.year + 5),
      initialDateRange:
          ledger.period.range ??
          DateTimeRange(
            start: DateTime(now.year, now.month, 1),
            end: DateTime(now.year, now.month, now.day),
          ),
    );
    if (r != null) ledger.setRange(r);
  }

  @override
  Widget build(BuildContext context) {
    final loading = context.select<LedgerController, bool>((l) => l.loading);
    final settings = context.watch<SettingsController>();
    final dark = settings.isDark(context);

    final appBar = AppBar(
      automaticallyImplyLeading: false,
      leading: widget.showMenuButton ? const MenuButton() : null,
      titleSpacing: widget.showMenuButton ? 0 : 20,
      title: _searching
          ? _SearchBox(controller: _search, onChanged: (q) => context.read<LedgerController>().setSearch(q))
          : const AccountTitle(),
      actions: [
        _BarActions(
          children: [
            if (_searching)
              IconButton(
                tooltip: 'Close search',
                icon: const Icon(Icons.close_rounded),
                onPressed: _closeSearch,
              )
            else ...[
              if (context.watch<CloudSync?>()?.signedIn ?? false)
                const NotificationBell(),
              IconButton(
                tooltip: dark ? 'Light mode' : 'Dark mode',
                icon: Icon(
                  dark ? Icons.light_mode_outlined : Icons.dark_mode_outlined,
                ),
                onPressed: () => settings.toggleDark(context),
              ),
              IconButton(
                tooltip: 'Search',
                icon: const Icon(Icons.search_rounded),
                onPressed: () => setState(() => _searching = true),
              ),
            ],
            _MoreMenu(onPickRange: _pickRange),
          ],
        ),
        const SizedBox(width: 4),
      ],
      bottom: widget.bottom,
    );

    final body = loading
        ? const Center(child: CircularProgressIndicator())
        : Column(
            children: [
              const InvitationBanner(),
              PeriodBar(onPickRange: _pickRange),
              const Expanded(child: EntryList()),
              CashBar(
                onCashIn: () => _newEntry(EntryType.cashIn),
                onCashOut: () => _newEntry(EntryType.cashOut),
                // Not while typing a search: the keyboard has the room.
                footer: _searching ? null : const AdBanner(),
              ),
            ],
          );

    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.keyI, control: true): () =>
            _newEntry(EntryType.cashIn),
        const SingleActivator(LogicalKeyboardKey.keyO, control: true): () =>
            _newEntry(EntryType.cashOut),
        const SingleActivator(LogicalKeyboardKey.keyF, control: true): () =>
            setState(() => _searching = true),
      },
      child: Focus(
        autofocus: true,
        child: Scaffold(
          appBar: appBar,
          drawer: widget.showMenuButton ? const AppMenu() : null,
          body: body,
        ),
      ),
    );
  }
}

class _SearchBox extends StatefulWidget {
  final TextEditingController controller;
  final ValueChanged<String> onChanged;

  const _SearchBox({required this.controller, required this.onChanged});

  @override
  State<_SearchBox> createState() => _SearchBoxState();
}

class _SearchBoxState extends State<_SearchBox> {
  final _focus = FocusNode();

  @override
  void initState() {
    super.initState();
    _focus.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final on = _focus.hasFocus;
    return AnimatedContainer(
      duration: const Duration(milliseconds: 160),
      height: 42,
      margin: const EdgeInsets.symmetric(horizontal: 4),
      padding: const EdgeInsets.only(left: 14, right: 16),
      decoration: BoxDecoration(
        color: scheme.surface,
        borderRadius: BorderRadius.circular(21),
        border: Border.all(color: on ? scheme.primary : scheme.outlineVariant, width: 1.5),
        boxShadow: [
          BoxShadow(color: scheme.primary.withValues(alpha: on ? 0.18 : 0), spreadRadius: 3),
        ],
      ),
      child: Row(
        children: [
          Icon(Icons.search_rounded, size: 20, color: on ? scheme.primary : scheme.onSurfaceVariant),
          const SizedBox(width: 10),
          Expanded(
            child: TextField(
              controller: widget.controller,
              focusNode: _focus,
              autofocus: true,
              textInputAction: TextInputAction.search,
              style: theme.textTheme.bodyLarge,
              cursorColor: scheme.primary,
              decoration: const InputDecoration(
                hintText: 'Search notes or amounts',
                border: InputBorder.none,
                enabledBorder: InputBorder.none,
                focusedBorder: InputBorder.none,
                filled: false,
                isDense: true,
                contentPadding: EdgeInsets.zero,
              ),
              onChanged: widget.onChanged,
            ),
          ),
        ],
      ),
    );
  }
}

class _BarActions extends StatelessWidget {
  static const iconSize = 22.0;

  final List<Widget> children;

  const _BarActions({required this.children});

  @override
  Widget build(BuildContext context) {
    final base = IconButtonTheme.of(context).style ?? const ButtonStyle();
    return IconButtonTheme(
      data: IconButtonThemeData(
        style: base.copyWith(
          iconSize: const WidgetStatePropertyAll(iconSize),
          visualDensity: VisualDensity.compact,
        ),
      ),
      child: Row(mainAxisSize: MainAxisSize.min, children: children),
    );
  }
}

enum _MenuAction { range, print, transfer }

/// The cash book's own actions only; backup and your name and address are in the side menu and Settings.
class _MoreMenu extends StatelessWidget {
  final VoidCallback onPickRange;

  const _MoreMenu({required this.onPickRange});

  @override
  Widget build(BuildContext context) {
    final canEdit = context.select<LedgerController, bool>((l) => l.canEdit);
    PopupMenuItem<_MenuAction> item(_MenuAction a, IconData icon, String label) => PopupMenuItem(
      value: a,
      height: menuRowHeight,
      child: MoreRow(leading: Icon(icon), title: Text(label)),
    );
    return PopupMenuButton<_MenuAction>(
      tooltip: 'More',
      iconSize: _BarActions.iconSize,
      icon: const Icon(Icons.more_vert_rounded),
      position: PopupMenuPosition.under,
      onSelected: (a) => switch (a) {
        _MenuAction.range => onPickRange(),
        _MenuAction.print => ReportActions.printAccount(context),
        _MenuAction.transfer => context.go(Routes.transfer),
      },
      itemBuilder: (_) => [
        const _SortChoice(),
        const PopupMenuDivider(height: 8),
        item(_MenuAction.range, Icons.date_range_outlined, 'Select date range'),
        item(_MenuAction.print, Icons.print_outlined, 'Print'),
        if (canEdit) item(_MenuAction.transfer, Icons.swap_horiz_rounded, 'Transfer money'),
      ],
    );
  }
}

/// Sort and order as two short rows of choices, so a change is one tap and the menu stays small.
class _SortChoice extends PopupMenuEntry<_MenuAction> {
  const _SortChoice();

  @override
  double get height => 96;

  @override
  bool represents(_MenuAction? value) => false;

  @override
  State<_SortChoice> createState() => _SortChoiceState();
}

class _SortChoiceState extends State<_SortChoice> {
  @override
  Widget build(BuildContext context) {
    final ledger = context.watch<LedgerController>();
    final byDate = ledger.sortField == SortField.date;
    final t = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    Widget pill(String text, bool on, VoidCallback tap) => Expanded(
      child: Material(
        color: on ? scheme.primary.withValues(alpha: 0.14) : Colors.transparent,
        shape: StadiumBorder(side: BorderSide(color: on ? scheme.primary.withValues(alpha: 0.5) : scheme.outlineVariant)),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: tap,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Text(
              text,
              textAlign: TextAlign.center,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: t.labelLarge?.copyWith(color: on ? scheme.primary : null),
            ),
          ),
        ),
      ),
    );
    Widget line(String label, List<(String, bool, VoidCallback)> choices) => SizedBox(
      height: 44,
      child: Row(
        children: [
          SizedBox(width: 56, child: Text(label, style: t.bodySmall)),
          for (final (i, (text, on, tap)) in choices.indexed) ...[
            if (i > 0) const SizedBox(width: 6),
            pill(text, on, tap),
          ],
        ],
      ),
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 4),
      // The menu takes its width from its rows; this one asks for a fixed width so the pills share it.
      child: SizedBox(
        width: 236,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            line('Sort by', [
              ('Date', byDate, () => ledger.setSort(SortField.date, ascending: false)),
              ('Notes', !byDate, () => ledger.setSort(SortField.notes, ascending: true)),
            ]),
            line('Order', [
              (byDate ? 'Newest' : 'A to Z', byDate ? !ledger.ascending : ledger.ascending, () => ledger.setAscending(!byDate)),
              (byDate ? 'Oldest' : 'Z to A', byDate ? ledger.ascending : !ledger.ascending, () => ledger.setAscending(byDate)),
            ]),
          ],
        ),
      ),
    );
  }
}
