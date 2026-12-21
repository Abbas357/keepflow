import 'dart:typed_data';

import '../core/utils/formatters.dart';
import '../data/models/models.dart';

class ReportProfile {
  final String name;
  final String address;
  final String phone;

  final Uint8List? logo;

  const ReportProfile({this.name = '', this.address = '', this.phone = '', this.logo});
}

class ReportSection {
  final String accountName;
  final List<Entry> entries;
  final double opening;
  const ReportSection(this.accountName, this.entries, {this.opening = 0});
}

String reportCsv(List<ReportSection> sections) {
  String q(String s) => '"${s.replaceAll('"', '""')}"';
  final b = StringBuffer('Account,Date,Time,Type,Amount,Notes\n');
  for (final s in sections) {
    final sorted = [...s.entries]..sort((a, b) => a.occurredAt.compareTo(b.occurredAt));
    for (final e in sorted) {
      b.writeln([
        q(s.accountName),
        Fmt.dayShort(e.occurredAt),
        Fmt.time(e.occurredAt),
        e.isIn ? 'Cash In' : 'Cash Out',
        e.amount.toStringAsFixed(2),
        q(e.note),
      ].join(','));
    }
  }
  return b.toString();
}
