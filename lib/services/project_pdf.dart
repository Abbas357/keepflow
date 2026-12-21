import 'package:flutter/foundation.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../core/utils/formatters.dart';
import '../state/project.dart';

class ProjectPdf {
  ProjectPdf._();

  static final _theme = pw.ThemeData.withFont(base: pw.Font.helvetica(), bold: pw.Font.helveticaBold());
  static const _muted = PdfColor.fromInt(0xFF57534E);
  static const _rule = PdfColor.fromInt(0xFFD6D3D1);
  static const _shade = PdfColor.fromInt(0xFFF1F4F2);
  static const _red = PdfColor.fromInt(0xFFC62828);

  static const _small = pw.TextStyle(fontSize: 9, color: _muted);
  static const _body = pw.TextStyle(fontSize: 10);
  static final _bold = pw.TextStyle(fontSize: 10, fontWeight: pw.FontWeight.bold);
  static final _heading = pw.TextStyle(fontSize: 12, fontWeight: pw.FontWeight.bold);

  static pw.Document _doc(String title, String author) => pw.Document(title: title, author: author);

  static pw.MultiPage _page({
    required String issuer,
    required List<String> issuerLines,
    required String title,
    required List<String> under,
    required List<pw.Widget> Function() build,
  }) => pw.MultiPage(
    theme: _theme,
    pageFormat: PdfPageFormat.a4,
    margin: const pw.EdgeInsets.fromLTRB(40, 40, 40, 40),
    header: (ctx) => ctx.pageNumber > 1
        ? pw.SizedBox()
        : pw.Padding(
            padding: const pw.EdgeInsets.only(bottom: 16),
            child: pw.Column(
              children: [
                pw.Row(
                  crossAxisAlignment: pw.CrossAxisAlignment.start,
                  children: [
                    pw.Expanded(
                      child: pw.Column(
                        crossAxisAlignment: pw.CrossAxisAlignment.start,
                        children: [
                          pw.Text(issuer, style: pw.TextStyle(fontSize: 16, fontWeight: pw.FontWeight.bold)),
                          for (final l in issuerLines)
                            if (l.trim().isNotEmpty) pw.Text(l, style: _small),
                        ],
                      ),
                    ),
                    pw.Column(
                      crossAxisAlignment: pw.CrossAxisAlignment.end,
                      children: [
                        pw.Text(title.toUpperCase(), style: pw.TextStyle(fontSize: 12, fontWeight: pw.FontWeight.bold, letterSpacing: 1)),
                        for (final l in under) pw.Text(l, style: _small),
                      ],
                    ),
                  ],
                ),
                pw.SizedBox(height: 10),
                pw.Divider(height: 1, thickness: 0.8, color: _rule),
              ],
            ),
          ),
    footer: (ctx) => pw.Container(
      alignment: pw.Alignment.centerRight,
      margin: const pw.EdgeInsets.only(top: 12),
      child: pw.Text('Page ${ctx.pageNumber} of ${ctx.pagesCount}', style: const pw.TextStyle(fontSize: 8, color: _muted)),
    ),
    build: (_) => build(),
  );

  static pw.Widget _field(String label, String value) => pw.Padding(
    padding: const pw.EdgeInsets.only(bottom: 5),
    child: pw.Row(
      crossAxisAlignment: pw.CrossAxisAlignment.start,
      children: [
        pw.SizedBox(width: 90, child: pw.Text(label, style: _small)),
        pw.Expanded(child: pw.Text(value, style: _bold)),
      ],
    ),
  );

  static pw.Widget _title(String text) => pw.Padding(
    padding: const pw.EdgeInsets.only(top: 16, bottom: 6),
    child: pw.Text(text, style: _heading),
  );

  static pw.Widget _table(
    List<String> headers,
    List<List<String>> rows, {
    List<String>? total,
    Set<int> right = const {},
    Map<int, pw.TableColumnWidth> widths = const {},
    bool Function(int row, int col)? red,
  }) => pw.TableHelper.fromTextArray(
    headers: headers,
    data: [...rows, ?total],
    headerStyle: pw.TextStyle(fontSize: 9, fontWeight: pw.FontWeight.bold),
    cellStyle: const pw.TextStyle(fontSize: 9),
    headerDecoration: const pw.BoxDecoration(color: _shade),
    border: const pw.TableBorder(horizontalInside: pw.BorderSide(color: _rule, width: 0.5)),
    columnWidths: widths,
    cellAlignments: {for (var i = 0; i < headers.length; i++) i: right.contains(i) ? pw.Alignment.centerRight : pw.Alignment.centerLeft},
    textStyleBuilder: (col, _, row) {
      if (row == 0) return null;
      final last = total != null && row == rows.length + 1;
      final colour = red?.call(row - 1, col) ?? false ? _red : null;
      if (!last && colour == null) return null;
      return pw.TextStyle(fontSize: 9, fontWeight: last ? pw.FontWeight.bold : null, color: colour);
    },
  );

  static pw.Widget _stat(String label, String value, {PdfColor? color}) => pw.Expanded(
    child: pw.Container(
      padding: const pw.EdgeInsets.all(8),
      decoration: pw.BoxDecoration(border: pw.Border.all(color: _rule, width: 0.8), borderRadius: pw.BorderRadius.circular(4)),
      child: pw.Column(
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        children: [
          pw.Text(label, style: const pw.TextStyle(fontSize: 8, color: _muted)),
          pw.SizedBox(height: 2),
          pw.Text(value, style: pw.TextStyle(fontSize: 11, fontWeight: pw.FontWeight.bold, color: color)),
        ],
      ),
    ),
  );

  static pw.Widget _row(String a, String b, {pw.TextStyle? style}) => pw.Padding(
    padding: const pw.EdgeInsets.symmetric(vertical: 3),
    child: pw.Row(
      children: [
        pw.Expanded(child: pw.Text(a, style: style ?? _body)),
        pw.Text(b, style: style ?? _body),
      ],
    ),
  );

  static List<pw.Widget> _price(double first, List<(DateTime, String, double)> changes, double agreed) => [
    _title('Price'),
    _table(
      ['Date', 'What', 'Amount'],
      [
        ['', changes.isEmpty ? 'Price agreed' : 'Price first agreed', Fmt.money(first)],
        for (final (day, reason, amount) in changes) [Fmt.dayShort(day), reason, Fmt.money(amount, signed: true)],
      ],
      total: changes.isEmpty ? null : ['', 'Price agreed now', Fmt.money(agreed)],
      right: {2},
      widths: const {0: pw.FixedColumnWidth(80), 1: pw.FlexColumnWidth(), 2: pw.FixedColumnWidth(96)},
    ),
  ];

  static List<pw.Widget> _payments(List<(DateTime, String, double)> payments, double received) => [
    _title('Payments received'),
    if (payments.isEmpty)
      pw.Text('No payments received yet.', style: _small)
    else
      _table(
        ['Date', 'Note', 'Amount'],
        [
          for (final (day, note, amount) in payments) [Fmt.dayShort(day), note, Fmt.money(amount)],
        ],
        total: ['', 'Total received', Fmt.money(received)],
        right: {2},
        widths: const {0: pw.FixedColumnWidth(80), 1: pw.FlexColumnWidth(), 2: pw.FixedColumnWidth(96)},
      ),
  ];

  static Future<Uint8List> summary(
    ProjectBook b, {
    required String name,
    required String issuer,
    List<String> issuerLines = const [],
    DateTime? date,
  }) async {
    final p = b.project!;
    final on = date ?? DateTime.now();
    final doc = _doc('$name summary', issuer);
    final dates = [
      'Started ${Fmt.dayShort(p.startOn)}',
      if (p.endOn != null) 'End day ${Fmt.dayShort(p.endOn!)}',
      if (p.finishedOn != null) 'Finished ${Fmt.dayShort(p.finishedOn!)}',
    ].join('  ·  ');
    final expected = b.expectedProfit;
    doc.addPage(
      _page(
        issuer: issuer,
        issuerLines: issuerLines,
        title: 'Project summary',
        under: [Fmt.dayShort(on)],
        build: () => [
          _field('Project', name),
          if (b.clientName.isNotEmpty)
            _field('Client', b.client!.phone.isEmpty ? b.clientName : '${b.clientName}  (${b.client!.phone})'),
          _field('Dates', dates),
          pw.SizedBox(height: 10),
          pw.Row(
            children: [
              _stat('Agreed price', Fmt.money(b.agreed)),
              pw.SizedBox(width: 8),
              _stat('Received', Fmt.money(b.received)),
              pw.SizedBox(width: 8),
              _stat(b.toCome <= -0.005 ? 'Paid more than agreed' : 'Still to come', Fmt.money(b.toCome.abs())),
              pw.SizedBox(width: 8),
              _stat('Spent', Fmt.money(b.spent)),
            ],
          ),
          ..._price(b.firstPrice, [for (final c in b.changes) (c.occurredAt, c.reason, c.amount)], b.agreed),
          ..._payments([for (final r in b.receipts) (r.occurredAt, r.note, r.amount)], b.received),
          _title('Costs by heading'),
          if (b.byHeading.isEmpty)
            pw.Text('No costs yet.', style: _small)
          else
            _table(
              ['Heading', 'Planned', 'Spent', 'Left'],
              [
                for (final h in b.byHeading)
                  [
                    h.name,
                    h.budgeted ? Fmt.money(h.planned) : '',
                    Fmt.money(h.spent),
                    h.over ? 'Over by ${Fmt.money(h.overBy)}' : (h.budgeted ? Fmt.money(h.left) : ''),
                  ],
              ],
              total: [
                'Total',
                b.budgeted ? Fmt.money(b.budget) : '',
                Fmt.money(b.spent),
                b.overBudget >= 0.005
                    ? 'Over by ${Fmt.money(b.overBudget)}'
                    : (b.budgeted ? Fmt.money(b.budget - b.spent) : ''),
              ],
              right: {1, 2, 3},
              widths: const {0: pw.FlexColumnWidth(), 1: pw.FixedColumnWidth(90), 2: pw.FixedColumnWidth(90), 3: pw.FixedColumnWidth(110)},
              red: (row, col) => col == 3 && row < b.byHeading.length && b.byHeading[row].over,
            ),
          _title('Profit'),
          _row('Received', Fmt.money(b.received)),
          _row('Spent', Fmt.money(-b.spent)),
          pw.Divider(height: 10, thickness: 0.7, color: _rule),
          _row(
            b.finished ? 'Final profit' : 'Profit so far',
            Fmt.money(b.profit),
            style: pw.TextStyle(fontSize: 12, fontWeight: pw.FontWeight.bold, color: b.profit <= -0.005 ? _red : null),
          ),
          if (expected != null && !b.finished) _row('Expected profit (agreed price less the budget)', Fmt.money(expected)),
        ],
      ),
    );
    return doc.save();
  }

  static Future<Uint8List> statement(ProjectStatement s) async {
    final doc = _doc('Statement for ${s.project}', s.issuer);
    doc.addPage(
      _page(
        issuer: s.issuer,
        issuerLines: s.issuerLines,
        title: 'Statement',
        under: [Fmt.dayShort(s.date)],
        build: () => [
          if (s.client.isNotEmpty) _field('To', s.clientPhone.isEmpty ? s.client : '${s.client}  (${s.clientPhone})'),
          _field('For', s.project),
          ..._price(s.firstPrice, s.changes, s.agreed),
          ..._payments(s.payments, s.received),
          pw.SizedBox(height: 16),
          pw.Divider(height: 10, thickness: 0.7, color: _rule),
          _row('Price agreed', Fmt.money(s.agreed)),
          _row('Received', Fmt.money(-s.received)),
          pw.Divider(height: 10, thickness: 0.7, color: _rule),
          _row(s.dueLabel, Fmt.money(s.due.abs()), style: pw.TextStyle(fontSize: 13, fontWeight: pw.FontWeight.bold)),
          pw.SizedBox(height: 28),
          pw.Text('Thank you', style: _small),
        ],
      ),
    );
    return doc.save();
  }
}
