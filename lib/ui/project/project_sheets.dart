import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/theme/app_theme.dart';
import '../../core/utils/formatters.dart';
import '../../core/utils/responsive.dart';
import '../../state/project_controller.dart';
import '../../state/settings_controller.dart';
import '../dues/receipt_card.dart';
import '../entry/attachments.dart';
import '../people/send_reminder.dart';
import '../reports/pdf_door.dart';
import '../shop/shop_widgets.dart' show moneyStyle;
import '../widgets/common.dart';
import 'project_forms.dart';
import 'project_widgets.dart';

List<String> _issuerLines(BuildContext context) {
  final s = context.read<SettingsController>();
  return [s.name, s.address, s.phone];
}

String _issuer(BuildContext context, ProjectController p) {
  final name = context.read<SettingsController>().name.trim();
  return name.isEmpty ? p.name : name;
}

Future<void> showProjectReceipt(BuildContext context, ProjectController p, String receiptId, {bool fresh = false}) {
  final settings = context.read<SettingsController>();
  return showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    constraints: const BoxConstraints(maxWidth: 560),
    builder: (_) => MultiProvider(
      providers: [
        ChangeNotifierProvider.value(value: p),
        ChangeNotifierProvider.value(value: settings),
      ],
      child: _ReceiptSheet(receiptId: receiptId, fresh: fresh),
    ),
  );
}

class _ReceiptSheet extends StatelessWidget {
  final String receiptId;
  final bool fresh;

  const _ReceiptSheet({required this.receiptId, required this.fresh});

  @override
  Widget build(BuildContext context) {
    final p = context.watch<ProjectController>();
    final t = Theme.of(context).textTheme;
    final c = context.cash;
    final book = p.book;
    final receipt = book.receipts.where((r) => r.id == receiptId).firstOrNull;
    final r = projectReceipt(book, receiptId, name: p.name, issuer: _issuer(context, p), issuerLines: _issuerLines(context));
    if (receipt == null || r == null) {
      return const Padding(
        padding: EdgeInsets.all(24),
        child: EmptyState(icon: Icons.receipt_outlined, title: 'Payment deleted', message: 'This payment no longer counts.'),
      );
    }
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (fresh)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Row(
                  children: [
                    Icon(Icons.check_circle_rounded, color: c.inText),
                    const SizedBox(width: 8),
                    Expanded(child: Text('Payment received: ${Fmt.money(r.amount)}', style: t.titleMedium)),
                  ],
                ),
              ),
            ReceiptCard(receipt: r),
            const SizedBox(height: 14),
            ReceiptButtons(
              receipt: r,
              person: book.client,
              color: projectColors(context).receive,
              country: context.read<SettingsController>().country,
            ),
            if (p.canWrite && !fresh)
              Row(
                children: [
                  TextButton.icon(
                    onPressed: () {
                      Navigator.pop(context);
                      openReceiveForm(context, receipt: receipt);
                    },
                    icon: const Icon(Icons.edit_outlined, size: 18),
                    label: const Text('Edit'),
                  ),
                  const Spacer(),
                  TextButton.icon(
                    onPressed: () async {
                      final ok = await confirm(
                        context,
                        title: 'Delete this payment?',
                        message: '${Fmt.money(receipt.amount)} on ${Fmt.dayShort(receipt.occurredAt)} no longer counts as received.',
                      );
                      if (!ok || !context.mounted) return;
                      final page = Navigator.of(context).context;
                      Navigator.pop(context);
                      await guardFinished(page, () => p.deleteReceipt(receipt));
                    },
                    style: TextButton.styleFrom(foregroundColor: AppTheme.errorColor),
                    icon: const Icon(Icons.delete_outline_rounded, size: 18),
                    label: const Text('Delete'),
                  ),
                ],
              ),
          ],
        ),
      ),
    );
  }
}

Future<void> showCostSheet(BuildContext context, ProjectLine line) {
  final p = context.read<ProjectController>();
  return showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    constraints: const BoxConstraints(maxWidth: 560),
    builder: (_) => ChangeNotifierProvider.value(value: p, child: _CostSheet(costId: line.id)),
  );
}

class _CostSheet extends StatelessWidget {
  final String costId;

  const _CostSheet({required this.costId});

  @override
  Widget build(BuildContext context) {
    final p = context.watch<ProjectController>();
    final t = Theme.of(context).textTheme;
    final c = context.cash;
    final cost = p.book.costs.where((x) => x.id == costId).firstOrNull;
    if (cost == null) {
      return const Padding(
        padding: EdgeInsets.all(24),
        child: EmptyState(icon: Icons.receipt_long_outlined, title: 'Cost deleted', message: 'This cost no longer counts.'),
      );
    }
    final heading = p.book.heading(cost.headingId);
    final h = heading == null ? null : p.book.headingState(heading.id);
    Widget row(String label, String value) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(width: 96, child: Text(label, style: t.bodyMedium?.copyWith(color: c.muted))),
          Expanded(child: Text(value, style: t.bodyMedium?.copyWith(fontWeight: FontWeight.w600))),
        ],
      ),
    );
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(Fmt.money(cost.amount), style: moneyStyle(t.headlineMedium, color: c.outText, weight: FontWeight.w800)),
            const SizedBox(height: 4),
            Text(cost.note.isEmpty ? 'A cost' : cost.note, style: t.titleMedium),
            const SizedBox(height: 10),
            row('Heading', heading?.name ?? 'No heading'),
            row('Day', Fmt.day(cost.occurredAt)),
            if (h != null && h.budgeted) row('Heading so far', '${Fmt.money(h.spent)} of ${Fmt.money(h.planned)}${h.over ? ', over by ${Fmt.money(h.overBy)}' : ''}'),
            if (cost.photo != null && Attachments.supported) ...[
              const SizedBox(height: 10),
              ClipRRect(
                borderRadius: BorderRadius.circular(AppTheme.radius),
                child: SizedBox(height: 260, child: Attachments.image(cost.photo!, fit: BoxFit.contain)),
              ),
            ] else if (cost.photo != null)
              row('Photo', 'Taken on a phone; open the app there to see it'),
            if (p.canWrite) ...[
              const SizedBox(height: 10),
              Row(
                children: [
                  TextButton.icon(
                    onPressed: () {
                      Navigator.pop(context);
                      openCostForm(context, cost: cost);
                    },
                    icon: const Icon(Icons.edit_outlined, size: 18),
                    label: const Text('Edit'),
                  ),
                  const Spacer(),
                  TextButton.icon(
                    onPressed: () async {
                      final ok = await confirm(
                        context,
                        title: 'Delete this cost?',
                        message: '${Fmt.money(cost.amount)} on ${Fmt.dayShort(cost.occurredAt)} no longer counts as spent.',
                      );
                      if (!ok || !context.mounted) return;
                      final page = Navigator.of(context).context;
                      Navigator.pop(context);
                      await guardFinished(page, () => p.deleteCost(cost));
                    },
                    style: TextButton.styleFrom(foregroundColor: AppTheme.errorColor),
                    icon: const Icon(Icons.delete_outline_rounded, size: 18),
                    label: const Text('Delete'),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}

void openLine(BuildContext context, ProjectLine line) {
  final p = context.read<ProjectController>();
  switch (line.kind) {
    case ProjectLineKind.cost:
      showCostSheet(context, line);
    case ProjectLineKind.receipt:
      showProjectReceipt(context, p, line.id);
    case ProjectLineKind.price:
      if (p.canWrite) {
        openPriceForm(context, change: line.change);
      } else {
        toast(context, '${line.note.isEmpty ? 'Price change' : line.note}: ${Fmt.money(line.amount, signed: true)} on ${Fmt.dayShort(line.at)}.');
      }
  }
}

Future<void> openStatement(BuildContext context) {
  final p = context.read<ProjectController>();
  final settings = context.read<SettingsController>();
  return openAdaptive<void>(
    context,
    MultiProvider(
      providers: [
        ChangeNotifierProvider.value(value: p),
        ChangeNotifierProvider.value(value: settings),
      ],
      child: const _StatementPage(),
    ),
    width: 600,
    height: 860,
  );
}

class _StatementPage extends StatelessWidget {
  const _StatementPage();

  @override
  Widget build(BuildContext context) {
    final p = context.watch<ProjectController>();
    final t = Theme.of(context).textTheme;
    final c = context.cash;
    final s = projectStatement(p.book, name: p.name, issuer: _issuer(context, p), issuerLines: _issuerLines(context));
    final side = context.isPhone ? 16.0 : 24.0;
    final title = 'Statement for ${s.project}';

    Widget line(String a, String b, {TextStyle? style, String? under}) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(a, style: style ?? t.bodyMedium),
                if (under != null && under.isNotEmpty) Text(under, style: t.bodySmall?.copyWith(color: c.muted)),
              ],
            ),
          ),
          const SizedBox(width: 12),
          Text(b, style: moneyStyle(style ?? t.bodyMedium, weight: style?.fontWeight ?? FontWeight.w500)),
        ],
      ),
    );
    Widget heading(String text) => Padding(
      padding: const EdgeInsets.only(top: 14, bottom: 4),
      child: Text(text.toUpperCase(), style: t.labelSmall?.copyWith(letterSpacing: 1, color: c.muted, fontWeight: FontWeight.w700)),
    );
    final divider = Divider(height: 20, color: c.hairline);

    return Scaffold(
      appBar: AppBar(title: const Text('Statement for the client')),
      body: ListView(
        padding: EdgeInsets.fromLTRB(side, 8, side, 16),
        children: [
          Container(
            padding: const EdgeInsets.fromLTRB(18, 16, 18, 16),
            decoration: BoxDecoration(
              color: Theme.of(context).colorScheme.surfaceContainerLowest,
              border: Border.all(color: c.hairline),
              borderRadius: BorderRadius.circular(AppTheme.radius),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(child: Text(s.issuer, style: t.titleMedium?.copyWith(fontWeight: FontWeight.w700))),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        Text('STATEMENT', style: t.labelMedium?.copyWith(letterSpacing: 1, fontWeight: FontWeight.w700)),
                        Text(Fmt.dayShort(s.date), style: t.labelSmall?.copyWith(color: c.muted)),
                      ],
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Text.rich(
                  TextSpan(
                    children: [
                      if (s.client.isNotEmpty) ...[
                        TextSpan(text: 'To ', style: TextStyle(color: c.muted)),
                        TextSpan(text: '${s.client}\n', style: const TextStyle(fontWeight: FontWeight.w700)),
                      ],
                      TextSpan(text: 'For ', style: TextStyle(color: c.muted)),
                      TextSpan(text: s.project, style: const TextStyle(fontWeight: FontWeight.w600)),
                    ],
                  ),
                  style: t.bodyMedium,
                ),
                heading('Price'),
                line(s.changes.isEmpty ? 'Price agreed' : 'Price first agreed', Fmt.money(s.firstPrice)),
                for (final (day, reason, amount) in s.changes)
                  line(reason.isEmpty ? 'Change' : reason, Fmt.money(amount, signed: true), under: Fmt.dayShort(day)),
                if (s.changes.isNotEmpty) line('Price agreed now', Fmt.money(s.agreed), style: t.bodyMedium?.copyWith(fontWeight: FontWeight.w700)),
                heading('Payments received'),
                if (s.payments.isEmpty) Text('None yet', style: t.bodyMedium?.copyWith(color: c.muted)),
                for (final (day, note, amount) in s.payments) line(Fmt.dayShort(day), Fmt.money(amount), under: note),
                if (s.payments.length > 1) line('Total received', Fmt.money(s.received), style: t.bodyMedium?.copyWith(fontWeight: FontWeight.w700)),
                divider,
                line(
                  s.dueLabel,
                  Fmt.money(s.due.abs()),
                  style: t.titleMedium?.copyWith(fontWeight: FontWeight.w800, color: s.due >= 0.005 ? c.outText : c.inText),
                ),
              ],
            ),
          ),
        ],
      ),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: EdgeInsets.fromLTRB(side, 8, side, 12),
          child: Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(minimumSize: const Size(0, 46)),
                  onPressed: () => Pdf.print(context, title, Pdf.projectStatement(s)),
                  icon: const Icon(Icons.print_outlined, size: 18),
                  label: const Text('Print'),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(minimumSize: const Size(0, 46)),
                  onPressed: () => Pdf.preview(context, title, Pdf.projectStatement(s)),
                  icon: const Icon(Icons.picture_as_pdf_outlined, size: 18),
                  label: const Text('PDF'),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: FilledButton.icon(
                  style: FilledButton.styleFrom(
                    minimumSize: const Size(0, 46),
                    backgroundColor: projectColors(context).receive,
                    foregroundColor: Colors.white,
                  ),
                  onPressed: () => showSendReminder(
                    context,
                    person: p.book.client,
                    message: s.text,
                    subject: title,
                    title: 'Send the statement',
                    country: context.read<SettingsController>().country,
                  ),
                  icon: const Icon(Icons.send_outlined, size: 18),
                  label: const Text('Send'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

Future<void> openSummary(BuildContext context) async {
  final p = context.read<ProjectController>();
  await Pdf.preview(
    context,
    '${p.name} summary',
    Pdf.projectSummary(p.book, name: p.name, issuer: _issuer(context, p), issuerLines: _issuerLines(context)),
  );
}

Future<void> finishProject(BuildContext context) async {
  final p = context.read<ProjectController>();
  final b = p.book;
  final ok = await confirm(
    context,
    title: 'Mark this project finished?',
    message:
        'Its final profit is ${Fmt.money(b.profit)}${b.toCome >= 0.005 ? ', with ${Fmt.money(b.toCome)} still to come from the client' : ''}. '
        'It stays here to read, print and send, and nothing more can be added until you reopen it.',
    confirmLabel: 'Mark finished',
    destructive: false,
  );
  if (ok && context.mounted) await guardFinished(context, () => p.finish(DateTime.now()));
}

Future<void> reopenProject(BuildContext context) async {
  final p = context.read<ProjectController>();
  final ok = await confirm(
    context,
    title: 'Reopen this project?',
    message: 'Costs, payments and price changes can then be added and changed again.',
    confirmLabel: 'Reopen',
    destructive: false,
  );
  if (ok) await p.reopen();
}
