import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:flutter_frontend/models/printer_settings_model.dart';
import 'package:flutter_frontend/services/printer_service.dart';

/// Where a logo picked on Android actually comes from.
///
/// Only Windows opens a native file dialog; every other platform uploads the
/// image and gets back a URL the backend serves it from. Saving a printer then
/// tried to `File.copy` that URL, which is what produced
/// `PathNotFoundException … path = 'http://…/uploads/product-….png'` on a real
/// device. These tests hold the download path in place.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory appSupport;

  /// The bytes a fetched logo is expected to arrive as — a valid 1x1 PNG so
  /// nothing downstream chokes on the file it finds.
  final logoBytes = base64Decode(
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==',
  );

  // One directory for the whole file: PrinterService is a singleton that
  // caches the resolved logos dir, so a fresh temp dir per test would leave it
  // pointing at one that had already been deleted.
  setUpAll(() async {
    appSupport = await Directory.systemTemp.createTemp('printer-logo-test');
    TestDefaultBinaryMessengerBinding
        .instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (call) async => appSupport.path,
    );
  });

  setUp(() async {
    SharedPreferences.setMockInitialValues({});

    PrinterService.instance.client = MockClient((request) async {
      if (request.url.path.endsWith('.png')) {
        return http.Response.bytes(logoBytes, 200);
      }
      return http.Response('not found', 404);
    });
  });

  tearDown(() {
    PrinterService.instance.client = http.Client();
  });

  tearDownAll(() async {
    TestDefaultBinaryMessengerBinding
        .instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      null,
    );
    if (await appSupport.exists()) {
      await appSupport.delete(recursive: true);
    }
  });

  Future<PrinterSettings?> firstPrinter() async {
    final printers = await PrinterService.instance.list();
    return printers.isEmpty ? null : printers.first;
  }

  group('logo picked as an uploaded URL', () {
    test('create downloads it into store-logos instead of copying a URL',
        () async {
      final result = await PrinterService.instance.create(
        printerName: 'Counter',
        connectionType: 'usb',
        storeLogo:
            'https://example.test/uploads/product-1786091914326-836797523.png',
      );

      // The old code reached File.copy with an http URL and threw, which
      // create reported as a failed save.
      expect(result.success, isTrue, reason: result.error);

      final saved = await firstPrinter();
      final stored = saved!.storeLogoPath!;
      expect(stored, isNot(startsWith('http')));
      expect(stored, endsWith('.png'));

      final onDisk = File(
        '${(await PrinterService.instance.getStoreLogosDir()).path}'
        '${Platform.pathSeparator}$stored',
      );
      expect(await onDisk.exists(), isTrue);
      expect(await onDisk.readAsBytes(), logoBytes);
    });

    test('update takes the same route', () async {
      await PrinterService.instance
          .create(printerName: 'Counter', connectionType: 'usb');
      final created = await firstPrinter();

      final result = await PrinterService.instance.update(
        id: created!.id,
        printerName: 'Counter',
        connectionType: 'usb',
        storeLogo: 'https://example.test/uploads/logo.png',
      );

      expect(result.success, isTrue, reason: result.error);
      expect((await firstPrinter())!.storeLogoPath, isNot(startsWith('http')));
    });

    test('an unreachable URL is kept rather than losing the logo', () async {
      // The bytes can still be fetched at print time, so a save must not fail
      // and must not silently drop the logo the operator just picked.
      const url = 'https://example.test/uploads/gone.jpg';

      final result = await PrinterService.instance.create(
        printerName: 'Counter',
        connectionType: 'usb',
        storeLogo: url,
      );

      expect(result.success, isTrue, reason: result.error);
      expect((await firstPrinter())!.storeLogoPath, url);
    });
  });

  group('logo already inside store-logos', () {
    test('an edit that leaves it alone does not re-copy it', () async {
      await PrinterService.instance.create(
        printerName: 'Counter',
        connectionType: 'usb',
        storeLogo: 'https://example.test/uploads/logo.png',
      );
      final created = await firstPrinter();
      final filename = created!.storeLogoPath!;

      await PrinterService.instance.update(
        id: created.id,
        printerName: 'Counter renamed',
        connectionType: 'usb',
        storeLogo: filename, // what the form hands back untouched
      );

      // A bare filename is neither remote nor absolute; passing it to the copy
      // path resolved it against the working directory and threw.
      expect((await firstPrinter())!.storeLogoPath, filename);
    });

    test('removing the logo clears it', () async {
      await PrinterService.instance.create(
        printerName: 'Counter',
        connectionType: 'usb',
        storeLogo: 'https://example.test/uploads/logo.png',
      );
      final created = await firstPrinter();

      await PrinterService.instance.update(
        id: created!.id,
        printerName: 'Counter',
        connectionType: 'usb',
        storeLogo: null,
      );

      expect((await firstPrinter())!.storeLogoPath, isNull);
    });
  });

  group('usbDeviceKey', () {
    test('is what the printer is addressed by, apart from its name', () async {
      await PrinterService.instance.create(
        printerName: 'Epson TM-T20 (USB)',
        connectionType: 'usb',
        usbDeviceKey: 'usb:04b8:0202',
      );

      final saved = await firstPrinter();
      expect(saved!.printerName, 'Epson TM-T20 (USB)');
      expect(saved.usbDeviceKey, 'usb:04b8:0202');
    });

    test('is dropped when the printer is switched to LAN', () async {
      await PrinterService.instance.create(
        printerName: 'Epson TM-T20 (USB)',
        connectionType: 'usb',
        usbDeviceKey: 'usb:04b8:0202',
      );
      final created = await firstPrinter();

      await PrinterService.instance.update(
        id: created!.id,
        printerName: 'Counter',
        connectionType: 'lan',
        ipAddress: '192.168.1.50',
        port: 9100,
      );

      expect((await firstPrinter())!.usbDeviceKey, isNull);
    });

    test('is absent on printers saved before the split', () {
      // Those store the platform address in printer_name, which is what
      // sendReceiptToPrinter falls back to.
      final legacy = PrinterSettings.fromJson(const {
        'id': 1,
        'printer_name': 'EPSON TM-T20II Receipt',
        'connection_type': 'usb',
      });

      expect(legacy.usbDeviceKey, isNull);
      expect(legacy.printerName, 'EPSON TM-T20II Receipt');
    });
  });
}
