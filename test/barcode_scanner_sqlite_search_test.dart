import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:flutter_frontend/data/product_cache.dart';
import 'package:flutter_frontend/data/product_repository.dart';
import 'package:flutter_frontend/models/product_model.dart';
import 'package:flutter_frontend/screens/barcode_scanner_screen.dart';
import 'package:flutter_frontend/services/product_lookup_service.dart';
import 'package:flutter_frontend/services/product_service.dart';
import 'package:flutter_frontend/widgets/barcode_view.dart';

void main() {
  int productApiCallCount = 0;

  final testProducts = [
    ProductModel(
      id: 101,
      name: 'Organic Milk 1L',
      sku: 'MLK-001',
      barcode: '890123456001',
      price: 3.50,
      stock: 15,
      trackStock: true,
      status: 'Active',
      stockStatus: 'InStock',
      categoryName: 'Dairy',
    ),
    ProductModel(
      id: 102,
      name: 'Chocolate Milkshake',
      sku: 'CHK-SHK-02',
      barcode: '890123456002',
      price: 4.50,
      stock: 8,
      trackStock: true,
      status: 'Active',
      stockStatus: 'InStock',
      categoryName: 'Beverages',
    ),
    ProductModel(
      id: 103,
      name: 'Sourdough Bread',
      sku: 'BRD-003',
      barcode: '890123456003',
      price: 2.75,
      stock: 0,
      trackStock: true,
      status: 'Active',
      stockStatus: 'OutOfStock',
      categoryName: 'Bakery',
    ),
  ];

  setUp(() async {
    ProductRepository.instance.cache = InMemoryProductCache();
    SharedPreferences.setMockInitialValues({});
    productApiCallCount = 0;

    // Track any network calls to Product API
    ProductService.instance.client = MockClient((request) async {
      productApiCallCount++;
      return http.Response(
        jsonEncode({'success': true, 'products': []}),
        200,
      );
    });

    // Populate local repository cache
    await ProductRepository.instance.cache.replaceCatalog(
      businessId: '',
      products: testProducts,
      categories: const [],
      syncedAt: DateTime.now(),
    );

    ProductLookupService.instance.clearCache();
  });

  tearDown(() async {
    await ProductRepository.instance.cache.clear();
  });

  Future<void> pumpScreen(WidgetTester tester) async {
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(1400, 1000);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: BarcodeScannerScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  group('Enhancement 1: Barcode Scanner – SQLite-Based Product Search', () {
    testWidgets('opening BarcodeScannerScreen does NOT call Product API', (tester) async {
      await pumpScreen(tester);

      // Verify ZERO API calls were made when navigating to the screen
      expect(productApiCallCount, 0,
          reason: 'Navigating to Barcode Scanner must not trigger the Product API.');
      expect(find.text('Product Search'), findsOneWidget);
      expect(find.text('Search by product name, SKU, or barcode.'), findsOneWidget);
    });

    testWidgets('searching by product name queries SQLite without calling Product API', (tester) async {
      await pumpScreen(tester);

      // Type in product search field
      final searchFields = find.byType(TextField);
      expect(searchFields, findsNWidgets(2)); // manual entry + search
      final searchField = searchFields.last;

      await tester.enterText(searchField, 'Milk');
      // Wait for debounce and search completion
      await tester.pump(const Duration(milliseconds: 250));
      await tester.pumpAndSettle();

      // Verify ZERO Product API calls during searching
      expect(productApiCallCount, 0,
          reason: 'Product searching must search local SQLite directly without calling Product API.');

      // Verify matching products from SQLite are displayed
      expect(find.text('Organic Milk 1L'), findsOneWidget);
      expect(find.text('Chocolate Milkshake'), findsOneWidget);
      expect(find.text('Sourdough Bread'), findsNothing);
    });

    testWidgets('searching by barcode or SKU queries SQLite without calling Product API', (tester) async {
      await pumpScreen(tester);

      final searchFields = find.byType(TextField);
      final searchField = searchFields.last;

      await tester.enterText(searchField, 'BRD-003');
      await tester.pump(const Duration(milliseconds: 250));
      await tester.pumpAndSettle();

      expect(productApiCallCount, 0);
      expect(find.text('Sourdough Bread'), findsOneWidget);
      expect(find.text('Organic Milk 1L'), findsNothing);
    });

    testWidgets('tapping a SQLite search result displays product details on left pane', (tester) async {
      await pumpScreen(tester);

      final searchFields = find.byType(TextField);
      final searchField = searchFields.last;

      await tester.enterText(searchField, 'Organic');
      await tester.pump(const Duration(milliseconds: 250));
      await tester.pumpAndSettle();

      expect(find.text('Organic Milk 1L'), findsOneWidget);

      // Tap the search result
      await tester.tap(find.text('Organic Milk 1L'));
      await tester.pumpAndSettle();

      // Left pane "Scanned Product" should now display the tapped product's details
      expect(find.text('Scanned Product'), findsOneWidget);
      expect(find.text('MLK-001'), findsNWidgets(3)); // Search row + SKU + Barcode
      expect(find.byType(BarcodeView), findsNWidgets(2)); // Search row + Scanned product
    });

    testWidgets('empty or non-matching query displays appropriate messages without API calls', (tester) async {
      await pumpScreen(tester);

      final searchFields = find.byType(TextField);
      final searchField = searchFields.last;

      await tester.enterText(searchField, 'NonExistentProduct');
      await tester.pump(const Duration(milliseconds: 250));
      await tester.pumpAndSettle();

      expect(productApiCallCount, 0);
      expect(find.text('No product matches "NonExistentProduct".'), findsOneWidget);

      await tester.enterText(searchField, '');
      await tester.pump(const Duration(milliseconds: 250));
      await tester.pumpAndSettle();

      expect(productApiCallCount, 0);
      expect(find.text('Search by product name, SKU, or barcode.'), findsOneWidget);
    });
  });
}
