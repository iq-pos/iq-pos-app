@TestOn('vm')
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart' as ffi;

import 'package:flutter_frontend/constants/app_constants.dart';
import 'package:flutter_frontend/data/product_cache.dart';
import 'package:flutter_frontend/data/product_cache_sqlite.dart';
import 'package:flutter_frontend/data/product_repository.dart';
import 'package:flutter_frontend/models/business_module_config.dart';
import 'package:flutter_frontend/models/category_model.dart';
import 'package:flutter_frontend/models/product_model.dart';
import 'package:flutter_frontend/models/product_variation_model.dart';
import 'package:flutter_frontend/models/terminal_model.dart';
import 'package:flutter_frontend/models/user_model.dart';
import 'package:flutter_frontend/screens/stock_management_screen.dart';
import 'package:flutter_frontend/services/app_mode_controller.dart';
import 'package:flutter_frontend/services/business_module_service.dart';
import 'package:flutter_frontend/services/product_service.dart';
import 'package:flutter_frontend/services/socket_service.dart';
import 'package:flutter_frontend/services/stock_service.dart';
import 'package:flutter_frontend/services/terminal_service.dart';
import 'package:flutter_frontend/state/product_catalog.dart';
import 'package:flutter_frontend/state/stock_store.dart';
import 'package:flutter_frontend/widgets/stock_update_dialog.dart';
import 'package:flutter_frontend/widgets/stock_validation_helper.dart';

const _user = UserModel(
  id: 1,
  businessId: '100',
  companyName: 'Test Restaurant',
  username: 'Admin',
  email: 'admin@test.com',
  phone: '1234567890',
  industry: 'Restaurant',
  role: 'Admin',
);

const _terminal = TerminalModel(
  id: 1,
  businessId: '100',
  terminalName: 'Front Counter',
  terminalCode: 'POS-01',
  terminalType: 'Primary',
  status: 'Active',
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('SQLite v12 Centralized stocks table & isolation', () {
    late Directory tempDir;

    setUp(() {
      tempDir = Directory.systemTemp.createTempSync('pos_central_stocks_test');
      SqliteProductCache.directoryOverride = tempDir.path;
    });

    tearDown(() {
      SqliteProductCache.directoryOverride = null;
      try {
        tempDir.deleteSync(recursive: true);
      } catch (_) {}
    });

    test('migrates v11 DB to v12 stocks table and isolates stock mutations from products tables', () async {
      ffi.sqfliteFfiInit();
      final dbPath = p.join(tempDir.path, 'pos_product_catalog.db');
      final legacyDb = await ffi.databaseFactoryFfi.openDatabase(
        dbPath,
        options: ffi.OpenDatabaseOptions(
          version: 11,
          onCreate: (db, version) async {
            await db.execute('''
              CREATE TABLE products (
                id INTEGER NOT NULL,
                business_id TEXT NOT NULL,
                location_id INTEGER NOT NULL DEFAULT 0,
                name TEXT NOT NULL,
                subtitle TEXT,
                category_id INTEGER,
                category_name TEXT,
                sku TEXT,
                barcode TEXT,
                brand TEXT,
                price REAL NOT NULL DEFAULT 0,
                stock INTEGER NOT NULL DEFAULT 0,
                track_stock INTEGER NOT NULL DEFAULT 0,
                status TEXT NOT NULL DEFAULT 'Active',
                stock_status TEXT NOT NULL DEFAULT 'InStock',
                image_url TEXT,
                local_image_path TEXT,
                product_type TEXT NOT NULL DEFAULT 'normal',
                updated_at TEXT,
                serving_start_date TEXT,
                serving_end_date TEXT,
                serving_start_time TEXT,
                serving_end_time TEXT,
                serving_days TEXT,
                serving_sequence INTEGER,
                product_tax_enabled INTEGER NOT NULL DEFAULT 0,
                product_tax_type TEXT,
                product_tax_ids TEXT,
                product_tax_group_id INTEGER,
                label_printer_enabled INTEGER NOT NULL DEFAULT 0,
                has_variations INTEGER NOT NULL DEFAULT 0,
                search_text TEXT NOT NULL DEFAULT '',
                payload TEXT NOT NULL,
                PRIMARY KEY (business_id, location_id, id)
              )
            ''');
            await db.execute('''
              CREATE TABLE product_variations (
                id INTEGER NOT NULL,
                business_id TEXT NOT NULL,
                location_id INTEGER NOT NULL DEFAULT 0,
                product_id INTEGER NOT NULL,
                variation_key TEXT NOT NULL,
                combination_label TEXT NOT NULL DEFAULT '',
                sku TEXT NOT NULL DEFAULT '',
                barcode TEXT,
                price REAL NOT NULL DEFAULT 0,
                stock INTEGER,
                track_stock INTEGER NOT NULL DEFAULT 0,
                stock_status TEXT NOT NULL DEFAULT 'InStock',
                status TEXT NOT NULL DEFAULT 'Active',
                is_default INTEGER NOT NULL DEFAULT 0,
                payload TEXT NOT NULL,
                PRIMARY KEY (business_id, location_id, id)
              )
            ''');
            await db.execute('''
              CREATE TABLE categories (
                id INTEGER NOT NULL,
                business_id TEXT NOT NULL,
                location_id INTEGER NOT NULL DEFAULT 0,
                name TEXT NOT NULL,
                description TEXT,
                status TEXT NOT NULL DEFAULT 'Active',
                position INTEGER NOT NULL DEFAULT 0,
                payload TEXT NOT NULL,
                PRIMARY KEY (business_id, location_id, id)
              )
            ''');
            await db.execute('CREATE TABLE sync_meta (key TEXT PRIMARY KEY, value TEXT)');
            await db.execute('CREATE TABLE modifiers (id INTEGER NOT NULL, business_id TEXT NOT NULL, location_id INTEGER NOT NULL DEFAULT 0, name TEXT NOT NULL, price REAL NOT NULL DEFAULT 0, status TEXT NOT NULL DEFAULT \'Active\', updated_at TEXT, payload TEXT NOT NULL, PRIMARY KEY (business_id, location_id, id))');
            await db.execute('CREATE TABLE modifier_sets (id INTEGER NOT NULL, business_id TEXT NOT NULL, location_id INTEGER NOT NULL DEFAULT 0, name TEXT NOT NULL, min_selection INTEGER NOT NULL DEFAULT 0, max_selection INTEGER NOT NULL DEFAULT 1, status TEXT NOT NULL DEFAULT \'Active\', updated_at TEXT, payload TEXT NOT NULL, PRIMARY KEY (business_id, location_id, id))');
            await db.execute('CREATE TABLE modifier_set_products (business_id TEXT NOT NULL, location_id INTEGER NOT NULL DEFAULT 0, modifier_set_id INTEGER NOT NULL, product_id INTEGER NOT NULL, display_order INTEGER NOT NULL DEFAULT 0, PRIMARY KEY (business_id, location_id, modifier_set_id, product_id))');
            await db.execute('CREATE TABLE modifier_set_modifiers (business_id TEXT NOT NULL, location_id INTEGER NOT NULL DEFAULT 0, modifier_set_id INTEGER NOT NULL, modifier_id INTEGER NOT NULL, display_order INTEGER NOT NULL DEFAULT 0, PRIMARY KEY (business_id, location_id, modifier_set_id, modifier_id))');

            await db.insert('products', {
              'id': 10,
              'business_id': '100',
              'location_id': 0,
              'name': 'Tracked Burger',
              'price': 120.0,
              'stock': 8,
              'track_stock': 1,
              'has_variations': 0,
              'payload': '{"id":10,"name":"Tracked Burger","price":120,"stock":8,"track_stock":1}',
            });
            await db.insert('products', {
              'id': 20,
              'business_id': '100',
              'location_id': 0,
              'name': 'Tee Shirt',
              'price': 500.0,
              'stock': 0,
              'track_stock': 0,
              'has_variations': 1,
              'payload': '{"id":20,"name":"Tee Shirt","price":500,"has_variations":true}',
            });
            await db.insert('product_variations', {
              'id': 201,
              'business_id': '100',
              'location_id': 0,
              'product_id': 20,
              'variation_key': 'size:M',
              'combination_label': 'Size: M',
              'sku': 'TEE-M',
              'price': 500.0,
              'stock': 15,
              'track_stock': 1,
              'payload': '{"id":201,"product_id":20,"variation_key":"size:M","combination_label":"Size: M","sku":"TEE-M","price":500,"stock":15,"track_stock":1}',
            });
          },
        ),
      );
      await legacyDb.close();

      final cache = SqliteProductCache();
      await cache.open();

      // Verify schema upgraded & seeded into stocks
      final initialStocks = await cache.readStocks('100');
      expect(initialStocks['10:0'], equals(8));
      expect(initialStocks['20:201'], equals(15));

      // Mutate via upsertStocks & adjustStocksDeltaOnly
      await cache.upsertStocks('100', [
        (productId: 10, variationId: null, stock: 20, updatedAt: '2026-12-16T00:00:00Z'),
      ]);
      await cache.adjustStocksDeltaOnly(
        businessId: '100',
        deltaByScopeKey: {'10:0': 3, '20:201': 5},
      );

      final updatedStocks = await cache.readStocks('100');
      expect(updatedStocks['10:0'], equals(17));
      expect(updatedStocks['20:201'], equals(10));

      // Verify products & product_variations tables retain their original untouched stock values
      final rawDb = await ffi.databaseFactoryFfi.openDatabase(dbPath);
      final verRow = await rawDb.rawQuery('PRAGMA user_version');
      expect(verRow.first.values.first, equals(12));

      final prodRow = (await rawDb.rawQuery(
        'SELECT stock, payload FROM products WHERE business_id = ? AND id = 10',
        ['100'],
      ))
          .first;
      expect(prodRow['stock'], equals(8));
      expect(prodRow['payload'], contains('"stock":8'));

      final varRow = (await rawDb.rawQuery(
        'SELECT stock, payload FROM product_variations WHERE business_id = ? AND id = 201',
        ['100'],
      ))
          .first;
      expect(varRow['stock'], equals(15));
      expect(varRow['payload'], contains('"stock":15'));
      await rawDb.close();
    });
  });

  group('Socket stock.updated removal from POS SQLite', () {
    late ProductCache originalCache;

    setUp(() async {
      SharedPreferences.setMockInitialValues({
        AppConstants.prefToken: 'test-token',
        AppConstants.prefUser: _user.toJsonString(),
        AppConstants.prefTerminal: _terminal.toJsonString(),
      });
      await TerminalService.instance.loadStoredTerminal();
      originalCache = ProductRepository.instance.cache;
      final memCache = InMemoryProductCache();
      ProductRepository.instance.cache = memCache;
      ProductCatalog.instance.resolveBusinessId = () async => '100';
      await ProductCatalog.instance.resetForTests();
      StockStore.instance.resetForTests();

      await memCache.replaceCatalog(
        businessId: '100',
        categories: [CategoryModel(id: 1, name: 'Food')],
        products: [
          ProductModel(
            id: 50,
            name: 'Tracked Pasta',
            price: 200.0,
            categoryId: 1,
            categoryName: 'Food',
            trackStock: true,
            stock: 6,
            stockStatus: 'InStock',
          ),
        ],
        syncedAt: DateTime.now(),
      );
      await ProductCatalog.instance.ensureLoaded();
      await StockStore.instance.loadFromSqlite();
      SocketService.instance.skipConnectionForTest = true;
      await SocketService.instance.connect();
      SocketService.instance.setConnectedBusinessIdForTest('100');
      SocketService.instance.setConnectedLocationIdForTest(1);
    });

    tearDown(() async {
      await SocketService.instance.disconnect();
      SocketService.instance.skipConnectionForTest = false;
      await ProductCatalog.instance.resetForTests();
      StockStore.instance.resetForTests();
      ProductRepository.instance.cache = originalCache;
    });

    test('incoming stock.updated socket event does NOT mutate SQLite or StockStore', () async {
      expect(StockStore.instance.stockFor(50), equals(6));

      final handled = await SocketService.instance.handleIncomingEventForTest(
        'stock.updated',
        {
          'business_id': '100',
          'location_id': 1,
          'product_id': 50,
          'stock': 99,
        },
      );
      expect(handled, isTrue);

      final sqliteStocks = await ProductRepository.instance.readStocks('100');
      expect(sqliteStocks['50:0'], equals(6));
      expect(StockStore.instance.stockFor(50), equals(6));
      expect(ProductCatalog.instance.products.first.stock, equals(6));
    });
  });

  group('Pre-order stock validation filtering, skipping & 409 handling', () {
    late ProductCache originalCache;

    setUp(() async {
      SharedPreferences.setMockInitialValues({
        AppConstants.prefToken: 'test-token',
        AppConstants.prefUser: _user.toJsonString(),
        AppConstants.prefTerminal: _terminal.toJsonString(),
      });
      await TerminalService.instance.loadStoredTerminal();
      AppModeController.instance.modeNotifier.value = PosConnectionMode.online;
      originalCache = ProductRepository.instance.cache;
      ProductRepository.instance.cache = InMemoryProductCache();
      await ProductCatalog.instance.resetForTests();
      StockStore.instance.resetForTests();
      StockService.instance.client = http.Client();
    });

    tearDown(() async {
      StockService.instance.client = http.Client();
      AppModeController.instance.modeNotifier.value = PosConnectionMode.online;
      await ProductCatalog.instance.resetForTests();
      StockStore.instance.resetForTests();
      ProductRepository.instance.cache = originalCache;
    });

    test('buildTrackedValidationPayload filters untracked items, aggregates lines & computes Dine-In deltas', () {
      final trackedProd = ProductModel(
        id: 1,
        name: 'Tracked Item',
        price: 100,
        trackStock: true,
        stock: 10,
      );
      final untrackedProd = ProductModel(
        id: 2,
        name: 'Untracked Item',
        price: 50,
        trackStock: false,
      );
      final trackedVar = const ProductVariationModel(
        id: 301,
        productId: 3,
        variationKey: 'size:L',
        combinationLabel: 'Large',
        sku: 'VAR-L',
        price: 150,
        trackStock: true,
        stock: 8,
      );
      final untrackedVar = const ProductVariationModel(
        id: 302,
        productId: 3,
        variationKey: 'size:S',
        combinationLabel: 'Small',
        sku: 'VAR-S',
        price: 100,
        trackStock: false,
      );
      final varParent = ProductModel(
        id: 3,
        name: 'Drink',
        price: 100,
        hasVariations: true,
        variations: [trackedVar, untrackedVar],
      );

      final payload = StockService.buildTrackedValidationPayload([
        (product: trackedProd, variation: null, quantity: 2),
        (product: trackedProd, variation: null, quantity: 3),
        (product: untrackedProd, variation: null, quantity: 5),
        (product: varParent, variation: trackedVar, quantity: 4),
        (product: varParent, variation: untrackedVar, quantity: 9),
      ]);

      expect(payload, hasLength(2));
      expect(payload[0], equals({'product_id': 1, 'stock': 5}));
      expect(payload[1], equals({'product_id': 3, 'variation_id': 301, 'stock': 4}));

      // Dine-In committed qty subtraction: already sent 3 of product 1 and 4 of variation 301
      final deltaPayload = StockService.buildTrackedValidationPayload(
        [
          (product: trackedProd, variation: null, quantity: 5),
          (product: varParent, variation: trackedVar, quantity: 4),
        ],
        existingSentByScopeKey: const {'1:0': 3, '3:301': 4},
      );
      expect(deltaPayload, equals([
        {'product_id': 1, 'stock': 2},
      ]));
    });

    testWidgets('skips validation HTTP call completely when all cart items have Track Stock disabled', (tester) async {
      var httpCallCount = 0;
      StockService.instance.client = MockClient((request) async {
        httpCallCount++;
        return http.Response('{"valid":true}', 200);
      });

      final untracked = ProductModel(
        id: 9,
        name: 'Unlimited Salad',
        price: 80,
        trackStock: false,
        stockStatus: 'InStock',
      );

      bool? validationResult;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => ElevatedButton(
              onPressed: () async {
                validationResult = await validateCartStocksBeforeOrder(
                  context,
                  [(product: untracked, variation: null, quantity: 4)],
                );
              },
              child: const Text('Validate'),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Validate'));
      await tester.pumpAndSettle();

      expect(validationResult, isTrue);
      expect(httpCallCount, equals(0));
    });

    testWidgets('validates tracked items only and shows Insufficient Stock dialog on HTTP 409', (tester) async {
      Map<String, dynamic>? sentBody;
      StockService.instance.client = MockClient((request) async {
        if (request.url.path.endsWith('/api/stocks/validate') &&
            request.method == 'POST') {
          sentBody = jsonDecode(request.body) as Map<String, dynamic>;
          return http.Response(
            jsonEncode({
              'success': false,
              'valid': false,
              'code': 'OUT_OF_STOCK',
              'message': 'Insufficient stock for Tracked Dish.',
              'insufficient_items': [
                {
                  'product_id': 77,
                  'product_name': 'Tracked Dish',
                  'requested_stock': 6,
                  'available_stock': 2,
                  'reason': 'INSUFFICIENT_STOCK',
                },
              ],
            }),
            409,
            headers: {'content-type': 'application/json'},
          );
        }
        return http.Response('{}', 404);
      });

      final tracked = ProductModel(
        id: 77,
        name: 'Tracked Dish',
        price: 150,
        trackStock: true,
        stock: 2,
      );
      final untracked = ProductModel(
        id: 88,
        name: 'Untracked Beverage',
        price: 40,
        trackStock: false,
      );

      bool? validationResult;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => ElevatedButton(
              onPressed: () async {
                validationResult = await validateCartStocksBeforeOrder(
                  context,
                  [
                    (product: tracked, variation: null, quantity: 6),
                    (product: untracked, variation: null, quantity: 10),
                  ],
                );
              },
              child: const Text('Place Order'),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Place Order'));
      await tester.pumpAndSettle();

      expect(sentBody, isNotNull);
      expect(sentBody!['items'], equals([
        {'product_id': 77, 'stock': 6},
      ]));
      expect(find.text('Insufficient Stock'), findsOneWidget);
      expect(find.text('Tracked Dish'), findsOneWidget);

      await tester.tap(find.widgetWithText(ElevatedButton, 'OK'));
      await tester.pumpAndSettle();

      expect(validationResult, isFalse);
    });
  });

  group('Stock Management Screen with Variation Stocks', () {
    late ProductCache originalCache;

    setUp(() async {
      SharedPreferences.setMockInitialValues({
        AppConstants.prefToken: 'test-token',
        AppConstants.prefUser: _user.toJsonString(),
        AppConstants.prefTerminal: _terminal.toJsonString(),
      });
      BusinessModuleService.instance.configNotifier.value =
          const BusinessModuleConfig(
        businessId: '100',
        moduleStockManagement: true,
      );
      await TerminalService.instance.loadStoredTerminal();
      originalCache = ProductRepository.instance.cache;
      final memCache = InMemoryProductCache();
      ProductRepository.instance.cache = memCache;
      ProductCatalog.instance.resolveBusinessId = () async => '100';
      await ProductCatalog.instance.resetForTests();
      StockStore.instance.resetForTests();
      StockService.instance.client = http.Client();

      final varSmall = const ProductVariationModel(
        id: 501,
        productId: 500,
        variationKey: 'size:S',
        combinationLabel: 'Size: S',
        sku: 'COF-S',
        price: 120.0,
        trackStock: true,
        stock: 4,
        stockStatus: 'InStock',
      );
      final varLarge = const ProductVariationModel(
        id: 502,
        productId: 500,
        variationKey: 'size:L',
        combinationLabel: 'Size: L',
        sku: 'COF-L',
        price: 180.0,
        trackStock: true,
        stock: 11,
        stockStatus: 'InStock',
      );
      await memCache.replaceCatalog(
        businessId: '100',
        categories: [CategoryModel(id: 1, name: 'Coffee')],
        products: [
          ProductModel(
            id: 500,
            name: 'Iced Mocha',
            price: 120.0,
            categoryId: 1,
            categoryName: 'Coffee',
            hasVariations: true,
            variations: [varSmall, varLarge],
          ),
        ],
        syncedAt: DateTime.now(),
      );
      await ProductCatalog.instance.ensureLoaded();
    });

    tearDown(() async {
      ProductService.instance.client = http.Client();
      StockService.instance.client = http.Client();
      await ProductCatalog.instance.resetForTests();
      StockStore.instance.resetForTests();
      ProductRepository.instance.cache = originalCache;
    });

    testWidgets('renders individual variation stock items and saves via PUT /api/stocks', (tester) async {
      tester.view.physicalSize = const Size(1400, 950);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      Map<String, dynamic>? putBody;
      var legacyAdjustCalled = false;

      ProductService.instance.client = MockClient((request) async {
        if (request.url.path.contains('/adjust-stock')) {
          legacyAdjustCalled = true;
        }
        return http.Response('{}', 404);
      });

      StockService.instance.client = MockClient((request) async {
        if (request.url.path.endsWith('/api/stocks') && request.method == 'GET') {
          return http.Response(
            jsonEncode({
              'success': true,
              'stocks': [
                {
                  'product_id': 500,
                  'variation_id': 501,
                  'product_name': 'Iced Mocha',
                  'variation_label': 'Size: S',
                  'sku': 'COF-S',
                  'category_id': 1,
                  'category_name': 'Coffee',
                  'price': 120.0,
                  'track_stock': true,
                  'has_stock_record': true,
                  'stock': 4,
                  'stock_status': 'InStock',
                  'status': 'Active',
                },
                {
                  'product_id': 500,
                  'variation_id': 502,
                  'product_name': 'Iced Mocha',
                  'variation_label': 'Size: L',
                  'sku': 'COF-L',
                  'category_id': 1,
                  'category_name': 'Coffee',
                  'price': 180.0,
                  'track_stock': true,
                  'has_stock_record': true,
                  'stock': 11,
                  'stock_status': 'InStock',
                  'status': 'Active',
                },
              ],
            }),
            200,
            headers: {'content-type': 'application/json'},
          );
        }
        if (request.url.path.endsWith('/api/stocks') && request.method == 'PUT') {
          putBody = jsonDecode(request.body) as Map<String, dynamic>;
          return http.Response(
            jsonEncode({
              'success': true,
              'message': 'Stock updated.',
              'data': {
                'product_id': 500,
                'variation_id': putBody!['variation_id'],
                'location_id': 1,
                'stock': putBody!['stock'],
                'track_stock': true,
                'has_stock_record': true,
                'stock_status': 'InStock',
              },
            }),
            200,
            headers: {'content-type': 'application/json'},
          );
        }
        return http.Response('{}', 404);
      });

      await tester.pumpWidget(
        const MaterialApp(
          home: StockManagementScreen(initialViewMode: StockViewMode.grid),
        ),
      );
      await tester.pumpAndSettle();

      // Both variation rows appear as individual cards in Grid View
      expect(find.text('Iced Mocha (Size: S)'), findsOneWidget);
      expect(find.text('Iced Mocha (Size: L)'), findsOneWidget);

      // Tap Size: S variation card
      await tester.tap(find.text('Iced Mocha (Size: S)'));
      await tester.pumpAndSettle();

      expect(find.byType(StockUpdateDialog), findsOneWidget);

      // Increment stock by 3 (from 4 -> 7)
      final addBtn = find.byIcon(Icons.add);
      for (var i = 0; i < 3; i++) {
        await tester.tap(addBtn);
      }
      await tester.pumpAndSettle();

      await tester.tap(find.widgetWithText(ElevatedButton, 'Update Stock'));
      await tester.pumpAndSettle();

      expect(legacyAdjustCalled, isFalse);
      expect(putBody, isNotNull);
      expect(putBody!['product_id'], equals(500));
      expect(putBody!['variation_id'], equals(501));
      expect(putBody!['stock'], equals(7));
    });
  });
}
