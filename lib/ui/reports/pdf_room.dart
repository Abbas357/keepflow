import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:printing/printing.dart';

export '../../services/booking_pdf.dart';
export '../../services/invoice_pdf.dart';
export '../../services/pdf_report.dart';
export '../../services/project_pdf.dart';
export '../../services/receipt_pdf.dart';
export '../../services/shop_pdf.dart';

Future<void> printPdf(String name, Uint8List bytes) => Printing.layoutPdf(name: name, onLayout: (_) async => bytes);

class PdfPreviewPage extends StatelessWidget {
  final Uint8List bytes;
  final String title;
  final String fileName;

  const PdfPreviewPage({super.key, required this.bytes, required this.title, required this.fileName});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(title)),
      body: PdfPreview(
        build: (_) async => bytes,
        canChangeOrientation: false,
        canChangePageFormat: false,
        canDebug: false,
        pdfFileName: fileName,
      ),
    );
  }
}
