import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:flutter_frontend/data/business_details_sqlite.dart';
import 'package:flutter_frontend/data/printer_sqlite.dart';
import 'package:flutter_frontend/models/business_module_config.dart';
import 'package:flutter_frontend/models/printer_settings_model.dart';
import 'package:flutter_frontend/models/terminal_model.dart';
import 'package:flutter_frontend/printing/esc_pos.dart';
import 'package:flutter_frontend/services/business_module_service.dart';
import 'package:flutter_frontend/services/printer_service.dart';
import 'package:flutter_frontend/services/receipt_service.dart';
import 'package:flutter_frontend/services/report_print_service.dart';
import 'package:flutter_frontend/services/terminal_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  late Directory tempDir;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('selective_report_test_');
    PrinterSqlite.directoryOverride = tempDir.path;
    BusinessDetailsSqlite.directoryOverride = tempDir.path;

    SharedPreferences.setMockInitialValues({});
    PrinterService.instance.resetMigrationCache();
    PrinterService.instance.resetPrinterGroupsCache();
    PrinterService.instance.client = MockClient(
      (_) async => http.Response('{"printer_groups":[]}', 200),
    );
    PrinterService.reportPrintDispatcherOverride = null;
    ReportPrintService.printDispatcherOverride = null;

    // Reset sqlite singletons
    await PrinterSqlite.instance.resetForTests();

    // Set Primary terminal so PrintGate allows printing
    await TerminalService.instance.selectTerminal(
      const TerminalModel(
        id: 1,
        businessId: '1',
        terminalCode: 'TERM-01',
        terminalName: 'Primary POS',
        terminalType: 'Primary',
        status: 'Active',
        printReceipt: true,
      ),
    );
  });

  tearDown(() async {
    PrinterService.reportPrintDispatcherOverride = null;
    ReportPrintService.printDispatcherOverride = null;
    await TerminalService.instance.clearTerminal();
    await PrinterSqlite.instance.resetForTests();
    PrinterSqlite.directoryOverride = null;
    BusinessDetailsSqlite.directoryOverride = null;
    if (tempDir.existsSync()) {
      try {
        tempDir.deleteSync(recursive: true);
      } catch (_) {}
    }
  });

  group('Requirement 1 & 2: Local Database Storage – LAN in SQLite, USB in SharedPreferences', () {
    test('LAN printer print_reports setting is saved to local SQLite printers table', () async {
      await PrinterSqlite.instance.open();

      const lanPrinter = PrinterSettings(
        id: 101,
        printerName: 'Counter LAN',
        connectionType: 'lan',
        ipAddress: '192.168.1.150',
        port: 9100,
        isEnabled: true,
        printReports: true,
      );

      // Save LAN printer to SQLite
      await PrinterSqlite.instance.saveLanPrinter(lanPrinter);

      // Retrieve print_reports setting directly from SQLite
      final reportsEnabled = await PrinterSqlite.instance.getLanPrintReports(101);
      expect(reportsEnabled, 1);

      // Toggle off in SQLite
      await PrinterSqlite.instance.updateLanPrintReports(101, 0);
      final reportsDisabled = await PrinterSqlite.instance.getLanPrintReports(101);
      expect(reportsDisabled, 0);
    });

    test('USB printers are strictly rejected from SQLite printers table', () async {
      await PrinterSqlite.instance.open();

      const usbPrinter = PrinterSettings(
        id: 202,
        printerName: 'Front USB',
        connectionType: 'usb',
        usbDeviceKey: 'USB_FRONT',
        isEnabled: true,
        printReports: true,
      );

      // Attempting to save USB printer to SQLite does nothing
      await PrinterSqlite.instance.saveLanPrinter(usbPrinter);

      final lanPrinters = await PrinterSqlite.instance.getLanPrinters();
      expect(lanPrinters.where((p) => p['id'] == 202), isEmpty);

      final val = await PrinterSqlite.instance.getLanPrintReports(202);
      expect(val, isNull);
    });

    test('USB printer print_reports setting is saved and loaded only via SharedPreferences', () async {
      final prefs = await SharedPreferences.getInstance();

      final usbPrinter = const PrinterSettings(
        id: 303,
        printerName: 'Kitchen USB',
        connectionType: 'usb',
        isEnabled: true,
        printReports: true,
      );

      await prefs.setString(
        'printer_settings',
        jsonEncode([usbPrinter.toJson()]),
      );

      final loaded = await PrinterService.instance.list();
      expect(loaded.length, 1);
      expect(loaded.first.id, 303);
      expect(loaded.first.printReports, isTrue);

      // Toggle USB printer report setting
      await PrinterService.instance.togglePrintReports(303, false);

      final reloaded = await PrinterService.instance.list();
      expect(reloaded.first.printReports, isFalse);

      // SQLite must remain completely empty for USB printers
      final sqliteLan = await PrinterSqlite.instance.getLanPrinters();
      expect(sqliteLan, isEmpty);
    });

    test('PrinterService merges LAN print_reports from SQLite across app reloads', () async {
      final prefs = await SharedPreferences.getInstance();

      // Simulate LAN printer in SharedPreferences with printReports = false
      final lanPrinter = const PrinterSettings(
        id: 404,
        printerName: 'Bar LAN',
        connectionType: 'lan',
        ipAddress: '192.168.1.180',
        isEnabled: true,
        printReports: false,
      );

      await prefs.setString(
        'printer_settings',
        jsonEncode([lanPrinter.toJson()]),
      );

      // Explicitly set print_reports = 1 in SQLite
      await PrinterSqlite.instance.saveLanPrinter(
        lanPrinter.copyWith(printReports: true),
      );

      // Load via PrinterService: should merge print_reports = true from SQLite
      final list = await PrinterService.instance.list();
      expect(list.length, 1);
      expect(list.first.id, 404);
      expect(list.first.printReports, isTrue);
    });
  });

  group('Requirement 3 & 4: Selective Report Printing for LAN & USB Printers', () {
    test('Cash Register Report prints ONLY to printers where printReports = true', () async {
      final prefs = await SharedPreferences.getInstance();

      final printers = [
        const PrinterSettings(
          id: 1,
          printerName: 'Reports LAN Printer',
          connectionType: 'lan',
          ipAddress: '192.168.1.10',
          port: 9100,
          isEnabled: true,
          printReports: true, // Should print
        ),
        const PrinterSettings(
          id: 2,
          printerName: 'Orders Only LAN Printer',
          connectionType: 'lan',
          ipAddress: '192.168.1.11',
          port: 9100,
          isEnabled: true,
          printReports: false, // Must NOT print
        ),
        const PrinterSettings(
          id: 3,
          printerName: 'Reports USB Printer',
          connectionType: 'usb',
          isEnabled: true,
          printReports: true, // Should print
        ),
        const PrinterSettings(
          id: 4,
          printerName: 'Orders Only USB Printer',
          connectionType: 'usb',
          isEnabled: true,
          printReports: false, // Must NOT print
        ),
      ];

      await prefs.setString(
        'printer_settings',
        jsonEncode(printers.map((p) => p.toJson()).toList()),
      );

      // Ensure SQLite has matching LAN printer settings
      await PrinterSqlite.instance.saveLanPrinter(printers[0]);
      await PrinterSqlite.instance.saveLanPrinter(printers[1]);

      final dispatched = <String>[];
      PrinterService.reportPrintDispatcherOverride = (printer, buffer) async {
        dispatched.add(printer.printerName);
      };

      final result = await ReceiptService.printShiftZReportResult(
        summary: {
          'shift_number': 'SHIFT-101',
          'status': 'Closed',
          'total_net_sales': 500.0,
        },
      );

      expect(result.success, isTrue);
      // Both eligible printers (1 LAN + 1 USB) received the report
      expect(dispatched, ['Reports LAN Printer', 'Reports USB Printer']);
      expect(dispatched, isNot(contains('Orders Only LAN Printer')));
      expect(dispatched, isNot(contains('Orders Only USB Printer')));
    });

    test('Reports Screen prints ONLY to eligible printers (printReports = true)', () async {
      final prefs = await SharedPreferences.getInstance();

      final printers = [
        const PrinterSettings(
          id: 10,
          printerName: 'LAN Reporter',
          connectionType: 'lan',
          ipAddress: '192.168.1.20',
          port: 9100,
          isEnabled: true,
          printReports: true,
        ),
        const PrinterSettings(
          id: 11,
          printerName: 'LAN Non-Reporter',
          connectionType: 'lan',
          ipAddress: '192.168.1.21',
          port: 9100,
          isEnabled: true,
          printReports: false,
        ),
      ];

      await prefs.setString(
        'printer_settings',
        jsonEncode(printers.map((p) => p.toJson()).toList()),
      );
      await PrinterSqlite.instance.saveLanPrinter(printers[0]);
      await PrinterSqlite.instance.saveLanPrinter(printers[1]);

      final dispatched = <String>[];
      PrinterService.reportPrintDispatcherOverride = (printer, buffer) async {
        dispatched.add(printer.printerName);
      };

      // 1. Product Report
      final prodResult = await ReceiptService.printProductReportResult(
        targetDate: '2026-11-20',
        categories: [],
        summary: {'total_product_sales': 150.0},
      );
      expect(prodResult.success, isTrue);
      expect(dispatched, ['LAN Reporter']);
      dispatched.clear();

      // 2. Category Report
      final catResult = await ReceiptService.printCategoryReportResult(
        targetDate: '2026-11-20',
        categories: [],
        summary: {'total_product_sales': 150.0},
      );
      expect(catResult.success, isTrue);
      expect(dispatched, ['LAN Reporter']);
      dispatched.clear();

      // 3. Hourly Report
      final hourlyResult = await ReceiptService.printHourlyReportResult(
        targetDate: '2026-11-20',
        hours: [],
        summary: {},
      );
      expect(hourlyResult.success, isTrue);
      expect(dispatched, ['LAN Reporter']);
    });

    test('Analytics Dashboard printReport prints to all LAN & USB printers where printReports = true', () async {
      final prefs = await SharedPreferences.getInstance();

      final printers = [
        const PrinterSettings(
          id: 31,
          printerName: 'Dashboard LAN',
          connectionType: 'lan',
          ipAddress: '192.168.1.31',
          port: 9100,
          isEnabled: true,
          printReports: true,
        ),
        const PrinterSettings(
          id: 32,
          printerName: 'Dashboard USB',
          connectionType: 'usb',
          isEnabled: true,
          printReports: true,
        ),
        const PrinterSettings(
          id: 33,
          printerName: 'Non-Report LAN',
          connectionType: 'lan',
          ipAddress: '192.168.1.33',
          port: 9100,
          isEnabled: true,
          printReports: false,
        ),
      ];

      await prefs.setString(
        'printer_settings',
        jsonEncode(printers.map((p) => p.toJson()).toList()),
      );
      await PrinterSqlite.instance.saveLanPrinter(printers[0]);
      await PrinterSqlite.instance.saveLanPrinter(printers[2]);

      final dispatched = <String>[];
      ReportPrintService.printDispatcherOverride = (printer, buffer) async {
        dispatched.add(printer.printerName);
      };

      final result = await ReportPrintService.printReport(
        stats: {'total_sales': 1000.0, 'net_sales': 950.0},
        startDate: '2026-11-01',
        endDate: '2026-11-20',
      );

      expect(result.success, isTrue);
      expect(dispatched, ['Dashboard LAN', 'Dashboard USB']);
      expect(dispatched, isNot(contains('Non-Report LAN')));
    });

    test('returns descriptive failure when no printers have report printing enabled', () async {
      final prefs = await SharedPreferences.getInstance();

      // Printer configured, but printReports is false
      final printers = [
        const PrinterSettings(
          id: 40,
          printerName: 'Only Order Printer',
          connectionType: 'lan',
          ipAddress: '192.168.1.40',
          port: 9100,
          isEnabled: true,
          printReports: false,
        ),
      ];

      await prefs.setString(
        'printer_settings',
        jsonEncode(printers.map((p) => p.toJson()).toList()),
      );

      final result = await ReceiptService.printShiftZReportResult(
        summary: {'shift_number': 'SHIFT-999'},
      );

      expect(result.success, isFalse);
      expect(result.error, contains('No printer has report printing enabled'));
    });
  });

  group('Requirement 5 & 6: Business Logo, Address Lines & Local Storage Header', () {
    test('Report header includes business name, address, addr_line1, addr_line2, phone, and logo when available', () async {
      // Configure local business profile in BusinessModuleService
      BusinessModuleService.instance.configNotifier.value = BusinessModuleConfig(
        businessId: 'biz_01',
        companyName: 'Gourmet Bistro',
        industry: 'Restaurant',
        ownerName: 'Chef John',
        email: 'chef@bistro.com',
        phone: '9876543210',
        status: 'Active',
        address: '123 Food Street',
        addrLine1: 'Ground Floor, Block B',
        addrLine2: 'Tech Park Area',
        logoPath: '',
        logoUrl: '',
        moduleDineIn: true,
        moduleQuickSale: true,
        moduleAnalyticsDashboard: true,
        modulePrinters: true,
        moduleBarcode: true,
        moduleEmailConfiguration: true,
        moduleStockManagement: true,
        updatedAt: DateTime.parse('2026-11-20T10:00:00Z'),
      );

      final header = await ReceiptService.resolveReportHeaderInfo();
      expect(header.businessName, 'Gourmet Bistro');
      expect(header.address, '123 Food Street');
      expect(header.addrLine1, 'Ground Floor, Block B');
      expect(header.addrLine2, 'Tech Park Area');
      expect(header.phoneNumber, '9876543210');

      // Verify generated thermal lines include these fields centered
      final lines = buildShiftZReportLines(
        businessName: header.businessName,
        address: header.address,
        addrLine1: header.addrLine1,
        addrLine2: header.addrLine2,
        phoneNumber: header.phoneNumber,
        summary: {'shift_number': 'S-01'},
      );

      final lineTexts = lines.map((l) => l.text).toList();
      expect(lineTexts, contains('Gourmet Bistro'));
      expect(lineTexts, contains('123 Food Street'));
      expect(lineTexts, contains('Ground Floor, Block B'));
      expect(lineTexts, contains('Tech Park Area'));
      expect(lineTexts, contains('Tel: 9876543210'));
    });

    test('Omits empty or unavailable address lines cleanly without placeholders', () {
      final lines = buildShiftZReportLines(
        businessName: 'Minimal Cafe',
        address: null,
        addrLine1: null,
        addrLine2: null,
        phoneNumber: null,
        summary: {'shift_number': 'S-02'},
      );

      final lineTexts = lines.map((l) => l.text).toList();
      expect(lineTexts, contains('Minimal Cafe'));
      expect(lineTexts.any((t) => t.contains('null')), isFalse);
      expect(lineTexts.any((t) => t.startsWith('Tel:')), isFalse);
    });

    test('Daily Consolidated Cash Report formats logo bit-image, address lines and business details', () {
      final dummyLogoEscPos = Uint8List.fromList([0x1d, 0x76, 0x30, 0x00, 0x01, 0x00, 0x01, 0x00, 0xff]);

      final buffer = buildDailyConsolidatedReport(
        businessName: 'Bistro Express',
        address: '45 Market Road',
        addrLine1: 'Suite 200',
        addrLine2: 'North Wing',
        phoneNumber: '044-12345678',
        targetDate: '2026-11-20',
        summary: {'total_shifts': 2, 'total_gross_sales': 1200.0},
        shifts: [],
        prebuiltLogoEscPos: dummyLogoEscPos,
      );

      final str = latin1.decode(buffer);
      expect(str, contains('Bistro Express'));
      expect(str, contains('45 Market Road'));
      expect(str, contains('Suite 200'));
      expect(str, contains('North Wing'));
      expect(str, contains('Tel: 044-12345678'));
      expect(str, contains('DAILY CASH REPORT'));
    });
  });
}
