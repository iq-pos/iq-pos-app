import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:flutter_frontend/data/printer_sqlite.dart';
import 'package:flutter_frontend/models/business_module_config.dart';
import 'package:flutter_frontend/models/receipt_model.dart';
import 'package:flutter_frontend/models/receipt_routing_model.dart';
import 'package:flutter_frontend/printing/esc_pos.dart';
import 'package:flutter_frontend/printing/inbuilt_printer.dart';
import 'package:flutter_frontend/screens/printers_screen.dart';
import 'package:flutter_frontend/services/business_module_service.dart';
import 'package:flutter_frontend/services/printer_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  GoogleFonts.config.allowRuntimeFetching = false;

  Map<String, dynamic> lanPrinterRow({
    int id = 1,
    String name = 'Namma Printer',
    bool enabled = true,
    bool order = true,
    bool kitchen = true,
    bool reports = true,
    bool isDefault = true,
  }) =>
      {
        'id': id,
        'printer_name': name,
        'connection_type': 'lan',
        'ip_address': '192.168.1.31',
        'port': 9100,
        'paper_size': 'mm80',
        'is_default': isDefault ? 1 : 0,
        'is_enabled': enabled ? 1 : 0,
        'order_receipt_enabled': order ? 1 : 0,
        'kitchen_receipt_enabled': kitchen ? 1 : 0,
        'print_reports': reports ? 1 : 0,
      };

  Map<String, dynamic> usbPrinterRow({
    int id = 2,
    String name = 'Printer printer-80 (USB)',
    bool enabled = true,
    bool order = true,
    bool kitchen = true,
    bool reports = true,
  }) =>
      {
        'id': id,
        'printer_name': name,
        'connection_type': 'usb',
        'usb_device_key': 'usb:2480:5743',
        'paper_size': 'mm80',
        'is_default': 0,
        'is_enabled': enabled ? 1 : 0,
        'order_receipt_enabled': order ? 1 : 0,
        'kitchen_receipt_enabled': kitchen ? 1 : 0,
        'print_reports': reports ? 1 : 0,
      };

  ReceiptData sampleOrderReceipt({String orderNumber = 'ORD-1042'}) =>
      ReceiptData(
        businessName: 'IQ Bistro',
        addrLine1: '12 Main Street',
        phoneNumber: '9876543210',
        order: ReceiptOrder(
          orderNumber: orderNumber,
          status: 'Completed',
          subtotal: 250.0,
          discount: 20.0,
          taxAmount: 11.5,
          taxPercentage: 5.0,
          total: 241.5,
          paymentMethod: 'Card',
          orderType: 'QuickSale',
          createdAt: DateTime(2026, 12, 1, 10, 30, 0),
        ),
        items: const [
          ReceiptItem(
            cartItemId: 1,
            quantity: 2,
            name: 'Masala Dosa',
            lineTotal: 250.0,
            selectedModifiers: [
              ReceiptSubItem(id: 1, name: 'Extra Ghee'),
            ],
          ),
        ],
        paperSize: PaperSize.mm80,
      );

  setUp(() async {
    PrinterSqlite.useInMemoryOnlyForTests = true;
    await PrinterSqlite.instance.resetForTests();
    SharedPreferences.setMockInitialValues({
      'printer_receipt_flags_migrated': true,
    });
    InbuiltPrinterManager.instance.resetForTesting();
    PrinterService.instance.resetMigrationCache();
    PrinterService.instance.resetPrinterGroupsCache();
    PrinterService.instance.sendReceiptOverride = null;
    PrinterService.instance.client = MockClient((req) async {
      if (req.url.path.endsWith('/api/printer-groups')) {
        return http.Response(
          jsonEncode({'success': true, 'printer_groups': []}),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      return http.Response('{}', 200);
    });
    BusinessModuleService.instance.configNotifier.value =
        BusinessModuleConfig.defaultForBusiness('988');
  });

  tearDown(() async {
    InbuiltPrinterManager.instance.resetForTesting();
    PrinterService.instance.sendReceiptOverride = null;
    PrinterService.instance.client = http.Client();
    await PrinterSqlite.instance.resetForTests();
    PrinterSqlite.useInMemoryOnlyForTests = false;
  });

  group('InbuiltPrinterInfo & automatic SDK detection parsing', () {
    test('parses SUNMI, iMin, and PAX native detection payloads', () {
      final sunmi = InbuiltPrinterInfo.fromMap({
        'detected': true,
        'initialized': true,
        'vendor': 'SUNMI',
        'manufacturer': 'SUNMI',
        'model': 'V2s',
        'sdkName': 'SUNMI Printer SDK',
        'paperSize': 'mm58',
        'statusText': 'Printer ready',
      });
      expect(sunmi.isReady, isTrue);
      expect(sunmi.vendor, 'SUNMI');
      expect(sunmi.displayName, 'Built-in SUNMI V2s');
      expect(sunmi.paperSize, PaperSize.mm58);

      final imin = InbuiltPrinterInfo.fromMap({
        'detected': true,
        'initialized': true,
        'vendor': 'iMin',
        'manufacturer': 'iMin',
        'model': 'D4-503',
        'sdkName': 'iMin Printer SDK V2',
        'paperSize': 'mm80',
        'statusText': 'Printer ready',
      });
      expect(imin.isReady, isTrue);
      expect(imin.vendor, 'iMin');
      expect(imin.paperSize, PaperSize.mm80);

      final pax = InbuiltPrinterInfo.fromMap({
        'detected': true,
        'initialized': true,
        'vendor': 'PAX',
        'manufacturer': 'PAX',
        'model': 'A920Pro',
        'sdkName': 'PAX NeptuneLite SDK',
        'paperSize': 'mm58',
        'statusText': 'Printer ready',
      });
      expect(pax.isReady, isTrue);
      expect(pax.vendor, 'PAX');
      expect(pax.displayName, 'Built-in PAX A920Pro');
    });

    test('unsupported hardware falls back to notDetected cleanly', () async {
      final info =
          await InbuiltPrinterManager.instance.autoDetectAndInitialize();
      expect(info.detected, isFalse);
      expect(info.isReady, isFalse);
      expect(info.displayName, 'No Inbuilt Printer');
    });
  });

  group('Order Receipt printing selection & ESC/POS reuse', () {
    test('detected built-in printer activates Order Receipt automatically without manual config and reuses ESC/POS layout', () async {
      InbuiltPrinterManager.instance.detectOverride = () async =>
          const InbuiltPrinterInfo(
            detected: true,
            initialized: true,
            vendor: 'SUNMI',
            manufacturer: 'SUNMI',
            model: 'V2s',
            sdkName: 'SUNMI Printer SDK',
            paperSize: PaperSize.mm58,
            statusText: 'Printer ready',
          );

      Uint8List? capturedBytes;
      String? capturedPaper;
      InbuiltPrinterManager.instance.printRawOverride = (bytes, paper) async {
        capturedBytes = bytes;
        capturedPaper = paper;
      };

      expect(
        await PrinterService.instance.isRoleActive(ReceiptRole.orderReceipt),
        isTrue,
      );
      expect(
        await PrinterService.instance.isRoleActive(ReceiptRole.kitchenReceipt),
        isFalse,
      );

      final res =
          await PrinterService.instance.printOrderReceipt(sampleOrderReceipt());

      expect(res.success, isTrue);
      expect(res.printerName, 'Built-in SUNMI V2s');
      expect(capturedPaper, PaperSize.mm58);
      expect(capturedBytes, isNotNull);

      final decoded = utf8.decode(capturedBytes!, allowMalformed: true);
      expect(decoded, contains('IQ Bistro'));
      expect(decoded, contains('ORD-1042'));
      expect(decoded, contains('Order Receipt'));
      expect(decoded, contains('Masala Dosa'));
      expect(decoded, contains('> Extra Ghee'));
      expect(decoded, contains('Subtotal'));
      expect(decoded, contains('Tax (5%)'));
      expect(decoded, contains('Discount'));
      expect(decoded, contains('241.50'));
      expect(decoded, contains('Thank You!'));
    });

    test('disabling Order Receipt on inbuilt printer switches back to LAN/USB only', () async {
      SharedPreferences.setMockInitialValues({
        'printer_settings': jsonEncode([lanPrinterRow()]),
        'printer_settings_next_id': 2,
        'printer_receipt_flags_migrated': true,
      });
      PrinterService.instance.resetMigrationCache();

      InbuiltPrinterManager.instance.detectOverride = () async =>
          const InbuiltPrinterInfo(
            detected: true,
            initialized: true,
            vendor: 'PAX',
            manufacturer: 'PAX',
            model: 'A920',
            paperSize: PaperSize.mm58,
          );

      var inbuiltCalled = 0;
      InbuiltPrinterManager.instance.printRawOverride = (_, _) async {
        inbuiltCalled++;
      };

      final externalPrinted = <String>[];
      PrinterService.instance.sendReceiptOverride = (printer, _) async {
        externalPrinted.add(printer.printerName);
      };

      // Initially enabled -> prints to BOTH inbuilt and configured LAN printer
      final bothRes =
          await PrinterService.instance.printOrderReceipt(sampleOrderReceipt());
      expect(bothRes.success, isTrue);
      expect(inbuiltCalled, 1);
      expect(externalPrinted, ['Namma Printer']);

      // Toggle inbuilt Order Receipt OFF -> prints ONLY to LAN printer
      await InbuiltPrinterManager.instance.setOrderReceiptEnabled(false);
      externalPrinted.clear();
      final lanOnlyRes =
          await PrinterService.instance.printOrderReceipt(sampleOrderReceipt());
      expect(lanOnlyRes.success, isTrue);
      expect(lanOnlyRes.printerName, 'Namma Printer');
      expect(inbuiltCalled, 1);
      expect(externalPrinted, ['Namma Printer']);
    });

    test('kitchen receipts never route to built-in printer and preserve LAN/USB behavior', () async {
      SharedPreferences.setMockInitialValues({
        'printer_settings': jsonEncode([usbPrinterRow(order: false, kitchen: true)]),
        'printer_settings_next_id': 3,
        'printer_receipt_flags_migrated': true,
      });
      PrinterService.instance.resetMigrationCache();

      InbuiltPrinterManager.instance.detectOverride = () async =>
          const InbuiltPrinterInfo(
            detected: true,
            initialized: true,
            vendor: 'iMin',
            manufacturer: 'iMin',
            model: 'M2-Pro',
            paperSize: PaperSize.mm58,
          );

      var inbuiltCalled = 0;
      InbuiltPrinterManager.instance.printRawOverride = (_, _) async {
        inbuiltCalled++;
      };

      final kitchenPrinted = <String>[];
      PrinterService.instance.sendReceiptOverride = (printer, _) async {
        kitchenPrinted.add(printer.printerName);
      };

      final res = await PrinterService.instance
          .printKitchenReceipt(sampleOrderReceipt());
      expect(res.success, isTrue);
      expect(kitchenPrinted, ['Printer printer-80 (USB)']);
      expect(inbuiltCalled, 0);
    });

    test('iMin and PAX built-in printers format ESC/POS Order Receipts via detected paper width', () async {
      for (final vendorCase in [
        (
          vendor: 'iMin',
          model: 'D4-503',
          paper: PaperSize.mm80,
          expectedName: 'Built-in iMin D4-503',
        ),
        (
          vendor: 'PAX',
          model: 'A920Pro',
          paper: PaperSize.mm58,
          expectedName: 'Built-in PAX A920Pro',
        ),
      ]) {
        InbuiltPrinterManager.instance.resetForTesting();
        InbuiltPrinterManager.instance.detectOverride = () async =>
            InbuiltPrinterInfo(
              detected: true,
              initialized: true,
              vendor: vendorCase.vendor,
              manufacturer: vendorCase.vendor,
              model: vendorCase.model,
              paperSize: vendorCase.paper,
              statusText: 'Printer ready',
            );

        String? capturedPaper;
        Uint8List? capturedBytes;
        InbuiltPrinterManager.instance.printRawOverride = (bytes, paper) async {
          capturedBytes = bytes;
          capturedPaper = paper;
        };

        final res =
            await PrinterService.instance.printOrderReceipt(sampleOrderReceipt());
        expect(res.success, isTrue);
        expect(res.printerName, vendorCase.expectedName);
        expect(capturedPaper, vendorCase.paper);
        final decoded = utf8.decode(capturedBytes!, allowMalformed: true);
        expect(decoded, contains('ORD-1042'));
        expect(decoded, contains('Masala Dosa'));
      }
    });
  });

  group('PrintersScreen updated layout matching design reference', () {
    testWidgets('renders Inbuilt Print Testing & Receipt Coverage side-by-side and 2-column printer cards', (tester) async {
      tester.view.devicePixelRatio = 1.0;
      tester.view.physicalSize = const Size(1280, 900);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      SharedPreferences.setMockInitialValues({
        'printer_settings': jsonEncode([
          lanPrinterRow(id: 1, name: 'Namma Printer', isDefault: true),
          usbPrinterRow(id: 2, name: 'Printer printer-80 (USB)'),
        ]),
        'printer_settings_next_id': 3,
        'printer_receipt_flags_migrated': true,
      });
      PrinterService.instance.resetMigrationCache();

      InbuiltPrinterManager.instance.detectOverride = () async =>
          const InbuiltPrinterInfo(
            detected: true,
            initialized: true,
            vendor: 'SUNMI',
            manufacturer: 'SUNMI',
            model: 'V2s',
            paperSize: PaperSize.mm58,
            statusText: 'Printer ready',
          );

      var testPrintCalls = 0;
      InbuiltPrinterManager.instance.printRawOverride = (_, _) async {
        testPrintCalls++;
      };

      await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: PrintersScreen())),
      );
      await tester.pumpAndSettle();

      expect(find.text('Inbuilt Print Testing'), findsOneWidget);
      expect(
        find.text("Control and test the device's inbuilt printer."),
        findsOneWidget,
      );
      expect(find.text('Printer Detected'), findsOneWidget);
      expect(find.text('Receipt Coverage'), findsOneWidget);
      expect(find.text('DEFAULT'), findsOneWidget);
      expect(find.text('LAN'), findsOneWidget);
      expect(find.text('USB'), findsOneWidget);

      // Verify side-by-side top cards
      final inbuiltRect =
          tester.getRect(find.byKey(const Key('inbuilt_print_testing_card')));
      final coverageRect = tester.getRect(find.text('Receipt Coverage'));
      expect(coverageRect.left, greaterThan(inbuiltRect.left));

      // Verify tapping Order Receipt switch in Inbuilt Print Testing persists false
      await tester.tap(find.byKey(const Key('inbuilt_order_receipt_switch')));
      await tester.pumpAndSettle();
      expect(
        await InbuiltPrinterManager.instance.isOrderReceiptEnabled(),
        isFalse,
      );

      // Verify tapping Printer Detected runs test print
      await tester.tap(find.byKey(const Key('inbuilt_printer_status_pill')));
      await tester.pumpAndSettle();
      expect(testPrintCalls, 1);
      expect(
        find.text('Test print sent to Built-in SUNMI V2s.'),
        findsOneWidget,
      );

      // Drain the 5-second status reset timer cleanly
      await tester.pump(const Duration(seconds: 6));
    });

    testWidgets('renders cleanly without overflow on narrow 360px handheld screen', (tester) async {
      tester.view.devicePixelRatio = 1.0;
      tester.view.physicalSize = const Size(360, 760);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      SharedPreferences.setMockInitialValues({
        'printer_settings': jsonEncode([lanPrinterRow()]),
        'printer_settings_next_id': 2,
        'printer_receipt_flags_migrated': true,
      });
      PrinterService.instance.resetMigrationCache();

      InbuiltPrinterManager.instance.detectOverride = () async =>
          const InbuiltPrinterInfo(
            detected: true,
            initialized: true,
            vendor: 'PAX',
            manufacturer: 'PAX',
            model: 'A920',
            paperSize: PaperSize.mm58,
            statusText: 'Printer ready',
          );

      await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: PrintersScreen())),
      );
      await tester.pumpAndSettle();

      expect(find.text('Inbuilt Print Testing'), findsOneWidget);
      expect(find.text('Receipt Coverage'), findsOneWidget);
      expect(find.text('Namma Printer, Built-in PAX A920'), findsOneWidget);
      expect(find.text('Namma Printer'), findsNWidgets(2));
      expect(tester.takeException(), isNull);
    });

    testWidgets('shows No Inbuilt Printer state when device has no built-in thermal printer', (tester) async {
      tester.view.devicePixelRatio = 1.0;
      tester.view.physicalSize = const Size(1280, 900);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      SharedPreferences.setMockInitialValues({
        'printer_settings': jsonEncode([lanPrinterRow()]),
        'printer_settings_next_id': 2,
        'printer_receipt_flags_migrated': true,
      });
      PrinterService.instance.resetMigrationCache();

      InbuiltPrinterManager.instance.detectOverride =
          () async => InbuiltPrinterInfo.notDetected;

      await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: PrintersScreen())),
      );
      await tester.pumpAndSettle();

      expect(find.text('No Inbuilt Printer'), findsOneWidget);
      final switchWidget = tester.widget<Switch>(
        find.byKey(const Key('inbuilt_order_receipt_switch')),
      );
      expect(switchWidget.onChanged, isNull);
      expect(find.text('Namma Printer'), findsNWidgets(3));
    });
  });
}
