import 'dart:io';

import 'package:apna_society/api/models/report_models.dart';
import 'package:apna_society/features/reports/dues_report_pdf.dart';
import 'package:flutter_test/flutter_test.dart';

FlatDuesRow _row(String flat, String owner, int due, int received) =>
    FlatDuesRow(
      flatId: flat,
      wingCode: 'A',
      flatNumber: flat,
      flatLabel: flat,
      ownerName: owner,
      maintenanceDuePaise: due * 100,
      amountReceivedPaise: received * 100,
      interestPaise: 0,
      balanceDuePaise: (due - received) * 100,
      billCount: 1,
    );

void main() {
  test('formats amounts like the society register', () {
    expect(duesAmount(1200000), '12,000');
    expect(duesAmount(0), '0');
    expect(duesAmount(58800000), '5,88,000');
    expect(duesAmount(1250), '12.50');
  });

  test('names the file by wing and date', () {
    expect(duesReportPdfFilename(wingCode: 'A', to: '2026-12-10T00:00:00Z'),
        'dues-report-wing-A-2026-12-10.pdf');
    expect(duesReportPdfFilename(to: '2026-12-10T00:00:00Z'),
        'dues-report-2026-12-10.pdf');
  });

  test('builds a multi-page PDF for a full society', () async {
    final rows = [
      _row('A-102', 'Lokesh D. Bulchandani', 12000, 0),
      _row('A-103', 'Unassigned', 15000, 5000),
      _row('A-104', 'Unassigned', 15000, 5000),
      _row('A-201', 'Unassigned', 12000, 0),
      _row('A-301', 'Anil N. Punjabi', 12000, 0),
      _row('A-303', 'Kailash Watwani', 15000, 0),
      _row('A-404', 'Prakash P. Bhatia', 15000, 5000),
      _row('A-502', 'Unassigned', 12000, 0),
    ];
    final all = Platform.environment['SAMPLE_PDF_OUT'] != null
        ? rows
        : [for (var i = 0; i < 18; i++) ...rows]; // ~140 flats → several pages
    int sum(int Function(FlatDuesRow) f) => all.fold(0, (a, r) => a + f(r));
    final report = FlatDuesReport(
      from: '2026-04-01T00:00:00.000Z',
      to: '2026-12-10T00:00:00.000Z',
      wingCode: 'A',
      onlyDue: true,
      items: all,
      flatCount: all.length,
      maintenanceDuePaise: sum((r) => r.maintenanceDuePaise),
      amountReceivedPaise: sum((r) => r.amountReceivedPaise),
      interestPaise: sum((r) => r.interestPaise),
      balanceDuePaise: sum((r) => r.balanceDuePaise),
    );
    final bytes = await buildDuesReportPdf(
      report,
      periodLabel: '01 Apr 2026 – 10 Dec 2026 · Wing A',
      generatedAt: DateTime(2026, 12, 10),
    );
    expect(String.fromCharCodes(bytes.take(4)), '%PDF');
    final out = Platform.environment['SAMPLE_PDF_OUT'];
    if (out != null) File(out).writeAsBytesSync(bytes);
  });
}
