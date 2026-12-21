import 'package:flutter/material.dart';

import '../../core/theme/app_theme.dart';
import '../../core/utils/formatters.dart';
import '../../data/models/models.dart';
import '../../services/receipt.dart';
import '../people/send_reminder.dart';
import '../reports/pdf_door.dart';
import 'due_widgets.dart';

class ReceiptButtons extends StatelessWidget {
  final MoneyReceipt receipt;
  final Person? person;
  final Color color;
  final String? country;

  const ReceiptButtons({super.key, required this.receipt, required this.person, required this.color, this.country});

  @override
  Widget build(BuildContext context) {
    final r = receipt;
    return Row(
      children: [
        Expanded(
          child: OutlinedButton.icon(
            style: OutlinedButton.styleFrom(minimumSize: const Size(0, 46)),
            onPressed: () => Pdf.print(context, '${r.title} ${r.number}', Pdf.receipt(r)),
            icon: const Icon(Icons.print_outlined, size: 18),
            label: const Text('Print'),
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: OutlinedButton.icon(
            style: OutlinedButton.styleFrom(minimumSize: const Size(0, 46)),
            onPressed: () => Pdf.preview(context, '${r.title} ${r.number}', Pdf.receipt(r)),
            icon: const Icon(Icons.picture_as_pdf_outlined, size: 18),
            label: const Text('PDF'),
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: FilledButton.icon(
            style: FilledButton.styleFrom(minimumSize: const Size(0, 46), backgroundColor: color, foregroundColor: Colors.white),
            onPressed: () => showSendReminder(
              context,
              person: person,
              message: r.text,
              subject: '${r.title} ${r.number}',
              title: 'Send the receipt',
              country: country,
            ),
            icon: const Icon(Icons.send_outlined, size: 18),
            label: const Text('Send'),
          ),
        ),
      ],
    );
  }
}

class ReceiptCard extends StatelessWidget {
  final MoneyReceipt receipt;

  const ReceiptCard({super.key, required this.receipt});

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final c = context.cash;
    final r = receipt;
    Widget line(String a, String b, {TextStyle? style}) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(child: Text(a, style: style ?? t.bodyMedium)),
          const SizedBox(width: 12),
          Text(b, style: moneyStyle(style ?? t.bodyMedium, weight: style?.fontWeight ?? FontWeight.w500)),
        ],
      ),
    );
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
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
              Expanded(
                child: Text(r.issuer, style: t.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
              ),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text(r.title.toUpperCase(), style: t.labelMedium?.copyWith(letterSpacing: 1, fontWeight: FontWeight.w700)),
                  Text('${r.number}  ·  ${Fmt.dayShort(r.date)}', style: t.labelSmall?.copyWith(color: c.muted)),
                ],
              ),
            ],
          ),
          const SizedBox(height: 10),
          Text.rich(
            TextSpan(
              children: [
                TextSpan(text: '${r.payerLabel} ', style: TextStyle(color: c.muted)),
                TextSpan(text: r.payer, style: const TextStyle(fontWeight: FontWeight.w700)),
                if (r.about.isNotEmpty) ...[
                  TextSpan(text: '\nFor ', style: TextStyle(color: c.muted)),
                  TextSpan(text: r.about, style: const TextStyle(fontWeight: FontWeight.w600)),
                ],
              ],
            ),
            style: t.bodyMedium,
          ),
          Divider(height: 20, color: c.hairline),
          for (final (label, value) in r.lines) line(label, r.money(value)),
          Divider(height: 20, color: c.hairline),
          if (r.net case (final label, final value)) ...[
            line(label, Fmt.money(value), style: t.bodyLarge?.copyWith(fontWeight: FontWeight.w700)),
            Divider(height: 20, color: c.hairline),
          ],
          line(r.amountLabel, Fmt.money(r.amount), style: t.titleMedium?.copyWith(fontWeight: FontWeight.w800, color: c.inText)),
          line(
            r.outstandingLabel,
            Fmt.money(r.outstanding),
            style: t.bodyMedium?.copyWith(fontWeight: FontWeight.w700, color: r.outstanding >= 0.005 ? c.outText : null),
          ),
          if (r.outstanding >= 0.005 && r.outstandingFor.isNotEmpty)
            Text('For ${r.outstandingFor}', style: t.bodySmall?.copyWith(color: c.muted)),
          if (r.outstanding < 0.005 && r.paidUpTo != null)
            Text('Paid up to ${r.paidUpTo}', style: t.bodySmall?.copyWith(color: c.muted)),
          if (r.note.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text('Note: ${r.note}', style: t.bodySmall),
          ],
        ],
      ),
    );
  }
}
