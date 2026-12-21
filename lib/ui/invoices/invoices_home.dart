import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../core/theme/app_theme.dart';
import '../../core/utils/formatters.dart';
import '../../core/utils/responsive.dart';
import '../../services/ads/ads.dart';
import '../../services/cloud_sync.dart';
import '../../state/invoice_controller.dart';
import '../../state/ledger_controller.dart';
import '../../state/settings_controller.dart';
import '../dues/dues_bar.dart';
import '../home/widgets/account_switcher.dart';
import '../navigation/app_menu.dart';
import '../sharing/invite_widgets.dart';
import '../sharing/notifications_page.dart';
import '../widgets/common.dart';
import '../widgets/lazy_rows.dart';
import 'customer_page.dart';
import 'invoice_form.dart';
import 'invoice_pane.dart';
import 'invoice_settings_form.dart';
import 'invoice_widgets.dart';
import 'receive_form.dart';

// Its reports come in the same download as the type (lib/ui/parts.dart).
export 'invoice_reports.dart' show invoiceReport;

class InvoicesHome extends StatelessWidget {
  const InvoicesHome({super.key});

  @override
  Widget build(BuildContext context) {
    final id = context.select<LedgerController, String?>((l) => l.current?.id);
    return ChangeNotifierProvider(
      key: ValueKey(id),
      create: (_) => InvoiceController(context.read<LedgerController>())..load(),
      child: const _InvoicesView(),
    );
  }
}

enum _Show { all, unpaid, overdue, paid, estimates }

class _InvoicesView extends StatefulWidget {
  const _InvoicesView();

  @override
  State<_InvoicesView> createState() => _InvoicesViewState();
}

class _InvoicesViewState extends State<_InvoicesView> {
  static const _beside = 900.0;

  String? _selected;
  bool _wide = false;
  _Show _show = _Show.all;
  String _query = '';

  InvoiceController get _c => context.read<InvoiceController>();

  bool _writable() {
    if (_c.canEdit) return true;
    toast(context, 'You can only view this account.');
    return false;
  }

  void _open(InvoiceState i) {
    if (_wide) {
      setState(() => _selected = i.id);
      return;
    }
    openInvoicePage(context, i.id);
  }

  Future<void> _new() async {
    if (!_writable()) return;
    final saved = await openInvoiceForm(context);
    if (saved != null && mounted) setState(() => _selected = saved.id);
  }

  void _receive() {
    if (!_writable()) return;
    final chosen = _wide && _selected != null ? _c.invoice(_selected!) : null;
    if (_c.book.outstanding < 0.005) {
      toast(context, 'No invoice is owed.');
      return;
    }
    openReceiveForm(context, invoiceId: chosen != null && chosen.owing ? chosen.id : null);
  }

  bool _shows(InvoiceState i) {
    final q = _query.trim().toLowerCase();
    if (q.isNotEmpty && !i.name.toLowerCase().contains(q) && !i.number.toLowerCase().contains(q)) return false;
    return switch (_show) {
      _Show.all => true,
      _Show.unpaid => i.owing,
      _Show.overdue => i.lateDays > 0,
      _Show.paid => i.status == InvoiceStatus.paid,
      _Show.estimates => i.invoice.estimate,
    };
  }

  void _menu(String v) => switch (v) {
    'customers' => openCustomers(context),
    'details' => openInvoiceSettings(context),
    'items' => openSavedItems(context),
    _ => null,
  };

  @override
  Widget build(BuildContext context) {
    final c = context.watch<InvoiceController>();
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
        PopupMenuButton<String>(
          tooltip: 'More',
          onSelected: _menu,
          itemBuilder: (_) => const [
            PopupMenuItem(
              value: 'customers',
              height: menuRowHeight,
              child: MoreRow(leading: Icon(Icons.people_alt_outlined), title: Text('Customers')),
            ),
            PopupMenuItem(
              value: 'details',
              height: menuRowHeight,
              child: MoreRow(leading: Icon(Icons.storefront_outlined), title: Text('Business details')),
            ),
            PopupMenuItem(
              value: 'items',
              height: menuRowHeight,
              child: MoreRow(leading: Icon(Icons.sell_outlined), title: Text('Saved items')),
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
                    if (book.invoices.isEmpty) {
                      return EmptyState(
                        icon: Icons.receipt_long_outlined,
                        title: 'Bill your customers',
                        message:
                            'Make an invoice with its lines, discount and tax, and send it as a PDF. See who has paid, '
                            'who is late, and receive part or all of it.',
                        action: c.canEdit
                            ? FilledButton.icon(onPressed: _new, icon: const Icon(newInvoiceIcon), label: const Text('Make an invoice'))
                            : null,
                      );
                    }
                    final shown = book.invoices.where(_shows).toList();
                    final selected = wide ? (_selected != null && book.invoice(_selected!) != null ? _selected : shown.firstOrNull?.id) : null;
                    final list = _InvoiceList(
                      book: book,
                      show: _show,
                      onShow: (s) => setState(() => _show = s),
                      onQuery: (q) => setState(() => _query = q),
                      shown: shown,
                      onOpen: _open,
                      selected: selected,
                    );
                    if (!wide) return list;
                    final left = box.maxWidth >= 1340 ? 440.0 : 400.0;
                    return Row(
                      children: [
                        SizedBox(width: left, child: list),
                        VerticalDivider(width: 1, color: Theme.of(context).dividerTheme.color),
                        Expanded(
                          child: Align(
                            alignment: Alignment.topLeft,
                            child: ConstrainedBox(
                              constraints: const BoxConstraints(maxWidth: 760),
                              child: selected == null
                                  ? const EmptyState(icon: Icons.filter_alt_off_outlined, title: 'Nothing here', message: 'No invoice matches.')
                                  : InvoicePane(
                                      key: ValueKey(selected),
                                      invoiceId: selected,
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
                canEdit: c.canEdit,
                collect: (
                  label: 'Receive payment',
                  tip: 'Record money received (Ctrl+I)',
                  icon: collectIcon,
                  color: invoiceColors(context).collect,
                  onTap: _receive,
                ),
                add: (
                  label: 'New invoice',
                  tip: 'Make an invoice or estimate (Ctrl+N)',
                  icon: newInvoiceIcon,
                  color: invoiceColors(context).add,
                  onTap: _new,
                ),
                labels: const ('Invoiced', 'Received', 'Outstanding', 'Overdue'),
                expected: book.invoicedThisMonth,
                collected: book.receivedThisMonth,
                outstanding: book.outstanding,
                arrears: book.overdue,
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

class _InvoiceList extends StatelessWidget {
  final InvoiceBook book;
  final _Show show;
  final ValueChanged<_Show> onShow;
  final ValueChanged<String> onQuery;
  final List<InvoiceState> shown;
  final ValueChanged<InvoiceState> onOpen;
  final String? selected;

  const _InvoiceList({
    required this.book,
    required this.show,
    required this.onShow,
    required this.onQuery,
    required this.shown,
    required this.onOpen,
    this.selected,
  });

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final c = context.cash;
    final side = context.isPhone ? 12.0 : 16.0;
    int count(bool Function(InvoiceState) test) => book.invoices.where(test).length;
    final unpaid = count((i) => i.owing), overdue = count((i) => i.lateDays > 0);
    final paid = count((i) => i.status == InvoiceStatus.paid), estimates = count((i) => i.invoice.estimate);
    final filters = [
      (_Show.all, 'All ${book.invoices.length}'),
      if (unpaid > 0) (_Show.unpaid, 'Unpaid $unpaid'),
      if (overdue > 0) (_Show.overdue, 'Overdue $overdue'),
      if (paid > 0) (_Show.paid, 'Paid $paid'),
      if (estimates > 0) (_Show.estimates, 'Estimates $estimates'),
    ];

    return LazyList(
      padding: EdgeInsets.fromLTRB(side, 14, side, 16).clearOfSystemBars(context),
      head: [
        _MonthCard(book: book),
        const SizedBox(height: 12),
        TextField(
          onChanged: onQuery,
          decoration: const InputDecoration(
            hintText: 'Search by customer or number',
            prefixIcon: Icon(Icons.search_rounded),
            isDense: true,
          ),
        ),
        const SizedBox(height: 10),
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
            child: Text('No invoices here.', style: t.bodyMedium?.copyWith(color: c.muted), textAlign: TextAlign.center),
          ),
      ],
      count: shown.length,
      row: (context, i) {
        final x = shown[i];
        return CardRow(
          index: i,
          count: shown.length,
          divider: Divider(height: 1, indent: 68, color: c.hairline),
          child: _InvoiceTile(invoice: x, selected: x.id == selected, onTap: () => onOpen(x)),
        );
      },
    );
  }
}

class _MonthCard extends StatelessWidget {
  final InvoiceBook book;

  const _MonthCard({required this.book});

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final c = context.cash;
    final owed = book.outstanding, late = book.overdue;
    final share = owed < 0.005 ? 0.0 : (late / owed).clamp(0.0, 1.0);
    final owing = book.customers.where((x) => x.owing).length;
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Owed to you', style: t.labelLarge?.copyWith(color: c.muted)),
            const SizedBox(height: 6),
            Wrap(
              crossAxisAlignment: WrapCrossAlignment.end,
              spacing: 6,
              children: [
                Text(Fmt.money(owed), style: moneyStyle(t.headlineSmall, weight: FontWeight.w800)),
                if (late >= 0.005)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 3),
                    child: Text('${Fmt.money(late)} overdue', style: t.bodyMedium?.copyWith(color: c.outText, fontWeight: FontWeight.w600)),
                  ),
              ],
            ),
            const SizedBox(height: 10),
            ClipRRect(
              borderRadius: BorderRadius.circular(6),
              child: LinearProgressIndicator(value: share, minHeight: 10, color: c.outText, backgroundColor: c.hairline),
            ),
            const SizedBox(height: 8),
            Text(
              owing == 0
                  ? 'Every invoice is paid.'
                  : '$owing ${owing == 1 ? 'customer owes' : 'customers owe'}. In ${Fmt.month(book.today)}: '
                        '${Fmt.money(book.invoicedThisMonth)} invoiced, ${Fmt.money(book.receivedThisMonth)} received.',
              style: t.bodySmall,
            ),
          ],
        ),
      ),
    );
  }
}

class _InvoiceTile extends StatelessWidget {
  final InvoiceState invoice;
  final bool selected;
  final VoidCallback onTap;

  const _InvoiceTile({required this.invoice, required this.selected, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final c = context.cash;
    final scheme = Theme.of(context).colorScheme;
    final i = invoice;
    final cancelled = i.invoice.cancelled;
    final (amount, under) = switch (i.status) {
      InvoiceStatus.partPaid || InvoiceStatus.overdue || InvoiceStatus.unpaid => (Fmt.money(i.balance), 'due ${dayMonth(i.invoice.dueOn)}'),
      InvoiceStatus.paid => (Fmt.money(i.total), 'paid'),
      InvoiceStatus.estimate => (Fmt.money(i.total), 'estimate'),
      InvoiceStatus.cancelled => (Fmt.money(i.total), 'cancelled'),
    };
    return Material(
      color: selected ? scheme.primary.withValues(alpha: 0.08) : Colors.transparent,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
          child: Row(
            children: [
              InvoiceBadge(i),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      i.name,
                      style: t.bodyLarge?.copyWith(fontWeight: FontWeight.w600, color: cancelled ? c.muted : null),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    Text(
                      '${i.invoice.estimate ? 'Estimate' : i.number}  ·  ${dayMonth(i.invoice.issuedOn)}',
                      style: t.bodySmall?.copyWith(color: c.muted),
                    ),
                    const SizedBox(height: 4),
                    Row(
                      children: [
                        Flexible(child: InvoiceStatusPill(i)),
                        if (i.clash) ...[
                          const SizedBox(width: 6),
                          Tooltip(
                            message: 'Same number as another invoice',
                            child: Icon(Icons.warning_amber_rounded, size: 16, color: warnColor(context)),
                          ),
                        ],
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
                    amount,
                    style: moneyStyle(
                      t.titleMedium,
                      color: cancelled ? c.muted : (i.lateDays > 0 ? c.outText : (i.status == InvoiceStatus.paid ? c.inText : null)),
                    ).copyWith(decoration: cancelled ? TextDecoration.lineThrough : null),
                  ),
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
