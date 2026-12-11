import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:flutter_frontend/constants/app_constants.dart';
import 'package:flutter_frontend/data/product_cache.dart';
import 'package:flutter_frontend/data/product_repository.dart';
import 'package:flutter_frontend/models/category_model.dart';
import 'package:flutter_frontend/models/product_model.dart';
import 'package:flutter_frontend/models/user_model.dart';
import 'package:flutter_frontend/screens/category_screen.dart';
import 'package:flutter_frontend/screens/inventory_screen.dart';
import 'package:flutter_frontend/services/category_service.dart';
import 'package:flutter_frontend/services/product_service.dart';
import 'package:flutter_frontend/state/product_catalog.dart';
import 'package:flutter_frontend/widgets/category_dialog.dart';

const _user = UserModel(
  id: 1,
  businessId: '100',
  companyName: 'Test Business',
  username: 'Test User',
  email: 'test@example.com',
  phone: '1234567890',
  industry: 'Restaurant',
  role: 'Admin',
);

late List<Uri> _recordedRequests;
late List<ProductModel> _mockProducts;
late List<CategoryModel> _mockCategories;

http.Client _createMockClient() {
  return MockClient((request) async {
    _recordedRequests.add(request.url);
    final path = request.url.path;

    if (path.startsWith('/api/categories')) {
      if (request.method == 'POST') {
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        final newCat = CategoryModel(
          id: 99,
          name: body['name'] as String? ?? 'New Category',
          description: body['description'] as String?,
          status: body['status'] as String? ?? 'Active',
        );
        return http.Response(
          jsonEncode({
            'success': true,
            'message': 'Category added successfully!',
            'category': newCat.toJson(),
          }),
          201,
        );
      }
      return http.Response(
        jsonEncode({
          'success': true,
          'categories': _mockCategories.map((c) => c.toJson()).toList(),
          'pagination': {
            'total': _mockCategories.length,
            'page': 1,
            'limit': 40,
            'totalPages': 1,
          },
        }),
        200,
      );
    }

    if (path.startsWith('/api/products')) {
      if (request.method == 'POST') {
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        final newProd = ProductModel(
          id: 999,
          name: body['name'] as String? ?? 'New Product',
          price: (body['price'] as num?)?.toDouble() ?? 10.0,
          status: body['status'] as String? ?? 'Active',
          stockStatus: 'InStock',
          productType: body['product_type'] as String? ?? 'normal',
          categoryId: body['category_id'] as int?,
        );
        return http.Response(
          jsonEncode({
            'success': true,
            'message': 'Product added successfully!',
            'product': newProd.toJson(),
          }),
          201,
        );
      }
      return http.Response(
        jsonEncode({
          'success': true,
          'products': _mockProducts.map((p) => p.toJson()).toList(),
          'stats': {
            'totalProducts': _mockProducts.length,
            'totalCategories': _mockCategories.length,
            'activeItems': _mockProducts.where((p) => p.isActive).length,
          },
          'pagination': {
            'total': _mockProducts.length,
            'page': 1,
            'limit': 500,
            'totalPages': 1,
          },
        }),
        200,
      );
    }

    return http.Response('{"success":false}', 404);
  });
}

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 20; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

void main() {
  setUp(() async {
    _recordedRequests = [];
    _mockCategories = [
      CategoryModel(id: 1, name: 'Beverages', description: 'Cold and hot drinks', status: 'Active'),
      CategoryModel(id: 2, name: 'Desserts', description: 'Sweet dishes', status: 'Active'),
    ];
    _mockProducts = [
      ProductModel(
        id: 1,
        name: 'Iced Coffee',
        price: 4.5,
        status: 'Active',
        stockStatus: 'InStock',
        categoryId: 1,
        categoryName: 'Beverages',
        productType: 'normal',
      ),
      ProductModel(
        id: 2,
        name: 'Chocolate Lava Cake',
        price: 7.0,
        status: 'Active',
        stockStatus: 'InStock',
        categoryId: 2,
        categoryName: 'Desserts',
        productType: 'normal',
      ),
    ];

    final client = _createMockClient();
    ProductService.instance.client = client;
    CategoryService.instance.client = client;

    final inMemoryCache = InMemoryProductCache();
    ProductRepository.instance.cache = inMemoryCache;

    SharedPreferences.setMockInitialValues({
      AppConstants.prefToken: 'test-token',
      AppConstants.prefUser: _user.toJsonString(),
    });

    await ProductCatalog.instance.resetForTests();
  });

  group('Inventory & Category SQLite Data + Refresh Sync Tests', () {
    testWidgets('CategoryScreen loads directly from local cache with zero HTTP calls on mount', (tester) async {
      // Pre-seed local cache with categories & products
      await ProductRepository.instance.cache.replaceCatalog(
        businessId: '100',
        products: _mockProducts,
        categories: _mockCategories,
        syncedAt: DateTime.now(),
      );

      // Load cache into ProductCatalog
      await ProductCatalog.instance.ensureLoaded();
      _recordedRequests.clear();

      tester.view.physicalSize = const Size(1400, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: CategoryScreen(),
          ),
        ),
      );
      await _settle(tester);

      // Screen renders categories immediately from cache
      expect(find.text('Beverages'), findsWidgets);
      expect(find.text('Desserts'), findsWidgets);

      // Verify ZERO API requests made
      expect(_recordedRequests, isEmpty);
    });

    testWidgets('InventoryScreen loads directly from local cache with zero HTTP calls on mount', (tester) async {
      // Pre-seed local cache
      await ProductRepository.instance.cache.replaceCatalog(
        businessId: '100',
        products: _mockProducts,
        categories: _mockCategories,
        syncedAt: DateTime.now(),
      );

      await ProductCatalog.instance.ensureLoaded();
      _recordedRequests.clear();

      tester.view.physicalSize = const Size(1400, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: InventoryScreen(),
          ),
        ),
      );
      await _settle(tester);

      // Products & stats render from cache
      expect(find.text('Iced Coffee'), findsOneWidget);
      expect(find.text('Chocolate Lava Cake'), findsOneWidget);
      expect(find.text('2'), findsWidgets); // Total Products: 2

      // Verify ZERO API requests made
      expect(_recordedRequests, isEmpty);
    });

    testWidgets('Adding Category via CategoryDialog automatically triggers Header Refresh sync', (tester) async {
      await ProductRepository.instance.cache.replaceCatalog(
        businessId: '100',
        products: _mockProducts,
        categories: _mockCategories,
        syncedAt: DateTime.now(),
      );
      await ProductCatalog.instance.ensureLoaded();
      _recordedRequests.clear();

      tester.view.physicalSize = const Size(1400, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => ElevatedButton(
                onPressed: () => showCategoryDialog(
                  context: context,
                  onCategorySaved: () {},
                  showSnackBar: (msg, {isError = false}) {},
                ),
                child: const Text('Open Dialog'),
              ),
            ),
          ),
        ),
      );
      await _settle(tester);

      // Open dialog
      await tester.tap(find.text('Open Dialog'));
      await _settle(tester);

      // Tap on Category Name input field to open keyboard
      await tester.tap(find.widgetWithText(TextFormField, '').first);
      await _settle(tester);

      // Type "DRINKS" using the custom on-screen keyboard
      await tester.tap(find.widgetWithText(Ink, 'D'));
      await _settle(tester);
      await tester.tap(find.widgetWithText(Ink, 'R'));
      await _settle(tester);
      await tester.tap(find.widgetWithText(Ink, 'I'));
      await _settle(tester);
      await tester.tap(find.widgetWithText(Ink, 'N'));
      await _settle(tester);
      await tester.tap(find.widgetWithText(Ink, 'K'));
      await _settle(tester);
      await tester.tap(find.widgetWithText(Ink, 'S'));
      await _settle(tester);

      // Tap Add Category button
      await tester.tap(find.widgetWithText(ElevatedButton, 'Add Category'));
      await _settle(tester);

      // Verify: POST /api/categories was called, followed by the Header Refresh sync calls
      expect(_recordedRequests.any((u) => u.path.contains('/api/categories')), isTrue);
      expect(_recordedRequests.any((u) => u.path.contains('/api/products')), isTrue);
    });

    testWidgets('Stock toggle in InventoryScreen automatically triggers Header Refresh sync', (tester) async {
      await ProductRepository.instance.cache.replaceCatalog(
        businessId: '100',
        products: _mockProducts,
        categories: _mockCategories,
        syncedAt: DateTime.now(),
      );
      await ProductCatalog.instance.ensureLoaded();
      _recordedRequests.clear();

      tester.view.physicalSize = const Size(1400, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: InventoryScreen(),
          ),
        ),
      );
      await _settle(tester);

      // Verify no initial requests
      expect(_recordedRequests, isEmpty);

      // Tap stock toggle on first product
      await tester.tap(find.text('In Stock').first);
      await _settle(tester);

      // Verify Header Refresh sync calls happened
      expect(_recordedRequests.any((u) => u.path.contains('/api/products')), isTrue);
    });

    testWidgets('InventoryScreen search and status filters operate locally with zero API requests', (tester) async {
      await ProductRepository.instance.cache.replaceCatalog(
        businessId: '100',
        products: _mockProducts,
        categories: _mockCategories,
        syncedAt: DateTime.now(),
      );
      await ProductCatalog.instance.ensureLoaded();
      _recordedRequests.clear();

      tester.view.physicalSize = const Size(1400, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: InventoryScreen(),
          ),
        ),
      );
      await _settle(tester);

      // Search for Iced Coffee
      final searchField = find.widgetWithText(TextField, 'Search product or SKU...');
      await tester.enterText(searchField, 'Coffee');
      await _settle(tester);

      // Only Iced Coffee shown
      expect(find.text('Iced Coffee'), findsOneWidget);
      expect(find.text('Chocolate Lava Cake'), findsNothing);

      // Zero network requests made
      expect(_recordedRequests, isEmpty);
    });

    testWidgets('CategoryScreen search operates locally with zero API requests', (tester) async {
      await ProductRepository.instance.cache.replaceCatalog(
        businessId: '100',
        products: _mockProducts,
        categories: _mockCategories,
        syncedAt: DateTime.now(),
      );
      await ProductCatalog.instance.ensureLoaded();
      _recordedRequests.clear();

      tester.view.physicalSize = const Size(1400, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: CategoryScreen(),
          ),
        ),
      );
      await _settle(tester);

      // Search for Beverages
      final searchField = find.widgetWithText(TextField, 'Search categories...');
      await tester.enterText(searchField, 'Beverages');
      await _settle(tester);

      // Only Beverages shown
      expect(find.text('Beverages'), findsWidgets);
      expect(find.text('Desserts'), findsNothing);

      // Zero network requests made
      expect(_recordedRequests, isEmpty);
    });
  });
}
