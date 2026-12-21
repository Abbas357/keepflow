import 'package:flutter/foundation.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../core/utils/formatters.dart';
import 'receipt.dart';

export 'receipt.dart';

class ReceiptPdf {
  ReceiptPdf._();

  static final _theme = pw.ThemeData.withFont(base: pw.Font.helvetica(), bold: pw.Font.helveticaBold());
  static const _muted = PdfColor.fromInt(0xFF57534E);
  static const _rule = PdfColor.fromInt(0xFFD6D3D1);

  static Future<Uint8List> build(MoneyReceipt r) async {
    final doc = pw.Document(title: '${r.title} ${r.number}', author: r.issuer);
    const small = pw.TextStyle(fontSize: 9, color: _muted);
    const body = pw.TextStyle(fontSize: 10.5);
    final bold = pw.TextStyle(fontSize: 10.5, fontWeight: pw.FontWeight.bold);

    pw.Widget row(String a, String b, {pw.TextStyle? style}) => pw.Padding(
      padding: const pw.EdgeInsets.symmetric(vertical: 4),
      child: pw.Row(
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        children: [
          pw.Expanded(child: pw.Text(a, style: style ?? body)),
          pw.SizedBox(width: 12),
          pw.Text(b, style: style ?? body),
        ],
      ),
    );
    pw.Widget field(String label, String value) => pw.Padding(
      padding: const pw.EdgeInsets.only(bottom: 6),
      child: pw.Row(
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        children: [
          pw.SizedBox(width: 92, child: pw.Text(label, style: small)),
          pw.Expanded(child: pw.Text(value, style: bold)),
        ],
      ),
    );
    pw.Widget rule() => pw.Divider(height: 14, thickness: 0.7, color: _rule);

    doc.addPage(
      pw.Page(
        theme: _theme,
        pageFormat: PdfPageFormat.a5.copyWith(marginLeft: 34, marginRight: 34, marginTop: 34, marginBottom: 34),
        build: (_) => pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.stretch,
          children: [
            pw.Row(
              crossAxisAlignment: pw.CrossAxisAlignment.start,
              children: [
                pw.Expanded(
                  child: pw.Column(
                    crossAxisAlignment: pw.CrossAxisAlignment.start,
                    children: [
                      pw.Text(r.issuer, style: pw.TextStyle(fontSize: 15, fontWeight: pw.FontWeight.bold)),
                      for (final l in r.issuerLines)
                        if (l.trim().isNotEmpty) pw.Text(l, style: small),
                    ],
                  ),
                ),
                pw.Column(
                  crossAxisAlignment: pw.CrossAxisAlignment.end,
                  children: [
                    pw.Text(r.title.toUpperCase(), style: pw.TextStyle(fontSize: 11, fontWeight: pw.FontWeight.bold, letterSpacing: 1)),
                    pw.Text(r.number, style: small),
                    pw.Text(Fmt.dayShort(r.date), style: small),
                  ],
                ),
              ],
            ),
            pw.SizedBox(height: 18),
            field(r.payerLabel, r.payerPhone.isEmpty ? r.payer : '${r.payer}  (${r.payerPhone})'),
            if (r.about.isNotEmpty) field('For', r.about),
            pw.SizedBox(height: 8),
            rule(),
            for (final (label, value) in r.lines) row(label, r.money(value)),
            rule(),
            if (r.net case (final label, final value)) ...[row(label, Fmt.money(value), style: bold), rule()],
            row(r.amountLabel, Fmt.money(r.amount), style: pw.TextStyle(fontSize: 13, fontWeight: pw.FontWeight.bold)),
            row(r.outstandingLabel, r.outstanding < 0.005 ? Fmt.money(0) : Fmt.money(r.outstanding), style: bold),
            if (r.outstanding >= 0.005 && r.outstandingFor.isNotEmpty) pw.Text('For ${r.outstandingFor}', style: small),
            if (r.outstanding < 0.005 && r.paidUpTo != null) pw.Text('Paid up to ${r.paidUpTo}', style: small),
            if (r.note.isNotEmpty) ...[
              pw.SizedBox(height: 12),
              pw.Text('Note: ${r.note}', style: body),
            ],
            pw.Spacer(),
            pw.Row(
              crossAxisAlignment: pw.CrossAxisAlignment.end,
              children: [
                pw.Expanded(child: pw.Text('Thank you', style: small)),
                pw.Column(
                  crossAxisAlignment: pw.CrossAxisAlignment.center,
                  children: [
                    pw.Container(width: 140, height: 0.7, color: _muted),
                    pw.SizedBox(height: 4),
                    pw.Text('Received by', style: small),
                  ],
                ),
              ],
            ),
          ],
        ),
      ),
    );
    return doc.save();
  }
}
