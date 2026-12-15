@TestOn('vm')
library;

import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'package:flutter_frontend/models/floor_table_model.dart';
import 'package:flutter_frontend/services/export_storage.dart';
import 'package:flutter_frontend/services/table_qr_pdf_service.dart';

void main() {
  late Directory root;

  Directory tableQrFolder() => Directory(
        p.join(
          root.path,
          ExportStorage.appFolder,
          ExportStorage.tableQrPdfFolder,
        ),
      );

  setUp(() {
    root = Directory.systemTemp.createTempSync('pos_table_qr_test');
    ExportStorage.rootOverride = root.path;
  });

  tearDown(() {
    ExportStorage.rootOverride = null;
    try {
      root.deleteSync(recursive: true);
    } catch (_) {}
  });

  test('TableQrPdfService generates valid PDF bytes with 1 page per table', () async {
    final tables = [
      TableModel(
        id: 1,
        floorId: 1,
        tableName: 'Table 1',
        floorName: 'Ground Floor',
        qrUrl: 'https://iq-smart-ordering.vercel.app/?tableId=1',
      ),
      TableModel(
        id: 2,
        floorId: 1,
        tableName: 'Table 2',
        floorName: 'Ground Floor',
        qrUrl: 'https://iq-smart-ordering.vercel.app/?tableId=2',
      ),
    ];

    final bytes = await TableQrPdfService.instance.buildPdf(tables: tables);
    expect(bytes, isNotEmpty);
    expect(bytes.length, greaterThan(100));
  });

  test('TableQrPdfService exports file inside IQ POS/Table QR Codes', () async {
    expect(tableQrFolder().existsSync(), isFalse);

    final tables = [
      TableModel(
        id: 9,
        floorId: 2,
        tableName: 'Table 9',
        floorName: 'First Floor',
        qrUrl: 'https://iq-smart-ordering.vercel.app/?tableId=9',
      ),
    ];

    final result = await TableQrPdfService.instance.exportToFile(tables: tables);
    expect(result.success, isTrue);
    expect(result.pages, equals(1));
    expect(tableQrFolder().existsSync(), isTrue);

    final written = tableQrFolder().listSync().whereType<File>().toList();
    expect(written.length, equals(1));
    expect(written.first.path.endsWith('.pdf'), isTrue);
  });
}
