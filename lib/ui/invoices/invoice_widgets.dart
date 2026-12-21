import 'package:flutter/material.dart';

import '../../core/theme/app_theme.dart';
import '../../state/invoices.dart';
import '../dues/due_widgets.dart';

export '../dues/due_widgets.dart';

const newInvoiceIcon = Icons.post_add_rounded;

({Color collect, Color add}) invoiceColors(BuildContext context) => dueColors(context);

Color invoiceStatusColor(BuildContext context, InvoiceStatus s) {
  final c = context.cash;
  return switch (s) {
    InvoiceStatus.overdue => c.outText,
    InvoiceStatus.partPaid => warnColor(context),
    InvoiceStatus.paid => c.inText,
    InvoiceStatus.estimate => Theme.of(context).colorScheme.primary,
    InvoiceStatus.unpaid || InvoiceStatus.cancelled => c.muted,
  };
}

IconData invoiceStatusIcon(InvoiceStatus s) => switch (s) {
  InvoiceStatus.overdue => Icons.error_outline_rounded,
  InvoiceStatus.partPaid => Icons.timelapse_rounded,
  InvoiceStatus.paid => Icons.check_circle_outline_rounded,
  InvoiceStatus.unpaid => Icons.radio_button_unchecked_rounded,
  InvoiceStatus.estimate => Icons.edit_note_rounded,
  InvoiceStatus.cancelled => Icons.block_rounded,
};

class InvoiceStatusPill extends StatelessWidget {
  final InvoiceState invoice;

  const InvoiceStatusPill(this.invoice, {super.key});

  @override
  Widget build(BuildContext context) {
    final s = invoice.status;
    final color = invoiceStatusColor(context, s);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(color: color.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(20)),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(invoiceStatusIcon(s), size: 14, color: color),
          const SizedBox(width: 4),
          Flexible(
            child: Text(
              invoice.statusLabel,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: color),
            ),
          ),
        ],
      ),
    );
  }
}

/// The page with the number on it, in the colour of how it stands.
class InvoiceBadge extends StatelessWidget {
  final InvoiceState invoice;
  final double size;

  const InvoiceBadge(this.invoice, {super.key, this.size = 42});

  @override
  Widget build(BuildContext context) {
    final color = invoiceStatusColor(context, invoice.status);
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(color: color.withValues(alpha: 0.13), borderRadius: BorderRadius.circular(size * 0.3)),
      child: Icon(
        invoice.invoice.estimate ? Icons.edit_document : Icons.receipt_long_rounded,
        size: size * 0.5,
        color: color,
      ),
    );
  }
}

/// A sum on its own line: a label on the left, money on the right.
class SumLine extends StatelessWidget {
  final String label;
  final String value;
  final bool strong;
  final Color? color;

  const SumLine(this.label, this.value, {super.key, this.strong = false, this.color});

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final style = strong ? t.titleMedium : t.bodyMedium;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        children: [
          Expanded(child: Text(label, style: style?.copyWith(fontWeight: strong ? FontWeight.w700 : null))),
          Text(value, style: moneyStyle(style, weight: strong ? FontWeight.w800 : FontWeight.w600, color: color)),
        ],
      ),
    );
  }
}
