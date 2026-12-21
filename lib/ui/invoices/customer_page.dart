import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/theme/app_theme.dart';
import '../../core/utils/formatters.dart';
import '../../state/invoice_controller.dart';
import '../../state/settings_controller.dart';
import '../people/person_fields.dart';
import '../people/send_reminder.dart';
import '../reports/pdf_door.dart';
import '../widgets/common.dart';
import 'invoice_form.dart';
import 'invoice_pane.dart';
import 'invoice_widgets.dart';
import 'receive_form.dart';

void openCustomerPage(BuildContext context, String personId) {
  final c = context.read<InvoiceController>();
  Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => ChangeNotifierProvider.value(value: c, child: CustomerPage(personId: personId)),
    ),
  );
}

void openCustomers(BuildContext context) {
  final c = context.read<InvoiceController>();
  Navigator.of(context).push(
    MaterialPageRoute<void>(builder: (_) => ChangeNotifierProvider.value(value: c, child: const CustomersPage())),
  );
}

class CustomersPage extends StatelessWidget {
  const CustomersPage({super.key});

  @override
  Widget build(BuildContext context) {
    final c = context.watch<InvoiceController>();
    final t = Theme.of(context).textTheme;
    final cash = context.cash;
    final all = c.book.customers;
    return Scaffold(
      appBar: AppBar(title: const Text('Customers')),
      body: all.isEmpty
          ? const EmptyState(
              icon: Icons.people_alt_outlined,
              title: 'No customers yet',
              message: 'A customer is added with their first invoice.',
            )
          : ListView(
              padding: const EdgeInsets.fromLTRB(12, 12, 12, 24),
              children: [
                Card(
                  margin: EdgeInsets.zero,
                  child: Column(
                    children: [
                      for (final (i, cu) in all.indexed) ...[
                        if (i > 0) Divider(height: 1, indent: 68, color: cash.hairline),
                        ListTile(
                          leading: PersonAvatar(cu.person),
                          title: Text(cu.person.name),
                          subtitle: Text(
                            '${cu.invoices.where((x) => x.counts).length} invoices, ${Fmt.money(cu.invoiced)} billed',
                            style: t.bodySmall,
                          ),
                          trailing: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            crossAxisAlignment: CrossAxisAlignment.end,
                            children: [
                              Text(
                                cu.owing ? Fmt.money(cu.owed) : 'Paid up',
                                style: moneyStyle(t.titleSmall, color: cu.owing ? (cu.lateDays > 0 ? cash.outText : null) : cash.inText),
                              ),
                              if (cu.lateDays > 0) Text(dueIn(-cu.lateDays), style: t.labelSmall?.copyWith(color: cash.outText)),
                            ],
                          ),
                          onTap: () => openCustomerPage(context, cu.person.id),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
    );
  }
}

class CustomerPage extends StatelessWidget {
  final String personId;

  const CustomerPage({super.key, required this.personId});

  CustomerStatement _statement(InvoiceController c, CustomerState cu) =>
      customerStatement(cu, issuer: c.business, issuerLines: [c.book.settings.address, c.book.settings.phone]);

  void _remind(BuildContext context, CustomerState cu) {
    final c = context.read<InvoiceController>();
    final oldest = cu.invoices.where((i) => i.owing).toList()..sort((a, b) => a.invoice.dueOn.compareTo(b.invoice.dueOn));
    final first = cu.person.name.trim().split(RegExp(r'\s+')).first;
    final message = oldest.length == 1
        ? invoiceAskText(oldest.single, c.business)
        : 'Hello $first, a reminder that ${Fmt.money(cu.owed)} is still owed to ${c.business} on '
              '${oldest.length} invoices (${[for (final i in oldest) i.number].join(', ')}). Thank you.';
    showSendReminder(context, person: cu.person, message: message, country: context.read<SettingsController>().country);
  }

  Future<void> _edit(BuildContext context, CustomerState cu) async {
    final changed = await editPerson(context, cu.person);
    if (changed != null && context.mounted) await context.read<InvoiceController>().updatePerson(changed);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.watch<InvoiceController>();
    final t = Theme.of(context).textTheme;
    final cash = context.cash;
    final cu = c.book.customer(personId);
    if (cu == null) {
      return Scaffold(
        appBar: AppBar(),
        body: const EmptyState(icon: Icons.person_off_outlined, title: 'Not here', message: 'This customer is no longer here.'),
      );
    }
    final receipts = c.book.receipts.where((r) => r.personId == personId).toList();
    return Scaffold(
      appBar: AppBar(
        title: Text(cu.person.name),
        actions: [
          if (c.canEdit) IconButton(tooltip: 'Edit name, phone and email', icon: const Icon(Icons.edit_outlined), onPressed: () => _edit(context, cu)),
          const SizedBox(width: 4),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
        children: [
          Row(
            children: [
              PersonAvatar(cu.person, radius: 26),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(cu.owing ? 'Owes ${Fmt.money(cu.owed)}' : 'Paid up', style: t.headlineSmall?.copyWith(
                      fontWeight: FontWeight.w800,
                      color: cu.owing ? (cu.lateDays > 0 ? cash.outText : null) : cash.inText,
                    )),
                    Text(
                      [
                        if (cu.person.phone.isNotEmpty) cu.person.phone,
                        if (cu.lateDays > 0) dueIn(-cu.lateDays),
                      ].join('  ·  '),
                      style: t.bodySmall?.copyWith(color: cash.muted),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              Expanded(child: _Tile('Billed', Fmt.money(cu.invoiced))),
              const SizedBox(width: 8),
              Expanded(child: _Tile('Paid', Fmt.money(cu.paid), color: cash.inText)),
              const SizedBox(width: 8),
              Expanded(child: _Tile('Owed', Fmt.money(cu.owed), color: cu.owing ? cash.outText : null)),
            ],
          ),
          const SizedBox(height: 14),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              if (c.canEdit && cu.owing)
                FilledButton.icon(
                  style: FilledButton.styleFrom(backgroundColor: invoiceColors(context).collect),
                  onPressed: () => openReceiveForm(context, personId: personId),
                  icon: const Icon(collectIcon, size: 18),
                  label: const Text('Receive payment'),
                ),
              if (c.canEdit)
                OutlinedButton.icon(
                  onPressed: () => openInvoiceForm(context, personId: personId),
                  icon: const Icon(newInvoiceIcon, size: 18),
                  label: const Text('New invoice'),
                ),
              OutlinedButton.icon(
                onPressed: () => Pdf.preview(context, 'Statement for ${cu.person.name}', Pdf.invoiceStatement(_statement(c, cu))),
                icon: const Icon(Icons.picture_as_pdf_outlined, size: 18),
                label: const Text('Statement'),
              ),
              if (cu.owing)
                OutlinedButton.icon(
                  onPressed: () => _remind(context, cu),
                  icon: const Icon(Icons.notifications_active_outlined, size: 18),
                  label: const Text('Send a reminder'),
                ),
            ],
          ),
          const SizedBox(height: 20),
          Text('Invoices', style: t.titleSmall?.copyWith(color: cash.muted)),
          const SizedBox(height: 6),
          Card(
            margin: EdgeInsets.zero,
            child: Column(
              children: [
                for (final (k, i) in cu.invoices.indexed) ...[
                  if (k > 0) Divider(height: 1, indent: 68, color: cash.hairline),
                  ListTile(
                    leading: InvoiceBadge(i, size: 38),
                    title: Text(i.invoice.estimate ? 'Estimate' : 'Invoice ${i.number}'),
                    subtitle: Align(alignment: Alignment.centerLeft, child: InvoiceStatusPill(i)),
                    trailing: Text(Fmt.money(i.owing ? i.balance : i.total), style: moneyStyle(t.titleSmall)),
                    onTap: () => openInvoicePage(context, i.id),
                  ),
                ],
              ],
            ),
          ),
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
                      leading: Icon(collectIcon, color: cash.inText),
                      title: Text(Fmt.dayShort(r.at)),
                      subtitle: Text([r.method.label, for (final (i, _) in r.rows) i.number].join(', ')),
                      trailing: Text(Fmt.money(r.amount), style: moneyStyle(t.titleSmall, color: cash.inText)),
                      onTap: () => showInvoiceReceipt(context, r.id),
                    ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _Tile extends StatelessWidget {
  final String label;
  final String value;
  final Color? color;

  const _Tile(this.label, this.value, {this.color});

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
      decoration: BoxDecoration(
        border: Border.all(color: context.cash.hairline),
        borderRadius: BorderRadius.circular(AppTheme.radius),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: t.labelSmall?.copyWith(color: context.cash.muted)),
          const SizedBox(height: 2),
          FittedBox(fit: BoxFit.scaleDown, child: Text(value, style: moneyStyle(t.titleMedium, color: color))),
        ],
      ),
    );
  }
}
