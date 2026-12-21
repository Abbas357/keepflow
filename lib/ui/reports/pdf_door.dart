import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../../data/models/models.dart';
import '../../services/receipt.dart';
import '../../services/report.dart';
import '../../services/report_table.dart';
import '../../state/booking_paper.dart';
import '../../state/invoice_paper.dart';
import '../../state/project.dart';
import '../widgets/part.dart';
import 'pdf_room.dart' deferred as room;

typedef PdfMaker = Future<Uint8List> Function();

/// The one way to `pdf`, `printing` and `image`: nothing else imports them, so the web fetches them when a button here is first pressed.
class Pdf {
  Pdf._();

  static final part = Part(room.loadLibrary);

  static Future<void> print(BuildContext context, String name, PdfMaker make) async {
    if (!await loadPart(context, part)) return;
    final bytes = await make();
    await room.printPdf(name, bytes);
  }

  static Future<void> preview(BuildContext context, String title, PdfMaker make) async {
    if (!await loadPart(context, part)) return;
    final bytes = await make();
    if (!context.mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => room.PdfPreviewPage(bytes: bytes, title: title, fileName: '${slug(title)}.pdf'),
      ),
    );
  }

  static String slug(String s) =>
      s.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), '_').replaceAll(RegExp(r'^_|_$'), '');

  static PdfMaker report({
    required String title,
    required String periodLabel,
    required ReportProfile profile,
    required List<ReportSection> sections,
    bool includeSummary = false,
  }) => () => room.PdfReport.build(
    title: title,
    periodLabel: periodLabel,
    profile: profile,
    sections: sections,
    includeSummary: includeSummary,
  );

  static PdfMaker doc(ReportDoc report, ReportProfile profile) => () => room.PdfReport.doc(report, profile);

  static PdfMaker receipt(MoneyReceipt receipt) => () => room.ReceiptPdf.build(receipt);

  static PdfMaker shopReceipt({
    required String shopName,
    required ShopDetails details,
    required ShopSale sale,
    String? customer,
  }) => () => room.ShopPdf.receipt(shopName: shopName, details: details, sale: sale, customer: customer);

  static PdfMaker shopLabels(List<({ShopProduct product, int copies})> items) => () => room.ShopPdf.labels(items);

  static PdfMaker projectSummary(
    ProjectBook book, {
    required String name,
    required String issuer,
    List<String> issuerLines = const [],
  }) => () => room.ProjectPdf.summary(book, name: name, issuer: issuer, issuerLines: issuerLines);

  static PdfMaker projectStatement(ProjectStatement statement) => () => room.ProjectPdf.statement(statement);

  static PdfMaker invoice(InvoicePaper paper) => () => room.InvoicePdf.invoice(paper);

  static PdfMaker invoiceStatement(CustomerStatement statement) => () => room.InvoicePdf.statement(statement);

  static PdfMaker booking(BookingPaper paper) => () => room.BookingPdf.paper(paper);
}
