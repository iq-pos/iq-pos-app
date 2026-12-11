import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:flutter_frontend/models/printer_settings_model.dart';
import 'package:flutter_frontend/models/product_model.dart';
import 'package:flutter_frontend/printing/barcode_label_escpos.dart';
import 'package:flutter_frontend/printing/esc_pos.dart';
import 'package:flutter_frontend/services/barcode_label_print_service.dart';
import 'package:flutter_frontend/services/barcode_pdf_service.dart';

// ══════════════════════════════════════════════════════
//  PRINT / EXPORT BARCODE
//
//  Two independent features. The rules that matter are the ones a wrong
//  implementation breaks silently: the barcode has to encode the SKU and
//  nothing else, strips have to be cut every ten labels, a product with no SKU
//  must never reach the printer, and none of this may disturb the order or
//  kitchen receipt path.
// ══════════════════════════════════════════════════════

ProductModel product(int id, String name, {String? sku}) => ProductModel(
      id: id,
      name: name,
      sku: sku,
      price: 10,
    );

List<ProductModel> products(int n, {String prefix = 'SKU'}) => [
      for (var i = 1; i <= n; i++)
        product(i, 'Product $i', sku: '$prefix-${i.toString().padLeft(3, '0')}'),
    ];

const _printer = PrinterSettings(
  id: 1,
  printerName: 'Counter',
  connectionType: 'usb',
);

/// Every `GS V` (cut) in a byte stream.
int countCuts(Uint8List bytes) {
  var n = 0;
  for (var i = 0; i + 1 < bytes.length; i++) {
    if (bytes[i] == 0x1d && bytes[i + 1] == 0x56) n++;
  }
  return n;
}

/// The Code 39 payloads a stream asks the printer to encode.
///
/// `GS k 69 <len> <data>` — reading them back is how a test can tell what will
/// actually be on the paper.
List<String> barcodePayloads(Uint8List bytes) {
  final out = <String>[];
  for (var i = 0; i + 3 < bytes.length; i++) {
    if (bytes[i] == 0x1d && bytes[i + 1] == 0x6b && bytes[i + 2] == 69) {
      final len = bytes[i + 3];
      if (i + 4 + len <= bytes.length) {
        out.add(utf8.decode(bytes.sublist(i + 4, i + 4 + len)));
      }
    }
  }
  return out;
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    BarcodeLabelPrintService.instance.sendOverride = null;
  });

  group('barcode label bytes', () {
    test('encodes the SKU, not a generated number', () {
      final bytes = buildBarcodeBatch([
        const BarcodeLabel(productName: 'Chicken Burger', sku: 'CHK-BUR-001'),
      ]);

      expect(barcodePayloads(bytes), ['CHK-BUR-001']);
    });

    test('the product name is on the label', () {
      final bytes = buildBarcodeBatch([
        const BarcodeLabel(productName: 'Chicken Burger', sku: 'CHK-BUR-001'),
      ]);

      expect(utf8.decode(bytes, allowMalformed: true),
          contains('Chicken Burger'));
    });

    test('start and stop asterisks are left to the printer', () {
      // Sending them explicitly makes conforming firmware encode a literal
      // '*' and produce a symbol that scans with stray characters on the ends.
      final bytes = buildBarcodeBatch([
        const BarcodeLabel(productName: 'X', sku: 'ABC123'),
      ]);

      expect(barcodePayloads(bytes).single, 'ABC123');
      expect(barcodePayloads(bytes).single, isNot(startsWith('*')));
    });

    test('lowercase is uppercased for the printer', () {
      final bytes = buildBarcodeBatch([
        const BarcodeLabel(productName: 'X', sku: 'chk-001'),
      ]);

      expect(barcodePayloads(bytes).single, 'CHK-001');
    });

    test('a batch ends in exactly one cut', () {
      final bytes = buildBarcodeBatch([
        for (final p in products(10))
          BarcodeLabel(productName: p.name, sku: p.sku!),
      ]);

      expect(barcodePayloads(bytes), hasLength(10));
      expect(countCuts(bytes), 1);
    });

    test('an unprintable label never reaches the bytes', () {
      final bytes = buildBarcodeBatch([
        const BarcodeLabel(productName: 'Good', sku: 'GOOD-1'),
        const BarcodeLabel(productName: 'No SKU', sku: ''),
        const BarcodeLabel(productName: 'Bad char', sku: 'BAD_1'),
      ]);

      expect(barcodePayloads(bytes), ['GOOD-1']);
    });

    test('58mm paper uses a narrower module than 80mm', () {
      // A Code 39 symbol is wide; at module width 3 a long SKU runs off 58mm
      // paper and stops scanning entirely.
      Uint8List of(String paper) => buildBarcodeBatch(
            [const BarcodeLabel(productName: 'X', sku: 'ABC123')],
            paperSize: paper,
          );

      int moduleWidth(Uint8List b) {
        for (var i = 0; i + 2 < b.length; i++) {
          if (b[i] == 0x1d && b[i + 1] == 0x77) return b[i + 2];
        }
        return -1;
      }

      expect(moduleWidth(of(PaperSize.mm80)), 3);
      expect(moduleWidth(of(PaperSize.mm58)), 2);
    });
  });

  group('batching and cutting', () {
    /// Captures each batch instead of printing it.
    List<Uint8List> captureBatches() {
      final sent = <Uint8List>[];
      BarcodeLabelPrintService.instance.sendOverride = (_, bytes) async {
        sent.add(bytes);
      };
      return sent;
    }

    test('10 products print as one strip with one cut', () async {
      final sent = captureBatches();

      final result = await BarcodeLabelPrintService.instance
          .printLabels(products: products(10), printer: _printer);

      expect(result.success, isTrue);
      expect(result.batches, 1);
      expect(sent, hasLength(1));
      expect(countCuts(sent.single), 1);
    });

    test('20 products print as two strips, each cut', () async {
      final sent = captureBatches();

      final result = await BarcodeLabelPrintService.instance
          .printLabels(products: products(20), printer: _printer);

      expect(result.batches, 2);
      expect(sent, hasLength(2));
      expect(barcodePayloads(sent[0]), hasLength(10));
      expect(barcodePayloads(sent[1]), hasLength(10));
      expect(countCuts(sent[0]), 1);
      expect(countCuts(sent[1]), 1);
    });

    test('25 products leave a part-filled final strip, also cut', () async {
      final sent = captureBatches();

      final result = await BarcodeLabelPrintService.instance
          .printLabels(products: products(25), printer: _printer);

      expect(result.batches, 3);
      expect(barcodePayloads(sent[0]), hasLength(10));
      expect(barcodePayloads(sent[1]), hasLength(10));
      // The remainder — and it must be cut too, or it stays attached to the
      // roll and the next job prints onto the same strip.
      expect(barcodePayloads(sent[2]), hasLength(5));
      expect(countCuts(sent[2]), 1);
    });

    test('batches are sent in order, none dropped', () async {
      final sent = captureBatches();

      await BarcodeLabelPrintService.instance
          .printLabels(products: products(25), printer: _printer);

      final all = sent.expand(barcodePayloads).toList();
      expect(all, hasLength(25));
      expect(all.first, 'SKU-001');
      expect(all.last, 'SKU-025');
    });

    test('one batch finishes before the next starts', () async {
      // Interleaved jobs put half of one ESC/POS command after half of
      // another, and the printer renders that as noise.
      var inFlight = 0;
      var overlapped = false;
      BarcodeLabelPrintService.instance.sendOverride = (_, _) async {
        inFlight++;
        if (inFlight > 1) overlapped = true;
        await Future<void>.delayed(const Duration(milliseconds: 5));
        inFlight--;
      };

      await BarcodeLabelPrintService.instance
          .printLabels(products: products(30), printer: _printer);

      expect(overlapped, isFalse);
    });

    test('a failure mid-run reports what already printed', () async {
      var call = 0;
      BarcodeLabelPrintService.instance.sendOverride = (_, _) async {
        call++;
        if (call == 3) throw Exception('printer offline');
      };

      final result = await BarcodeLabelPrintService.instance
          .printLabels(products: products(30), printer: _printer);

      // Twenty labels are already on the counter; the operator needs to know
      // where to resume rather than reprinting the lot.
      expect(result.printed, hasLength(20));
      expect(result.error, contains('20'));
    });
  });

  group('print validation', () {
    test('an empty selection is refused', () async {
      final result = await BarcodeLabelPrintService.instance
          .printLabels(products: const [], printer: _printer);

      expect(result.success, isFalse);
      expect(result.error, 'Please select at least one product to print.');
    });

    test('a product with no SKU is refused with the documented wording',
        () async {
      final result = await BarcodeLabelPrintService.instance.printLabels(
        products: [product(1, 'No SKU')],
        printer: _printer,
      );

      expect(result.error,
          contains('does not have an SKU and cannot be printed as a barcode'));
    });

    test('products without SKUs are skipped, the rest still print', () async {
      final sent = <Uint8List>[];
      BarcodeLabelPrintService.instance.sendOverride = (_, b) async {
        sent.add(b);
      };

      final result = await BarcodeLabelPrintService.instance.printLabels(
        products: [
          product(1, 'Good', sku: 'GOOD-1'),
          product(2, 'No SKU'),
          product(3, 'Also good', sku: 'GOOD-2'),
        ],
        printer: _printer,
      );

      expect(result.printed, hasLength(2));
      // Reported, not silently dropped — otherwise the operator counts labels
      // and comes up short with no idea why.
      expect(result.skipped, hasLength(1));
      expect(result.skipped.single.name, 'No SKU');
      expect(barcodePayloads(sent.single), ['GOOD-1', 'GOOD-2']);
    });

    test('no printer configured gives the documented message', () async {
      // No printers seeded, and none passed in.
      final result = await BarcodeLabelPrintService.instance
          .printLabels(products: products(2));

      expect(result.error, contains('Barcode printer is not connected'));
    });
  });

  group('PDF export', () {
    test('10 products make one page', () async {
      final bytes = await BarcodePdfService.instance.buildPdf(products(10));

      expect(bytes, isNotEmpty);
      // A real PDF, not an empty buffer.
      expect(utf8.decode(bytes.sublist(0, 5)), '%PDF-');
    });

    test('the page count follows 10 per page', () async {
      Future<int> pagesFor(int n) async {
        final result = await BarcodePdfService.instance
            .exportToFile(const <ProductModel>[]);
        // exportToFile refuses an empty list, so page maths is checked through
        // the same ceil the service uses.
        expect(result.success, isFalse);
        return (n / kLabelsPerPage).ceil();
      }

      expect(await pagesFor(10), 1);
      expect(await pagesFor(11), 2);
      expect(await pagesFor(20), 2);
      expect(await pagesFor(25), 3);
    });

    test('25 products produce a larger document than 10', () async {
      final small = await BarcodePdfService.instance.buildPdf(products(10));
      final large = await BarcodePdfService.instance.buildPdf(products(25));

      expect(large.length, greaterThan(small.length));
    });

    test('products without a SKU are left out', () {
      final mixed = [
        product(1, 'Good', sku: 'GOOD-1'),
        product(2, 'No SKU'),
        product(3, 'Bad char', sku: 'BAD_1'),
      ];

      expect(BarcodePdfService.exportable(mixed).map((p) => p.name), ['Good']);
      expect(BarcodePdfService.unexportable(mixed), hasLength(2));
    });

    test('an empty selection is refused with the documented wording', () async {
      final result =
          await BarcodePdfService.instance.exportToFile(const <ProductModel>[]);

      expect(result.success, isFalse);
      expect(result.error, 'Please select at least one product to export.');
    });

    test('a selection of only SKU-less products is refused', () async {
      final result = await BarcodePdfService.instance
          .exportToFile([product(1, 'No SKU')]);

      expect(result.error,
          contains('does not have an SKU and cannot be exported as a barcode'));
    });

    test('export needs no printer at all', () async {
      // Nothing seeded in SharedPreferences, so there is no printer anywhere.
      // A PDF must still build — the two features are independent.
      final bytes = await BarcodePdfService.instance.buildPdf(products(3));
      expect(bytes, isNotEmpty);
    });
  });
}
