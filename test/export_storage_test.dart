@TestOn('vm')
library;

import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'package:flutter_frontend/models/product_model.dart';
import 'package:flutter_frontend/services/barcode_pdf_service.dart';
import 'package:flutter_frontend/services/export_storage.dart';

// ══════════════════════════════════════════════════════
//  THE EXPORT FOLDER
//
//  That an export lands in IQ POS/Barcode PDF, that the folder is made when it
//  is not there and reused when it is, and that two exports on the same day are
//  two files rather than one overwriting the other.
// ══════════════════════════════════════════════════════

ProductModel _product(int id, String name, {String? sku}) {
  return ProductModel(id: id, name: name, sku: sku, price: 5.0 + id);
}

void main() {
  late Directory root;

  /// `<root>/IQ POS/Barcode PDF`, as this file expects to find it.
  Directory exportFolder() => Directory(
        p.join(
          root.path,
          ExportStorage.appFolder,
          ExportStorage.barcodePdfFolder,
        ),
      );

  setUp(() {
    root = Directory.systemTemp.createTempSync('pos_export_test');
    ExportStorage.rootOverride = root.path;
  });

  tearDown(() {
    ExportStorage.rootOverride = null;
    try {
      root.deleteSync(recursive: true);
    } catch (_) {
      // Windows can hold a just-written file open a moment longer.
    }
  });

  test('the folder is created when it does not exist', () async {
    expect(exportFolder().existsSync(), isFalse);

    final saved = await ExportStorage.instance.saveBarcodePdf(
      bytes: Uint8List.fromList([1, 2, 3]),
      fileName: 'barcodes-2026-08-12-101500.pdf',
    );

    expect(exportFolder().existsSync(), isTrue);
    expect(
      saved.path,
      p.join(exportFolder().path, 'barcodes-2026-08-12-101500.pdf'),
    );
    expect(File(saved.path).readAsBytesSync(), [1, 2, 3]);
  });

  test('an existing folder is reused rather than duplicated', () async {
    await ExportStorage.instance.saveBarcodePdf(
      bytes: Uint8List.fromList([1]),
      fileName: 'first.pdf',
    );
    await ExportStorage.instance.saveBarcodePdf(
      bytes: Uint8List.fromList([2]),
      fileName: 'second.pdf',
    );

    // One 'IQ POS' at the root, one 'Barcode PDF' inside it, both exports in it.
    expect(root.listSync().map((e) => p.basename(e.path)), [
      ExportStorage.appFolder,
    ]);
    expect(
      Directory(p.join(root.path, ExportStorage.appFolder))
          .listSync()
          .map((e) => p.basename(e.path)),
      [ExportStorage.barcodePdfFolder],
    );
    expect(
      exportFolder().listSync().map((e) => p.basename(e.path)).toList()..sort(),
      ['first.pdf', 'second.pdf'],
    );
  });

  test('an exported sheet is written into the barcode folder', () async {
    final result = await BarcodePdfService.instance.exportToFile([
      _product(1, 'Chicken Burger', sku: 'CHK-BUR-001'),
      _product(2, 'Imported Cola', sku: 'COLA-12'),
    ]);

    expect(result.success, isTrue);
    expect(result.pages, 1);
    expect(p.dirname(result.path!), exportFolder().path);

    final file = File(result.path!);
    expect(file.existsSync(), isTrue);
    // A real PDF, not an empty file.
    expect(String.fromCharCodes(file.readAsBytesSync().sublist(0, 5)), '%PDF-');
  });

  test('two exports in one day are two files', () {
    final morning = BarcodePdfService.fileName(DateTime(2026, 8, 12, 10, 15, 0));
    final evening = BarcodePdfService.fileName(DateTime(2026, 8, 12, 18, 42, 7));

    expect(morning, 'barcodes-2026-08-12-101500.pdf');
    expect(evening, 'barcodes-2026-08-12-184207.pdf');
    expect(morning, isNot(evening));
  });

  test('a refused export writes nothing at all', () async {
    final result =
        await BarcodePdfService.instance.exportToFile([_product(3, 'No SKU')]);

    expect(result.success, isFalse);
    expect(exportFolder().existsSync(), isFalse);
  });
}
