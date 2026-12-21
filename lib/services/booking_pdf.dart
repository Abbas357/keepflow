import 'package:flutter/foundation.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../core/utils/formatters.dart';
import '../state/booking_paper.dart';

class BookingPdf {
  BookingPdf._();

  static final _theme = pw.ThemeData.withFont(base: pw.Font.helvetica(), bold: pw.Font.helveticaBold());
  static const _muted = PdfColor.fromInt(0xFF57534E);
  static const _rule = PdfColor.fromInt(0xFFD6D3D1);
  static const _shade = PdfColor.fromInt(0xFFF1F4F2);
  static const _brand = PdfColor.fromInt(0xFF0A7D48);
  static const _red = PdfColor.fromInt(0xFFC62828);

  static const _small = pw.TextStyle(fontSize: 9, color: _muted);
  static const _body = pw.TextStyle(fontSize: 10);
  static final _bold = pw.TextStyle(fontSize: 10, fontWeight: pw.FontWeight.bold);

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

  static pw.Widget _fact(String label, String value) => pw.Padding(
    padding: const pw.EdgeInsets.only(bottom: 4),
    child: pw.Column(
      crossAxisAlignment: pw.CrossAxisAlignment.start,
      children: [
        pw.Text(label.toUpperCase(), style: const pw.TextStyle(fontSize: 8, color: _muted, letterSpacing: 1)),
        pw.SizedBox(height: 2),
        pw.Text(value, style: _bold),
      ],
    ),
  );

  /// A booking slip, or after the return the final bill with its late and damage charges and the deposit given back.
  static Future<Uint8List> paper(BookingPaper p) async {
    final doc = pw.Document(title: '${p.title} ${p.number}', author: p.issuer);
    doc.addPage(
      pw.MultiPage(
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
                              pw.Text(p.issuer, style: pw.TextStyle(fontSize: 16, fontWeight: pw.FontWeight.bold)),
                              for (final l in p.issuerLines)
                                if (l.trim().isNotEmpty) pw.Text(l.trim(), style: _small),
                            ],
                          ),
                        ),
                        pw.Column(
                          crossAxisAlignment: pw.CrossAxisAlignment.end,
                          children: [
                            pw.Text(
                              p.title.toUpperCase(),
                              style: pw.TextStyle(fontSize: 18, fontWeight: pw.FontWeight.bold, letterSpacing: 1.5, color: _brand),
                            ),
                            pw.Text('No. ${p.number}', style: _small),
                            pw.Text('Date ${Fmt.dayShort(p.date)}', style: _small),
                            pw.Text(p.status, style: _small),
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
        build: (_) => [
          pw.Row(
            crossAxisAlignment: pw.CrossAxisAlignment.start,
            children: [
              pw.Expanded(
                child: pw.Column(
                  crossAxisAlignment: pw.CrossAxisAlignment.start,
                  children: [
                    _fact('Customer', p.customer),
                    for (final l in p.customerLines)
                      if (l.trim().isNotEmpty) pw.Text(l.trim(), style: _small),
                  ],
                ),
              ),
              pw.Expanded(
                child: pw.Column(
                  crossAxisAlignment: pw.CrossAxisAlignment.start,
                  children: [
                    _fact('When', '${p.when} (${p.length})'),
                    if (p.place.trim().isNotEmpty) _fact('Place', p.place.trim()),
                  ],
                ),
              ),
            ],
          ),
          pw.SizedBox(height: 16),
          pw.TableHelper.fromTextArray(
            headers: ['What', 'How', 'Amount'],
            data: [
              for (final (what, how, amount) in p.lines) [what, how, Fmt.money(amount)],
              for (final (what, amount) in p.charges) [what, '', Fmt.money(amount)],
            ],
            headerStyle: pw.TextStyle(fontSize: 9, fontWeight: pw.FontWeight.bold),
            cellStyle: const pw.TextStyle(fontSize: 10),
            headerDecoration: const pw.BoxDecoration(color: _shade),
            border: const pw.TableBorder(horizontalInside: pw.BorderSide(color: _rule, width: 0.5)),
            columnWidths: const {0: pw.FlexColumnWidth(2), 1: pw.FlexColumnWidth(3), 2: pw.FixedColumnWidth(96)},
            cellAlignments: const {0: pw.Alignment.centerLeft, 1: pw.Alignment.centerLeft, 2: pw.Alignment.centerRight},
          ),
          pw.SizedBox(height: 10),
          pw.Row(
            crossAxisAlignment: pw.CrossAxisAlignment.start,
            children: [
              pw.Expanded(
                child: p.note.trim().isEmpty
                    ? pw.SizedBox()
                    : pw.Padding(padding: const pw.EdgeInsets.only(right: 24, top: 4), child: pw.Text(p.note.trim(), style: _body)),
              ),
              pw.SizedBox(
                width: 240,
                child: pw.Column(
                  children: [
                    if (p.discount >= 0.005) _sum('Discount', '-${Fmt.money(p.discount)}'),
                    _sum('Total', Fmt.money(p.total), strong: true),
                    _sum('Paid so far', '-${Fmt.money(p.paid)}'),
                    pw.Divider(height: 8, thickness: 0.7, color: _rule),
                    _sum('Balance', Fmt.money(p.balance), strong: true, color: p.balance >= 0.005 ? _red : null),
                    if (p.depositTaken >= 0.005) ...[
                      pw.SizedBox(height: 10),
                      _sum('Security deposit held', Fmt.money(p.depositTaken)),
                      if (p.finalBill) ...[
                        _sum('Deposit given back', Fmt.money(p.depositBack)),
                        if (p.depositKept >= 0.005) _sum('Kept towards the bill', Fmt.money(p.depositKept)),
                      ],
                    ] else if (p.depositDue >= 0.005) ...[
                      pw.SizedBox(height: 10),
                      _sum('Security deposit to pay', Fmt.money(p.depositDue)),
                    ],
                  ],
                ),
              ),
            ],
          ),
          pw.SizedBox(height: 28),
          pw.Text(
            p.finalBill
                ? 'Thank you.'
                : 'The security deposit is not part of the bill: it is given back on return, less any charge for damage or missing things.',
            style: _small,
          ),
        ],
      ),
    );
    return doc.save();
  }
}
