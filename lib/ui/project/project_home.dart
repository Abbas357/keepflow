import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../core/theme/app_theme.dart';
import '../../core/utils/formatters.dart';
import '../../core/utils/responsive.dart';
import '../../services/ads/ads.dart';
import '../../services/cloud_sync.dart';
import '../../state/ledger_controller.dart';
import '../../state/project_controller.dart';
import '../../state/settings_controller.dart';
import '../dues/dues_bar.dart';
import '../home/widgets/account_switcher.dart';
import '../navigation/app_menu.dart';
import '../people/person_fields.dart';
import '../sharing/invite_widgets.dart';
import '../sharing/notifications_page.dart';
import '../shop/shop_widgets.dart' show moneyStyle, warnColor;
import '../widgets/common.dart';
import '../widgets/lazy_rows.dart';
import 'project_form.dart';
import 'project_forms.dart';
import 'project_sheets.dart';
import 'project_widgets.dart';

// Its reports come in the same download as the type (lib/ui/parts.dart).
export 'project_reports.dart' show projectReport;

class ProjectHome extends StatelessWidget {
  const ProjectHome({super.key});

  @override
  Widget build(BuildContext context) {
    final id = context.select<LedgerController, String?>((l) => l.current?.id);
    return ChangeNotifierProvider(
      key: ValueKey(id),
      create: (_) => ProjectController(context.read<LedgerController>())..load(),
      child: const _ProjectView(),
    );
  }
}

class _ProjectView extends StatefulWidget {
  const _ProjectView();

  @override
  State<_ProjectView> createState() => _ProjectViewState();
}

typedef _Filter = ({ProjectLineKind? kind, String? heading});

class _ProjectViewState extends State<_ProjectView> {
  static const _beside = 900.0;

  _Filter _filter = (kind: null, heading: null);

  ProjectController get _p => context.read<ProjectController>();

  bool _ready() {
    final p = _p;
    if (!p.canEdit) {
      toast(context, 'You can only view this account.');
      return false;
    }
    if (!p.book.setUp) {
      openProjectForm(context);
      return false;
    }
    return true;
  }

  void _receive() {
    if (_ready()) openReceiveForm(context);
  }

  void _cost() {
    if (!_ready()) return;
    openCostForm(context, headingId: _filter.heading == null || _filter.heading!.isEmpty ? null : _filter.heading);
  }

  void _byHeading(String id) => setState(
    () => _filter = _filter.heading == id ? (kind: null, heading: null) : (kind: ProjectLineKind.cost, heading: id),
  );

  @override
  Widget build(BuildContext context) {
    final p = context.watch<ProjectController>();
    final settings = context.watch<SettingsController>();
    final dark = settings.isDark(context);
    final menuButton = MediaQuery.sizeOf(context).width < Breakpoints.desktop;
    final book = p.book;
    final colors = projectColors(context);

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
        if (book.setUp) ...[
          IconButton(
            tooltip: 'Statement for the client',
            icon: const Icon(Icons.request_quote_outlined),
            onPressed: () => openStatement(context),
          ),
          PopupMenuButton<String>(
            tooltip: 'More',
            onSelected: (v) => switch (v) {
              'details' => openProjectForm(context),
              'price' => openPriceForm(context),
              'summary' => openSummary(context),
              'finish' => finishProject(context),
              'reopen' => reopenProject(context),
              _ => null,
            },
            itemBuilder: (_) => [
              if (p.canWrite) ...[
                const PopupMenuItem(
                  value: 'details',
                  height: menuRowHeight,
                  child: MoreRow(leading: Icon(Icons.edit_outlined), title: Text('Project details')),
                ),
                const PopupMenuItem(
                  value: 'price',
                  height: menuRowHeight,
                  child: MoreRow(leading: Icon(priceIcon), title: Text('Change the price')),
                ),
              ],
              const PopupMenuItem(
                value: 'summary',
                height: menuRowHeight,
                child: MoreRow(leading: Icon(Icons.picture_as_pdf_outlined), title: Text('Summary as PDF')),
              ),
              if (p.canEdit)
                book.finished
                    ? const PopupMenuItem(
                        value: 'reopen',
                        height: menuRowHeight,
                        child: MoreRow(leading: Icon(Icons.lock_open_rounded), title: Text('Reopen')),
                      )
                    : const PopupMenuItem(
                        value: 'finish',
                        height: menuRowHeight,
                        child: MoreRow(leading: Icon(Icons.task_alt_rounded), title: Text('Mark finished')),
                      ),
            ],
          ),
        ],
        const SizedBox(width: 4),
      ],
    );

    Widget body;
    if (p.loading) {
      body = const Center(child: CircularProgressIndicator());
    } else if (!book.setUp) {
      body = EmptyState(
        icon: Icons.construction_rounded,
        title: 'One job, start to finish',
        message: p.canEdit
            ? 'Set the client and the price agreed, and a budget if you have one. Then add each cost and each payment '
                  'from the client, and see what is still to come and whether the job is making money.'
            : 'The owner has not set up this project yet.',
        action: p.canEdit
            ? FilledButton.icon(
                onPressed: () => openProjectForm(context),
                icon: const Icon(Icons.play_arrow_rounded),
                label: const Text('Set up the project'),
              )
            : null,
      );
    } else {
      body = LayoutBuilder(
        builder: (context, box) {
          final wide = box.maxWidth >= _beside;
          final side = context.isPhone ? 12.0 : 16.0;
          final numbers = [
            _JobCard(book: book),
            const SizedBox(height: 12),
            _ProfitCard(book: book),
            const SizedBox(height: 12),
            _BudgetCard(
              book: book,
              selected: _filter.heading,
              onHeading: _byHeading,
              onEdit: p.canWrite ? () => openProjectForm(context) : null,
            ),
          ];
          final history = _History(
            book: book,
            filter: _filter,
            onFilter: (f) => setState(() => _filter = f),
          );
          if (!wide) {
            return LazyList(
              padding: EdgeInsets.fromLTRB(side, 8, side, 16).clearOfSystemBars(context),
              head: [...numbers, const SizedBox(height: 20), ...history.head(context)],
              count: history.lines.length,
              row: history.row,
            );
          }
          final divider = VerticalDivider(width: 1, color: Theme.of(context).dividerTheme.color);
          return Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                // The filter chips scroll sideways unclipped; a short history would let them draw over the numbers.
                child: ClipRect(
                  child: Align(
                    alignment: Alignment.topCenter,
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 760),
                      child: LazyList(
                        padding: const EdgeInsets.fromLTRB(20, 12, 20, 16),
                        head: history.head(context),
                        count: history.lines.length,
                        row: history.row,
                      ),
                    ),
                  ),
                ),
              ),
              divider,
              SizedBox(
                width: box.maxWidth >= 1300 ? 460 : 400,
                child: ListView(padding: const EdgeInsets.fromLTRB(16, 12, 16, 16), children: numbers),
              ),
            ],
          );
        },
      );
    }

    final bar = DuesBar(
      canEdit: p.canEdit,
      collect: (
        label: 'Receive payment',
        tip: 'Money from the client (Ctrl+I)',
        icon: receiveIcon,
        color: colors.receive,
        onTap: _receive,
      ),
      add: (label: 'Add cost', tip: 'Money spent on the job (Ctrl+O)', icon: costIcon, color: colors.cost, onTap: _cost),
      expected: book.agreed,
      collected: book.received,
      outstanding: book.toCome < 0 ? 0 : book.toCome,
      arrears: book.spent,
      labels: ('Agreed price', 'Received', 'Still to come', 'Spent'),
      instead: book.finished ? _FinishedBar(book: book, canEdit: p.canEdit) : null,
      footer: const AdBanner(),
    );

    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.keyI, control: true): _receive,
        const SingleActivator(LogicalKeyboardKey.keyO, control: true): _cost,
      },
      child: Focus(
        autofocus: true,
        child: Scaffold(
          appBar: appBar,
          drawer: menuButton ? const AppMenu() : null,
          body: Column(
            children: [
              const InvitationBanner(),
              Expanded(child: body),
              if (book.setUp && !p.loading) bar,
            ],
          ),
        ),
      ),
    );
  }
}

class _FinishedBar extends StatelessWidget {
  final ProjectBook book;
  final bool canEdit;

  const _FinishedBar({required this.book, required this.canEdit});

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final c = context.cash;
    return Container(
      constraints: const BoxConstraints(minHeight: 50),
      padding: const EdgeInsets.fromLTRB(14, 4, 6, 4),
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        children: [
          Icon(Icons.task_alt_rounded, size: 20, color: c.inText),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Finished ${Fmt.dayShort(book.project!.finishedOn!)}', style: t.bodyMedium?.copyWith(fontWeight: FontWeight.w600)),
                Text(
                  'Final profit ${Fmt.money(book.profit)}',
                  style: t.bodySmall?.copyWith(color: book.profit <= -0.005 ? c.outText : c.muted, fontWeight: FontWeight.w600),
                ),
              ],
            ),
          ),
          if (canEdit) TextButton(onPressed: () => reopenProject(context), child: const Text('Reopen')),
        ],
      ),
    );
  }
}

class _JobCard extends StatelessWidget {
  final ProjectBook book;

  const _JobCard({required this.book});

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final c = context.cash;
    final scheme = Theme.of(context).colorScheme;
    final changed = book.agreed - book.firstPrice;
    final share = book.agreed < 0.005 ? (book.received > 0 ? 1.0 : 0.0) : (book.received / book.agreed).clamp(0.0, 1.0);
    final over = book.toCome <= -0.005;
    final client = book.client;
    final left = book.daysLeft(DateTime.now());
    final late = left != null && left < 0;

    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                if (client != null) ...[PersonAvatar(client, radius: 18), const SizedBox(width: 10)],
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        client?.name ?? 'No client named',
                        style: t.titleMedium?.copyWith(fontWeight: FontWeight.w700, color: client == null ? c.muted : null),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      if ((client?.phone ?? '').isNotEmpty) Text(client!.phone, style: t.bodySmall?.copyWith(color: c.muted)),
                    ],
                  ),
                ),
                _Pill(
                  book.finished ? 'Finished' : (late ? 'Past end day' : 'Open'),
                  book.finished ? c.inText : (late ? c.outText : scheme.primary),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              projectDates(book, DateTime.now()),
              style: t.bodySmall?.copyWith(color: late ? c.outText : c.muted, fontWeight: late ? FontWeight.w600 : null),
            ),
            Divider(height: 24, color: c.hairline),
            Text('Agreed price', style: t.labelLarge?.copyWith(color: c.muted)),
            const SizedBox(height: 2),
            Text(Fmt.money(book.agreed), style: moneyStyle(t.headlineSmall, weight: FontWeight.w800)),
            if (changed.abs() >= 0.005)
              Text(
                '${Fmt.money(book.firstPrice)} first agreed, ${Fmt.money(changed, signed: true)} in '
                '${book.changes.length} ${book.changes.length == 1 ? 'change' : 'changes'}',
                style: t.bodySmall?.copyWith(color: c.muted),
              ),
            const SizedBox(height: 12),
            ClipRRect(
              borderRadius: BorderRadius.circular(6),
              child: LinearProgressIndicator(value: share, minHeight: 10, color: c.inText, backgroundColor: c.hairline),
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(child: _Figure('Received', Fmt.money(book.received), color: c.inText)),
                Expanded(
                  child: _Figure(
                    over ? 'Paid more than agreed' : 'Still to come',
                    Fmt.money(book.toCome.abs()),
                    color: over || book.toCome >= 0.005 ? warnColor(context) : null,
                    end: true,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _ProfitCard extends StatelessWidget {
  final ProjectBook book;

  const _ProfitCard({required this.book});

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final c = context.cash;
    final profit = book.profit;
    final expected = book.expectedProfit;
    Color tone(double v) => v <= -0.005 ? c.outText : c.inText;
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(book.finished ? 'Final profit' : 'Profit so far', style: t.labelLarge?.copyWith(color: c.muted)),
                  const SizedBox(height: 2),
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: Text(Fmt.money(profit), style: moneyStyle(t.headlineSmall, weight: FontWeight.w800, color: tone(profit))),
                  ),
                  Text(
                    profit <= -0.005 ? 'Spent more than received' : 'Received less spent',
                    style: t.bodySmall?.copyWith(color: c.muted),
                  ),
                ],
              ),
            ),
            Container(width: 1, height: 56, color: c.hairline, margin: const EdgeInsets.symmetric(horizontal: 12)),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Expected profit', style: t.labelLarge?.copyWith(color: c.muted)),
                  const SizedBox(height: 2),
                  if (expected == null)
                    Text('Set a budget to see it', style: t.bodyMedium?.copyWith(color: c.muted))
                  else ...[
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerLeft,
                      child: Text(Fmt.money(expected), style: moneyStyle(t.titleLarge, color: tone(expected))),
                    ),
                    Text('The price less the budget', style: t.bodySmall?.copyWith(color: c.muted)),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _BudgetCard extends StatelessWidget {
  final ProjectBook book;
  final String? selected;
  final ValueChanged<String> onHeading;
  final VoidCallback? onEdit;

  const _BudgetCard({required this.book, required this.selected, required this.onHeading, required this.onEdit});

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final c = context.cash;
    final over = book.overHeadings;
    final share = book.budgeted ? (book.spent / book.budget).clamp(0.0, 1.0) : 0.0;
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(8, 10, 8, 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 0, 0, 0),
              child: Row(
                children: [
                  Expanded(child: Text('Spent against the budget', style: t.titleSmall)),
                  if (onEdit != null)
                    TextButton(onPressed: onEdit, child: Text(book.budgeted ? 'Edit budget' : 'Set a budget')),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 2, 8, 6),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text.rich(
                    TextSpan(
                      children: [
                        TextSpan(text: Fmt.money(book.spent), style: moneyStyle(t.titleLarge, color: book.overBudget > 0 ? c.outText : null)),
                        if (book.budgeted) TextSpan(text: '  of ${Fmt.money(book.budget)}', style: t.bodyMedium?.copyWith(color: c.muted)),
                      ],
                    ),
                  ),
                  if (book.budgeted) ...[
                    const SizedBox(height: 8),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(6),
                      child: LinearProgressIndicator(
                        value: share,
                        minHeight: 10,
                        color: book.overBudget > 0 ? c.outText : Theme.of(context).colorScheme.primary,
                        backgroundColor: c.hairline,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      book.overBudget > 0
                          ? 'Over the whole budget by ${Fmt.money(book.overBudget)}'
                          : '${Fmt.money(book.budget - book.spent)} of the budget left',
                      style: t.bodySmall?.copyWith(color: book.overBudget > 0 ? c.outText : c.muted, fontWeight: FontWeight.w600),
                    ),
                  ],
                ],
              ),
            ),
            if (over.isNotEmpty)
              Container(
                margin: const EdgeInsets.fromLTRB(8, 4, 8, 6),
                padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
                decoration: BoxDecoration(color: c.outSoft, borderRadius: BorderRadius.circular(10)),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(Icons.warning_amber_rounded, size: 18, color: c.outText),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        [for (final h in over) '${h.name} is over by ${Fmt.money(h.overBy)}'].join('. '),
                        style: t.bodySmall?.copyWith(color: c.outText, fontWeight: FontWeight.w700),
                      ),
                    ),
                  ],
                ),
              ),
            const SizedBox(height: 2),
            for (final h in book.byHeading)
              BudgetBar(h, selected: selected == h.id, onTap: () => onHeading(h.id)),
          ],
        ),
      ),
    );
  }
}

class _History {
  final ProjectBook book;
  final _Filter filter;
  final ValueChanged<_Filter> onFilter;

  final List<ProjectLine> lines;

  _History({required this.book, required this.filter, required this.onFilter})
    : lines = book.lines(kind: filter.kind, heading: filter.heading);

  List<Widget> head(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final c = context.cash;
    final all = book.lines().length;
    const none = (kind: null, heading: null);
    final chips = <(_Filter, String)>[
      (none, 'All $all'),
      if (book.receipts.isNotEmpty || filter.kind == ProjectLineKind.receipt)
        ((kind: ProjectLineKind.receipt, heading: null), 'Payments ${book.receipts.length}'),
      for (final h in book.byHeading)
        if (h.costs > 0 || filter.heading == h.id) ((kind: ProjectLineKind.cost, heading: h.id), '${h.name} ${h.costs}'),
      if (book.changes.isNotEmpty || filter.kind == ProjectLineKind.price)
        ((kind: ProjectLineKind.price, heading: null), 'Price changes ${book.changes.length}'),
    ];
    return [
      Padding(
        padding: const EdgeInsets.only(left: 4, bottom: 8),
        child: Text('History', style: t.titleMedium),
      ),
      SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        clipBehavior: Clip.none,
        child: Row(
          children: [
            for (final (i, (f, label)) in chips.indexed) ...[
              if (i > 0) const SizedBox(width: 8),
              ChoiceChip(label: Text(label), selected: filter == f, showCheckmark: false, onSelected: (_) => onFilter(f)),
            ],
          ],
        ),
      ),
      const SizedBox(height: 12),
      if (lines.isEmpty)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 28),
          child: Text(
            all == 0 ? 'No costs or payments yet. Add them with the buttons below.' : 'Nothing here.',
            style: t.bodyMedium?.copyWith(color: c.muted),
            textAlign: TextAlign.center,
          ),
        ),
    ];
  }

  Widget row(BuildContext context, int i) => CardRow(
    index: i,
    count: lines.length,
    divider: Divider(height: 1, indent: 64, color: context.cash.hairline),
    child: ProjectLineTile(line: lines[i], onTap: () => openLine(context, lines[i])),
  );
}

class _Figure extends StatelessWidget {
  final String label;
  final String value;
  final Color? color;
  final bool end;

  const _Figure(this.label, this.value, {this.color, this.end = false});

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return Column(
      crossAxisAlignment: end ? CrossAxisAlignment.end : CrossAxisAlignment.start,
      children: [
        Text(label, style: t.labelMedium?.copyWith(color: context.cash.muted)),
        const SizedBox(height: 2),
        FittedBox(fit: BoxFit.scaleDown, child: Text(value, style: moneyStyle(t.titleMedium, color: color))),
      ],
    );
  }
}

class _Pill extends StatelessWidget {
  final String text;
  final Color color;

  const _Pill(this.text, this.color);

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
    decoration: BoxDecoration(color: color.withValues(alpha: 0.13), borderRadius: BorderRadius.circular(20)),
    child: Text(text, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: color)),
  );
}
