import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/theme/app_theme.dart';
import '../../core/utils/formatters.dart';
import '../../data/models/models.dart';
import '../../state/invoice_controller.dart';
import '../../state/settings_controller.dart';
import '../people/send_reminder.dart';
import '../reports/pdf_door.dart';
import '../widgets/common.dart';
import 'customer_page.dart';
import 'invoice_form.dart';
import 'invoice_widgets.dart';
import 'receive_form.dart';

void openInvoicePage(BuildContext context, String invoiceId) {
  final c = context.read<InvoiceController>();
  Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => ChangeNotifierProvider.value(value: c, child: InvoicePage(invoiceId: invoiceId)),
    ),
  );
}

class InvoicePage extends StatelessWidget {
  final String invoiceId;

  const InvoicePage({super.key, required this.invoiceId});

  @override
  Widget build(BuildContext context) {
    final i = context.watch<InvoiceController>().invoice(invoiceId);
    return Scaffold(
      appBar: AppBar(title: Text(i == null ? 'Invoice' : (i.invoice.estimate ? 'Estimate' : 'Invoice ${i.number}'))),
      body: InvoicePane(invoiceId: invoiceId, onGone: () => Navigator.of(context).maybePop()),
    );
  }
}

InvoicePaper paperOf(InvoiceController c, InvoiceState i) => invoicePaper(i, c.book.settings, business: c.business);

Future<void> previewInvoice(BuildContext context, InvoiceState i) {
  final p = paperOf(context.read<InvoiceController>(), i);
  return Pdf.preview(context, '${p.title} ${p.number}'.trim(), Pdf.invoice(p));
}

class InvoicePane extends StatelessWidget {
  final String invoiceId;
  final VoidCallback onGone;

  const InvoicePane({super.key, required this.invoiceId, required this.onGone});

  Future<void> _issue(BuildContext context, InvoiceState i) async {
    final c = context.read<InvoiceController>();
    final ok = await confirm(
      context,
      title: 'Issue this invoice?',
      message: 'It becomes invoice ${c.book.nextNumberText}, counts in the totals and is due on ${Fmt.dayShort(i.invoice.dueOn)}.',
      confirmLabel: 'Issue',
      destructive: false,
    );
    if (ok) await c.issue(i.invoice);
  }

  Future<void> _renumber(BuildContext context, InvoiceState i) async {
    final c = context.read<InvoiceController>();
    final next = c.book.nextNumberText;
    final ok = await confirm(
      context,
      title: 'Give it the next number?',
      message: 'Invoice ${i.number} becomes invoice $next. The other invoice keeps ${i.number}.',
      confirmLabel: 'Give it $next',
      destructive: false,
    );
    if (ok) await c.renumber(i.invoice);
  }

  Future<void> _cancel(BuildContext context, InvoiceState i) async {
    final c = context.read<InvoiceController>();
    final ok = await confirm(
      context,
      title: 'Cancel invoice ${i.number}?',
      message: 'It stays in the list with its number, and leaves every total. The number is not given again.',
      confirmLabel: 'Cancel invoice',
    );
    if (!ok || !context.mounted) return;
    try {
      await c.cancel(i.invoice);
    } on InvoiceLocked catch (e) {
      if (context.mounted) toast(context, e.message);
    }
  }

  Future<void> _delete(BuildContext context, InvoiceState i) async {
    final c = context.read<InvoiceController>();
    final ok = await confirm(context, title: 'Delete this estimate?', message: 'It goes altogether. It never had a number.');
    if (!ok) return;
    await c.deleteEstimate(i.invoice);
    onGone();
  }

  void _send(BuildContext context, InvoiceState i) {
    final c = context.read<InvoiceController>();
    showSendReminder(
      context,
      person: i.person,
      title: 'Send ${i.invoice.estimate ? 'the estimate' : 'invoice ${i.number}'}',
      subject: '${i.invoice.estimate ? 'Estimate' : 'Invoice ${i.number}'} from ${c.business}',
      message: invoiceText(i, c.book.settings, c.name),
      country: context.read<SettingsController>().country,
    );
  }

  void _remind(BuildContext context, InvoiceState i) {
    final c = context.read<InvoiceController>();
    showSendReminder(
      context,
      person: i.person,
      subject: 'Invoice ${i.number}',
      message: invoiceAskText(i, c.business),
      country: context.read<SettingsController>().country,
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = context.watch<InvoiceController>();
    final i = c.invoice(invoiceId);
    final t = Theme.of(context).textTheme;
    final cash = context.cash;
    if (i == null) {
      return const EmptyState(icon: Icons.receipt_long_outlined, title: 'Not here', message: 'This invoice is no longer here.');
    }
    final inv = i.invoice;
    final edit = c.canEdit;
    final receipts = c.book.receipts.where((r) => r.rows.any((x) => x.$1.id == i.id)).toList();

    Widget action(IconData icon, String label, VoidCallback onTap, {bool filled = false, Color? color}) => filled
        ? FilledButton.icon(
            onPressed: onTap,
            style: FilledButton.styleFrom(backgroundColor: color),
            icon: Icon(icon, size: 18),
            label: Text(label),
          )
        : OutlinedButton.icon(onPressed: onTap, icon: Icon(icon, size: 18), label: Text(label));

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            InvoiceBadge(i, size: 48),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(inv.estimate ? 'Estimate' : 'Invoice ${i.number}', style: t.titleLarge?.copyWith(fontWeight: FontWeight.w700)),
                  const SizedBox(height: 2),
                  InkWell(
                    onTap: i.person == null ? null : () => openCustomerPage(context, inv.personId),
                    child: Text(i.name, style: t.titleSmall?.copyWith(color: Theme.of(context).colorScheme.primary)),
                  ),
                  const SizedBox(height: 6),
                  InvoiceStatusPill(i),
                ],
              ),
            ),
            Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text(Fmt.money(i.total), style: moneyStyle(t.titleLarge, weight: FontWeight.w800)),
                if (i.counts && i.paid >= 0.005)
                  Text(
                    i.owing ? '${Fmt.money(i.balance)} left' : 'Paid in full',
                    style: t.bodySmall?.copyWith(color: i.owing ? cash.outText : cash.inText, fontWeight: FontWeight.w600),
                  ),
              ],
            ),
          ],
        ),
        const SizedBox(height: 12),
        Text(
          [
            'Dated ${Fmt.dayShort(inv.issuedOn)}',
            if (inv.issued) 'due ${Fmt.dayShort(inv.dueOn)}',
            if (inv.cancelled) 'cancelled ${Fmt.dayShort(inv.cancelledAt!)}',
          ].join(', '),
          style: t.bodySmall?.copyWith(color: cash.muted),
        ),
        if (i.overpaid >= 0.005) ...[
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: warnColor(context).withValues(alpha: 0.1),
              borderRadius: BorderRadius.circular(AppTheme.radius),
            ),
            child: Row(
              children: [
                Icon(Icons.warning_amber_rounded, color: warnColor(context)),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    'Paid ${Fmt.money(i.overpaid)} more than the total. It was probably changed on another device after a payment; '
                    'check the lines, or take a payment back.',
                    style: t.bodySmall,
                  ),
                ),
              ],
            ),
          ),
        ],
        if (i.clash) ...[
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: warnColor(context).withValues(alpha: 0.1),
              borderRadius: BorderRadius.circular(AppTheme.radius),
            ),
            child: Row(
              children: [
                Icon(Icons.warning_amber_rounded, color: warnColor(context)),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    'Same number as another invoice: both were issued on different devices while offline.',
                    style: t.bodySmall,
                  ),
                ),
                if (edit) TextButton(onPressed: () => _renumber(context, i), child: const Text('Next number')),
              ],
            ),
          ),
        ],
        const SizedBox(height: 14),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            if (edit && i.owing)
              action(collectIcon, 'Receive payment', () => openReceiveForm(context, invoiceId: i.id), filled: true, color: invoiceColors(context).collect),
            if (edit && inv.estimate) action(Icons.send_rounded, 'Issue', () => _issue(context, i), filled: true, color: invoiceColors(context).add),
            if (edit && !i.locked) action(Icons.edit_outlined, 'Edit', () => openInvoiceForm(context, invoiceId: i.id)),
            action(Icons.picture_as_pdf_outlined, 'PDF', () => previewInvoice(context, i)),
            action(Icons.print_outlined, 'Print', () {
              final p = paperOf(c, i);
              Pdf.print(context, '${p.title} ${p.number}'.trim(), Pdf.invoice(p));
            }),
            action(Icons.share_outlined, 'Send', () => _send(context, i)),
            if (i.owing) action(Icons.notifications_active_outlined, 'Send a reminder', () => _remind(context, i)),
          ],
        ),
        const SizedBox(height: 16),
        Card(
          margin: EdgeInsets.zero,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final l in i.lines)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 5),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(l.what, style: t.bodyLarge),
                              Text('${qtyText(l.quantity)} x ${Fmt.money(l.price)}', style: t.bodySmall?.copyWith(color: cash.muted)),
                            ],
                          ),
                        ),
                        Text(Fmt.money(l.quantity * l.price), style: moneyStyle(t.bodyLarge, weight: FontWeight.w600)),
                      ],
                    ),
                  ),
                Divider(height: 18, color: cash.hairline),
                if (i.sums.discount > 0 || i.sums.tax > 0) SumLine('Subtotal', Fmt.money(i.sums.subtotalAmount)),
                if (i.sums.discount > 0)
                  SumLine(
                    inv.discountKind == DiscountKind.percent ? 'Discount ${qtyText(inv.discount)}%' : 'Discount',
                    '-${Fmt.money(i.sums.discountAmount)}',
                  ),
                if (i.sums.tax > 0) SumLine('Tax ${qtyText(inv.taxPercent)}%', Fmt.money(i.sums.taxAmount)),
                SumLine('Total', Fmt.money(i.total), strong: true),
                if (i.counts && i.paid >= 0.005) ...[
                  SumLine('Paid', '-${Fmt.money(i.paid)}', color: cash.inText),
                  SumLine('Balance due', Fmt.money(i.balance), strong: true, color: i.owing ? cash.outText : null),
                ],
              ],
            ),
          ),
        ),
        if (inv.note.trim().isNotEmpty) ...[
          const SizedBox(height: 12),
          Text(inv.note.trim(), style: t.bodyMedium?.copyWith(fontStyle: FontStyle.italic)),
        ],
        if (receipts.isNotEmpty) ...[
          const SizedBox(height: 20),
          Text('Payments', style: t.titleSmall?.copyWith(color: cash.muted)),
          const SizedBox(height: 6),
          Card(
            margin: EdgeInsets.zero,
            child: Column(
              children: [
                for (final r in receipts)
                  ListTile(
                    leading: Icon(Icons.south_west_rounded, color: cash.inText),
                    title: Text(Fmt.dayShort(r.at)),
                    subtitle: Text(
                      [r.method.label, if (r.rows.length > 1) 'one payment for ${r.rows.length} invoices', if (r.note.isNotEmpty) r.note].join(', '),
                    ),
                    trailing: Text(
                      Fmt.money(r.rows.firstWhere((x) => x.$1.id == i.id).$2.amount),
                      style: moneyStyle(t.titleSmall, color: cash.inText),
                    ),
                    onTap: () => showInvoiceReceipt(context, r.id),
                  ),
              ],
            ),
          ),
        ],
        if (edit && (inv.estimate || (inv.issued && !inv.cancelled && i.payments.isEmpty))) ...[
          const SizedBox(height: 20),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              style: TextButton.styleFrom(foregroundColor: AppTheme.errorColor),
              onPressed: () => inv.estimate ? _delete(context, i) : _cancel(context, i),
              icon: Icon(inv.estimate ? Icons.delete_outline_rounded : Icons.block_rounded, size: 18),
              label: Text(inv.estimate ? 'Delete estimate' : 'Cancel invoice'),
            ),
          ),
        ],
      ],
    );
  }
}
