import 'dart:math' as math;

import '../core/utils/formatters.dart';
import '../data/models/models.dart';

int _cents(num v) => (v * 100).round();

double _money(int cents) => cents / 100;

typedef LineDraft = ({String what, double quantity, double price});

/// The money of an invoice, in whole cents: each line, then the discount, then tax on what is left.
class InvoiceSums {
  final int subtotal;
  final int discount;
  final int tax;

  const InvoiceSums._(this.subtotal, this.discount, this.tax);

  factory InvoiceSums.of(
    Iterable<LineDraft> lines, {
    double discount = 0,
    DiscountKind kind = DiscountKind.amount,
    double taxPercent = 0,
  }) {
    final subtotal = lines.fold(0, (s, l) => s + _cents(l.quantity * l.price));
    final off = kind == DiscountKind.percent ? (subtotal * math.min(discount, 100) / 100).round() : _cents(discount);
    final cut = math.min(math.max(off, 0), subtotal);
    final tax = ((subtotal - cut) * taxPercent / 100).round();
    return InvoiceSums._(subtotal, cut, tax);
  }

  double get subtotalAmount => _money(subtotal);
  double get discountAmount => _money(discount);
  double get taxAmount => _money(tax);
  double get total => _money(subtotal - discount + tax);
}

/// Everything an invoice or estimate prints, worked out once for the screen and the PDF.
class InvoicePaper {
  final String issuer;
  final List<String> issuerLines;
  final bool estimate;
  final String number;
  final DateTime date;
  final DateTime due;
  final String customer;
  final List<String> customerLines;
  final List<(String, double, double, double)> lines;
  final InvoiceSums sums;
  final String discountLabel;
  final String taxLabel;
  final double paid;
  final double balance;
  final String note;
  final String footer;
  final String status;

  const InvoicePaper({
    required this.issuer,
    required this.issuerLines,
    required this.estimate,
    required this.number,
    required this.date,
    required this.due,
    required this.customer,
    required this.customerLines,
    required this.lines,
    required this.sums,
    required this.discountLabel,
    required this.taxLabel,
    required this.paid,
    required this.balance,
    required this.note,
    required this.footer,
    required this.status,
  });

  String get title => estimate ? 'Estimate' : 'Invoice';
}

/// A customer's invoices and payments in date order, with what they owe after each.
class CustomerStatement {
  final String issuer;
  final List<String> issuerLines;
  final String customer;
  final String customerPhone;
  final DateTime date;

  /// Day, what, charged, paid, owed after it.
  final List<(DateTime, String, double, double, double)> rows;

  final double owed;

  const CustomerStatement({
    required this.issuer,
    required this.issuerLines,
    required this.customer,
    required this.customerPhone,
    required this.date,
    required this.rows,
    required this.owed,
  });

  String get text {
    final b = StringBuffer()
      ..writeln(issuer)
      ..writeln('Statement for $customer, ${Fmt.yearDay(date)}')
      ..writeln();
    for (final (day, what, charged, paid, _) in rows) {
      b.writeln('${Fmt.dayShort(day)}  $what: ${charged >= 0.005 ? Fmt.money(charged) : '-${Fmt.money(paid)}'}');
    }
    b
      ..writeln()
      ..write('Owed now: ${Fmt.money(owed)}');
    return b.toString();
  }
}

