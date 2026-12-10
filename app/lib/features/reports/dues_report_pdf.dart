import 'dart:typed_data';

import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../../api/models/report_models.dart';
import '../../app_core.dart';
import '../../ui/components.dart' show fmtDate;

/// Built-in PDF fonts cover Latin-1 only; swap common punctuation.
String _latin(String s) => s
    .replaceAll('–', '-')
    .replaceAll('—', '-')
    .replaceAll(' · ', '  -  ')
    .replaceAll('·', '-')
    .replaceAll(RegExp(r'[^\x20-\x7E\xA0-\xFF]'), '');

/// Whole rupees with Indian grouping (`12,000`), paise only when present.
/// No ₹ sign: the built-in PDF fonts have no rupee glyph, and the Excel
/// register the society uses shows plain numbers.
String duesAmount(int paise) {
  if (paise % 100 == 0) return money(paise ~/ 100).replaceFirst('₹', '');
  return moneyPaise(paise).replaceFirst('₹', '');
}

const duesColumnTitles = [
  'WING',
  'FLAT NO.',
  'OWNER NAME',
  'MAINTENANCE DUE',
  'AMOUNT RECEIVED',
  'INTEREST',
  'BALANCE DUE',
];

/// `dues-report-2026-12-10.pdf` / `dues-report-wing-A-2026-12-10.pdf`.
String duesReportPdfFilename({String? wingCode, String? to}) {
  final day = (to != null && to.length >= 10) ? to.substring(0, 10) : 'all';
  final wing = (wingCode == null || wingCode.isEmpty) ? '' : '-wing-$wingCode';
  return 'dues-report$wing-$day.pdf';
}

/// Flat-wise dues register as an A4 PDF, laid out like the society's Excel
/// sheet: yellow header row (repeated on every page), bordered cells, and a
/// yellow TOTAL row.
Future<Uint8List> buildDuesReportPdf(
  FlatDuesReport report, {
  required String periodLabel,
  String societyName = kReceiptSocietyName,
  DateTime? generatedAt,
}) async {
  final yellow = PdfColor.fromHex('#FFFF00');
  final border = pw.TableBorder.all(color: PdfColors.black, width: 0.6);
  const cellPad = pw.EdgeInsets.symmetric(horizontal: 4, vertical: 5);
  final headStyle = pw.TextStyle(fontWeight: pw.FontWeight.bold, fontSize: 9);
  const bodyStyle = pw.TextStyle(fontSize: 9.5);
  final totalStyle =
      pw.TextStyle(fontWeight: pw.FontWeight.bold, fontSize: 9.5);

  const widths = {
    0: pw.FlexColumnWidth(0.7),
    1: pw.FlexColumnWidth(1.0),
    2: pw.FlexColumnWidth(2.6),
    3: pw.FlexColumnWidth(1.45),
    4: pw.FlexColumnWidth(1.45),
    5: pw.FlexColumnWidth(1.0),
    6: pw.FlexColumnWidth(1.3),
  };

  pw.Widget cell(String text, pw.TextStyle style) => pw.Padding(
        padding: cellPad,
        child: pw.Text(text, style: style, textAlign: pw.TextAlign.center),
      );

  final header = pw.TableRow(
    decoration: pw.BoxDecoration(color: yellow),
    repeat: true,
    verticalAlignment: pw.TableCellVerticalAlignment.middle,
    children: [for (final t in duesColumnTitles) cell(t, headStyle)],
  );

  final rows = [
    for (final r in report.items)
      pw.TableRow(
        verticalAlignment: pw.TableCellVerticalAlignment.middle,
        children: [
          cell(r.wingCode, bodyStyle),
          cell(r.flatLabel, bodyStyle),
          cell(_latin(r.ownerName), bodyStyle),
          cell(duesAmount(r.maintenanceDuePaise), bodyStyle),
          cell(duesAmount(r.amountReceivedPaise), bodyStyle),
          cell(duesAmount(r.interestPaise), bodyStyle),
          cell(duesAmount(r.balanceDuePaise), bodyStyle),
        ],
      ),
  ];

  final total = pw.TableRow(
    decoration: pw.BoxDecoration(color: yellow),
    verticalAlignment: pw.TableCellVerticalAlignment.middle,
    children: [
      cell('TOTAL', totalStyle),
      cell('', totalStyle),
      cell('${report.flatCount} flat${report.flatCount == 1 ? '' : 's'}',
          totalStyle),
      cell(duesAmount(report.maintenanceDuePaise), totalStyle),
      cell(duesAmount(report.amountReceivedPaise), totalStyle),
      cell(duesAmount(report.interestPaise), totalStyle),
      cell(duesAmount(report.balanceDuePaise), totalStyle),
    ],
  );

  final when = generatedAt ?? DateTime.now();
  final doc =
      pw.Document(title: 'Maintenance dues report', author: societyName);
  doc.addPage(
    pw.MultiPage(
      pageFormat: PdfPageFormat.a4,
      margin: const pw.EdgeInsets.fromLTRB(28, 28, 28, 32),
      header: (ctx) => ctx.pageNumber == 1
          ? pw.Column(
              crossAxisAlignment: pw.CrossAxisAlignment.stretch,
              children: [
                pw.Text(societyName.toUpperCase(),
                    textAlign: pw.TextAlign.center,
                    style: pw.TextStyle(
                        fontWeight: pw.FontWeight.bold, fontSize: 14)),
                pw.SizedBox(height: 3),
                pw.Text('MAINTENANCE DUES REPORT',
                    textAlign: pw.TextAlign.center,
                    style: pw.TextStyle(
                        fontWeight: pw.FontWeight.bold, fontSize: 11)),
                pw.SizedBox(height: 3),
                pw.Text(
                  textAlign: pw.TextAlign.center,
                  _latin('$periodLabel'
                      '${report.onlyDue ? ' · Balance due only' : ''}'),
                  style:
                      const pw.TextStyle(fontSize: 9, color: PdfColors.grey700),
                ),
                pw.SizedBox(height: 10),
              ],
            )
          : pw.SizedBox(),
      footer: (ctx) => pw.Row(
        mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
        children: [
          pw.Text('Generated ${fmtDate(when)}',
              style: const pw.TextStyle(fontSize: 8, color: PdfColors.grey600)),
          pw.Text('Page ${ctx.pageNumber} of ${ctx.pagesCount}',
              style: const pw.TextStyle(fontSize: 8, color: PdfColors.grey600)),
        ],
      ),
      build: (ctx) => [
        pw.Table(
          border: border,
          columnWidths: widths,
          children: [header, ...rows, total],
        ),
      ],
    ),
  );
  return doc.save();
}
