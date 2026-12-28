import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:flutter_frontend/data/printer_sqlite.dart';
import 'package:flutter_frontend/models/printer_settings_model.dart';
import 'package:flutter_frontend/models/receipt_model.dart';
import 'package:flutter_frontend/models/receipt_routing_model.dart';
import 'package:flutter_frontend/printing/printer_job_queue.dart';
import 'package:flutter_frontend/screens/printers_screen.dart';
import 'package:flutter_frontend/services/printer_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    PrinterSqlite.useInMemoryOnlyForTests = true;
    await PrinterSqlite.instance.resetForTests();
    SharedPreferences.setMockInitialValues({});
    PrinterService.instance.clearSessionCache();
    PrinterService.reportPrintDispatcherOverride = null;
    PrinterService.instance.client = MockClient((_) async =>
        http.Response('{"success":true,"printer_groups":[]}', 200));
  });

  tearDown(() {
    PrinterService.reportPrintDispatcherOverride = null;
    PrinterService.instance.sendReceiptOverride = null;
    PrinterService.instance.client = http.Client();
    PrinterSqlite.useInMemoryOnlyForTests = false;
  });

  test('PrinterSettings & PrinterJobQueue handle wifi and bluetooth distinctly from usb and lan', () {
    const wifi = PrinterSettings(
      id: 1,
      printerName: 'Kitchen Wi-Fi',
      connectionType: 'wifi',
      ipAddress: '192.168.1.90',
      port: 9100,
      printReports: true,
    );
    const bt = PrinterSettings(
      id: 2,
      printerName: 'Mobile BT',
      connectionType: 'bluetooth',
      bluetoothAddress: 'AA:BB:CC:DD:EE:FF',
      printReports: true,
    );

    expect(wifi.isWifi, isTrue);
    expect(wifi.isNetwork, isTrue);
    expect(wifi.isLan, isFalse);
    expect(wifi.isUsbLabelPrinterMode, isFalse);
    expect(PrinterJobQueue.printerLogicalKey(wifi), 'printer:wifi:192.168.1.90:9100');

    expect(bt.isBluetooth, isTrue);
    expect(bt.isUsb, isFalse);
    expect(bt.isUsbLabelPrinterMode, isFalse);
    expect(PrinterJobQueue.printerLogicalKey(bt), 'printer:bluetooth:aa:bb:cc:dd:ee:ff');

    final btJson = bt.toJson();
    expect(btJson['connection_type'], 'bluetooth');
    expect(btJson['bluetooth_address'], 'AA:BB:CC:DD:EE:FF');
    final btRestored = PrinterSettings.fromJson(btJson);
    expect(btRestored.bluetoothAddress, 'AA:BB:CC:DD:EE:FF');
    expect(btRestored.isBluetooth, isTrue);
  });

  test('Wi-Fi and Bluetooth CRUD, duplicate check, reports, and receipt dispatch work without affecting USB/LAN', () async {
    // 1. Create USB, LAN, Wi-Fi, Bluetooth
    expect(
      (await PrinterService.instance.create(
        printerName: 'Counter USB',
        connectionType: 'usb',
        usbDeviceKey: 'usb:1:2',
        printReports: true,
      ))
          .success,
      isTrue,
    );
    expect(
      (await PrinterService.instance.create(
        printerName: 'Counter LAN',
        connectionType: 'lan',
        ipAddress: '192.168.1.50',
        port: 9100,
        printReports: true,
      ))
          .success,
      isTrue,
    );
    expect(
      (await PrinterService.instance.create(
        printerName: 'Patio Wi-Fi',
        connectionType: 'wifi',
        ipAddress: '192.168.1.99',
        port: 9100,
        printReports: true,
      ))
          .success,
      isTrue,
    );
    expect(
      (await PrinterService.instance.create(
        printerName: 'Handheld BT',
        connectionType: 'bluetooth',
        bluetoothAddress: '11:22:33:44:55:66',
        printReports: true,
      ))
          .success,
      isTrue,
    );

    // Duplicate Bluetooth MAC address rejected
    final dupBt = await PrinterService.instance.create(
      printerName: 'Handheld BT Copy',
      connectionType: 'bluetooth',
      bluetoothAddress: '11:22:33:44:55:66',
    );
    expect(dupBt.success, isFalse);

    // Wi-Fi missing IP rejected
    final badWifi = await PrinterService.instance.create(
      printerName: 'Bad Wi-Fi',
      connectionType: 'wifi',
      ipAddress: '',
      port: 9100,
    );
    expect(badWifi.success, isFalse);

    final all = await PrinterService.instance.list();
    expect(all.length, 4);

    final wifiPrinter = all.firstWhere((p) => p.isWifi);
    final btPrinter = all.firstWhere((p) => p.isBluetooth);

    // SQLite print_reports toggle works for Wi-Fi independently of LAN
    await PrinterService.instance.togglePrintReports(wifiPrinter.id, false);
    expect(await PrinterSqlite.instance.getWifiPrintReports(wifiPrinter.id), 0);
    await PrinterService.instance.togglePrintReports(wifiPrinter.id, true);
    expect(await PrinterSqlite.instance.getWifiPrintReports(wifiPrinter.id), 1);

    // Report dispatch hits all 4 enabled printers
    final reportTargets = <String>[];
    PrinterService.reportPrintDispatcherOverride = (printer, bytes) async {
      reportTargets.add(printer.connectionType);
    };
    final reportRes = await PrinterService.instance.sendReportRawBytes(
      Uint8List.fromList([0x1B, 0x40]),
    );
    expect(reportRes.success, isTrue);
    expect(reportTargets.toSet(), {'usb', 'lan', 'wifi', 'bluetooth'});

    // Receipt routing dispatch hits Wi-Fi & Bluetooth cleanly
    final receiptTargets = <String>[];
    PrinterService.instance.sendReceiptOverride = (printer, data) async {
      receiptTargets.add(printer.connectionType);
    };
    final orderTargets =
        await PrinterService.instance.printersForRole(ReceiptRole.orderReceipt);
    expect(orderTargets.map((p) => p.connectionType).toSet(),
        {'usb', 'lan', 'wifi', 'bluetooth'});

    for (final p in [wifiPrinter, btPrinter]) {
      await PrinterService.instance.sendReceiptToPrinter(
        p,
        const ReceiptData(
          businessName: 'Demo Cafe',
          order: ReceiptOrder(orderNumber: 'ORD-1'),
          items: [],
        ),
      );
    }
    expect(receiptTargets, ['wifi', 'bluetooth']);

    // Delete Wi-Fi & Bluetooth keeps USB & LAN intact
    await PrinterService.instance.delete(wifiPrinter.id);
    await PrinterService.instance.delete(btPrinter.id);
    final remaining = await PrinterService.instance.list();
    expect(remaining.map((p) => p.connectionType).toSet(), {'usb', 'lan'});
  });

  test('applyServerLanPrinters preserves local USB and Bluetooth while syncing LAN and Wi-Fi', () async {
    await PrinterService.instance.create(
      printerName: 'Local USB',
      connectionType: 'usb',
      usbDeviceKey: 'usb:9:9',
    );
    await PrinterService.instance.create(
      printerName: 'Local BT',
      connectionType: 'bluetooth',
      bluetoothAddress: 'AA:11:22:33:44:55',
    );

    await PrinterService.instance.applyServerLanPrinters([
      {
        'id': 41,
        'printer_name': 'Server LAN',
        'connection_type': 'lan',
        'ip_address': '10.0.0.10',
        'port': 9100,
      },
      {
        'id': 42,
        'printer_name': 'Server Wi-Fi',
        'connection_type': 'wifi',
        'ip_address': '10.0.0.11',
        'port': 9100,
      },
    ]);

    final all = await PrinterService.instance.list();
    expect(all.map((p) => p.connectionType).toSet(),
        {'usb', 'bluetooth', 'lan', 'wifi'});
    expect(jsonEncode(all.map((p) => p.toJson()).toList()), contains('AA:11:22:33:44:55'));
  });

  testWidgets('PrinterFormPanel shows all 4 connection options and switches to Wi-Fi and Bluetooth fields', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1280, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: PrinterFormPanel(
              onSaved: () {},
              onCancel: () {},
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('connection_toggle_usb')), findsOneWidget);
    expect(find.byKey(const Key('connection_toggle_lan')), findsOneWidget);
    expect(find.byKey(const Key('connection_toggle_wifi')), findsOneWidget);
    expect(find.byKey(const Key('connection_toggle_bluetooth')), findsOneWidget);

    await tester.tap(find.byKey(const Key('connection_toggle_wifi')));
    await tester.pumpAndSettle();
    expect(find.text('IP address'), findsOneWidget);
    expect(find.text('Port'), findsOneWidget);

    await tester.tap(find.byKey(const Key('connection_toggle_bluetooth')));
    await tester.pumpAndSettle();
    expect(find.text('Paired Bluetooth Printer'), findsOneWidget);
    expect(find.text('MAC address'), findsOneWidget);
  });
}
