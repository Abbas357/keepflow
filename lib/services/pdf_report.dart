import 'dart:typed_data';

import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../core/utils/formatters.dart';
import '../state/ledger_controller.dart';
import 'report.dart';
import 'report_table.dart';

export 'report.dart';
export 'report_table.dart';

class PdfReport {
  PdfReport._();

  static const _green = PdfColor.fromInt(0xFF15803D);
  static const _red = PdfColor.fromInt(0xFFC62828);
  static const _brand = PdfColor.fromInt(0xFF006B3C);
  static const _line = PdfColor.fromInt(0xFFDDDDDD);
  static const _muted = PdfColor.fromInt(0xFF666666);

  static Future<Uint8List> build({
    required String title,
    required String periodLabel,
    required ReportProfile profile,
    required List<ReportSection> sections,
    bool includeSummary = false,
  }) async {
    final doc = pw.Document(title: title, author: profile.name);
    final base = pw.ThemeData.withFont(
      base: pw.Font.helvetica(),
      bold: pw.Font.helveticaBold(),
    );

    doc.addPage(
      pw.MultiPage(
        theme: base,
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.fromLTRB(32, 32, 32, 36),
        header: (ctx) => ctx.pageNumber == 1 ? _header(title, periodLabel, profile) : pw.SizedBox(),
        footer: (ctx) => pw.Container(
          alignment: pw.Alignment.centerRight,
          margin: const pw.EdgeInsets.only(top: 12),
          child: pw.Text(
            'Cash Flow  |  Generated ${Fmt.stamp(DateTime.now())}  |  Page ${ctx.pageNumber} of ${ctx.pagesCount}',
            style: const pw.TextStyle(fontSize: 8, color: _muted),
          ),
        ),
        build: (ctx) => [
          if (includeSummary && sections.length > 1) ...[
            _summaryTable(sections),
            pw.SizedBox(height: 18),
          ],
          for (final s in sections) ..._section(s, showName: sections.length > 1),
        ],
      ),
    );
    return doc.save();
  }

  static const _amber = PdfColor.fromInt(0xFFB45309);

  static PdfColor? _tone(ReportTone tone) => switch (tone) {
    ReportTone.plain => null,
    ReportTone.good => _green,
    ReportTone.bad => _red,
    ReportTone.warn => _amber,
    ReportTone.muted => _muted,
  };

  /// Every account type's report: a title, totals and tables.
  static Future<Uint8List> doc(ReportDoc report, ReportProfile profile) async {
    final doc = pw.Document(title: report.title, author: profile.name);
    final subtitle = [report.account, report.period].where((s) => s.isNotEmpty).join('  |  ');
    doc.addPage(
      pw.MultiPage(
        theme: pw.ThemeData.withFont(base: pw.Font.helvetica(), bold: pw.Font.helveticaBold()),
        // A table of many rounds or columns needs the page on its side.
        pageFormat: report.tables.any((t) => t.columns.length >= 8) ? PdfPageFormat.a4.landscape : PdfPageFormat.a4,
        margin: const pw.EdgeInsets.fromLTRB(32, 32, 32, 36),
        header: (ctx) => ctx.pageNumber == 1 ? _header(report.title, subtitle, profile) : pw.SizedBox(),
        footer: (ctx) => pw.Container(
          alignment: pw.Alignment.centerRight,
          margin: const pw.EdgeInsets.only(top: 12),
          child: pw.Text(
            'Cash Flow  |  Generated ${Fmt.stamp(DateTime.now())}  |  Page ${ctx.pageNumber} of ${ctx.pagesCount}',
            style: const pw.TextStyle(fontSize: 8, color: _muted),
          ),
        ),
        build: (ctx) => [
          for (var i = 0; i < report.totals.length; i += 4) ...[
            pw.Row(
              children: [
                for (var j = i; j < i + 4; j++) ...[
                  if (j > i) pw.SizedBox(width: 8),
                  if (j < report.totals.length)
                    _stat(report.totals[j].label, report.totals[j].value, _tone(report.totals[j].tone) ?? PdfColors.black)
                  else
                    pw.Expanded(child: pw.SizedBox()),
                ],
              ],
            ),
            pw.SizedBox(height: 8),
          ],
          pw.SizedBox(height: 6),
          for (final t in report.tables) ..._table(t),
        ],
      ),
    );
    return doc.save();
  }

  static List<pw.Widget> _table(ReportTable t) {
    final bold = pw.TextStyle(fontSize: 9, fontWeight: pw.FontWeight.bold);
    const plain = pw.TextStyle(fontSize: 9);
    pw.Widget cell(ReportCell c, int col, {bool total = false}) => pw.Padding(
      padding: const pw.EdgeInsets.symmetric(horizontal: 4, vertical: 4),
      child: pw.Text(
        c.text,
        textAlign: t.columns[col].number ? pw.TextAlign.right : pw.TextAlign.left,
        style: (total ? bold : plain).copyWith(color: _tone(c.tone)),
      ),
    );
    return [
      if (t.title.isNotEmpty)
        pw.Padding(
          padding: const pw.EdgeInsets.only(top: 4, bottom: 6),
          child: pw.Text(t.title, style: pw.TextStyle(fontSize: 12, fontWeight: pw.FontWeight.bold)),
        ),
      if (t.rows.isEmpty)
        pw.Text(t.empty, style: const pw.TextStyle(fontSize: 10, color: _muted))
      else
        pw.Table(
          border: const pw.TableBorder(horizontalInside: pw.BorderSide(color: _line, width: 0.5)),
          columnWidths: {0: const pw.IntrinsicColumnWidth(flex: 2)},
          defaultColumnWidth: const pw.IntrinsicColumnWidth(flex: 1),
          children: [
            pw.TableRow(
              repeat: true,
              decoration: const pw.BoxDecoration(color: PdfColor.fromInt(0xFFF1F4F2)),
              children: [
                for (final c in t.columns)
                  pw.Padding(
                    padding: const pw.EdgeInsets.symmetric(horizontal: 4, vertical: 5),
                    child: pw.Text(c.label, textAlign: c.number ? pw.TextAlign.right : pw.TextAlign.left, style: bold),
                  ),
              ],
            ),
            for (final row in t.rows)
              pw.TableRow(children: [for (final (i, c) in row.indexed) cell(c, i)]),
            if (t.total case final total?)
              pw.TableRow(
                decoration: const pw.BoxDecoration(border: pw.Border(top: pw.BorderSide(color: _brand, width: 0.8))),
                children: [for (final (i, c) in total.indexed) cell(c, i, total: true)],
              ),
          ],
        ),
      pw.SizedBox(height: 18),
    ];
  }

  static pw.Widget _header(String title, String period, ReportProfile p) {
    return pw.Column(
      crossAxisAlignment: pw.CrossAxisAlignment.start,
      children: [
        pw.Row(
          crossAxisAlignment: pw.CrossAxisAlignment.start,
          children: [
            if (p.logo != null) ...[
              pw.Image(pw.MemoryImage(p.logo!), width: 34, height: 34),
              pw.SizedBox(width: 10),
            ],
            pw.Expanded(
              child: pw.Column(
                crossAxisAlignment: pw.CrossAxisAlignment.start,
                children: [
                  pw.Text(
                    p.name.isEmpty ? 'Cash Flow' : p.name,
                    style: pw.TextStyle(fontSize: 16, fontWeight: pw.FontWeight.bold),
                  ),
                  if (p.address.isNotEmpty)
                    pw.Text(p.address, style: const pw.TextStyle(fontSize: 9, color: _muted)),
                  if (p.phone.isNotEmpty)
                    pw.Text(p.phone, style: const pw.TextStyle(fontSize: 9, color: _muted)),
                ],
              ),
            ),
            pw.Column(
              crossAxisAlignment: pw.CrossAxisAlignment.end,
              children: [
                pw.Text(title, style: pw.TextStyle(fontSize: 14, fontWeight: pw.FontWeight.bold, color: _brand)),
                pw.Text(period, style: const pw.TextStyle(fontSize: 9, color: _muted)),
              ],
            ),
          ],
        ),
        pw.SizedBox(height: 10),
        pw.Divider(color: _brand, thickness: 1.2),
        pw.SizedBox(height: 10),
      ],
    );
  }

  static pw.Widget _summaryTable(List<ReportSection> sections) {
    var ti = 0.0, to = 0.0;
    final rows = <List<String>>[];
    for (final s in sections) {
      final t = Totals.of(s.entries);
      ti += t.cashIn;
      to += t.cashOut;
      rows.add([s.accountName, Fmt.money(t.cashIn), Fmt.money(t.cashOut), Fmt.money(t.balance)]);
    }
    rows.add(['Total', Fmt.money(ti), Fmt.money(to), Fmt.money(ti - to)]);
    return pw.Column(
      crossAxisAlignment: pw.CrossAxisAlignment.start,
      children: [
        pw.Text('Summary', style: pw.TextStyle(fontSize: 12, fontWeight: pw.FontWeight.bold)),
        pw.SizedBox(height: 6),
        pw.TableHelper.fromTextArray(
          headers: ['Account', 'Cash In', 'Cash Out', 'Balance'],
          data: rows,
          headerStyle: pw.TextStyle(fontSize: 9, fontWeight: pw.FontWeight.bold),
          cellStyle: const pw.TextStyle(fontSize: 9),
          headerDecoration: const pw.BoxDecoration(color: PdfColor.fromInt(0xFFF1F4F2)),
          border: const pw.TableBorder(horizontalInside: pw.BorderSide(color: _line, width: 0.5)),
          cellAlignments: {
            0: pw.Alignment.centerLeft,
            1: pw.Alignment.centerRight,
            2: pw.Alignment.centerRight,
            3: pw.Alignment.centerRight,
          },
        ),
      ],
    );
  }

  static List<pw.Widget> _section(ReportSection s, {required bool showName}) {
    final sorted = [...s.entries]..sort((a, b) => a.occurredAt.compareTo(b.occurredAt));
    final tot = Totals.of(sorted);
    var running = s.opening;
    final rows = <List<String>>[];
    for (final e in sorted) {
      running += e.signed;
      rows.add([
        '${Fmt.dayShort(e.occurredAt)}\n${Fmt.time(e.occurredAt)}',
        e.title,
        e.isIn ? Fmt.number(e.amount) : '',
        e.isIn ? '' : Fmt.number(e.amount),
        Fmt.number(running),
      ]);
    }

    return [
      if (showName)
        pw.Padding(
          padding: const pw.EdgeInsets.only(top: 6, bottom: 6),
          child: pw.Text(s.accountName, style: pw.TextStyle(fontSize: 12, fontWeight: pw.FontWeight.bold)),
        ),
      pw.Row(
        children: [
          _stat('Total Cash In', Fmt.money(tot.cashIn), _green),
          pw.SizedBox(width: 8),
          _stat('Total Cash Out', Fmt.money(tot.cashOut), _red),
          pw.SizedBox(width: 8),
          _stat('Balance', Fmt.money(tot.balance), tot.balance < 0 ? _red : PdfColors.black),
        ],
      ),
      pw.SizedBox(height: 10),
      if (s.opening != 0)
        pw.Padding(
          padding: const pw.EdgeInsets.only(bottom: 4),
          child: pw.Text('Opening balance: ${Fmt.money(s.opening)}', style: const pw.TextStyle(fontSize: 9, color: _muted)),
        ),
      if (rows.isEmpty)
        pw.Text('No entries in this period.', style: const pw.TextStyle(fontSize: 10, color: _muted))
      else
        pw.TableHelper.fromTextArray(
          headers: ['Date', 'Notes', 'Cash In', 'Cash Out', 'Balance'],
          data: rows,
          headerStyle: pw.TextStyle(fontSize: 9, fontWeight: pw.FontWeight.bold),
          cellStyle: const pw.TextStyle(fontSize: 9),
          headerDecoration: const pw.BoxDecoration(color: PdfColor.fromInt(0xFFF1F4F2)),
          border: const pw.TableBorder(horizontalInside: pw.BorderSide(color: _line, width: 0.5)),
          columnWidths: {
            0: const pw.FixedColumnWidth(72),
            1: const pw.FlexColumnWidth(),
            2: const pw.FixedColumnWidth(66),
            3: const pw.FixedColumnWidth(66),
            4: const pw.FixedColumnWidth(72),
          },
          cellAlignments: {
            0: pw.Alignment.centerLeft,
            1: pw.Alignment.centerLeft,
            2: pw.Alignment.centerRight,
            3: pw.Alignment.centerRight,
            4: pw.Alignment.centerRight,
          },
          cellDecoration: (col, data, row) => const pw.BoxDecoration(),
          textStyleBuilder: (col, data, row) {
            if (row == 0) return null;
            if (col == 2) return const pw.TextStyle(fontSize: 9, color: _green);
            if (col == 3) return const pw.TextStyle(fontSize: 9, color: _red);
            return null;
          },
        ),
      pw.SizedBox(height: 18),
    ];
  }

  static pw.Widget _stat(String label, String value, PdfColor color) {
    return pw.Expanded(
      child: pw.Container(
        padding: const pw.EdgeInsets.all(8),
        decoration: pw.BoxDecoration(
          border: pw.Border.all(color: _line, width: 0.8),
          borderRadius: pw.BorderRadius.circular(4),
        ),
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
  }
}
