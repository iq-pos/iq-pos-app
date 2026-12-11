import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

import 'package:flutter_frontend/data/printer_sqlite.dart';
import 'package:flutter_frontend/models/printer_settings_model.dart';
import 'package:flutter_frontend/models/product_model.dart';
import 'package:flutter_frontend/printing/inbuilt_printer.dart';
import 'package:flutter_frontend/printing/label_printer_commands.dart';
import 'package:flutter_frontend/printing/logo_label_commands.dart';
import 'package:flutter_frontend/screens/printers_screen.dart';
import 'package:flutter_frontend/services/barcode_pdf_service.dart';
import 'package:flutter_frontend/services/export_storage.dart';
import 'package:flutter_frontend/services/label_logo_service.dart';
import 'package:flutter_frontend/services/printer_service.dart';

/// Builds a real valid RGBA PNG of exact [width] × [height] filled with solid
/// dark pixels so tests can verify true aspect-ratio scaling and polarity.
Uint8List _buildTestPng(int width, int height, {int r = 0, int g = 0, int b = 0, int a = 255}) {
  final rawScanlines = BytesBuilder();
  for (var y = 0; y < height; y++) {
    rawScanlines.addByte(0); // filter type 0
    for (var x = 0; x < width; x++) {
      rawScanlines
        ..addByte(r)
        ..addByte(g)
        ..addByte(b)
        ..addByte(a);
    }
  }
  final idatData = Uint8List.fromList(zlib.encode(rawScanlines.toBytes()));

  int crc32(List<int> data) {
    var crc = 0xFFFFFFFF;
    for (final byte in data) {
      crc ^= byte;
      for (var i = 0; i < 8; i++) {
        crc = (crc & 1) != 0 ? (crc >> 1) ^ 0xEDB88320 : (crc >> 1);
      }
    }
    return crc ^ 0xFFFFFFFF;
  }

  Uint8List chunk(String type, List<int> data) {
    final headerAndData = <int>[...utf8.encode(type), ...data];
    final crc = crc32(headerAndData);
    final bd = ByteData(8 + headerAndData.length)
      ..setUint32(0, data.length)
      ..setUint32(4 + headerAndData.length, crc);
    final out = bd.buffer.asUint8List();
    out.setRange(4, 4 + headerAndData.length, headerAndData);
    return out;
  }

  final ihdr = ByteData(13)
    ..setUint32(0, width)
    ..setUint32(4, height)
    ..setUint8(8, 8) // bit depth
    ..setUint8(9, 6) // color type 6 = RGBA
    ..setUint8(10, 0)
    ..setUint8(11, 0)
    ..setUint8(12, 0);

  final out = BytesBuilder()
    ..add([137, 80, 78, 71, 13, 10, 26, 10])
    ..add(chunk('IHDR', ihdr.buffer.asUint8List()))
    ..add(chunk('IDAT', idatData))
    ..add(chunk('IEND', const []));
  return out.toBytes();
}

Map<String, dynamic> _usbPrinterRow({
  required int id,
  required String name,
  bool enabled = true,
  bool labelPrinterToggle = false,
  String labelProtocol = 'tspl',
  String labelSize = 'standard',
}) {
  final sz = UsbLabelSize.byKey(labelSize);
  return {
    'id': id,
    'printer_name': name,
    'connection_type': 'usb',
    'usb_device_key': 'USB-$name',
    'paper_size': 'mm80',
    'is_default': 0,
    'is_enabled': enabled ? 1 : 0,
    'order_receipt_enabled': 0,
    'kitchen_receipt_enabled': 0,
    'print_reports': 0,
    'label_printer_toggle': labelPrinterToggle ? 1 : 0,
    'label_protocol': labelProtocol,
    'label_size': sz.key,
    'label_width_mm': sz.widthMm,
    'label_height_mm': sz.heightMm,
  };
}

Map<String, dynamic> _lanPrinterRow({required int id, required String name}) => {
      'id': id,
      'printer_name': name,
      'connection_type': 'lan',
      'ip_address': '192.168.1.${100 + id}',
      'port': 9100,
      'paper_size': 'mm80',
      'is_default': 0,
      'is_enabled': 1,
      'order_receipt_enabled': 1,
      'kitchen_receipt_enabled': 1,
      'print_reports': 0,
    };

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  GoogleFonts.config.allowRuntimeFetching = false;

  late ByteData fallbackFontData;
  late ByteData mockedManifestBin;
  late String mockedManifestJson;
  final mockedFontAssetKeys = <String>{};

  setUpAll(() async {
    ByteData? loadUnitTestAssetFromDisk(String key) {
      final f = File(p.join(Directory.current.path, 'build', 'unit_test_assets', key));
      if (!f.existsSync()) return null;
      return ByteData.sublistView(f.readAsBytesSync());
    }

    ByteData? loadRobotoFromFlutterSdk() {
      // Locate flutter SDK root from dart/flutter_tester executable path
      Directory? dir = File(Platform.resolvedExecutable).parent;
      for (var i = 0; i < 8 && dir != null; i++) {
        final candidate = File(p.join(
          dir.path,
          'artifacts',
          'material_fonts',
          'roboto-regular.ttf',
        ));
        if (candidate.existsSync()) {
          return ByteData.sublistView(candidate.readAsBytesSync());
        }
        final cacheCandidate = File(p.join(
          dir.path,
          'bin',
          'cache',
          'artifacts',
          'material_fonts',
          'roboto-regular.ttf',
        ));
        if (cacheCandidate.existsSync()) {
          return ByteData.sublistView(cacheCandidate.readAsBytesSync());
        }
        dir = dir.parent;
      }
      const fallbackPath = r'C:\flutter\bin\cache\artifacts\material_fonts\roboto-regular.ttf';
      final f = File(fallbackPath);
      if (f.existsSync()) {
        return ByteData.sublistView(f.readAsBytesSync());
      }
      return null;
    }

    fallbackFontData = loadRobotoFromFlutterSdk() ??
        loadUnitTestAssetFromDisk('fonts/MaterialIcons-Regular.otf') ??
        await rootBundle.load('fonts/MaterialIcons-Regular.otf');

    final existingBin = loadUnitTestAssetFromDisk('AssetManifest.bin') ??
        await rootBundle.load('AssetManifest.bin');
    final decodedManifest =
        (const StandardMessageCodec().decodeMessage(existingBin) as Map<Object?, Object?>?) ??
            <Object?, Object?>{};
    final manifestMap = <Object?, Object?>{...decodedManifest};

    const weights = [
      'Thin',
      'ExtraLight',
      'Light',
      'Regular',
      'Medium',
      'SemiBold',
      'Bold',
      'ExtraBold',
      'Black',
    ];
    for (final family in const ['Inter', 'RobotoMono', 'Roboto Mono']) {
      for (final w in weights) {
        for (final suffix in const ['', 'Italic']) {
          final part = suffix.isEmpty ? w : (w == 'Regular' ? 'Italic' : '$w$suffix');
          final assetKey = 'assets/google_fonts/$family-$part.ttf';
          mockedFontAssetKeys.add(assetKey);
          manifestMap[assetKey] = <Object?>[
            <Object?, Object?>{'asset': assetKey},
          ];
        }
      }
    }

    mockedManifestBin = const StandardMessageCodec().encodeMessage(manifestMap)!;
    mockedManifestJson = jsonEncode({
      for (final entry in manifestMap.entries)
        entry.key.toString(): [entry.key.toString()],
    });

    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMessageHandler('flutter/assets', (ByteData? message) async {
      if (message == null) return null;
      final key = utf8.decode(
        message.buffer.asUint8List(message.offsetInBytes, message.lengthInBytes),
      );
      if (key == 'AssetManifest.bin') {
        return ByteData.sublistView(mockedManifestBin.buffer.asUint8List(
          mockedManifestBin.offsetInBytes,
          mockedManifestBin.lengthInBytes,
        ));
      }
      if (key == 'AssetManifest.json') {
        return ByteData.sublistView(Uint8List.fromList(utf8.encode(mockedManifestJson)));
      }
      if (mockedFontAssetKeys.contains(key)) {
        return ByteData.sublistView(fallbackFontData.buffer.asUint8List(
          fallbackFontData.offsetInBytes,
          fallbackFontData.lengthInBytes,
        ));
      }
      return loadUnitTestAssetFromDisk(key);
    });
  });

  tearDownAll(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMessageHandler('flutter/assets', null);
  });

  late Directory tempRoot;

  Directory logoFolder() => Directory(
        p.join(
          tempRoot.path,
          ExportStorage.appFolder,
          ExportStorage.logoFolder,
        ),
      );

  Directory barcodeFolder() => Directory(
        p.join(
          tempRoot.path,
          ExportStorage.appFolder,
          ExportStorage.barcodePdfFolder,
        ),
      );

  setUp(() async {
    tempRoot = Directory.systemTemp.createTempSync('iq_pos_logo_test_');
    ExportStorage.rootOverride = tempRoot.path;
    PrinterSqlite.useInMemoryOnlyForTests = true;
    await PrinterSqlite.instance.resetForTests();
    InbuiltPrinterManager.instance.resetForTesting();
    InbuiltPrinterManager.instance.detectOverride = () async =>
        const InbuiltPrinterInfo(detected: false, initialized: false);
    InbuiltPrinterManager.instance.printRawOverride = null;
    SharedPreferences.setMockInitialValues({});
    PrinterService.instance.resetMigrationCache();
    PrinterService.instance.resetPrinterGroupsCache();
    PrinterService.instance.clearOrderLabelHistory();
    PrinterService.instance.sendLabelOverride = null;
    LabelLogoService.instance.pickImageOverride = null;
    PrinterService.instance.client = MockClient((req) async {
      if (req.url.path.contains('/api/printer-groups')) {
        return http.Response('{"printer_groups": []}', 200);
      }
      return http.Response('{"success": true}', 200);
    });
  });

  tearDown(() {
    ExportStorage.rootOverride = null;
    PrinterService.instance.sendLabelOverride = null;
    LabelLogoService.instance.pickImageOverride = null;
    InbuiltPrinterManager.instance.detectOverride = null;
    InbuiltPrinterManager.instance.printRawOverride = null;
    try {
      tempRoot.deleteSync(recursive: true);
    } catch (_) {}
  });

  group('Logo Folder Creation, Reuse & Barcode Folder Isolation', () {
    test('Logo folder is NOT created on check/list/cancel and IS created beside Barcode PDF when a logo is added', () async {
      expect(await LabelLogoService.instance.logoFolderExists(), isFalse);
      expect(await LabelLogoService.instance.listSavedLogos(), isEmpty);
      expect(logoFolder().existsSync(), isFalse);

      // Cancelling picker leaves Logo folder uncreated
      LabelLogoService.instance.pickImageOverride = () async => null;
      final cancelled = await LabelLogoService.instance.pickAndAddLogo();
      expect(cancelled.cancelled, isTrue);
      expect(logoFolder().existsSync(), isFalse);

      // Export a Barcode PDF -> lands in IQ POS/Barcode PDF cleanly
      final pdfResult = await BarcodePdfService.instance.exportToFile([
        ProductModel(id: 1, name: 'Espresso', sku: 'ESP-01', price: 90),
      ]);
      expect(pdfResult.success, isTrue);
      expect(barcodeFolder().existsSync(), isTrue);
      expect(logoFolder().existsSync(), isFalse);

      // Add a logo -> automatically creates IQ POS/Logo at same level as Barcode PDF
      final widePng = _buildTestPng(80, 20);
      LabelLogoService.instance.pickImageOverride =
          () async => (name: 'brand-wide.png', bytes: widePng);
      final added1 = await LabelLogoService.instance.pickAndAddLogo();
      expect(added1.isSuccess, isTrue);
      expect(logoFolder().existsSync(), isTrue);
      expect(p.dirname(logoFolder().path), p.dirname(barcodeFolder().path));
      expect(
        Directory(p.join(tempRoot.path, ExportStorage.appFolder))
            .listSync()
            .map((e) => p.basename(e.path))
            .toSet(),
        {ExportStorage.barcodePdfFolder, ExportStorage.logoFolder},
      );

      // Add second logo -> reuses existing Logo folder and keeps both files
      final sqPng = _buildTestPng(24, 24);
      LabelLogoService.instance.pickImageOverride =
          () async => (name: 'second-logo.jpg', bytes: sqPng);
      final added2 = await LabelLogoService.instance.pickAndAddLogo();
      expect(added2.isSuccess, isTrue);

      final saved = await LabelLogoService.instance.listSavedLogos();
      expect(saved.map((e) => e.fileName).toSet(), {
        'brand-wide.png',
        'second-logo.jpg',
      });
      // Barcode folder still contains only its PDF
      expect(barcodeFolder().listSync(), hasLength(1));
    });
  });

  group('Logo & Text Label Command Builder (Aspect Ratio, Alignments, Protocol, Sizes)', () {
    test('computeAspectFitSize maintains wide and tall aspect ratios', () {
      final wide = computeAspectFitSize(
        srcWidth: 300,
        srcHeight: 100,
        maxWidth: 296,
        maxHeight: 190,
      );
      expect(wide.width, 296);
      expect(wide.height, 99);
      expect((wide.width / wide.height - 3.0).abs(), lessThan(0.05));

      final tall = computeAspectFitSize(
        srcWidth: 100,
        srcHeight: 400,
        maxWidth: 296,
        maxHeight: 160,
      );
      expect(tall.height, 160);
      expect(tall.width, 40);
      expect((tall.height / tall.width - 4.0).abs(), lessThan(0.05));
    });

    test('TSPL preserves wide logo aspect ratio, aligns top text L/C/R, and prints when text is empty', () async {
      // Wide 4:1 black PNG (120 x 30)
      final wideLogo = _buildTestPng(120, 30);

      Future<({int leftX, int centerX, int rightX, int logoX, int logoY, int logoWidthBytes, int logoHeight, String header})>
          inspectTspl(String text, LogoTextAlignment align, {UsbLabelSize size = UsbLabelSize.standard}) async {
        final bytes = await buildLogoAndTextTsplBuffer(
          logoBytes: wideLogo,
          topText: text,
          alignment: align,
          widthMm: size.widthMm,
          heightMm: size.heightMm,
        );
        final decoded = utf8.decode(bytes, allowMalformed: true);
        final bitmapMatch = RegExp(r'BITMAP (\d+),(\d+),(\d+),(\d+),0,').firstMatch(decoded);
        expect(bitmapMatch, isNotNull);
        final textMatch = RegExp(r'TEXT (\d+),(\d+),"2",0,1,1,"([^"]+)"').firstMatch(decoded);
        return (
          leftX: textMatch != null ? int.parse(textMatch.group(1)!) : -1,
          centerX: textMatch != null ? int.parse(textMatch.group(1)!) : -1,
          rightX: textMatch != null ? int.parse(textMatch.group(1)!) : -1,
          logoX: int.parse(bitmapMatch!.group(1)!),
          logoY: int.parse(bitmapMatch.group(2)!),
          logoWidthBytes: int.parse(bitmapMatch.group(3)!),
          logoHeight: int.parse(bitmapMatch.group(4)!),
          header: decoded,
        );
      }

      final leftRes = await inspectTspl('IQ CAFE', LogoTextAlignment.left);
      final centerRes = await inspectTspl('IQ CAFE', LogoTextAlignment.center);
      final rightRes = await inspectTspl('IQ CAFE', LogoTextAlignment.right);
      final emptyRes = await inspectTspl('', LogoTextAlignment.center);

      // Left < Center < Right X coordinates
      expect(leftRes.leftX, 12);
      expect(centerRes.centerX, greaterThan(leftRes.leftX));
      expect(rightRes.rightX, greaterThan(centerRes.centerX));

      // Header text appears above centered logo
      expect(centerRes.header, contains('SIZE 40 mm,30 mm'));
      expect(centerRes.header, contains('TEXT '));
      expect(centerRes.logoY, greaterThan(30));

      // Wide 4:1 logo maintains ratio inside 40x30mm (maxWidth ~296 dots => widthBytes=37, height ~74)
      expect(centerRes.logoWidthBytes, 37);
      expect(centerRes.logoHeight, 74);
      expect(centerRes.logoX, (320 - 296) ~/ 2);

      // Empty text skips TEXT commands cleanly yet still prints centered BITMAP + PRINT 1,1
      expect(emptyRes.header, isNot(contains('TEXT ')));
      expect(emptyRes.header, contains('BITMAP '));
      expect(emptyRes.header, contains('PRINT 1,1'));

      // Check larger preset 50x30mm propagates SIZE 50 mm,30 mm and centers at 400 dots
      final largeRes = await inspectTspl('FRESH', LogoTextAlignment.center, size: UsbLabelSize.large);
      expect(largeRes.header, contains('SIZE 50 mm,30 mm'));
      expect(largeRes.logoWidthBytes, 47); // ceil(376/8) = 47
      expect(largeRes.logoHeight, 94); // 376 / 4 = 94
      expect(largeRes.logoX, (400 - 376) ~/ 2);
    });

    test('ESC/POS sets alignment command L/C/R, uses GS v 0 with blackIsOne, and omits text when blank', () async {
      final blackLogo = _buildTestPng(40, 20);
      final bufRight = await buildLogoAndTextLabelBytes(
        logoBytes: blackLogo,
        topText: 'TOP',
        alignment: LogoTextAlignment.right,
        protocol: UsbLabelProtocol.escpos,
      );
      // Right align ESC a 2 = 0x1B 0x61 0x02 before TOP, followed by ESC a 1 before GS v 0
      final textStr = utf8.decode(bufRight, allowMalformed: true);
      expect(textStr, contains('TOP'));
      final idxRightAlign = bufRight.indexOf(0x02); // ESC a 2
      expect(idxRightAlign, greaterThan(0));
      // Contains GS v 0 (0x1D 0x76 0x30 0x00)
      var foundGsV0 = false;
      for (var i = 0; i + 3 < bufRight.length; i++) {
        if (bufRight[i] == 0x1d && bufRight[i + 1] == 0x76 && bufRight[i + 2] == 0x30 && bufRight[i + 3] == 0x00) {
          foundGsV0 = true;
          break;
        }
      }
      expect(foundGsV0, isTrue);

      final bufEmpty = await buildLogoAndTextLabelBytes(
        logoBytes: blackLogo,
        topText: '   ',
        alignment: LogoTextAlignment.left,
        protocol: UsbLabelProtocol.escpos,
      );
      expect(bufEmpty, isNotEmpty);
    });
  });

  group('PrinterService.printLogoAndTextLabel & PrintersScreen Add Logo UI', () {
    Future<void> settleWithRealAsync(WidgetTester tester) async {
      await tester.pump();
      for (var i = 0; i < 30; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump();
        if (find.byType(CircularProgressIndicator).evaluate().isEmpty) {
          break;
        }
      }
      await tester.pumpAndSettle();
    }

    testWidgets('shows Add Logo next to Test label only when USB Label Printer is active & toggle OFF, uploads to 3x3 grid, and prints independently', (tester) async {
      SharedPreferences.setMockInitialValues({
        'printer_settings': jsonEncode([
          _lanPrinterRow(id: 1, name: 'LAN Receipt'),
          _usbPrinterRow(id: 2, name: 'USB Sticker Active', enabled: true, labelPrinterToggle: false, labelSize: 'large'),
          _usbPrinterRow(id: 3, name: 'USB Sticker Inactive', enabled: false, labelPrinterToggle: false),
          _usbPrinterRow(id: 4, name: 'USB Receipt Mode', enabled: true, labelPrinterToggle: true),
        ]),
        'printer_settings_next_id': 5,
        'printer_receipt_flags_migrated': true,
      });
      PrinterService.instance.resetMigrationCache();

      final dispatched = <(PrinterSettings, Uint8List)>[];
      PrinterService.instance.sendLabelOverride = (printer, receipt, bytes) async {
        dispatched.add((printer, bytes));
      };

      tester.view.devicePixelRatio = 1.0;
      tester.view.physicalSize = const Size(1500, 2400);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: PrintersScreen())),
      );
      await tester.pumpAndSettle();

      // Only the active USB Label Printer (id=2) shows Add Logo button
      expect(find.byKey(const Key('usb_add_logo_button_2')), findsOneWidget);
      expect(find.byKey(const Key('usb_add_logo_button_3')), findsNothing);
      expect(find.byKey(const Key('usb_add_logo_button_4')), findsNothing);
      expect(find.byKey(const Key('usb_add_logo_button_1')), findsNothing);

      // Open Add Logo popup for printer #2
      await tester.tap(find.byKey(const Key('usb_add_logo_button_2')));
      await settleWithRealAsync(tester);
      expect(find.byKey(const Key('label_logo_dialog')), findsOneWidget);
      // Opening dialog alone MUST NOT create IQ POS/Logo
      expect(logoFolder().existsSync(), isFalse);

      // Upload Logo #1 via popup Add Logo button
      final png1 = _buildTestPng(60, 30);
      LabelLogoService.instance.pickImageOverride =
          () async => (name: 'cafe_logo.png', bytes: png1);
      await tester.ensureVisible(find.byKey(const Key('label_logo_upload_button')));
      await tester.tap(find.byKey(const Key('label_logo_upload_button')));
      await settleWithRealAsync(tester);

      expect(logoFolder().existsSync(), isTrue);
      expect(find.byKey(const Key('label_logo_grid')), findsOneWidget);
      expect(find.byKey(const Key('label_logo_item_0')), findsOneWidget);

      // Grid uses 3 columns
      final grid = tester.widget<GridView>(find.byKey(const Key('label_logo_grid')));
      final delegate = grid.gridDelegate as SliverGridDelegateWithFixedCrossAxisCount;
      expect(delegate.crossAxisCount, 3);

      // Upload Logo #2 -> both appear in 3x3 grid; tap item 1 to switch selection highlight
      final png2 = _buildTestPng(30, 30);
      LabelLogoService.instance.pickImageOverride =
          () async => (name: 'bakery_logo.png', bytes: png2);
      await tester.ensureVisible(find.byKey(const Key('label_logo_upload_button')));
      await tester.tap(find.byKey(const Key('label_logo_upload_button')));
      await settleWithRealAsync(tester);
      expect(find.byKey(const Key('label_logo_item_1')), findsOneWidget);
      await tester.ensureVisible(find.byKey(const Key('label_logo_item_1')));
      await tester.tap(find.byKey(const Key('label_logo_item_1')));
      await tester.pumpAndSettle();

      // Enter optional top text & pick Right alignment
      await tester.ensureVisible(find.byKey(const Key('label_logo_text_input')));
      await tester.enterText(find.byKey(const Key('label_logo_text_input')), 'FRESH BREW');
      await tester.ensureVisible(find.byKey(const Key('label_logo_align_right')));
      await tester.tap(find.byKey(const Key('label_logo_align_right')));
      await tester.pumpAndSettle();

      // Print Logo -> dispatches SIZE 50 mm,30 mm TSPL payload with text + BITMAP
      await tester.tap(find.byKey(const Key('label_logo_print_button')));
      await settleWithRealAsync(tester);
      expect(dispatched, hasLength(1));
      expect(dispatched.single.$1.id, 2);
      final printedTspl = utf8.decode(dispatched.single.$2, allowMalformed: true);
      expect(printedTspl, contains('SIZE 50 mm,30 mm'));
      expect(printedTspl, contains('"FRESH BREW"'));
      expect(printedTspl, contains('BITMAP '));
      expect(printedTspl, contains('PRINT 1,1'));

      // Disable Print Logo toggle -> Print Logo button disabled and service refuses to print
      await tester.ensureVisible(find.byKey(const Key('label_logo_print_toggle')));
      await tester.tap(find.byKey(const Key('label_logo_print_toggle')));
      await tester.pumpAndSettle();
      final printBtn = tester.widget<ElevatedButton>(
        find.byKey(const Key('label_logo_print_button')),
      );
      expect(printBtn.onPressed, isNull);

      dispatched.clear();
      final disabledRes = await PrinterService.instance.printLogoAndTextLabel(
        2,
        logoBytes: png1,
        topText: 'SHOULD NOT PRINT',
        enabled: false,
      );
      expect(disabledRes.success, isFalse);
      expect(dispatched, isEmpty);

      // Re-enable Print Logo, clear text -> prints centered logo cleanly with NO text
      await tester.ensureVisible(find.byKey(const Key('label_logo_print_toggle')));
      await tester.tap(find.byKey(const Key('label_logo_print_toggle')));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byKey(const Key('label_logo_text_input')));
      await tester.enterText(find.byKey(const Key('label_logo_text_input')), '');
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('label_logo_print_button')));
      await settleWithRealAsync(tester);

      expect(dispatched, hasLength(1));
      final noTextTspl = utf8.decode(dispatched.single.$2, allowMalformed: true);
      expect(noTextTspl, isNot(contains('TEXT ')));
      expect(noTextTspl, contains('BITMAP '));

      // Close and reopen Add Logo -> preserves saved logos in 3x3 grid + selection + settings
      await tester.ensureVisible(find.byKey(const Key('label_logo_close_button')));
      await tester.tap(find.byKey(const Key('label_logo_close_button')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('label_logo_dialog')), findsNothing);

      await tester.tap(find.byKey(const Key('usb_add_logo_button_2')));
      await settleWithRealAsync(tester);
      expect(find.byKey(const Key('label_logo_dialog')), findsOneWidget);
      expect(find.byKey(const Key('label_logo_item_0')), findsOneWidget);
      expect(find.byKey(const Key('label_logo_item_1')), findsOneWidget);
      final reopenedToggle = tester.widget<Switch>(
        find.byKey(const Key('label_logo_print_toggle')),
      );
      expect(reopenedToggle.value, isTrue);

      // Existing Test label (sibling of Add Logo in same Wrap) still prints cleanly & independently without logo injection
      await tester.tap(find.byKey(const Key('label_logo_close_button')));
      await tester.pumpAndSettle();
      dispatched.clear();
      final testLabelBtn = find.descendant(
        of: find.ancestor(
          of: find.byKey(const Key('usb_add_logo_button_2')),
          matching: find.byType(Wrap),
        ).first,
        matching: find.text('Test label'),
      );
      await tester.ensureVisible(testLabelBtn);
      await tester.tap(testLabelBtn);
      await tester.pumpAndSettle();
      expect(dispatched, hasLength(1));
      final testLabelTspl = utf8.decode(dispatched.single.$2, allowMalformed: true);
      expect(testLabelTspl, contains('SIZE 50 mm,30 mm'));
      expect(testLabelTspl, isNot(contains('BITMAP ')));
      // Flush PrintersScreen's 5s status banner timer cleanly before test disposal.
      await tester.pump(const Duration(seconds: 6));
      await tester.pumpAndSettle();
    });

    test('printLogoAndTextLabel enforces active USB Label Printer & preserves tall ratio in Compact/Wide presets', () async {
      SharedPreferences.setMockInitialValues({
        'printer_settings': jsonEncode([
          _lanPrinterRow(id: 1, name: 'LAN Receipt'),
          _usbPrinterRow(
            id: 2,
            name: 'USB Compact',
            enabled: true,
            labelPrinterToggle: false,
            labelSize: 'compact',
          ),
          _usbPrinterRow(
            id: 3,
            name: 'USB Inactive',
            enabled: false,
            labelPrinterToggle: false,
            labelSize: 'wide',
          ),
          _usbPrinterRow(
            id: 4,
            name: 'USB Receipt Mode',
            enabled: true,
            labelPrinterToggle: true,
          ),
          _usbPrinterRow(
            id: 5,
            name: 'USB Wide',
            enabled: true,
            labelPrinterToggle: false,
            labelSize: 'wide',
          ),
        ]),
        'printer_settings_next_id': 6,
        'printer_receipt_flags_migrated': true,
      });
      PrinterService.instance.resetMigrationCache();

      final dispatched = <(PrinterSettings, Uint8List)>[];
      PrinterService.instance.sendLabelOverride = (printer, receipt, bytes) async {
        dispatched.add((printer, bytes));
      };

      final tallLogo = _buildTestPng(20, 80); // 1:4 tall ratio

      final lanRes = await PrinterService.instance.printLogoAndTextLabel(
        1,
        logoBytes: tallLogo,
        topText: 'IGNORED',
      );
      expect(lanRes.success, isFalse);

      final inactiveRes = await PrinterService.instance.printLogoAndTextLabel(
        3,
        logoBytes: tallLogo,
        topText: 'IGNORED',
      );
      expect(inactiveRes.success, isFalse);

      final receiptModeRes = await PrinterService.instance.printLogoAndTextLabel(
        4,
        logoBytes: tallLogo,
        topText: 'IGNORED',
      );
      expect(receiptModeRes.success, isFalse);
      expect(dispatched, isEmpty);

      // Compact 38x25mm (304 x 200 dots) preserves 1:4 tall aspect ratio and centers X
      final compactRes = await PrinterService.instance.printLogoAndTextLabel(
        2,
        logoBytes: tallLogo,
        topText: 'TALL',
        alignment: LogoTextAlignment.center,
      );
      expect(compactRes.success, isTrue);
      expect(dispatched, hasLength(1));
      final compactTspl = utf8.decode(dispatched.single.$2, allowMalformed: true);
      expect(compactTspl, contains('SIZE 38 mm,25 mm'));
      final compactBitmap = RegExp(r'BITMAP (\d+),(\d+),(\d+),(\d+),0,').firstMatch(compactTspl)!;
      final compactWBytes = int.parse(compactBitmap.group(3)!);
      final compactH = int.parse(compactBitmap.group(4)!);
      expect(compactWBytes, greaterThan(0));
      expect(compactH, greaterThan(compactWBytes * 8));

      // Wide 50x25mm (400 x 200 dots) preserves 1:4 tall aspect ratio and centers X
      dispatched.clear();
      final wideRes = await PrinterService.instance.printLogoAndTextLabel(
        5,
        logoBytes: tallLogo,
        topText: '',
        alignment: LogoTextAlignment.left,
      );
      expect(wideRes.success, isTrue);
      expect(dispatched, hasLength(1));
      final wideTspl = utf8.decode(dispatched.single.$2, allowMalformed: true);
      expect(wideTspl, contains('SIZE 50 mm,25 mm'));
      expect(wideTspl, isNot(contains('TEXT ')));
      final wideBitmap = RegExp(r'BITMAP (\d+),(\d+),(\d+),(\d+),0,').firstMatch(wideTspl)!;
      final wideX = int.parse(wideBitmap.group(1)!);
      // Tall 1:4 logo on 200-dot tall wide label fits ~176 dots high -> ~44 dots wide -> x ~ (400-44)/2 = 178
      expect(wideX, greaterThan(150));
      expect(wideX, lessThan(200));
    });
  });
}
