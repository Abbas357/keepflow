import 'package:flutter/foundation.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../core/utils/formatters.dart';
import '../data/models/models.dart';
import '../state/shop.dart';

class ShopPdf {
  ShopPdf._();

  static final _theme = pw.ThemeData.withFont(base: pw.Font.helvetica(), bold: pw.Font.helveticaBold());

  static Future<Uint8List> receipt({
    required String shopName,
    required ShopDetails details,
    required ShopSale sale,
    String? customer,
  }) async {
    final doc = pw.Document(title: 'Receipt ${sale.number}', author: shopName);
    const small = pw.TextStyle(fontSize: 8);
    final bold = pw.TextStyle(fontSize: 9, fontWeight: pw.FontWeight.bold);
    pw.Widget row(String a, String b, {pw.TextStyle? style}) => pw.Padding(
      padding: const pw.EdgeInsets.symmetric(vertical: 1),
      child: pw.Row(
        children: [
          pw.Expanded(child: pw.Text(a, style: style ?? const pw.TextStyle(fontSize: 9))),
          pw.Text(b, style: style ?? const pw.TextStyle(fontSize: 9)),
        ],
      ),
    );
    pw.Widget rule() => pw.Padding(
      padding: const pw.EdgeInsets.symmetric(vertical: 5),
      child: pw.Divider(height: 1, thickness: 0.6, borderStyle: pw.BorderStyle.dashed),
    );

    doc.addPage(
      pw.Page(
        theme: _theme,
        pageFormat: PdfPageFormat.roll80.copyWith(marginLeft: 12, marginRight: 12, marginTop: 14, marginBottom: 14),
        build: (_) => pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.stretch,
          children: [
            pw.Center(
              child: pw.Text(shopName, style: pw.TextStyle(fontSize: 13, fontWeight: pw.FontWeight.bold)),
            ),
            if (details.address.isNotEmpty)
              pw.Center(
                child: pw.Text(details.address, style: small, textAlign: pw.TextAlign.center),
              ),
            if (details.phone.isNotEmpty) pw.Center(child: pw.Text(details.phone, style: small)),
            pw.SizedBox(height: 6),
            row('Receipt ${sale.number}', Fmt.stamp(sale.occurredAt), style: small),
            if (customer != null) row('Customer', customer, style: small),
            rule(),
            for (final l in sale.lines) ...[
              pw.Text(l.name, style: const pw.TextStyle(fontSize: 9)),
              row(
                '  ${qtyText(l.quantity)} ${l.unit == ShopUnit.piece ? 'x' : l.unit.short} ${Fmt.money(l.price)}',
                Fmt.money(l.total),
              ),
            ],
            rule(),
            if (sale.discount > 0) ...[
              row('Subtotal', Fmt.money(sale.subtotal)),
              row('Discount', '-${Fmt.money(sale.discount)}'),
            ],
            row('Total', Fmt.money(sale.total), style: pw.TextStyle(fontSize: 11, fontWeight: pw.FontWeight.bold)),
            if (sale.paid > 0) row('Paid by ${sale.method.label.toLowerCase()}', Fmt.money(sale.paid)),
            if (sale.method == PayMethod.cash && sale.received > sale.paid) ...[
              row('Cash received', Fmt.money(sale.received)),
              row('Change', Fmt.money(sale.change), style: bold),
            ],
            if (sale.onCredit) ...[
              row('On credit', Fmt.money(sale.owed), style: bold),
              if (sale.dueOn != null) row('Due', Fmt.dayShort(sale.dueOn!)),
            ],
            if (sale.returns.isNotEmpty) ...[
              rule(),
              pw.Text('Returned', style: bold),
              for (final m in sale.returns)
                row(
                  '  ${qtyText(m.quantity)} x ${sale.lines.where((l) => l.id == m.lineId).firstOrNull?.name ?? ''}',
                  '-${Fmt.money(m.refund)}',
                ),
            ],
            rule(),
            pw.Center(
              child: pw.Text(
                details.footer.isEmpty ? 'Thank you' : details.footer,
                style: small,
                textAlign: pw.TextAlign.center,
              ),
            ),
          ],
        ),
      ),
    );
    return doc.save();
  }

  /// A 13 digit code prints as EAN-13, anything else as Code 128.
  static Future<Uint8List> labels(List<({ShopProduct product, int copies})> items) async {
    final doc = pw.Document(title: 'Price labels');
    final all = [
      for (final i in items)
        for (var n = 0; n < i.copies; n++) i.product,
    ];
    doc.addPage(
      pw.MultiPage(
        theme: _theme,
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.all(24),
        build: (_) => [
          pw.Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final p in all)
                pw.Container(
                  width: 174,
                  height: 92,
                  padding: const pw.EdgeInsets.all(6),
                  decoration: pw.BoxDecoration(
                    border: pw.Border.all(color: PdfColors.grey400, width: 0.5),
                    borderRadius: const pw.BorderRadius.all(pw.Radius.circular(4)),
                  ),
                  child: pw.Column(
                    crossAxisAlignment: pw.CrossAxisAlignment.stretch,
                    children: [
                      pw.Text(p.name, maxLines: 1, style: pw.TextStyle(fontSize: 9, fontWeight: pw.FontWeight.bold)),
                      pw.Text(
                        p.unit == ShopUnit.piece ? Fmt.money(p.price) : '${Fmt.money(p.price)} / ${p.unit.short}',
                        style: pw.TextStyle(fontSize: 12, fontWeight: pw.FontWeight.bold),
                      ),
                      pw.SizedBox(height: 3),
                      pw.Expanded(
                        child: switch (_barcode(p.barcode)) {
                          null => pw.Text(p.barcode, style: const pw.TextStyle(fontSize: 9)),
                          final b => pw.BarcodeWidget(
                            barcode: b,
                            data: p.barcode,
                            textStyle: const pw.TextStyle(fontSize: 7),
                          ),
                        },
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ],
      ),
    );
    return doc.save();
  }
}

pw.Barcode? _barcode(String code) {
  if (code.isEmpty) return null;
  if (isEan13(code)) return pw.Barcode.ean13();
  final b = pw.Barcode.code128();
  return b.isValid(code) ? b : null;
}
