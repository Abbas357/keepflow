import '../core/utils/formatters.dart';

/// The same on every device, as it comes from the id.
String receiptNumber(String id) => 'R-${id.replaceAll('-', '').substring(0, 8).toUpperCase()}';

class MoneyReceipt {
  final String title;
  final String number;
  final DateTime date;

  final String issuer;

  final List<String> issuerLines;

  final String payerLabel;
  final String payer;
  final String payerPhone;

  final String about;

  final List<(String, double)> lines;

  final bool signed;

  final (String, double)? net;
  final String amountLabel;
  final double amount;
  final String outstandingLabel;

  final double outstanding;

  final String outstandingFor;

  final String? paidUpTo;
  final String note;

  const MoneyReceipt({
    required this.title,
    required this.number,
    required this.date,
    required this.issuer,
    this.issuerLines = const [],
    this.payerLabel = 'Received from',
    required this.payer,
    this.payerPhone = '',
    this.about = '',
    required this.lines,
    this.signed = false,
    this.net,
    this.amountLabel = 'Total received',
    required this.amount,
    this.outstandingLabel = 'Still outstanding',
    required this.outstanding,
    this.outstandingFor = '',
    this.paidUpTo,
    this.note = '',
  });

  String get outstandingText {
    if (outstanding < 0.005) return paidUpTo == null ? 'Nothing' : 'Nothing, paid up to $paidUpTo';
    return outstandingFor.isEmpty ? Fmt.money(outstanding) : '${Fmt.money(outstanding)} for $outstandingFor';
  }

  String money(double v) => Fmt.money(v, signed: signed);

  String get text {
    final b = StringBuffer()
      ..writeln(issuer)
      ..writeln('$title $number, ${Fmt.dayShort(date)}')
      ..writeln()
      ..writeln('$payerLabel $payer');
    if (about.isNotEmpty) b.writeln('For $about');
    b.writeln();
    for (final (label, value) in lines) {
      b.writeln('$label: ${money(value)}');
    }
    if (net case (final label, final value)) b.writeln('$label: ${Fmt.money(value)}');
    b
      ..writeln('$amountLabel: ${Fmt.money(amount)}')
      ..writeln('$outstandingLabel: $outstandingText');
    if (note.isNotEmpty) b.writeln('Note: $note');
    b
      ..writeln()
      ..write('Thank you');
    return b.toString();
  }
}
