import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:flutter_frontend/models/printer_settings_model.dart';
import 'package:flutter_frontend/models/terminal_model.dart';
import 'package:flutter_frontend/services/printer_service.dart';
import 'package:flutter_frontend/services/report_print_service.dart';
import 'package:flutter_frontend/services/terminal_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final sampleStats = <String, dynamic>{
    'total_sales': 1250.0,
    'total_discount': 50.0,
    'total_tax': 60.0,
    'net_sales': 1200.0,
    'total_revenue': 1260.0,
    'total_orders': 45,
    'completed_orders': 42,
    'pending_orders': 2,
    'cancelled_orders': 1,
    'average_order_value': 28.0,
  };

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    PrinterService.instance.resetMigrationCache();
    PrinterService.instance.resetPrinterGroupsCache();
    ReportPrintService.printDispatcherOverride = null;

    // Set Primary terminal so PrintGate and TerminalService permit printing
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
    ReportPrintService.printDispatcherOverride = null;
    await TerminalService.instance.clearTerminal();
  });

  group('Enhancement 2: Analytics Report – Print to All Connected Printers', () {
    test('prints report to ALL configured and enabled LAN and USB printers', () async {
      final prefs = await SharedPreferences.getInstance();
      final printers = [
        const PrinterSettings(
          id: 1,
          printerName: 'Counter LAN Printer',
          connectionType: 'lan',
          ipAddress: '192.168.1.101',
          port: 9100,
          paperSize: 'mm80',
          isEnabled: true,
          isDefault: true,
          printReports: true,
        ),
        const PrinterSettings(
          id: 2,
          printerName: 'Receipt USB Printer',
          connectionType: 'usb',
          usbDeviceKey: 'USB_001',
          paperSize: 'mm58',
          isEnabled: true,
          isDefault: false,
          printReports: true,
        ),
        const PrinterSettings(
          id: 3,
          printerName: 'Kitchen LAN Printer',
          connectionType: 'lan',
          ipAddress: '192.168.1.102',
          port: 9100,
          paperSize: 'mm80',
          isEnabled: true,
          isDefault: false,
          printReports: true,
        ),
        const PrinterSettings(
          id: 4,
          printerName: 'Disabled Backup Printer',
          connectionType: 'usb',
          paperSize: 'mm80',
          isEnabled: false, // Disabled printer should NOT receive prints
          isDefault: false,
          printReports: true,
        ),
      ];

      await prefs.setString(
        'printer_settings',
        jsonEncode(printers.map((p) => p.toJson()).toList()),
      );

      final dispatchedPrinters = <String>[];
      final dispatchedPaperSizes = <String>[];

      ReportPrintService.printDispatcherOverride = (printer, buffer) async {
        dispatchedPrinters.add(printer.printerName);
        dispatchedPaperSizes.add(printer.paperSize);
      };

      final result = await ReportPrintService.printReport(
        stats: sampleStats,
        startDate: '2026-11-01',
        endDate: '2026-11-20',
      );

      // Verify print was triggered for every eligible printer (all 3 enabled printers: 2 LAN + 1 USB)
      expect(result.success, isTrue);
      expect(dispatchedPrinters.length, 3);
      expect(dispatchedPrinters, contains('Counter LAN Printer'));
      expect(dispatchedPrinters, contains('Receipt USB Printer'));
      expect(dispatchedPrinters, contains('Kitchen LAN Printer'));
      expect(dispatchedPrinters, isNot(contains('Disabled Backup Printer')));

      // Verify custom paper size was matched for each printer
      expect(dispatchedPaperSizes, ['mm80', 'mm80', 'mm58']);

      // Result should list all printers that printed
      expect(result.printerName, contains('Counter LAN Printer'));
      expect(result.printerName, contains('Receipt USB Printer'));
      expect(result.printerName, contains('Kitchen LAN Printer'));
      expect(result.error, isNull);
    });

    test('does not restrict printing to only primary or default printer', () async {
      final prefs = await SharedPreferences.getInstance();
      final printers = [
        const PrinterSettings(
          id: 10,
          printerName: 'Primary Default USB',
          connectionType: 'usb',
          isEnabled: true,
          isDefault: true,
          printReports: true,
        ),
        const PrinterSettings(
          id: 11,
          printerName: 'Secondary LAN Printer',
          connectionType: 'lan',
          ipAddress: '192.168.1.200',
          port: 9100,
          isEnabled: true,
          isDefault: false,
          printReports: true,
        ),
      ];

      await prefs.setString(
        'printer_settings',
        jsonEncode(printers.map((p) => p.toJson()).toList()),
      );

      final printedNames = <String>[];
      ReportPrintService.printDispatcherOverride = (printer, buffer) async {
        printedNames.add(printer.printerName);
      };

      final result = await ReportPrintService.printReport(
        stats: sampleStats,
        startDate: '2026-11-01',
        endDate: '2026-11-20',
      );

      expect(result.success, isTrue);
      // Confirmed: both primary AND non-primary printers printed
      expect(printedNames, ['Primary Default USB', 'Secondary LAN Printer']);
    });

    test('handles partial failure gracefully when one printer fails', () async {
      final prefs = await SharedPreferences.getInstance();
      final printers = [
        const PrinterSettings(
          id: 21,
          printerName: 'Online Printer',
          connectionType: 'lan',
          ipAddress: '192.168.1.50',
          port: 9100,
          isEnabled: true,
          printReports: true,
        ),
        const PrinterSettings(
          id: 22,
          printerName: 'Offline Printer',
          connectionType: 'lan',
          ipAddress: '192.168.1.51',
          port: 9100,
          isEnabled: true,
          printReports: true,
        ),
      ];

      await prefs.setString(
        'printer_settings',
        jsonEncode(printers.map((p) => p.toJson()).toList()),
      );

      ReportPrintService.printDispatcherOverride = (printer, buffer) async {
        if (printer.printerName == 'Offline Printer') {
          throw Exception('Connection timed out');
        }
      };

      final result = await ReportPrintService.printReport(
        stats: sampleStats,
        startDate: '2026-11-01',
        endDate: '2026-11-20',
      );

      // Succeeded overall because at least one printer printed
      expect(result.success, isTrue);
      expect(result.printerName, 'Online Printer');
      expect(result.error, contains('Failed on: Offline Printer: Exception: Connection timed out'));
    });

    test('returns failure when no eligible printers are configured', () async {
      final result = await ReportPrintService.printReport(
        stats: sampleStats,
        startDate: '2026-11-01',
        endDate: '2026-11-20',
      );

      expect(result.success, isFalse);
      expect(result.error, contains('No active printer has report printing enabled'));
    });
  });
}
