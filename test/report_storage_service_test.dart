@TestOn('vm')
library;

import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_frontend/models/report_file_item.dart';
import 'package:flutter_frontend/services/report_storage_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

void main() {
  group('ReportFileItem Model Tests', () {
    test('formats file sizes accurately across thresholds', () {
      final itemSmall = ReportFileItem(
        name: 'test_small.pdf',
        path: '/tmp/test_small.pdf',
        sizeBytes: 512,
        modified: DateTime(2026, 9, 12, 14, 30),
        extension: 'pdf',
      );
      expect(itemSmall.formattedSize, '512 B');
      expect(itemSmall.isPdf, isTrue);
      expect(itemSmall.isExcel, isFalse);

      final itemKb = ReportFileItem(
        name: 'test_kb.xlsx',
        path: '/tmp/test_kb.xlsx',
        sizeBytes: 153600, // 150 KB
        modified: DateTime(2026, 9, 12, 14, 30),
        extension: 'xlsx',
      );
      expect(itemKb.formattedSize, '150.0 KB');
      expect(itemKb.isPdf, isFalse);
      expect(itemKb.isExcel, isTrue);

      final itemMb = ReportFileItem(
        name: 'test_mb.pdf',
        path: '/tmp/test_mb.pdf',
        sizeBytes: 2516582, // ~2.4 MB
        modified: DateTime(2026, 9, 12, 14, 30),
        extension: 'pdf',
      );
      expect(itemMb.formattedSize, '2.4 MB');
    });

    test('formats modified timestamp correctly into readable string', () {
      final item = ReportFileItem(
        name: 'sales.pdf',
        path: '/tmp/sales.pdf',
        sizeBytes: 1024,
        modified: DateTime(2026, 9, 12, 17, 45),
        extension: 'pdf',
      );
      expect(item.formattedDate, '12 Sep 2026, 5:45 PM');
    });

    test('generates dynamic analytics filename for single-date selection', () {
      final name = ReportStorageService.instance.generateAnalyticsReportFileName(
        startDate: DateTime(2026, 9, 7),
        endDate: DateTime(2026, 9, 7),
        timestamp: DateTime(2026, 9, 13, 19, 15, 30),
      );
      expect(name, 'Analytics Report - September 7 - 2026-09-13 19-15-30.pdf');
    });

    test('generates dynamic analytics filename for date-range selection', () {
      final nameRange1 = ReportStorageService.instance.generateAnalyticsReportFileName(
        startDate: DateTime(2026, 9, 7),
        endDate: DateTime(2026, 9, 12),
        timestamp: DateTime(2026, 9, 13, 19, 15, 30),
      );
      expect(nameRange1, 'Analytics Report - September 7 to September 12 - 2026-09-13 19-15-30.pdf');

      final nameRange2 = ReportStorageService.instance.generateAnalyticsReportFileName(
        startDate: DateTime(2026, 9, 1),
        endDate: DateTime(2026, 9, 7),
        timestamp: DateTime(2026, 9, 13, 19, 15, 30),
      );
      expect(nameRange2, 'Analytics Report - September 1 to September 7 - 2026-09-13 19-15-30.pdf');
    });
  });

  group('ReportStorageService Deduplication Tests', () {
    late Directory tempDir;

    setUp(() {
      tempDir = Directory.systemTemp.createTempSync('report_storage_test_');
      ReportStorageService.rootOverride = tempDir.path;
    });

    tearDown(() {
      ReportStorageService.rootOverride = null;
      try {
        tempDir.deleteSync(recursive: true);
      } catch (_) {}
    });

    test('generates unique filenames when files collide', () async {
      const fileName = 'Sales Report.pdf';

      // Initially no collision
      final name1 = await ReportStorageService.instance.resolveUniqueFileName(tempDir, fileName);
      expect(name1, 'Sales Report.pdf');

      // Create the file
      File(p.join(tempDir.path, name1)).writeAsStringSync('data1');

      // Next one should append (1)
      final name2 = await ReportStorageService.instance.resolveUniqueFileName(tempDir, fileName);
      expect(name2, 'Sales Report (1).pdf');

      // Create that too
      File(p.join(tempDir.path, name2)).writeAsStringSync('data2');

      // Next one should append (2)
      final name3 = await ReportStorageService.instance.resolveUniqueFileName(tempDir, fileName);
      expect(name3, 'Sales Report (2).pdf');
    });

    test('saves bytes and reads back file metadata', () async {
      final bytes = Uint8List.fromList([1, 2, 3, 4, 5]);
      final saved = await ReportStorageService.instance.saveReportBytes(
        bytes: bytes,
        fileName: 'test_report_123.pdf',
      );

      final dir = await ReportStorageService.instance.getReportsDirectory();
      expect(dir.path, p.join(tempDir.path, 'IQ POS', 'Analytics Report'));
      expect(saved.name, contains('test_report_123.pdf'));
      expect(saved.sizeBytes, 5);
      expect(File(saved.path).existsSync(), isTrue);
    });

    test('listReports returns saved files sorted newest first', () async {
      final itemA = await ReportStorageService.instance.saveReportBytes(
        bytes: Uint8List.fromList([10, 20]),
        fileName: 'Report_A.pdf',
      );
      File(itemA.path).setLastModifiedSync(DateTime(2026, 9, 12, 10, 0));

      final itemB = await ReportStorageService.instance.saveReportBytes(
        bytes: Uint8List.fromList([30, 40, 50]),
        fileName: 'Report_B.pdf',
      );
      File(itemB.path).setLastModifiedSync(DateTime(2026, 9, 12, 12, 0));

      final reports = await ReportStorageService.instance.listReports();
      expect(reports.length, greaterThanOrEqualTo(2));
      // First item should be the newer one (Report_B modified at 12:00 vs 10:00)
      expect(reports.first.name, contains('Report_B'));
    });
  });
}
