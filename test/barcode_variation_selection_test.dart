import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:flutter_frontend/constants/app_constants.dart';
import 'package:flutter_frontend/data/printer_sqlite.dart';
import 'package:flutter_frontend/data/product_cache.dart';
import 'package:flutter_frontend/data/product_repository.dart';
import 'package:flutter_frontend/models/printer_settings_model.dart';
import 'package:flutter_frontend/models/product_model.dart';
import 'package:flutter_frontend/printing/inbuilt_printer.dart';
import 'package:flutter_frontend/screens/barcode_scanner_screen.dart';
import 'package:flutter_frontend/services/barcode_label_print_service.dart';
import 'package:flutter_frontend/services/export_storage.dart';
import 'package:flutter_frontend/services/printer_service.dart';
import 'package:flutter_frontend/widgets/barcode_product_picker.dart';

Map<String, dynamic> _lanPrinterRow({
  required int id,
  required String name,
}) =>
    {
      'id': id,
      'printer_name': name,
      'connection_type': 'lan',
      'ip_address': '192.168.1.${100 + id}',
      'port': 9100,
      'paper_size': 'mm80',
      'is_default': 1,
      'is_enabled': 1,
      'order_receipt_enabled': 1,
      'kitchen_receipt_enabled': 0,
      'print_reports': 0,
    };

Map<String, dynamic> _usbLabelPrinterRow({
  required int id,
  required String name,
}) =>
    {
      'id': id,
      'printer_name': name,
      'connection_type': 'usb',
      'usb_device_key': 'USB-$name',
      'paper_size': 'mm80',
      'is_default': 0,
      'is_enabled': 1,
      'order_receipt_enabled': 0,
      'kitchen_receipt_enabled': 0,
      'print_reports': 0,
      'label_printer_toggle': 0,
      'label_protocol': 'tspl',
    };

void _seedEnv({
  List<Map<String, dynamic>> printers = const [],
  String businessId = 'BIZ-VAR-1',
}) {
  SharedPreferences.setMockInitialValues({
    AppConstants.prefUser: jsonEncode({
      'id': 1,
      'business_id': businessId,
      'username': 'cashier',
      'email': 'cashier@example.com',
      'role': 'Admin',
      'status': 'Active',
    }),
    'printer_settings': jsonEncode(printers),
    'printer_settings_next_id': printers.length + 1,
    'printer_receipt_flags_migrated': true,
  });
  PrinterService.instance.resetMigrationCache();
  PrinterService.instance.clearOrderLabelHistory();
}

ProductModel _buildCatalogPoloProduct({bool includeEmptySkuVariation = false}) {
  return ProductModel.fromJson({
    'id': 501,
    'name': 'Classic Polo T-Shirt',
    'price': 499.0,
    'sku': 'POLO-BASE',
    'category_id': 1,
    'category_name': 'Apparel',
    'product_type': 'normal',
    'track_stock': 0,
    'status': 'Active',
    'stock_status': 'InStock',
    'has_variations': 1,
    'variation_attributes': [
      {
        'id': 10,
        'name': 'Size',
        'display_order': 0,
        'options': [
          {'attribute_id': 10, 'option_id': 101, 'option_name': 'Small'},
          {'attribute_id': 10, 'option_id': 102, 'option_name': 'Medium'},
          {'attribute_id': 10, 'option_id': 103, 'option_name': 'Large'},
        ],
      },
      {
        'id': 20,
        'name': 'Colour',
        'display_order': 1,
        'options': [
          {'attribute_id': 20, 'option_id': 201, 'option_name': 'Black'},
          {'attribute_id': 20, 'option_id': 202, 'option_name': 'Red'},
          {'attribute_id': 20, 'option_id': 203, 'option_name': 'Blue'},
        ],
      },
    ],
    'variations': [
      {
        'id': 1001,
        'product_id': 501,
        'variation_key': '10:101|20:201',
        'combination_label': 'Small - Black',
        'sku': 'POLO-S-BLK',
        'barcode': 'POLO-S-BLK',
        'price': 449.0,
        'track_stock': 0,
        'status': 'Active',
        'stock_status': 'InStock',
      },
      {
        'id': 1002,
        'product_id': 501,
        'variation_key': '10:102|20:202',
        'combination_label': 'Medium - Red',
        'sku': 'POLO-M-RED',
        'barcode': 'POLO-M-RED',
        'price': 499.0,
        'track_stock': 0,
        'status': 'Active',
        'stock_status': 'InStock',
      },
      {
        'id': 1003,
        'product_id': 501,
        'variation_key': '10:103|20:203',
        'combination_label': 'Large - Blue',
        'sku': 'POLO-L-BLU',
        'barcode': 'POLO-L-BLU',
        'price': 549.0,
        'track_stock': 0,
        'status': 'Active',
        'stock_status': 'InStock',
      },
      if (includeEmptySkuVariation)
        {
          'id': 1004,
          'product_id': 501,
          'variation_key': '10:103|20:201',
          'combination_label': 'Large - Black',
          'sku': '',
          'barcode': '',
          'price': 549.0,
          'track_stock': 0,
          'status': 'Active',
          'stock_status': 'InStock',
        },
    ],
  });
}

List<ProductModel> _expandedPickerProducts({
  bool includeEmptySkuVariation = false,
}) {
  final polo = _buildCatalogPoloProduct(
    includeEmptySkuVariation: includeEmptySkuVariation,
  );
  final mug = ProductModel(
    id: 502,
    name: 'Ceramic Mug',
    sku: 'MUG-502',
    barcode: 'MUG-502',
    price: 250.0,
  );
  return [
    for (final v in polo.variations)
      polo.copyWith(
        name: '${polo.name} (${v.displayLabel})',
        sku: v.sku,
        barcode: v.barcode ?? v.sku,
        price: v.price,
        stock: v.stock,
        trackStock: v.trackStock,
        stockStatus: v.stockStatus,
      ),
    mug,
  ];
}

void _setLargeViewport(WidgetTester tester) {
  tester.view.physicalSize = const Size(1600, 1100);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

Future<BarcodePickerSelection?> _openPickerModal(
  WidgetTester tester, {
  required BarcodePickerMode mode,
  required List<ProductModel> products,
  List<PrinterSettings> printers = const [],
}) async {
  BarcodePickerSelection? result;
  await tester.pumpWidget(
    MaterialApp(
      home: Builder(
        builder: (context) => Scaffold(
          body: Center(
            child: ElevatedButton(
              onPressed: () async {
                result = await showBarcodeProductPicker(
                  context: context,
                  mode: mode,
                  products: products,
                  printers: printers,
                );
              },
              child: const Text('Open Picker'),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('Open Picker'));
  await tester.pumpAndSettle();
  return result;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  GoogleFonts.config.allowRuntimeFetching = false;

  late ProductCache originalCache;

  setUp(() async {
    originalCache = ProductRepository.instance.cache;
    ProductRepository.instance.cache = InMemoryProductCache();
    PrinterSqlite.useInMemoryOnlyForTests = true;
    await PrinterSqlite.instance.resetForTests();
    InbuiltPrinterManager.instance.resetForTesting();
    PrinterService.instance.resetMigrationCache();
    PrinterService.instance.resetPrinterGroupsCache();
    PrinterService.instance.clearOrderLabelHistory();
    InbuiltPrinterManager.instance.detectOverride = () async =>
        const InbuiltPrinterInfo(detected: false, initialized: false);
  });

  tearDown(() {
    BarcodeLabelPrintService.instance.sendOverride = null;
    ExportStorage.rootOverride = null;
    ProductRepository.instance.cache = originalCache;
    InbuiltPrinterManager.instance.detectOverride = null;
  });

  group('showBarcodeProductPicker — variation selection & quantities', () {
    testWidgets(
        'export mode selects only the tapped variation SKU while sibling variations remain unchecked',
        (tester) async {
      _setLargeViewport(tester);

      BarcodePickerSelection? selection;
      final products = _expandedPickerProducts();

      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: ElevatedButton(
                onPressed: () async {
                  selection = await showBarcodeProductPicker(
                    context: context,
                    mode: BarcodePickerMode.export,
                    products: products,
                  );
                },
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();

      await tester.enterText(
        find.descendant(of: find.byType(Dialog), matching: find.byType(TextField)),
        'Classic Polo',
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Classic Polo T-Shirt (Medium - Red)'));
      await tester.pumpAndSettle();

      expect(find.text('1 of 4 selected'), findsOneWidget);
      expect(find.text('Export PDF'), findsOneWidget);
      expect(find.text('Select all'), findsOneWidget);

      await tester.tap(find.text('Export PDF'));
      await tester.pumpAndSettle();

      expect(selection, isNotNull);
      expect(
        selection!.products.map((p) => p.sku).toList(),
        equals(['POLO-M-RED']),
      );
      expect(selection!.products.single.name,
          'Classic Polo T-Shirt (Medium - Red)');
    });

    testWidgets(
        'print mode Select all selects all usable variations and products (ignoring empty SKUs)',
        (tester) async {
      _setLargeViewport(tester);

      const lan = PrinterSettings(
        id: 1,
        printerName: 'POS LAN',
        connectionType: 'lan',
        ipAddress: '192.168.1.101',
        port: 9100,
        isDefault: true,
        isEnabled: true,
      );
      BarcodePickerSelection? selection;
      final products = _expandedPickerProducts(includeEmptySkuVariation: true);

      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: ElevatedButton(
                onPressed: () async {
                  selection = await showBarcodeProductPicker(
                    context: context,
                    mode: BarcodePickerMode.print,
                    products: products,
                    printers: [lan],
                  );
                },
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();

      // Selecting just one variation keeps toolbar on "Select all".
      await tester.tap(find.text('Classic Polo T-Shirt (Small - Black)'));
      await tester.pumpAndSettle();
      expect(
        find.text('1 of 4 selected · 1 without a SKU'),
        findsOneWidget,
      );
      expect(find.text('Select all'), findsOneWidget);

      // Select all checks every usable variation + Ceramic Mug (4 total),
      // excluding the variation with empty SKU/barcode.
      await tester.tap(find.text('Select all'));
      await tester.pumpAndSettle();
      expect(
        find.text('4 of 4 selected · 1 without a SKU'),
        findsOneWidget,
      );
      expect(find.text('Deselect all'), findsOneWidget);
      expect(find.text('Print'), findsOneWidget);

      await tester.tap(find.text('Print'));
      await tester.pumpAndSettle();

      expect(selection, isNotNull);
      expect(
        selection!.products.map((p) => p.sku).toList(),
        equals(['POLO-S-BLK', 'POLO-M-RED', 'POLO-L-BLU', 'MUG-502']),
      );
    });

    testWidgets(
        'label mode tracks independent quantities per variation and chip removal only removes that variation',
        (tester) async {
      _setLargeViewport(tester);

      const usbLabel = PrinterSettings(
        id: 2,
        printerName: 'USB Sticker',
        connectionType: 'usb',
        usbDeviceKey: 'USB-Sticker',
        isEnabled: true,
        labelPrinterToggle: false,
        labelProtocol: 'tspl',
      );
      BarcodePickerSelection? selection;
      final products = _expandedPickerProducts();

      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: ElevatedButton(
                onPressed: () async {
                  selection = await showBarcodeProductPicker(
                    context: context,
                    mode: BarcodePickerMode.label,
                    products: products,
                    printers: [usbLabel],
                  );
                },
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();

      // Select Medium-Red (qty=1) and Small-Black (qty=1), then increment Medium-Red twice -> qty 3.
      await tester.tap(find.text('Classic Polo T-Shirt (Medium - Red)'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Classic Polo T-Shirt (Small - Black)'));
      await tester.pumpAndSettle();

      const mediumPlusKey = Key(
        'label_qty_plus_501|POLO-M-RED|Classic Polo T-Shirt (Medium - Red)|0',
      );
      const mediumValueKey = Key(
        'label_qty_value_501|POLO-M-RED|Classic Polo T-Shirt (Medium - Red)|0',
      );
      const smallValueKey = Key(
        'label_qty_value_501|POLO-S-BLK|Classic Polo T-Shirt (Small - Black)|0',
      );

      await tester.tap(find.byKey(mediumPlusKey));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(mediumPlusKey));
      await tester.pumpAndSettle();

      expect(
        tester.widget<Text>(find.byKey(mediumValueKey)).data,
        equals('3'),
      );
      expect(
        tester.widget<Text>(find.byKey(smallValueKey)).data,
        equals('1'),
      );
      expect(find.text('2 products selected · 4 labels total'), findsOneWidget);
      expect(find.text('Selected Products (2) · 4 Stickers'), findsOneWidget);

      // Select Large-Blue too, then remove ONLY Large-Blue using its summary chip close icon.
      await tester.tap(find.text('Classic Polo T-Shirt (Large - Blue)'));
      await tester.pumpAndSettle();
      expect(find.text('3 products selected · 5 labels total'), findsOneWidget);
      expect(find.text('Selected Products (3) · 5 Stickers'), findsOneWidget);

      final largeChip = find.ancestor(
        of: find.text('Classic Polo T-Shirt (Large - Blue) × 1'),
        matching: find.byType(Container),
      );
      final largeClose = find.descendant(
        of: largeChip.first,
        matching: find.byIcon(Icons.close_rounded),
      );
      await tester.tap(largeClose.first);
      await tester.pumpAndSettle();

      expect(find.text('2 products selected · 4 labels total'), findsOneWidget);
      expect(find.text('Selected Products (2) · 4 Stickers'), findsOneWidget);

      await tester.tap(
        find
            .descendant(
              of: find.byType(Dialog),
              matching: find.text('Print Label'),
            )
            .last,
      );
      await tester.pumpAndSettle();

      expect(selection, isNotNull);
      final pairs = selection!.itemsWithQuantities
          .map((item) => (item.product.sku, item.quantity))
          .toList();
      expect(
        pairs,
        equals([('POLO-S-BLK', 1), ('POLO-M-RED', 3)]),
      );
    });

    testWidgets(
        'label mode preserves legacy numeric stepper keys when all product IDs are unique',
        (tester) async {
      _setLargeViewport(tester);

      const usbLabel = PrinterSettings(
        id: 2,
        printerName: 'USB Sticker',
        connectionType: 'usb',
        usbDeviceKey: 'USB-Sticker',
        isEnabled: true,
        labelPrinterToggle: false,
        labelProtocol: 'tspl',
      );
      final apple = ProductModel(
        id: 101,
        name: 'Apple',
        sku: 'APPLE-01',
        price: 120,
      );

      await _openPickerModal(
        tester,
        mode: BarcodePickerMode.label,
        products: [apple],
        printers: [usbLabel],
      );

      await tester.tap(find.text('Apple'));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('label_qty_plus_101')), findsOneWidget);
      expect(find.byKey(const Key('label_qty_value_101')), findsOneWidget);
      expect(find.byKey(const Key('label_qty_minus_101')), findsOneWidget);
    });
  });

  group('BarcodeScannerScreen — variation isolation end-to-end', () {
    testWidgets(
        'Print Barcode sends ONLY the selected variation SKU payload and excludes sibling variations',
        (tester) async {
      _setLargeViewport(tester);

      _seedEnv(printers: [_lanPrinterRow(id: 1, name: 'LAN Receipt')]);
      await ProductRepository.instance.saveProducts(
        'BIZ-VAR-1',
        [
          _buildCatalogPoloProduct(),
          ProductModel(
            id: 502,
            name: 'Ceramic Mug',
            sku: 'MUG-502',
            barcode: 'MUG-502',
            price: 250.0,
          ),
        ],
      );

      final sentPayloads = <String>[];
      BarcodeLabelPrintService.instance.sendOverride = (printer, bytes) async {
        sentPayloads.add(utf8.decode(bytes, allowMalformed: true));
      };

      await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: BarcodeScannerScreen())),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Print Barcode'));
      await tester.pumpAndSettle();

      await tester.enterText(
        find.descendant(of: find.byType(Dialog), matching: find.byType(TextField)),
        'POLO',
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Classic Polo T-Shirt (Medium - Red)'));
      await tester.pumpAndSettle();

      expect(find.text('1 of 4 selected'), findsOneWidget);
      await tester.tap(
        find.descendant(of: find.byType(Dialog), matching: find.text('Print')),
      );
      await tester.pumpAndSettle();

      expect(sentPayloads, hasLength(1));
      final stream = sentPayloads.single;
      expect(stream, contains('POLO-M-RED'));
      expect(stream, isNot(contains('POLO-S-BLK')));
      expect(stream, isNot(contains('POLO-L-BLU')));
      expect(stream, isNot(contains('MUG-502')));
    });

    testWidgets(
        'Print Label sends ONLY selected variation stickers with their independent quantities',
        (tester) async {
      _setLargeViewport(tester);

      _seedEnv(
        printers: [_usbLabelPrinterRow(id: 3, name: 'USB Sticker')],
      );
      await ProductRepository.instance.saveProducts(
        'BIZ-VAR-1',
        [_buildCatalogPoloProduct()],
      );

      final sentPayloads = <String>[];
      BarcodeLabelPrintService.instance.sendOverride = (printer, bytes) async {
        sentPayloads.add(utf8.decode(bytes, allowMalformed: true));
      };

      await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: BarcodeScannerScreen())),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Print Label'));
      await tester.pumpAndSettle();

      await tester.enterText(
        find.descendant(of: find.byType(Dialog), matching: find.byType(TextField)),
        'Classic Polo',
      );
      await tester.pumpAndSettle();

      // Select only Small-Black and Medium-Red; bump Medium-Red quantity to 2.
      await tester.tap(find.text('Classic Polo T-Shirt (Small - Black)'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Classic Polo T-Shirt (Medium - Red)'));
      await tester.pumpAndSettle();

      await tester.tap(
        find.byKey(
          const Key(
            'label_qty_plus_501|POLO-M-RED|Classic Polo T-Shirt (Medium - Red)|0',
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('2 products selected · 3 labels total'), findsOneWidget);
      await tester.tap(
        find
            .descendant(
              of: find.byType(Dialog),
              matching: find.text('Print Label'),
            )
            .last,
      );
      await tester.pumpAndSettle();

      expect(sentPayloads, hasLength(1));
      final tspl = sentPayloads.single;
      expect('BARCODE'.allMatches(tspl).length, equals(3));
      expect('POLO-S-BLK'.allMatches(tspl).length, equals(1));
      expect('POLO-M-RED'.allMatches(tspl).length, equals(2));
      expect(tspl, isNot(contains('POLO-L-BLU')));
    });

    testWidgets(
        'Print Barcode Select all selects all variations and products',
        (tester) async {
      _setLargeViewport(tester);

      _seedEnv(printers: [_lanPrinterRow(id: 1, name: 'LAN Receipt')]);
      await ProductRepository.instance.saveProducts(
        'BIZ-VAR-1',
        [
          _buildCatalogPoloProduct(),
          ProductModel(
            id: 502,
            name: 'Ceramic Mug',
            sku: 'MUG-502',
            barcode: 'MUG-502',
            price: 250.0,
          ),
        ],
      );

      final sentPayloads = <String>[];
      BarcodeLabelPrintService.instance.sendOverride = (printer, bytes) async {
        sentPayloads.add(utf8.decode(bytes, allowMalformed: true));
      };

      await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: BarcodeScannerScreen())),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Print Barcode'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Select all'));
      await tester.pumpAndSettle();

      expect(find.text('4 of 4 selected'), findsOneWidget);
      await tester.tap(
        find.descendant(of: find.byType(Dialog), matching: find.text('Print')),
      );
      await tester.pumpAndSettle();

      expect(sentPayloads, hasLength(1));
      final stream = sentPayloads.single;
      expect(stream, contains('POLO-S-BLK'));
      expect(stream, contains('POLO-M-RED'));
      expect(stream, contains('POLO-L-BLU'));
      expect(stream, contains('MUG-502'));
    });

    testWidgets(
        'Export Barcode exports PDF for only the selected variation SKU',
        (tester) async {
      _setLargeViewport(tester);

      final tempDir = Directory.systemTemp.createTempSync('pos_var_export_');
      addTearDown(() {
        try {
          tempDir.deleteSync(recursive: true);
        } catch (_) {}
      });
      ExportStorage.rootOverride = tempDir.path;

      _seedEnv();
      await ProductRepository.instance.saveProducts(
        'BIZ-VAR-1',
        [_buildCatalogPoloProduct()],
      );

      await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: BarcodeScannerScreen())),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Export Barcode'));
      await tester.pumpAndSettle();

      await tester.enterText(
        find.descendant(of: find.byType(Dialog), matching: find.byType(TextField)),
        'Classic Polo',
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Classic Polo T-Shirt (Large - Blue)'));
      await tester.pumpAndSettle();

      expect(find.text('1 of 3 selected'), findsOneWidget);
      await tester.tap(
        find.descendant(
          of: find.byType(Dialog),
          matching: find.text('Export PDF'),
        ),
      );
      await tester.pump();
      for (var i = 0; i < 60; i++) {
        if (find.textContaining('Exported ').evaluate().isNotEmpty) break;
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pump();
      }
      await tester.pumpAndSettle();

      expect(find.textContaining('Exported 1 label(s)'), findsOneWidget);

      final exportedFiles = tempDir
          .listSync(recursive: true)
          .whereType<File>()
          .where((f) => f.path.toLowerCase().endsWith('.pdf'))
          .toList();
      expect(exportedFiles, hasLength(1));
      final pdfBytes = exportedFiles.single.readAsBytesSync();
      expect(utf8.decode(pdfBytes.take(5).toList()), equals('%PDF-'));
    });
  });
}
