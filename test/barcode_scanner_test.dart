import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:flutter_frontend/constants/pos_sections.dart';
import 'package:flutter_frontend/data/product_cache.dart';
import 'package:flutter_frontend/data/product_repository.dart';
import 'package:flutter_frontend/models/barcode_scanner_model.dart';
import 'package:flutter_frontend/models/category_model.dart';
import 'package:flutter_frontend/models/product_model.dart';
import 'package:flutter_frontend/screens/barcode_scanner_screen.dart';
import 'package:flutter_frontend/screens/quick_sale_screen.dart';
import 'package:flutter_frontend/services/barcode_scanner_service.dart';
import 'package:flutter_frontend/services/category_service.dart';
import 'package:flutter_frontend/services/product_lookup_service.dart';
import 'package:flutter_frontend/services/product_service.dart';
import 'package:flutter_frontend/services/settings_service.dart';
import 'package:flutter_frontend/state/product_catalog.dart';
import 'package:flutter_frontend/widgets/barcode_view.dart';

/// A catalogue covering the three cases the lookup has to keep apart: a
/// product identified by its SKU, one with no SKU at all, and one carrying a
/// legacy manufacturer's barcode from before the SKU became the scan value.
const _catalogue = [
  {
    'id': 1,
    'name': 'Chicken Burger',
    'sku': 'CHK-BUR-001',
    'price': 2.50,
    'status': 'Active',
    'stock_status': 'InStock',
    'category_name': 'Burgers',
    'product_type': 'normal',
    'modifiers': [],
    'combo_items': [],
  },
  {
    'id': 2,
    'name': 'Paneer Tikka',
    'price': 220.0,
    'status': 'Active',
    'stock_status': 'InStock',
    'category_name': 'Starters',
    'product_type': 'normal',
    'modifiers': [],
    'combo_items': [],
  },
  {
    'id': 3,
    'name': 'Sold Out Water',
    'sku': 'WTR-01',
    'price': 1.00,
    'status': 'Active',
    'stock_status': 'OutOfStock',
    'category_name': 'Drinks',
    'product_type': 'normal',
    'modifiers': [],
    'combo_items': [],
  },
  {
    'id': 4,
    'name': 'Imported Cola',
    'barcode': '8901234567890',
    'price': 3.00,
    'status': 'Active',
    'stock_status': 'InStock',
    'category_name': 'Drinks',
    'product_type': 'normal',
    'modifiers': [],
    'combo_items': [],
  },
];

/// Mirrors the server: SKU first, the legacy barcode column only after it
/// misses.
Map<String, dynamic>? _byScanCode(String code) {
  for (final row in _catalogue) {
    if (row['sku'] == code) return row as Map<String, dynamic>;
  }
  for (final row in _catalogue) {
    if (row['barcode'] == code) return row as Map<String, dynamic>;
  }
  return null;
}

/// Stands in for the whole products API, including the scan endpoint.
http.Client _catalogueClient() {
  return MockClient((request) async {
    final path = request.url.path;

    if (path.startsWith('/api/categories')) {
      return http.Response(
        jsonEncode({
          'success': true,
          'categories': [
            {'id': 1, 'name': 'Burgers', 'status': 'Active'},
            {'id': 2, 'name': 'Starters', 'status': 'Active'},
            {'id': 3, 'name': 'Drinks', 'status': 'Active'},
          ],
        }),
        200,
      );
    }

    if (path.startsWith('/api/products/barcode/')) {
      final code = Uri.decodeComponent(path.split('/').last);
      final match = _byScanCode(code);
      if (match == null) {
        return http.Response(
          jsonEncode({'success': true, 'found': false}),
          404,
        );
      }
      return http.Response(
        jsonEncode({'success': true, 'found': true, 'product': match}),
        200,
      );
    }

    if (path.startsWith('/api/products')) {
      return http.Response(
        jsonEncode({'success': true, 'products': _catalogue, 'stats': {}}),
        200,
      );
    }

    return http.Response('{"success":false}', 404);
  });
}

void main() {
  setUp(() {
    SettingsService.setMockSqliteDb(null);
    SharedPreferences.setMockInitialValues({
      SettingsService.prefGridColumnsKey: 4,
      SettingsService.prefTaxKey: 5.0,
    });
    ProductService.instance.client = _catalogueClient();
    CategoryService.instance.client = _catalogueClient();
    ProductLookupService.instance.client = _catalogueClient();
    // Lookups are cached for the session, so a test must not inherit the
    // previous one's answers.
    ProductLookupService.instance.clearCache();
    ProductRepository.instance.cache = InMemoryProductCache();
  });

  group('Sidebar placement', () {
    test('Barcode Scanner sits directly above Printers', () {
      final scannerIndex =
          kSidebarBottomSections.indexOf(PosSection.barcodeScanner);
      final printersIndex = kSidebarBottomSections.indexOf(PosSection.printers);

      expect(scannerIndex, isNonNegative);
      expect(printersIndex, scannerIndex + 1);
    });

    test('the section carries its own label and icon', () {
      expect(PosSection.barcodeScanner.title, 'Barcode Scanner');
      expect(PosSection.barcodeScanner.icon, isNotNull);
    });
  });

  group('SKU is the barcode value', () {
    ProductModel of(int index) =>
        ProductModel.fromJson(_catalogue[index] as Map<String, dynamic>);

    test('the barcode a product carries is its own SKU', () {
      final product = of(0);
      expect(product.sku, 'CHK-BUR-001');
      // Not a generated number, and not a different value — the same string.
      expect(product.scanCode, 'CHK-BUR-001');
      expect(product.isScannable, isTrue);
    });

    test('a product with no SKU cannot be scanned', () {
      final product = of(1);
      expect(product.sku, isNull);
      expect(product.scanCode, isNull);
      // Still perfectly sellable by tapping its card — just not by scanning.
      expect(product.isScannable, isFalse);
      expect(product.isSellable, isTrue);
    });

    test('a legacy manufacturer barcode still scans', () {
      // Set up before the SKU became the scan value. Nothing writes this any
      // more, but the product must not stop working.
      final product = of(3);
      expect(product.sku, isNull);
      expect(product.scanCode, '8901234567890');
    });

    test('the SKU wins over a legacy barcode on the same product', () {
      final both = ProductModel(
        id: 9,
        name: 'Both',
        sku: 'SKU-1',
        barcode: '8909999999999',
        price: 1,
      );
      // Every label printed from now on carries the SKU, so that is what a
      // scan will be.
      expect(both.scanCode, 'SKU-1');
    });
  });

  group('ProductLookupService', () {
    test('a scanned SKU resolves to its product', () async {
      final result =
          await ProductLookupService.instance.findByBarcode('CHK-BUR-001');

      expect(result.isFound, isTrue);
      expect(result.product!.name, 'Chicken Burger');
      expect(result.product!.sku, 'CHK-BUR-001');
    });

    test('an unknown code is a miss, not an error', () async {
      final result =
          await ProductLookupService.instance.findByBarcode('NO-SUCH-SKU');

      expect(result.isNotFound, isTrue);
      expect(result.hasError, isFalse);
      expect(result.product, isNull);
    });

    test('the match is exact, not a partial one', () async {
      // 'CHK-BUR' is a prefix of a real SKU. A fuzzy match here would ring up
      // a near-miss, which is the one mistake a till must never make.
      final result =
          await ProductLookupService.instance.findByBarcode('CHK-BUR');
      expect(result.isFound, isFalse);
    });

    test('surrounding whitespace does not defeat a match', () async {
      // A scanner suffix or a pasted value can carry one, and a trailing space
      // turning a real product into "not found" is unexplainable at the till.
      final result =
          await ProductLookupService.instance.findByBarcode('  CHK-BUR-001 ');
      expect(result.isFound, isTrue);
    });

    test('a legacy barcode still resolves', () async {
      final result =
          await ProductLookupService.instance.findByBarcode('8901234567890');

      expect(result.isFound, isTrue);
      expect(result.product!.name, 'Imported Cola');
    });

    test('an unreachable server is an error, not a miss', () async {
      ProductLookupService.instance.client =
          MockClient((_) async => throw const SocketExceptionStub());

      final result =
          await ProductLookupService.instance.findByBarcode('CHK-BUR-001');

      // "Not found" would send the cashier off to create a product that
      // already exists.
      expect(result.hasError, isTrue);
      expect(result.isNotFound, isFalse);
    });

    test('a repeat scan is served from the cache', () async {
      var requests = 0;
      ProductLookupService.instance.client = MockClient((request) async {
        requests++;
        return http.Response(
          jsonEncode({
            'success': true,
            'found': true,
            'product': _catalogue[0],
          }),
          200,
        );
      });

      await ProductLookupService.instance.findByBarcode('CHK-BUR-001');
      await ProductLookupService.instance.findByBarcode('CHK-BUR-001');

      expect(requests, 1);
    });
  });

  group('BarcodeScanEvent', () {
    test('carries the barcode and the scanner that read it', () {
      final event = BarcodeScanEvent(
        barcode: '8901234567890',
        scannerName: 'Honeywell Scanner',
        connectionType: ScannerConnectionType.bluetooth,
      );

      expect(event.barcode, '8901234567890');
      expect(event.scannerName, 'Honeywell Scanner');
      expect(event.connectionType!.label, 'Bluetooth');
    });

    test('emitScan publishes to every subscriber', () async {
      final service = BarcodeScannerService.instance;
      final received = <BarcodeScanEvent>[];
      final subA = service.scans.listen(received.add);
      final subB = service.scans.listen(received.add);

      service.emitScan('8901234567890');
      await Future<void>.delayed(Duration.zero);

      // Broadcast: the settings screen and an open cart both hear it.
      expect(received.length, 2);
      expect(received.first.barcode, '8901234567890');

      await subA.cancel();
      await subB.cancel();
    });

    test('an empty scan is not published', () async {
      final service = BarcodeScannerService.instance;
      final received = <BarcodeScanEvent>[];
      final sub = service.scans.listen(received.add);

      service.emitScan('   ');
      await Future<void>.delayed(Duration.zero);

      expect(received, isEmpty);
      await sub.cancel();
    });
  });

  group('Keystroke assembly', () {
    /// The keys a scanner "types". Mapped explicitly because a simulated key
    /// event carries no character unless one is supplied.
    ///
    /// Letters and a hyphen alongside the digits: a barcode carries the
    /// product's SKU now, and a SKU looks like `CHK-BUR-001`, not like an EAN.
    const scanKeys = <String, LogicalKeyboardKey>{
      '0': LogicalKeyboardKey.digit0,
      '1': LogicalKeyboardKey.digit1,
      '2': LogicalKeyboardKey.digit2,
      '3': LogicalKeyboardKey.digit3,
      '4': LogicalKeyboardKey.digit4,
      '5': LogicalKeyboardKey.digit5,
      '6': LogicalKeyboardKey.digit6,
      '7': LogicalKeyboardKey.digit7,
      '8': LogicalKeyboardKey.digit8,
      '9': LogicalKeyboardKey.digit9,
      '-': LogicalKeyboardKey.minus,
      'B': LogicalKeyboardKey.keyB,
      'C': LogicalKeyboardKey.keyC,
      'H': LogicalKeyboardKey.keyH,
      'K': LogicalKeyboardKey.keyK,
      'R': LogicalKeyboardKey.keyR,
      'U': LogicalKeyboardKey.keyU,
    };

    Future<void> typeBarcode(String barcode) async {
      for (final char in barcode.split('')) {
        await simulateKeyDownEvent(scanKeys[char]!, character: char);
        await simulateKeyUpEvent(scanKeys[char]!);
      }
    }

    /// Every key-down is paired with a key-up: a key left pressed keeps
    /// `HardwareKeyboard` waiting at teardown and the test never finishes.
    Future<void> pressEnter() async {
      await simulateKeyDownEvent(LogicalKeyboardKey.enter);
      await simulateKeyUpEvent(LogicalKeyboardKey.enter);
    }

    /// Brings the service up with a live tree behind it.
    ///
    /// `runAsync` because start-up reads SharedPreferences, and a platform
    /// channel cannot answer inside the widget tester's controlled clock.
    Future<List<BarcodeScanEvent>> startService(WidgetTester tester) async {
      final service = BarcodeScannerService.instance;
      await tester.pumpWidget(const MaterialApp(home: SizedBox()));
      await tester.runAsync(service.start);
      addTearDown(service.stop);

      final received = <BarcodeScanEvent>[];
      final sub = service.scans.listen(received.add);
      addTearDown(sub.cancel);
      return received;
    }

    testWidgets('a fast burst ending in Enter becomes one scan',
        (tester) async {
      final received = await startService(tester);

      await typeBarcode('8901234567890');
      await pressEnter();
      await tester.pump();

      expect(received.length, 1);
      expect(received.single.barcode, '8901234567890');
    });

    testWidgets('a burst with no Enter still flushes once it stops',
        (tester) async {
      // Some scanners ship with no suffix configured.
      final received = await startService(tester);

      await typeBarcode('8901234567890');
      await tester.pump(BarcodeScannerService.suffixlessFlushDelay +
          const Duration(milliseconds: 50));

      expect(received.single.barcode, '8901234567890');
    });

    testWidgets('a stray keypress is not mistaken for a barcode',
        (tester) async {
      final received = await startService(tester);

      // Two digits and Enter — well under the minimum, so nothing is emitted.
      await typeBarcode('42');
      await pressEnter();
      await tester.pump();

      expect(received, isEmpty);
    });

    testWidgets('an alphanumeric SKU assembles exactly as scanned',
        (tester) async {
      // The realistic case now: letters, digits and hyphens rather than a
      // 13-digit EAN.
      final received = await startService(tester);

      await typeBarcode('CHK-BUR-001');
      await pressEnter();
      await tester.pump();

      expect(received.single.barcode, 'CHK-BUR-001');
    });

    testWidgets('a short SKU with no terminator still scans', (tester) async {
      // Six characters: a perfectly ordinary SKU, and below the eight an EAN
      // would have. Rejecting it would make short-SKU products unscannable on
      // any scanner shipped without a suffix.
      final received = await startService(tester);

      await typeBarcode('CHK001');
      await tester.pump(BarcodeScannerService.suffixlessFlushDelay +
          const Duration(milliseconds: 50));

      expect(received.single.barcode, 'CHK001');
    });

    testWidgets('a short suffix-less burst is not guessed at', (tester) async {
      final received = await startService(tester);

      // Five characters with no terminator: above the with-terminator minimum
      // but below the with-nothing-but-speed one, so it stays a guess nobody
      // makes.
      await typeBarcode('12345');
      await tester.pump(BarcodeScannerService.suffixlessFlushDelay +
          const Duration(milliseconds: 50));

      expect(received, isEmpty);
    });

    testWidgets('a discarded burst does not contaminate the next scan',
        (tester) async {
      final received = await startService(tester);

      // Three digits, then silence: too short to be a barcode, so it is
      // dropped. The digits must not still be sitting in the buffer when the
      // real scan arrives.
      await typeBarcode('999');
      await tester.pump(BarcodeScannerService.suffixlessFlushDelay +
          const Duration(milliseconds: 50));

      await typeBarcode('8901234567890');
      await pressEnter();
      await tester.pump();

      expect(received.single.barcode, '8901234567890');
    });
  });

  group('ScannerDevice', () {
    test('a stored selection round-trips without its connection state', () {
      const device = ScannerDevice(
        id: r'HID\VID_0C2E&PID_0901',
        name: 'Honeywell Scanner',
        connectionType: ScannerConnectionType.bluetooth,
        isConnected: true,
      );

      final restored = ScannerDevice.fromJson(device.toJson());

      expect(restored.id, device.id);
      expect(restored.name, device.name);
      expect(restored.connectionType, ScannerConnectionType.bluetooth);
      // Reachability is a fact about now, never restored from storage.
      expect(restored.isConnected, isFalse);
    });

    test('a hardware id is pulled out for telling two guns apart', () {
      expect(
        BarcodeScannerService.hardwareIdFor(r'HID\VID_0C2E&PID_0901\7&1'),
        'VID 0C2E · PID 0901',
      );
      expect(BarcodeScannerService.hardwareIdFor(r'ACPI\PNP0303'), isNull);
    });
  });

  group('Barcode Scanner screen', () {
    setUp(() async {
      await ProductRepository.instance.cache.replaceCatalog(
        businessId: '',
        products: _catalogue.map((e) => ProductModel.fromJson(e)).toList(),
        categories: const [],
        syncedAt: DateTime.now(),
      );
    });

    tearDown(() async {
      await ProductRepository.instance.cache.clear();
    });

    Future<void> pumpScreen(WidgetTester tester) async {
      tester.view.devicePixelRatio = 1.0;
      tester.view.physicalSize = const Size(1500, 1400);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: BarcodeScannerScreen())),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('shows both sections and the device list', (tester) async {
      await pumpScreen(tester);

      expect(find.text('Scanner Devices'), findsOneWidget);
      expect(find.text('Scanned Product'), findsOneWidget);
      expect(find.text('Product Search'), findsOneWidget);
    });

    testWidgets('a scanned SKU loads the product it identifies', (tester) async {
      await pumpScreen(tester);

      BarcodeScannerService.instance.emitScan('CHK-BUR-001');
      await tester.pumpAndSettle();

      expect(find.text('Chicken Burger'), findsOneWidget);
      // The SKU row and the Barcode row hold the same value — the product's
      // own SKU, never a generated number.
      expect(find.text('CHK-BUR-001'), findsNWidgets(2));
    });

    testWidgets('an unknown code reports Product Not Found', (tester) async {
      await pumpScreen(tester);

      BarcodeScannerService.instance.emitScan('NO-SUCH-SKU');
      await tester.pumpAndSettle();

      expect(find.text('Product Not Found'), findsOneWidget);
    });

    testWidgets('search finds a product by SKU and loads it on the left',
        (tester) async {
      await pumpScreen(tester);

      await tester.enterText(find.byType(TextField).last, 'CHK-BUR-001');
      await tester.pumpAndSettle();

      // Result row: name over the SKU, which is also the barcode value.
      expect(find.text('Chicken Burger'), findsOneWidget);
      // Two, not one: the search box now contains the typed text as well, and
      // `find.text` reads an EditableText's contents like any other label.
      expect(find.text('CHK-BUR-001'), findsNWidgets(2));

      await tester.tap(find.text('Chicken Burger'));
      await tester.pumpAndSettle();

      // Now on both sides — the search row and the loaded product.
      expect(find.text('Chicken Burger'), findsNWidgets(2));
      // Search box, search row, SKU field, Barcode field.
      expect(find.text('CHK-BUR-001'), findsNWidgets(4));
    });

    testWidgets('a search result draws the barcode for its SKU',
        (tester) async {
      await pumpScreen(tester);

      await tester.enterText(find.byType(TextField).last, 'Chicken');
      await tester.pumpAndSettle();

      // Name, and under it the actual bars — generated from the SKU, which is
      // printed as the barcode's own caption.
      expect(find.text('Chicken Burger'), findsOneWidget);
      expect(find.byType(BarcodeView), findsOneWidget);
      expect(find.text('CHK-BUR-001'), findsOneWidget);
    });

    testWidgets('the drawn barcode encodes the SKU and nothing else',
        (tester) async {
      await pumpScreen(tester);

      await tester.enterText(find.byType(TextField).last, 'Chicken');
      await tester.pumpAndSettle();

      // Scanning those bars has to produce the SKU back. Comparing the widget's
      // value against the encoder is what ties the picture to the lookup.
      final drawn = tester.widget<BarcodeView>(find.byType(BarcodeView));
      expect(drawn.value, 'CHK-BUR-001');
      expect(encodeCode39(drawn.value), encodeCode39('CHK-BUR-001'));
    });

    testWidgets('scanning the drawn code loads it on the left', (tester) async {
      // The round trip the screen exists to prove: bars on the right, product
      // details on the left.
      await pumpScreen(tester);

      await tester.enterText(find.byType(TextField).last, 'Chicken');
      await tester.pumpAndSettle();

      final drawn = tester.widget<BarcodeView>(find.byType(BarcodeView));
      BarcodeScannerService.instance.emitScan(drawn.value);
      await tester.pumpAndSettle();

      // Left pane now holds the product, and shows its barcode too.
      expect(find.text('Chicken Burger'), findsNWidgets(2));
      expect(find.byType(BarcodeView), findsNWidgets(2));
    });

    testWidgets('a product with no SKU is flagged instead of drawing bars',
        (tester) async {
      await pumpScreen(tester);

      await tester.enterText(find.byType(TextField).last, 'Paneer');
      await tester.pumpAndSettle();

      // Giving it a SKU is the fix, and the row is where that gets noticed.
      expect(find.textContaining('cannot be scanned'), findsOneWidget);
      expect(find.byType(BarcodeView), findsNothing);
    });
  });

  group('Quick Sale scanning', () {
    setUp(() async {
      ProductRepository.instance.cache = InMemoryProductCache();
      await ProductCatalog.instance.resetForTests();
      await ProductRepository.instance.cache.replaceCatalog(
        businessId: '',
        products: _catalogue.map((e) => ProductModel.fromJson(e)).toList(),
        categories: [
          CategoryModel(id: 1, name: 'Burgers', status: 'Active'),
          CategoryModel(id: 2, name: 'Starters', status: 'Active'),
          CategoryModel(id: 3, name: 'Drinks', status: 'Active'),
        ],
        syncedAt: DateTime.now(),
      );
      await ProductCatalog.instance.ensureLoaded();
    });

    Future<void> settle(WidgetTester tester) async {
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
    }

    Future<void> pumpMenu(WidgetTester tester) async {
      tester.view.devicePixelRatio = 1.0;
      tester.view.physicalSize = const Size(1500, 950);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: QuickSaleScreen())),
      );
      await settle(tester);
    }

    testWidgets('scanning a SKU adds that product to the cart', (tester) async {
      await pumpMenu(tester);

      // One instance to start with: the product card on the menu.
      expect(find.text('Chicken Burger'), findsOneWidget);

      BarcodeScannerService.instance.emitScan('CHK-BUR-001');
      await settle(tester);

      // Two now: the card and the new cart line.
      expect(find.text('Chicken Burger'), findsNWidgets(2));
    });

    testWidgets('scanning the same SKU again raises the quantity',
        (tester) async {
      await pumpMenu(tester);

      BarcodeScannerService.instance.emitScan('CHK-BUR-001');
      await settle(tester);
      BarcodeScannerService.instance.emitScan('CHK-BUR-001');
      await settle(tester);
      BarcodeScannerService.instance.emitScan('CHK-BUR-001');
      await settle(tester);

      // Still one cart line, not three: card + line.
      expect(find.text('Chicken Burger'), findsNWidgets(2));
    });

    testWidgets('an unknown code adds nothing and says so', (tester) async {
      await pumpMenu(tester);

      BarcodeScannerService.instance.emitScan('NO-SUCH-SKU');
      await settle(tester);

      expect(find.textContaining('Product Not Found'), findsOneWidget);
      // The menu card is the only instance — nothing reached the cart.
      expect(find.text('Chicken Burger'), findsOneWidget);
    });

    testWidgets('a partial SKU is not treated as a match', (tester) async {
      await pumpMenu(tester);

      BarcodeScannerService.instance.emitScan('CHK-BUR');
      await settle(tester);

      expect(find.textContaining('Product Not Found'), findsOneWidget);
      expect(find.text('Chicken Burger'), findsOneWidget);
    });

    testWidgets('scanning a sold-out product is refused with a reason',
        (tester) async {
      await pumpMenu(tester);

      BarcodeScannerService.instance.emitScan('WTR-01');
      await settle(tester);

      expect(find.textContaining('out of stock'), findsOneWidget);
      // Menu card only.
      expect(find.text('Sold Out Water'), findsOneWidget);
    });
  });

  group('Barcode Scanner — Duplicate Device Prevention', () {
    setUp(() {
      SharedPreferences.setMockInitialValues({});
      BarcodeScannerService.instance.resetDevicesForTesting();
    });

    tearDown(() {
      BarcodeScannerService.instance.resetDevicesForTesting();
    });

    test('deduplicates multiple interfaces of one connected scanner and omits disconnected entries',
        () async {
      final service = BarcodeScannerService.instance;
      service.detectDevicesOverride = () async => const [
            ScannerDevice(
              id: r'HID\VID_0C2E&PID_0901&MI_00\7&1A2B&0&0000',
              name: 'Honeywell Scanner',
              connectionType: ScannerConnectionType.usb,
              isConnected: true,
            ),
            ScannerDevice(
              id: r'HID\VID_0C2E&PID_0901&MI_01\7&1A2B&0&0001',
              name: 'Honeywell Scanner',
              connectionType: ScannerConnectionType.usb,
              isConnected: true,
            ),
            ScannerDevice(
              id: r'HID\VID_05E0&PID_1200\6&9999',
              name: 'Zebra Scanner',
              connectionType: ScannerConnectionType.usb,
              isConnected: false,
            ),
          ];

      await service.refreshDevices();

      expect(service.devices, hasLength(1));
      expect(service.devices.single.name, 'Honeywell Scanner');
      expect(service.devices.single.isConnected, isTrue);
    });

    test('when scanner is disconnected and reconnected (even with a new port id), updates existing selection with zero duplicates',
        () async {
      final service = BarcodeScannerService.instance;
      var pluggedIn = true;
      var currentPortId = r'HID\VID_0C2E&PID_0901\7&FIRST_PORT';

      service.detectDevicesOverride = () async => pluggedIn
          ? [
              ScannerDevice(
                id: currentPortId,
                name: 'Honeywell Scanner',
                connectionType: ScannerConnectionType.usb,
                isConnected: true,
              ),
            ]
          : const [
              ScannerDevice(
                id: r'HID\VID_0C2E&PID_0901\7&FIRST_PORT',
                name: 'Honeywell Scanner',
                connectionType: ScannerConnectionType.usb,
                isConnected: false,
              ),
            ];

      await service.refreshDevices();
      expect(service.devices, hasLength(1));
      await service.selectDevice(service.devices.single);

      // Disconnect: no scanner entry should remain displayed in devices
      pluggedIn = false;
      await service.refreshDevices();
      expect(service.devices, isEmpty);
      expect(service.selectedDevice?.isConnected, isFalse);

      // Reconnect on another port/instance id: single entry updates existing selection
      pluggedIn = true;
      currentPortId = r'HID\VID_0C2E&PID_0901\8&SECOND_PORT';
      await service.refreshDevices();

      expect(service.devices, hasLength(1));
      expect(service.devices.single.id, r'HID\VID_0C2E&PID_0901\8&SECOND_PORT');
      expect(service.devices.single.isConnected, isTrue);
      expect(service.selectedDevice?.id, r'HID\VID_0C2E&PID_0901\8&SECOND_PORT');
      expect(service.selectedDevice?.isConnected, isTrue);
    });

    testWidgets('Scanner Devices card shows single entry on connect, hides entry on disconnect, and updates in place on reconnect',
        (tester) async {
      tester.view.devicePixelRatio = 1.0;
      tester.view.physicalSize = const Size(1500, 1200);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      var pluggedIn = true;
      var portId = r'HID\VID_0C2E&PID_0901\7&AAA';
      BarcodeScannerService.instance.detectDevicesOverride = () async => pluggedIn
          ? [
              ScannerDevice(
                id: portId,
                name: 'Honeywell Scanner',
                connectionType: ScannerConnectionType.usb,
                isConnected: true,
              ),
              ScannerDevice(
                id: r'HID\VID_0C2E&PID_0901&COL02\7&AAA',
                name: 'Honeywell Scanner',
                connectionType: ScannerConnectionType.usb,
                isConnected: true,
              ),
            ]
          : const [];

      await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: BarcodeScannerScreen())),
      );
      await tester.pumpAndSettle();

      expect(find.text('Honeywell Scanner'), findsOneWidget);
      expect(find.text('Connected'), findsOneWidget);

      await tester.tap(find.text('Select'));
      await tester.pumpAndSettle();
      expect(find.text('Selected'), findsOneWidget);

      // Disconnect: no scanner entry rendered
      pluggedIn = false;
      await BarcodeScannerService.instance.refreshDevices();
      await tester.pumpAndSettle();
      expect(find.text('Honeywell Scanner'), findsNothing);
      expect(find.textContaining('No scanner detected'), findsOneWidget);

      // Reconnect: still single entry, status Connected, Selected restored
      pluggedIn = true;
      portId = r'HID\VID_0C2E&PID_0901\8&BBB';
      await BarcodeScannerService.instance.refreshDevices();
      await tester.pumpAndSettle();
      expect(find.text('Honeywell Scanner'), findsOneWidget);
      expect(find.text('Connected'), findsOneWidget);
      expect(find.text('Selected'), findsOneWidget);
    });
  });
}

/// A throwing stand-in for a dead connection. MockClient wants a real throw,
/// and the lookup only cares that something went wrong on the wire.
class SocketExceptionStub implements Exception {
  const SocketExceptionStub();
}
