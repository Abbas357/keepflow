import 'package:flutter/foundation.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../core/utils/formatters.dart';
import '../data/models/models.dart' show qtyText;
import '../state/invoice_paper.dart';

class InvoicePdf {
  InvoicePdf._();

  static final _theme = pw.ThemeData.withFont(base: pw.Font.helvetica(), bold: pw.Font.helveticaBold());
  static const _muted = PdfColor.fromInt(0xFF57534E);
  static const _rule = PdfColor.fromInt(0xFFD6D3D1);
  static const _shade = PdfColor.fromInt(0xFFF1F4F2);
  static const _brand = PdfColor.fromInt(0xFF0A7D48);
  static const _red = PdfColor.fromInt(0xFFC62828);

  static const _small = pw.TextStyle(fontSize: 9, color: _muted);
  static const _body = pw.TextStyle(fontSize: 10);
  static final _bold = pw.TextStyle(fontSize: 10, fontWeight: pw.FontWeight.bold);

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
            padding: const pw.EdgeInsets.only(bottom: 18),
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
                            if (l.trim().isNotEmpty) pw.Text(l.trim(), style: _small),
                        ],
                      ),
                    ),
                    pw.Column(
                      crossAxisAlignment: pw.CrossAxisAlignment.end,
                      children: [
                        pw.Text(
                          title.toUpperCase(),
                          style: pw.TextStyle(fontSize: 18, fontWeight: pw.FontWeight.bold, letterSpacing: 1.5, color: _brand),
                        ),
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

  static pw.Widget _sum(String label, String value, {bool strong = false, PdfColor? color}) => pw.Padding(
    padding: const pw.EdgeInsets.symmetric(vertical: 2.5),
    child: pw.Row(
      children: [
        pw.Expanded(child: pw.Text(label, style: strong ? _bold : _body)),
        pw.Text(
          value,
          style: pw.TextStyle(fontSize: strong ? 12 : 10, fontWeight: strong ? pw.FontWeight.bold : null, color: color),
        ),
      ],
    ),
  );

  static pw.Widget _party(String label, String name, List<String> lines) => pw.Column(
    crossAxisAlignment: pw.CrossAxisAlignment.start,
    children: [
      pw.Text(label.toUpperCase(), style: const pw.TextStyle(fontSize: 8, color: _muted, letterSpacing: 1)),
      pw.SizedBox(height: 3),
      pw.Text(name, style: pw.TextStyle(fontSize: 12, fontWeight: pw.FontWeight.bold)),
      for (final l in lines)
        if (l.trim().isNotEmpty) pw.Text(l.trim(), style: _small),
    ],
  );

  static Future<Uint8List> invoice(InvoicePaper p) async {
    final doc = pw.Document(title: '${p.title} ${p.number}'.trim(), author: p.issuer);
    final s = p.sums;
    doc.addPage(
      _page(
        issuer: p.issuer,
        issuerLines: p.issuerLines,
        title: p.title,
        under: [
          if (p.number.isNotEmpty) 'No. ${p.number}',
          'Date ${Fmt.dayShort(p.date)}',
          if (!p.estimate) 'Due ${Fmt.dayShort(p.due)}',
        ],
        build: () => [
          _party('Bill to', p.customer, p.customerLines),
          pw.SizedBox(height: 16),
          pw.TableHelper.fromTextArray(
            headers: ['What', 'Quantity', 'Price', 'Amount'],
            data: [
              for (final (what, q, price, amount) in p.lines) [what, qtyText(q), Fmt.money(price), Fmt.money(amount)],
            ],
            headerStyle: pw.TextStyle(fontSize: 9, fontWeight: pw.FontWeight.bold),
            cellStyle: const pw.TextStyle(fontSize: 10),
            headerDecoration: const pw.BoxDecoration(color: _shade),
            border: const pw.TableBorder(horizontalInside: pw.BorderSide(color: _rule, width: 0.5)),
            columnWidths: const {
              0: pw.FlexColumnWidth(),
              1: pw.FixedColumnWidth(60),
              2: pw.FixedColumnWidth(90),
              3: pw.FixedColumnWidth(96),
            },
            cellAlignments: const {
              0: pw.Alignment.centerLeft,
              1: pw.Alignment.centerRight,
              2: pw.Alignment.centerRight,
              3: pw.Alignment.centerRight,
            },
          ),
          pw.SizedBox(height: 10),
          pw.Row(
            crossAxisAlignment: pw.CrossAxisAlignment.start,
            children: [
              pw.Expanded(
                child: p.note.trim().isEmpty
                    ? pw.SizedBox()
                    : pw.Padding(
                        padding: const pw.EdgeInsets.only(right: 24, top: 4),
                        child: pw.Text(p.note.trim(), style: _body),
                      ),
              ),
              pw.SizedBox(
                width: 230,
                child: pw.Column(
                  children: [
                    if (s.discount > 0 || s.tax > 0) _sum('Subtotal', Fmt.money(s.subtotalAmount)),
                    if (s.discount > 0) _sum(p.discountLabel, '-${Fmt.money(s.discountAmount)}'),
                    if (s.tax > 0) _sum(p.taxLabel, Fmt.money(s.taxAmount)),
                    pw.Divider(height: 8, thickness: 0.7, color: _rule),
                    _sum('Total', Fmt.money(s.total), strong: true),
                    if (!p.estimate && p.paid >= 0.005) ...[
                      _sum('Paid', '-${Fmt.money(p.paid)}'),
                      pw.Divider(height: 8, thickness: 0.7, color: _rule),
                      _sum('Balance due', Fmt.money(p.balance), strong: true, color: p.balance >= 0.005 ? _red : null),
                    ],
                  ],
                ),
              ),
            ],
          ),
          if (p.footer.trim().isNotEmpty) ...[
            pw.SizedBox(height: 28),
            pw.Divider(height: 1, thickness: 0.5, color: _rule),
            pw.SizedBox(height: 8),
            pw.Text(p.footer.trim(), style: _small),
          ],
          if (p.estimate) ...[
            pw.SizedBox(height: 20),
            pw.Text('This is an estimate, not a bill.', style: _small),
          ],
        ],
      ),
    );
    return doc.save();
  }

  static Future<Uint8List> statement(CustomerStatement s) async {
    final doc = pw.Document(title: 'Statement for ${s.customer}', author: s.issuer);
    doc.addPage(
      _page(
        issuer: s.issuer,
        issuerLines: s.issuerLines,
        title: 'Statement',
        under: [Fmt.dayShort(s.date)],
        build: () => [
          _party('To', s.customer, [s.customerPhone]),
          pw.SizedBox(height: 16),
          if (s.rows.isEmpty)
            pw.Text('No invoices yet.', style: _small)
          else
            pw.TableHelper.fromTextArray(
              headers: ['Date', 'What', 'Charged', 'Paid', 'Owed'],
              data: [
                for (final (day, what, charged, paid, owed) in s.rows)
                  [
                    Fmt.dayShort(day),
                    what,
                    charged >= 0.005 ? Fmt.money(charged) : '',
                    paid >= 0.005 ? Fmt.money(paid) : '',
                    Fmt.money(owed),
                  ],
              ],
              headerStyle: pw.TextStyle(fontSize: 9, fontWeight: pw.FontWeight.bold),
              cellStyle: const pw.TextStyle(fontSize: 9),
              headerDecoration: const pw.BoxDecoration(color: _shade),
              border: const pw.TableBorder(horizontalInside: pw.BorderSide(color: _rule, width: 0.5)),
              columnWidths: const {
                0: pw.FixedColumnWidth(70),
                1: pw.FlexColumnWidth(),
                2: pw.FixedColumnWidth(80),
                3: pw.FixedColumnWidth(80),
                4: pw.FixedColumnWidth(86),
              },
              cellAlignments: const {
                0: pw.Alignment.centerLeft,
                1: pw.Alignment.centerLeft,
                2: pw.Alignment.centerRight,
                3: pw.Alignment.centerRight,
                4: pw.Alignment.centerRight,
              },
            ),
          pw.SizedBox(height: 14),
          pw.Align(
            alignment: pw.Alignment.centerRight,
            child: pw.SizedBox(
              width: 230,
              child: _sum('Owed now', Fmt.money(s.owed), strong: true, color: s.owed >= 0.005 ? _red : null),
            ),
          ),
          pw.SizedBox(height: 28),
          pw.Text('Thank you', style: _small),
        ],
      ),
    );
    return doc.save();
  }
}
