import '../core/utils/formatters.dart';

/// Everything a booking slip or a final bill prints, worked out once for the screen, the text and the PDF.
class BookingPaper {
  final String issuer;
  final List<String> issuerLines;

  /// After the return: the late and damage charges and the deposit given back.
  final bool finalBill;

  final String number;
  final DateTime date;
  final String customer;
  final List<String> customerLines;
  final String when;
  final String length;
  final String place;

  /// What, how it is charged, amount.
  final List<(String, String, double)> lines;

  final List<(String, double)> charges;
  final double discount;
  final double total;
  final double paid;
  final double balance;

  /// Deposit taken, given back and kept; all zero when there was none.
  final double depositTaken;
  final double depositBack;
  final double depositKept;
  final double depositDue;

  final String note;
  final String status;

  const BookingPaper({
    required this.issuer,
    required this.issuerLines,
    required this.finalBill,
    required this.number,
    required this.date,
    required this.customer,
    required this.customerLines,
    required this.when,
    required this.length,
    required this.place,
    required this.lines,
    required this.charges,
    required this.discount,
    required this.total,
    required this.paid,
    required this.balance,
    required this.depositTaken,
    required this.depositBack,
    required this.depositKept,
    required this.depositDue,
    required this.note,
    required this.status,
  });

  String get title => finalBill ? 'Final bill' : 'Booking slip';

  String get text {
    final b = StringBuffer()
      ..writeln(issuer)
      ..writeln('$title $number')
      ..writeln('For: $customer')
      ..writeln('When: $when ($length)');
    if (place.trim().isNotEmpty) b.writeln('Place: ${place.trim()}');
    b.writeln();
    for (final (what, how, amount) in lines) {
      b.writeln('$what, $how: ${Fmt.money(amount)}');
    }
    for (final (what, amount) in charges) {
      b.writeln('$what: ${Fmt.money(amount)}');
    }
    if (discount >= 0.005) b.writeln('Discount: -${Fmt.money(discount)}');
    b
      ..writeln('Total: ${Fmt.money(total)}')
      ..writeln('Paid: ${Fmt.money(paid)}')
      ..writeln('Balance: ${Fmt.money(balance)}');
    if (depositTaken >= 0.005) {
      b.writeln('Security deposit: ${Fmt.money(depositTaken)}');
      if (finalBill) {
        b.writeln('Deposit given back: ${Fmt.money(depositBack)}');
        if (depositKept >= 0.005) b.writeln('Deposit kept towards the bill: ${Fmt.money(depositKept)}');
      }
    } else if (depositDue >= 0.005) {
      b.writeln('Security deposit to pay: ${Fmt.money(depositDue)}');
    }
    if (note.trim().isNotEmpty) {
      b
        ..writeln()
        ..writeln(note.trim());
    }
    b
      ..writeln()
      ..write('Thank you');
    return b.toString();
  }
}
