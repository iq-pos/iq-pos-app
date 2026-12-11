import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:flutter_frontend/data/printer_sqlite.dart';
import 'package:flutter_frontend/data/product_cache.dart';
import 'package:flutter_frontend/data/product_cache_sqlite.dart';
import 'package:flutter_frontend/data/product_repository.dart';
import 'package:flutter_frontend/models/printer_settings_model.dart';
import 'package:flutter_frontend/models/product_model.dart';
import 'package:flutter_frontend/models/receipt_model.dart';
import 'package:flutter_frontend/models/receipt_routing_model.dart';
import 'package:flutter_frontend/printing/inbuilt_printer.dart';
import 'package:flutter_frontend/printing/label_printer_commands.dart';
import 'package:flutter_frontend/screens/barcode_scanner_screen.dart';
import 'package:flutter_frontend/screens/printers_screen.dart';
import 'package:flutter_frontend/services/barcode_label_print_service.dart';
import 'package:flutter_frontend/services/printer_service.dart';
import 'package:flutter_frontend/state/product_catalog.dart';

// Note: uses the real InbuiltPrinterManager stubbed via detectOverride below.

Map<String, dynamic> usbRow({
  required int id,
  required String name,
  bool enabled = true,
  bool order = true,
  bool kitchen = true,
  bool reports = false,
  bool labelPrinterToggle = true,
  String labelProtocol = 'tspl',
}) =>
    {
      'id': id,
      'printer_name': name,
      'connection_type': 'usb',
      'usb_device_key': 'USB-$name',
      'paper_size': 'mm80',
      'is_default': 0,
      'is_enabled': enabled ? 1 : 0,
      'order_receipt_enabled': order ? 1 : 0,
      'kitchen_receipt_enabled': kitchen ? 1 : 0,
      'print_reports': reports ? 1 : 0,
      'label_printer_toggle': labelPrinterToggle ? 1 : 0,
      'label_protocol': labelProtocol,
    };

Map<String, dynamic> lanRow({
  required int id,
  required String name,
  bool enabled = true,
  bool order = true,
  bool kitchen = true,
  bool reports = false,
}) =>
    {
      'id': id,
      'printer_name': name,
      'connection_type': 'lan',
      'ip_address': '192.168.1.${100 + id}',
      'port': 9100,
      'paper_size': 'mm80',
      'is_default': 0,
      'is_enabled': enabled ? 1 : 0,
      'order_receipt_enabled': order ? 1 : 0,
      'kitchen_receipt_enabled': kitchen ? 1 : 0,
      'print_reports': reports ? 1 : 0,
    };

void seedPrinters(List<Map<String, dynamic>> rows) {
  SharedPreferences.setMockInitialValues({
    'printer_settings': jsonEncode(rows),
    'printer_settings_next_id': rows.length + 1,
    'printer_receipt_flags_migrated': true,
  });
  PrinterService.instance.resetMigrationCache();
  PrinterService.instance.clearOrderLabelHistory();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  GoogleFonts.config.allowRuntimeFetching = false;

  setUp(() async {
    PrinterSqlite.useInMemoryOnlyForTests = true;
    await PrinterSqlite.instance.resetForTests();
    InbuiltPrinterManager.instance.resetForTesting();
    PrinterService.instance.resetMigrationCache();
    PrinterService.instance.resetPrinterGroupsCache();
    PrinterService.instance.clearOrderLabelHistory();
    PrinterService.instance.sendReceiptOverride = null;
    PrinterService.instance.sendLabelOverride = null;
    PrinterService.reportPrintDispatcherOverride = null;
    BarcodeLabelPrintService.instance.sendOverride = null;
    PrinterService.instance.client = MockClient((req) async {
      if (req.url.path.contains('/api/printer-groups')) {
        return http.Response('{"printer_groups": []}', 200);
      }
      return http.Response('{"success": true}', 200);
    });
    InbuiltPrinterManager.instance.detectOverride = () async =>
        const InbuiltPrinterInfo(detected: false, initialized: false);
    InbuiltPrinterManager.instance.printRawOverride = null;
  });

  tearDown(() {
    PrinterService.instance.sendReceiptOverride = null;
    PrinterService.instance.sendLabelOverride = null;
    PrinterService.reportPrintDispatcherOverride = null;
    BarcodeLabelPrintService.instance.sendOverride = null;
    InbuiltPrinterManager.instance.detectOverride = null;
    InbuiltPrinterManager.instance.printRawOverride = null;
  });

  group('PrinterSettings USB Label Printer semantics', () {
    test('USB defaults to toggle ON (regular receipt printer)', () {
      const usb = PrinterSettings(
        id: 1,
        printerName: 'Counter USB',
        connectionType: 'usb',
      );
      expect(usb.isUsb, isTrue);
      expect(usb.labelPrinterToggle, isTrue);
      expect(usb.isUsbLabelPrinterMode, isFalse);
      expect(usb.printsNow(ReceiptRole.orderReceipt), isTrue);
      expect(usb.printsNow(ReceiptRole.kitchenReceipt), isTrue);
    });

    test('USB toggle OFF enables Label Printer mode and blocks receipts/reports',
        () {
      const usbLabel = PrinterSettings(
        id: 2,
        printerName: 'Sticker Printer',
        connectionType: 'usb',
        orderReceiptEnabled: true,
        kitchenReceiptEnabled: true,
        printReports: true,
        labelPrinterToggle: false,
      );

      expect(usbLabel.isUsbLabelPrinterMode, isTrue);
      expect(usbLabel.printsNow(ReceiptRole.orderReceipt), isFalse);
      expect(usbLabel.printsNow(ReceiptRole.kitchenReceipt), isFalse);
      expect(usbLabel.printsReportsNow, isFalse);

      final restored = PrinterSettings.fromJson(usbLabel.toJson());
      expect(restored.labelPrinterToggle, isFalse);
      expect(restored.isUsbLabelPrinterMode, isTrue);
    });

    test('LAN printers NEVER enter Label Printer mode regardless of JSON', () {
      final lan = PrinterSettings.fromJson({
        ...lanRow(id: 10, name: 'Kitchen LAN', reports: true),
        'label_printer_toggle': 0,
        'label_protocol': 'escpos',
      });

      expect(lan.isLan, isTrue);
      expect(lan.isUsb, isFalse);
      expect(lan.labelPrinterToggle, isTrue);
      expect(lan.isUsbLabelPrinterMode, isFalse);
      expect(lan.printsNow(ReceiptRole.orderReceipt), isTrue);
      expect(lan.printsNow(ReceiptRole.kitchenReceipt), isTrue);
      expect(lan.printsReportsNow, isTrue);

      final jsonOut = lan.toJson();
      expect(jsonOut.containsKey('label_printer_toggle'), isFalse);
      expect(jsonOut.containsKey('label_protocol'), isFalse);
    });
  });

  group('30 x 50 mm label command builders', () {
    final sampleReceipt = ReceiptData(
      businessName: 'Siva Cafe',
      order: ReceiptOrder(
        orderNumber: 'ORD-042',
        orderType: 'DineIn',
        tableName: 'Table 5',
        createdAt: DateTime(2026, 12, 1, 14, 30),
      ),
      items: const [
        ReceiptItem(
          cartItemId: 1,
          productId: 101,
          name: 'Cold Coffee',
          quantity: 2,
          lineTotal: 300,
          selectedModifiers: [
            ReceiptSubItem(id: 1, name: 'Less Sugar'),
            ReceiptSubItem(id: 2, name: 'Extra Ice'),
          ],
        ),
        ReceiptItem(
          cartItemId: 2,
          productId: 102,
          name: 'Veg Burger',
          quantity: 1,
          lineTotal: 180,
        ),
      ],
    );

    test('expands multi-quantity items into individual per-unit product labels',
        () {
      final labels = buildProductLabelsFromReceipt(sampleReceipt);
      expect(labels, hasLength(3));

      expect(labels[0].productName, 'Cold Coffee');
      expect(labels[0].unitIndex, 1);
      expect(labels[0].totalUnits, 2);
      expect(labels[0].unitPrice, 150.0);
      expect(labels[0].destination, 'Table 5');
      expect(labels[0].customizationLines, ['+ Less Sugar', '+ Extra Ice']);

      expect(labels[1].productName, 'Cold Coffee');
      expect(labels[1].unitIndex, 2);
      expect(labels[1].totalUnits, 2);

      expect(labels[2].productName, 'Veg Burger');
      expect(labels[2].unitIndex, 1);
      expect(labels[2].totalUnits, 1);
      expect(labels[2].unitPrice, 180.0);
    });

    test('TSPL buffer encodes configured Width x Height and one PRINT per label', () {
      final labels = buildProductLabelsFromReceipt(sampleReceipt);
      final bytes = buildProductLabelsBytes(
        labels,
        protocol: UsbLabelProtocol.tspl,
        widthMm: UsbLabelSize.standard.widthMm,
        heightMm: UsbLabelSize.standard.heightMm,
      );
      final text = utf8.decode(bytes);

      expect(text, contains('SIZE 40 mm,30 mm'));
      expect(text, contains('GAP 2 mm,0 mm'));
      expect(text, contains('BOX 6,6,314,234,2'));
      expect(text, contains('#ORD-042'));
      expect(text, contains('Cold Coffee'));
      expect(text, contains('+ Less Sugar'));
      expect(text, contains('Veg Burger'));
      expect(text, contains('Rs 150.00'));
      expect(text, contains('Rs 180.00'));
      expect(RegExp(r'PRINT 1,1').allMatches(text).length, 3);
    });

    test('supports all 5 Label Sizes (Standard, Compact, Wide, Large, Square 50x50)', () {
      const stickers = [
        BarcodeStickerLabel(productName: 'Apple', sku: 'APPLE-01', price: 45),
      ];
      expect(UsbLabelSize.presets.length, 5);
      for (final preset in UsbLabelSize.presets) {
        final bytes = buildBarcodeStickersTsplBuffer(
          stickers,
          widthMm: preset.widthMm,
          heightMm: preset.heightMm,
        );
        final tspl = utf8.decode(bytes);
        expect(tspl, contains('SIZE ${preset.widthMm} mm,${preset.heightMm} mm'));
        expect(tspl, contains('BARCODE '));
        expect(tspl, contains('"APPLE-01"'));
      }
      expect(UsbLabelSize.standard.widthMm, 40);
      expect(UsbLabelSize.standard.heightMm, 30);
      expect(UsbLabelSize.compact.widthMm, 38);
      expect(UsbLabelSize.compact.heightMm, 25);
      expect(UsbLabelSize.wide.widthMm, 50);
      expect(UsbLabelSize.wide.heightMm, 25);
      expect(UsbLabelSize.large.widthMm, 50);
      expect(UsbLabelSize.large.heightMm, 30);
      expect(UsbLabelSize.square.widthMm, 50);
      expect(UsbLabelSize.square.heightMm, 50);
      expect(UsbLabelSize.byKey('square').key, 'square');
      expect(UsbLabelSize.byKey('50x50').key, 'square');
      expect(UsbLabelSize.resolve(widthMm: 50, heightMm: 50).key, 'square');
    });

    test('ESC/POS label buffer frames 30 mm (20 chars) and cuts per label', () {
      final labels = buildProductLabelsFromReceipt(sampleReceipt);
      final bytes = buildProductLabelsBytes(
        labels,
        protocol: UsbLabelProtocol.escpos,
      );
      final text = utf8.decode(bytes, allowMalformed: true);

      expect(text, contains('+------------------+'));
      expect(text, contains('Cold Coffee'));
      expect(text, contains('1/2'));
      expect(text, contains('2/2'));
      expect(text, contains('Veg Burger'));

      var cuts = 0;
      for (var i = 0; i + 1 < bytes.length; i++) {
        if (bytes[i] == 0x1d && bytes[i + 1] == 0x56) cuts++;
      }
      expect(cuts, 3);
    });

    test('refund receipts produce zero product labels', () {
      final refund = ReceiptData(
        order: const ReceiptOrder(
          orderNumber: 'REF-1',
          status: 'REFUNDED (Cash)',
        ),
        items: const [
          ReceiptItem(
            cartItemId: 1,
            name: 'Cold Coffee (REFUND)',
            quantity: 1,
            lineTotal: 150,
          ),
        ],
      );
      expect(buildProductLabelsFromReceipt(refund), isEmpty);
    });
  });

  group('PrinterService routing & isolation', () {
    test(
        'USB Toggle OFF prints 30x50mm product labels only while LAN and USB Toggle ON print regular receipts normally without duplicates',
        () async {
      seedPrinters([
        lanRow(id: 1, name: 'Counter LAN', order: true, kitchen: true),
        usbRow(
          id: 2,
          name: 'Pass USB Receipt',
          order: true,
          kitchen: true,
          labelPrinterToggle: true,
        ),
        usbRow(
          id: 3,
          name: 'Cup Label USB',
          order: true,
          kitchen: true,
          reports: true,
          labelPrinterToggle: false,
        ),
      ]);

      final receiptDispatches = <(String printer, PrintDocument doc)>[];
      final labelDispatches = <(String printer, Uint8List bytes)>[];
      final reportDispatches = <String>[];

      PrinterService.instance.sendReceiptOverride = (printer, data) async {
        receiptDispatches.add((printer.printerName, data.document));
      };
      PrinterService.instance.sendLabelOverride = (printer, data, bytes) async {
        labelDispatches.add((printer.printerName, bytes));
      };
      PrinterService.reportPrintDispatcherOverride = (printer, _) async {
        reportDispatches.add(printer.printerName);
      };

      final orderReceipt = ReceiptData(
        businessName: 'Siva Cafe',
        order: const ReceiptOrder(orderNumber: 'ORD-500', total: 250),
        items: const [
          ReceiptItem(cartItemId: 1, productId: 1, labelPrinterEnabled: true, name: 'Tea', quantity: 2, lineTotal: 100),
          ReceiptItem(cartItemId: 2, productId: 2, labelPrinterEnabled: true, name: 'Bun', quantity: 1, lineTotal: 150),
        ],
      );

      // Simulate checkout firing both Kitchen Ticket + Order Receipt:
      await PrinterService.instance.printKitchenReceipt(orderReceipt);
      await PrinterService.instance.printOrderReceipt(orderReceipt);

      // LAN & USB-Receipt got both Kitchen and Order receipts:
      expect(
        receiptDispatches.where((d) => d.$1 == 'Counter LAN').map((d) => d.$2),
        unorderedEquals([PrintDocument.kitchenTicket, PrintDocument.receipt]),
      );
      expect(
        receiptDispatches.where((d) => d.$1 == 'Pass USB Receipt').map((d) => d.$2),
        unorderedEquals([PrintDocument.kitchenTicket, PrintDocument.receipt]),
      );

      // Cup Label USB NEVER received Order or Kitchen receipts:
      expect(
        receiptDispatches.where((d) => d.$1 == 'Cup Label USB'),
        isEmpty,
      );

      // Cup Label USB received individual product labels ONCE (no duplicate from Order Receipt):
      expect(labelDispatches, hasLength(1));
      expect(labelDispatches.single.$1, 'Cup Label USB');
      final tspl = utf8.decode(labelDispatches.single.$2);
      expect(RegExp(r'PRINT 1,1').allMatches(tspl).length, 3); // 2x Tea + 1x Bun

      // Reports and Void tickets ALSO skip Cup Label USB:
      await PrinterService.instance.sendReportRawBytes(Uint8List.fromList([1, 2, 3]));
      expect(reportDispatches, isEmpty);

      receiptDispatches.clear();
      await PrinterService.instance.printVoidReceipt(orderReceipt);
      expect(
        receiptDispatches.where((d) => d.$1 == 'Cup Label USB'),
        isEmpty,
      );
    });

    test('USB-only Label Printer prints labels on Order/Kitchen even without receipt printers',
        () async {
      seedPrinters([
        usbRow(
          id: 1,
          name: 'Barista Sticker',
          labelPrinterToggle: false,
        ),
      ]);

      final receiptDispatches = <String>[];
      final labelDispatches = <Uint8List>[];
      PrinterService.instance.sendReceiptOverride = (p, _) async {
        receiptDispatches.add(p.printerName);
      };
      PrinterService.instance.sendLabelOverride = (p, _, bytes) async {
        labelDispatches.add(bytes);
      };

      final res = await PrinterService.instance.printOrderReceipt(
        const ReceiptData(
          order: ReceiptOrder(orderNumber: 'ORD-777', total: 90),
          items: [
            ReceiptItem(cartItemId: 1, labelPrinterEnabled: true, name: 'Iced Latte', quantity: 2, lineTotal: 180),
          ],
        ),
      );

      expect(res.success, isTrue);
      expect(receiptDispatches, isEmpty);
      expect(labelDispatches, hasLength(1));
      final text = utf8.decode(labelDispatches.single);
      expect(text, contains('SIZE 40 mm,30 mm'));
      expect(RegExp(r'PRINT 1,1').allMatches(text).length, 2);
    });

    test('incremental kitchen delta prints only newly added product labels per round',
        () async {
      seedPrinters([
        usbRow(id: 1, name: 'Label USB', labelPrinterToggle: false),
      ]);

      final labelBatches = <String>[];
      PrinterService.instance.sendLabelOverride = (_, _, bytes) async {
        labelBatches.add(utf8.decode(bytes));
      };

      // Round 1 Kitchen In: 1x Burger
      await PrinterService.instance.printKitchenReceipt(
        const ReceiptData(
          order: ReceiptOrder(orderNumber: 'DINE-12', orderType: 'DineIn', tableName: 'T2'),
          items: [ReceiptItem(cartItemId: 0, productId: 5, labelPrinterEnabled: true, name: 'Burger', quantity: 1, lineTotal: 120)],
        ),
        isIncrementalDelta: true,
      );

      // Round 2 Kitchen In: +1x Burger, +1x Shake
      await PrinterService.instance.printKitchenReceipt(
        const ReceiptData(
          order: ReceiptOrder(orderNumber: 'DINE-12', orderType: 'DineIn', tableName: 'T2'),
          items: [
            ReceiptItem(cartItemId: 0, productId: 5, labelPrinterEnabled: true, name: 'Burger', quantity: 1, lineTotal: 120),
            ReceiptItem(cartItemId: 1, productId: 6, labelPrinterEnabled: true, name: 'Shake', quantity: 1, lineTotal: 90),
          ],
        ),
        isIncrementalDelta: true,
      );

      // Final Checkout Complete with full order snapshot (2x Burger, 1x Shake):
      await PrinterService.instance.printOrderReceipt(
        const ReceiptData(
          order: ReceiptOrder(orderNumber: 'DINE-12', orderType: 'DineIn', tableName: 'T2'),
          items: [
            ReceiptItem(cartItemId: 0, productId: 5, labelPrinterEnabled: true, name: 'Burger', quantity: 2, lineTotal: 240),
            ReceiptItem(cartItemId: 1, productId: 6, labelPrinterEnabled: true, name: 'Shake', quantity: 1, lineTotal: 90),
          ],
        ),
      );

      expect(labelBatches, hasLength(2));
      expect(RegExp(r'PRINT 1,1').allMatches(labelBatches[0]).length, 1);
      expect(RegExp(r'PRINT 1,1').allMatches(labelBatches[1]).length, 2);
    });

    test('toggleUsbLabelPrinter refuses LAN printers without modifying them',
        () async {
      seedPrinters([
        lanRow(id: 5, name: 'Kitchen LAN'),
      ]);

      final res =
          await PrinterService.instance.toggleUsbLabelPrinter(5, false);
      expect(res.success, isFalse);

      final lan = await PrinterService.instance.getById(5);
      expect(lan!.labelPrinterToggle, isTrue);
      expect(lan.isUsbLabelPrinterMode, isFalse);
      expect(lan.printsNow(ReceiptRole.orderReceipt), isTrue);
      expect(lan.printsNow(ReceiptRole.kitchenReceipt), isTrue);
    });

    test('testPrint on USB Label Printer sends a 40x30mm label sample', () async {
      seedPrinters([
        usbRow(id: 9, name: 'Sticker USB', labelPrinterToggle: false),
      ]);

      var receiptSent = false;
      Uint8List? labelBytes;
      PrinterService.instance.sendReceiptOverride = (_, _) async {
        receiptSent = true;
      };
      PrinterService.instance.sendLabelOverride = (_, _, bytes) async {
        labelBytes = bytes;
      };

      final res = await PrinterService.instance.testPrint(9);
      expect(res.success, isTrue);
      expect(receiptSent, isFalse);
      expect(labelBytes, isNotNull);
      expect(utf8.decode(labelBytes!), contains('SIZE 40 mm,30 mm'));

      // Switching USB Label Printer to 50x50mm Square updates testPrint size
      await PrinterService.instance.setUsbLabelSize(9, UsbLabelSize.square.key);
      final resSquare = await PrinterService.instance.testPrint(9);
      expect(resSquare.success, isTrue);
      expect(utf8.decode(labelBytes!), contains('SIZE 50 mm,50 mm'));
    });
  });

  group('Printer Management UI — USB Label Printer vs LAN protection', () {
    Future<void> pumpPrinters(WidgetTester tester) async {
      tester.view.devicePixelRatio = 1.0;
      tester.view.physicalSize = const Size(1500, 2400);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: PrintersScreen())),
      );
      await tester.pumpAndSettle();
    }

    testWidgets(
        'renders Label Printer toggle ONLY on USB printer cards and leaves LAN cards completely untouched',
        (tester) async {
      seedPrinters([
        lanRow(id: 1, name: 'LAN Receipt'),
        usbRow(id: 2, name: 'USB Sticker', labelPrinterToggle: true),
      ]);

      await pumpPrinters(tester);

      // Only 1 Label Printer toggle appears (for the USB printer, NOT for LAN)
      expect(find.text('Label Printer'), findsOneWidget);
      expect(find.byKey(const Key('usb_label_printer_switch_2')), findsOneWidget);
      expect(find.byKey(const Key('usb_label_printer_switch_1')), findsNothing);
      // Both cards initially show Edit (LAN Receipt + USB Sticker in receipt mode)
      expect(find.text('Edit'), findsNWidgets(2));

      // Flip USB Label Printer OFF -> switches USB printer to Standard 40x30mm Label Printer mode
      await tester.tap(find.byKey(const Key('usb_label_printer_switch_2')));
      await tester.pumpAndSettle();

      expect(find.text('40×30MM LABEL'), findsOneWidget);
      expect(find.text('Test label'), findsOneWidget);
      expect(
        find.text('Prints: Product Labels Only (Standard · 40 × 30 mm)'),
        findsOneWidget,
      );
      expect(find.text('Product Labels  →  '), findsOneWidget);
      expect(
        find.textContaining('USB Sticker (Standard 40×30 mm)'),
        findsOneWidget,
      );
      // Edit button and Format selector are hidden on USB Label Printer card; only LAN shows Edit
      expect(find.text('Edit'), findsOneWidget);
      expect(find.textContaining('Format:'), findsNothing);

      // All 5 label size radio options appear directly on the USB Label Printer card
      expect(
        find.byKey(const Key('usb_label_size_radio_2_standard')),
        findsOneWidget,
      );
      expect(
        find.byKey(const Key('usb_label_size_radio_2_compact')),
        findsOneWidget,
      );
      expect(
        find.byKey(const Key('usb_label_size_radio_2_wide')),
        findsOneWidget,
      );
      expect(
        find.byKey(const Key('usb_label_size_radio_2_large')),
        findsOneWidget,
      );
      expect(
        find.byKey(const Key('usb_label_size_radio_2_square')),
        findsOneWidget,
      );

      // Selecting Compact saves compact (38x25 mm) on the USB printer
      await tester.tap(find.byKey(const Key('usb_label_size_radio_2_compact')));
      await tester.pumpAndSettle();

      expect(find.text('38×25MM LABEL'), findsOneWidget);
      expect(
        find.text('Prints: Product Labels Only (Compact · 38 × 25 mm)'),
        findsOneWidget,
      );

      // Selecting Square saves square (50x50 mm) on the USB printer
      await tester.tap(find.byKey(const Key('usb_label_size_radio_2_square')));
      await tester.pumpAndSettle();

      expect(find.text('50×50MM LABEL'), findsOneWidget);
      expect(
        find.text('Prints: Product Labels Only (Square · 50 × 50 mm)'),
        findsOneWidget,
      );

      // LAN printer remains completely unaffected in Order & Kitchen coverage
      final lan = await PrinterService.instance.getById(1);
      final usb = await PrinterService.instance.getById(2);
      expect(lan!.isUsbLabelPrinterMode, isFalse);
      expect(lan.printsNow(ReceiptRole.orderReceipt), isTrue);
      expect(usb!.isUsbLabelPrinterMode, isTrue);
      expect(usb.labelSize, 'square');
      expect(usb.labelWidthMm, 50);
      expect(usb.labelHeightMm, 50);
      expect(usb.printsNow(ReceiptRole.orderReceipt), isFalse);
      expect(usb.printsNow(ReceiptRole.kitchenReceipt), isFalse);
    });

    testWidgets('Add Printer form shows Label Printer option ONLY for USB and hides for LAN',
        (tester) async {
      seedPrinters([]);
      await pumpPrinters(tester);

      // Tap Add printer -> defaults to USB
      await tester.tap(find.text('Add printer'));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('form_usb_label_printer_switch')),
          findsOneWidget);

      // Switching form Label Printer toggle OFF exposes all 5 label sizes including Square 50x50mm
      await tester.tap(find.byKey(const Key('form_usb_label_printer_switch')));
      await tester.pumpAndSettle();

      expect(
        find.byKey(const Key('form_usb_label_size_radio_square')),
        findsOneWidget,
      );
      expect(find.text('W: 50mm · H: 50mm'), findsOneWidget);

      // Switch to LAN -> Label Printer toggle completely disappears
      await tester.tap(find.text('LAN Printer'));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('form_usb_label_printer_switch')),
          findsNothing);

      // Switch back to USB -> Label Printer toggle reappears
      await tester.tap(find.text('USB Printer'));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('form_usb_label_printer_switch')),
          findsOneWidget);
    });
  });

  group('Printer Enhancements — Duplicate USB, Edit Visibility & Inbuilt Switch',
      () {
    Future<void> pumpPrinters(WidgetTester tester) async {
      tester.view.devicePixelRatio = 1.0;
      tester.view.physicalSize = const Size(1500, 2400);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: PrintersScreen())),
      );
      await tester.pumpAndSettle();
    }

    test('blocks duplicate USB devices while leaving LAN printers unaffected',
        () async {
      seedPrinters([
        usbRow(id: 1, name: 'POS-80C'),
        lanRow(id: 2, name: 'Kitchen LAN'),
      ]);

      // Exact/case-insensitive USB duplicate must be rejected
      final dup = await PrinterService.instance.findDuplicateUsbPrinter(
        usbDeviceKey: 'usb-pos-80c',
        printerName: 'pos-80c',
      );
      expect(dup, isNotNull);
      expect(dup!.id, 1);

      final createDup = await PrinterService.instance.create(
        printerName: 'pos-80c',
        connectionType: 'usb',
        usbDeviceKey: 'USB-POS-80C',
      );
      expect(createDup.success, isFalse);
      expect(createDup.error, isNotNull);
      expect(createDup.error!.toLowerCase(), contains('already'));

      // LAN printer with another IP succeeds cleanly without USB duplicate check
      final createLan = await PrinterService.instance.create(
        printerName: 'POS-80C LAN Copy',
        connectionType: 'lan',
        ipAddress: '192.168.1.150',
        port: 9100,
      );
      expect(createLan.success, isTrue);
    });

    testWidgets(
        'Edit Printer shows sections ONLY when their toggles are enabled and never shows Format dropdown',
        (tester) async {
      seedPrinters([
        usbRow(
          id: 1,
          name: 'Toggled Off USB',
          order: false,
          kitchen: false,
          reports: false,
          labelPrinterToggle: true,
        ),
        usbRow(
          id: 2,
          name: 'Toggled On USB',
          order: true,
          kitchen: true,
          reports: true,
          labelPrinterToggle: true,
        ),
      ]);

      await pumpPrinters(tester);

      // Edit first printer (all receipt/kitchen/report toggles OFF)
      await tester.tap(find.text('Edit').first);
      await tester.pumpAndSettle();

      expect(find.text('Printer Group (Item Routing)'), findsNothing);
      expect(find.text('Report Printing'), findsNothing);
      expect(find.text('Paper size'), findsNothing);
      expect(find.text('Business name (printed on receipts)'), findsNothing);
      expect(find.text('Format'), findsNothing);

      // Return to list and edit second printer (all toggles ON)
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Edit').last);
      await tester.pumpAndSettle();

      expect(find.text('Printer Group (Item Routing)'), findsOneWidget);
      expect(find.text('Report Printing'), findsOneWidget);
      expect(find.text('Paper size'), findsOneWidget);
      expect(find.text('Business name (printed on receipts)'), findsOneWidget);
      expect(find.text('Format'), findsNothing);
    });

    testWidgets(
        'Inbuilt Printer toggle uses compact light track styling instead of black dark-theme fill',
        (tester) async {
      InbuiltPrinterManager.instance.detectOverride = () async =>
          const InbuiltPrinterInfo(detected: true, initialized: true);
      seedPrinters([]);

      await pumpPrinters(tester);

      final switchFinder = find.byKey(const Key('inbuilt_order_receipt_switch'));
      expect(switchFinder, findsOneWidget);

      final sw = tester.widget<Switch>(switchFinder);
      expect(sw.materialTapTargetSize, MaterialTapTargetSize.shrinkWrap);
      expect(
        sw.trackColor?.resolve(<WidgetState>{}),
        const Color(0xFFCBD5E1),
      );
      expect(
        sw.trackColor?.resolve(<WidgetState>{WidgetState.disabled}),
        const Color(0xFFE2E8F0),
      );
      expect(
        sw.trackOutlineColor?.resolve(<WidgetState>{}),
        Colors.transparent,
      );
    });
  });

  group('Barcode Scanner — Print Label', () {
    test(
        'BarcodeLabelPrintService prints exact unit quantities to USB Label Printer only and rejects LAN/receipt USB',
        () async {
      seedPrinters([
        lanRow(id: 1, name: 'LAN Receipt'),
        usbRow(id: 2, name: 'USB Receipt', labelPrinterToggle: true),
        usbRow(id: 3, name: 'USB Sticker', labelPrinterToggle: false),
      ]);

      final sent = <(PrinterSettings, Uint8List)>[];
      BarcodeLabelPrintService.instance.sendOverride = (printer, bytes) async {
        sent.add((printer, bytes));
      };

      final allPrinters = await PrinterService.instance.list();
      final lan = allPrinters.firstWhere((p) => p.id == 1);
      final usbReceipt = allPrinters.firstWhere((p) => p.id == 2);
      final usbLabel = allPrinters.firstWhere((p) => p.id == 3);

      final apple = ProductModel(
        id: 101,
        name: 'Apple',
        sku: 'APPLE-01',
        price: 120,
      );
      final mango = ProductModel(
        id: 102,
        name: 'Mango',
        sku: 'MANGO-02',
        price: 180,
      );

      final rejectedLan =
          await BarcodeLabelPrintService.instance.printLabelStickers(
        items: [(product: apple, quantity: 3)],
        printer: lan,
      );
      expect(rejectedLan.success, isFalse);

      final rejectedReceiptUsb =
          await BarcodeLabelPrintService.instance.printLabelStickers(
        items: [(product: apple, quantity: 3)],
        printer: usbReceipt,
      );
      expect(rejectedReceiptUsb.success, isFalse);
      expect(sent, isEmpty);

      final ok = await BarcodeLabelPrintService.instance.printLabelStickers(
        items: [
          (product: apple, quantity: 3),
          (product: mango, quantity: 1),
        ],
        printer: usbLabel,
        labelSize: UsbLabelSize.standard,
      );
      expect(ok.success, isTrue);
      expect(ok.printed, hasLength(2));
      expect(ok.stickerCount, 4);
      expect(sent, hasLength(1));
      expect(sent.single.$1.id, 3);

      final tspl = utf8.decode(sent.single.$2);
      expect(tspl, contains('SIZE 40 mm,30 mm'));
      expect(RegExp(r'PRINT 1,1').allMatches(tspl).length, 4);
      expect(RegExp(r'"APPLE-01"').allMatches(tspl).length, 3);
      expect(RegExp(r'"MANGO-02"').allMatches(tspl).length, 1);
    });

    testWidgets(
        'Print Label button opens product picker with +/- quantity controls and prints exact stickers to USB Label Printer',
        (tester) async {
      tester.view.devicePixelRatio = 1.0;
      tester.view.physicalSize = const Size(1500, 1000);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      seedPrinters([
        lanRow(id: 1, name: 'LAN Receipt'),
        usbRow(id: 3, name: 'USB Sticker', labelPrinterToggle: false),
      ]);

      final prevCache = ProductRepository.instance.cache;
      addTearDown(() => ProductRepository.instance.cache = prevCache);
      ProductRepository.instance.cache = InMemoryProductCache();
      await ProductRepository.instance.cache.replaceCatalog(
        businessId: '',
        products: [
          ProductModel(
            id: 101,
            name: 'Apple',
            sku: 'APPLE-01',
            price: 120,
          ),
        ],
        categories: const [],
        syncedAt: DateTime.now(),
      );

      final sent = <(PrinterSettings, Uint8List)>[];
      BarcodeLabelPrintService.instance.sendOverride = (printer, bytes) async {
        sent.add((printer, bytes));
      };

      await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: BarcodeScannerScreen())),
      );
      await tester.pumpAndSettle();

      // Open Print Label popup
      expect(find.text('Print Label'), findsOneWidget);
      await tester.tap(find.text('Print Label'));
      await tester.pumpAndSettle();

      // Select Apple -> default quantity 1
      await tester.tap(find.text('Apple'));
      await tester.pumpAndSettle();

      // Increase Apple quantity to 3 via + button
      await tester.tap(find.byKey(const Key('label_qty_plus_101')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('label_qty_plus_101')));
      await tester.pumpAndSettle();

      expect(
        tester.widget<Text>(find.byKey(const Key('label_qty_value_101'))).data,
        '3',
      );
      expect(find.text('Selected Products (1) · 3 Stickers'), findsOneWidget);

      // Choose Large (50 x 30 mm) label size
      await tester.tap(find.byKey(const Key('picker_label_size_large')));
      await tester.pumpAndSettle();

      // Confirm printing
      await tester.tap(find.text('Print Label').last);
      await tester.pumpAndSettle();

      expect(sent, hasLength(1));
      expect(sent.single.$1.id, 3);
      final tspl = utf8.decode(sent.single.$2);
      expect(tspl, contains('SIZE 50 mm,30 mm'));
      expect(RegExp(r'PRINT 1,1').allMatches(tspl).length, 3);
      expect(RegExp(r'"APPLE-01"').allMatches(tspl).length, 3);
    });

    testWidgets(
        'Print Label button is hidden when USB Label Printer is disabled/inactive or missing and appears reactively when enabled',
        (tester) async {
      tester.view.devicePixelRatio = 1.0;
      tester.view.physicalSize = const Size(1500, 1000);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      // Disabled USB Label Printer + regular receipt USB + LAN printer -> Print Label hidden
      seedPrinters([
        lanRow(id: 1, name: 'LAN Receipt'),
        usbRow(id: 2, name: 'USB Receipt', enabled: true, labelPrinterToggle: true),
        usbRow(
          id: 3,
          name: 'USB Sticker Disabled',
          enabled: false,
          labelPrinterToggle: false,
        ),
      ]);

      await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: BarcodeScannerScreen())),
      );
      await tester.pumpAndSettle();

      expect(find.text('Print Label'), findsNothing);
      expect(find.text('Print Barcode'), findsOneWidget);
      expect(find.text('Export Barcode'), findsOneWidget);

      // Enabling the USB Label Printer reactively reveals Print Label
      await PrinterService.instance.toggleEnabled(3, true);
      await tester.pumpAndSettle();
      expect(find.text('Print Label'), findsOneWidget);

      // Switching it back to receipt mode (toggle ON) hides Print Label again
      await PrinterService.instance.toggleUsbLabelPrinter(3, true);
      await tester.pumpAndSettle();
      expect(find.text('Print Label'), findsNothing);
    });
  });

  group('Per-product Label Printer filtering & receipt isolation', () {
    test(
        'USB Label Printer prints ONLY products with SQLite label_printer_enabled == 1 while Receipt & Kitchen printers still receive all items',
        () async {
      final dbDir = Directory.systemTemp.createTempSync('pos_lbl_filter_test');
      final prevCache = ProductRepository.instance.cache;
      final prevResolver = ProductCatalog.instance.resolveBusinessId;
      SqliteProductCache.directoryOverride = dbDir.path;
      ProductRepository.instance.cache = SqliteProductCache();
      ProductCatalog.instance.resolveBusinessId = () async => '100';
      await ProductCatalog.instance.resetForTests();

      addTearDown(() async {
        await ProductCatalog.instance.resetForTests();
        ProductCatalog.instance.resolveBusinessId = prevResolver;
        ProductRepository.instance.cache = prevCache;
        SqliteProductCache.directoryOverride = null;
        try {
          dbDir.deleteSync(recursive: true);
        } catch (_) {}
      });

      final coldCoffee = ProductModel(
        id: 201,
        name: 'Cold Coffee',
        sku: 'CC-201',
        price: 120,
        labelPrinterEnabled: true,
      );
      final waterBottle = ProductModel(
        id: 202,
        name: 'Water Bottle',
        sku: 'WB-202',
        price: 20,
        labelPrinterEnabled: false,
      );
      await ProductRepository.instance.cache.replaceCatalog(
        businessId: '100',
        products: [coldCoffee, waterBottle],
        categories: const [],
        syncedAt: DateTime.utc(2026, 12, 5),
      );
      await ProductCatalog.instance.ensureLoaded();
      expect(ProductCatalog.instance.productById(201)?.labelPrinterEnabled, isTrue);
      expect(ProductCatalog.instance.productById(202)?.labelPrinterEnabled, isFalse);

      seedPrinters([
        lanRow(id: 1, name: 'Counter LAN', order: true, kitchen: true),
        usbRow(id: 2, name: 'Pass USB Receipt', order: true, kitchen: true, labelPrinterToggle: true),
        usbRow(id: 3, name: 'Cup Label USB', order: true, kitchen: true, labelPrinterToggle: false),
      ]);

      final receiptJobs = <(String printer, PrintDocument doc, List<String> itemNames)>[];
      final labelJobs = <(String printer, String tspl)>[];

      PrinterService.instance.sendReceiptOverride = (printer, data) async {
        receiptJobs.add((
          printer.printerName,
          data.document,
          data.items.map((i) => i.name).toList(),
        ));
      };
      PrinterService.instance.sendLabelOverride = (printer, _, bytes) async {
        labelJobs.add((printer.printerName, utf8.decode(bytes)));
      };

      // Note: ReceiptItem intentionally leaves labelPrinterEnabled null so filtering proves SQLite/ProductCatalog lookup.
      const mixedOrder = ReceiptData(
        businessName: 'Cafe Aroma',
        order: ReceiptOrder(orderNumber: 'ORD-901', total: 260),
        items: [
          ReceiptItem(cartItemId: 1, productId: 201, name: 'Cold Coffee', quantity: 2, lineTotal: 240),
          ReceiptItem(cartItemId: 2, productId: 202, name: 'Water Bottle', quantity: 1, lineTotal: 20),
        ],
      );

      await PrinterService.instance.printKitchenReceipt(mixedOrder);
      final orderRes = await PrinterService.instance.printOrderReceipt(mixedOrder);
      expect(orderRes.success, isTrue);

      // Receipt and Kitchen printers MUST contain ALL items regardless of label_printer_enabled
      final receiptEntries = receiptJobs.where((j) => j.$2 == PrintDocument.receipt).toList();
      final kitchenEntries = receiptJobs.where((j) => j.$2 == PrintDocument.kitchenTicket).toList();
      expect(receiptEntries, hasLength(2));
      expect(kitchenEntries, hasLength(2));
      for (final job in [...receiptEntries, ...kitchenEntries]) {
        expect(job.$3, containsAll(['Cold Coffee', 'Water Bottle']));
      }

      // USB Label Printer MUST print ONLY Cold Coffee (2 labels), completely skipping Water Bottle
      expect(labelJobs, hasLength(1));
      expect(labelJobs.single.$1, 'Cup Label USB');
      expect(labelJobs.single.$2, contains('Cold Coffee'));
      expect(labelJobs.single.$2, isNot(contains('Water Bottle')));
      expect(RegExp(r'PRINT 1,1').allMatches(labelJobs.single.$2).length, 2);

      // Order with only label-disabled products emits ZERO labels while Receipt still prints normally
      receiptJobs.clear();
      labelJobs.clear();
      const disabledOnlyOrder = ReceiptData(
        businessName: 'Cafe Aroma',
        order: ReceiptOrder(orderNumber: 'ORD-902', total: 40),
        items: [
          ReceiptItem(cartItemId: 1, productId: 202, name: 'Water Bottle', quantity: 2, lineTotal: 40),
        ],
      );
      final noLabelRes = await PrinterService.instance.printOrderReceipt(disabledOnlyOrder);
      expect(noLabelRes.success, isTrue);
      expect(labelJobs, isEmpty);
      expect(receiptJobs.where((j) => j.$2 == PrintDocument.receipt), hasLength(2));
    });

    test('ReceiptItem.fromOrderItem fallback parses label_printer_enabled when catalog has no entry', () async {
      await ProductCatalog.instance.resetForTests();
      seedPrinters([
        usbRow(id: 3, name: 'Cup Label USB', labelPrinterToggle: false),
      ]);

      final sent = <String>[];
      PrinterService.instance.sendLabelOverride = (_, _, bytes) async {
        sent.add(utf8.decode(bytes));
      };

      final items = ReceiptData.itemsFromOrderMap({
        'items': [
          {'id': 1, 'product_id': 9901, 'product_name': 'Latte', 'quantity': 1, 'price': 100, 'label_printer_enabled': 1},
          {'id': 2, 'product_id': 9902, 'product_name': 'Crisps', 'quantity': 1, 'price': 30, 'label_printer_enabled': 0},
          {'id': 3, 'product_id': 9903, 'product_name': 'Muffin', 'quantity': 1, 'price': 60},
        ],
      });

      final res = await PrinterService.instance.printOrderReceipt(
        ReceiptData(
          order: const ReceiptOrder(orderNumber: 'ORD-903', total: 190),
          items: items,
        ),
      );
      expect(res.success, isTrue);
      expect(sent, hasLength(1));
      expect(sent.single, contains('Latte'));
      expect(sent.single, isNot(contains('Crisps')));
      expect(sent.single, isNot(contains('Muffin')));
    });
  });
}
