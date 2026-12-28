import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart' as ffi;

import 'package:flutter_frontend/constants/app_constants.dart';
import 'package:flutter_frontend/data/floor_table_cache.dart';
import 'package:flutter_frontend/data/floor_table_repository.dart';
import 'package:flutter_frontend/data/product_cache.dart';
import 'package:flutter_frontend/data/product_cache_sqlite.dart';
import 'package:flutter_frontend/data/product_repository.dart';
import 'package:flutter_frontend/models/business_module_config.dart';
import 'package:flutter_frontend/models/category_model.dart';
import 'package:flutter_frontend/models/floor_table_model.dart';
import 'package:flutter_frontend/models/location_model.dart';
import 'package:flutter_frontend/models/product_model.dart';
import 'package:flutter_frontend/models/product_variation_model.dart';
import 'package:flutter_frontend/models/terminal_model.dart';
import 'package:flutter_frontend/models/user_model.dart';
import 'package:flutter_frontend/screens/dine_in_screen.dart';
import 'package:flutter_frontend/screens/quick_sale_screen.dart';
import 'package:flutter_frontend/services/app_mode_controller.dart';
import 'package:flutter_frontend/services/business_module_service.dart';
import 'package:flutter_frontend/services/location_service.dart';
import 'package:flutter_frontend/services/settings_service.dart';
import 'package:flutter_frontend/services/terminal_service.dart';
import 'package:flutter_frontend/state/floor_plan_state.dart';
import 'package:flutter_frontend/state/product_catalog.dart';

const _bizId = '100';

const _user = UserModel(
  id: 1,
  businessId: _bizId,
  companyName: 'Offline Restart Cafe',
  username: 'cashier',
  email: 'cashier@test.com',
  phone: '9999999999',
  industry: 'Restaurant',
  role: 'Cashier',
);

const _terminal = TerminalModel(
  id: 1,
  businessId: _bizId,
  terminalName: 'POS 1',
  terminalCode: 'POS-01',
  terminalType: 'Primary',
  status: 'Active',
  locationId: 10,
);

const _loc10 = LocationModel(
  id: 10,
  businessId: _bizId,
  name: 'Main Branch',
);

List<CategoryModel> _sampleCategories() => [
      CategoryModel(id: 1, name: 'Coffee', status: 'Active'),
      CategoryModel(id: 2, name: 'Bakery', status: 'Active'),
    ];

List<ProductModel> _sampleProducts() => [
      ProductModel(
        id: 101,
        name: 'Latte',
        categoryId: 1,
        categoryName: 'Coffee',
        sku: 'COF-LAT',
        price: 4.50,
        status: 'Active',
        hasVariations: true,
        variationAttributes: [
          VariationAttributeModel(
            id: 1,
            name: 'Size',
            displayOrder: 1,
            options: [
              VariationOptionModel(attributeId: 1, optionId: 11, optionName: 'Regular'),
              VariationOptionModel(attributeId: 1, optionId: 12, optionName: 'Large'),
            ],
          ),
        ],
        variations: [
          ProductVariationModel(
            id: 1001,
            productId: 101,
            variationKey: '1:11',
            combinationLabel: 'Regular',
            sku: 'COF-LAT-R',
            barcode: '88001001',
            price: 4.50,
            stock: 20,
            trackStock: false,
            status: 'Active',
            isDefault: true,
          ),
          ProductVariationModel(
            id: 1002,
            productId: 101,
            variationKey: '1:12',
            combinationLabel: 'Large',
            sku: 'COF-LAT-L',
            barcode: '88001002',
            price: 5.75,
            stock: 15,
            trackStock: false,
            status: 'Active',
            isDefault: false,
          ),
        ],
      ),
      ProductModel(
        id: 102,
        name: 'Croissant',
        categoryId: 2,
        categoryName: 'Bakery',
        sku: 'BAK-CRO',
        price: 3.25,
        status: 'Active',
      ),
    ];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  GoogleFonts.config.allowRuntimeFetching = false;
  late Directory tempDir;

  setUp(() async {
    ffi.sqfliteFfiInit();
    tempDir = await Directory.systemTemp.createTemp('pos_offline_products_');
    SqliteProductCache.directoryOverride = tempDir.path;
    SettingsService.setMockSqliteDb(null);
    FloorTableRepository.instance.cache = InMemoryFloorTableCache();
    BusinessModuleService.instance.setMockConfig(
      BusinessModuleConfig(
        businessId: _bizId,
        moduleDineIn: true,
        moduleQuickSale: true,
      ),
    );
    SharedPreferences.setMockInitialValues({
      AppConstants.prefToken: 'test-token',
      AppConstants.prefUser: _user.toJsonString(),
      AppConstants.prefTerminal: _terminal.toJsonString(),
      AppConstants.prefLocationId: 10,
      AppConstants.prefLocation: _loc10.toJsonString(),
    });
    await LocationService.instance.saveLocation(_loc10);
    await TerminalService.instance.loadStoredTerminal();
    await AppModeController.instance.init();
    await AppModeController.instance.setOfflineMode();

    ProductRepository.instance.cache = SqliteProductCache();
    ProductCatalog.instance.repository = ProductRepository.instance;
    ProductCatalog.instance.resolveBusinessId = () async => _bizId;
    await ProductCatalog.instance.resetForTests();
  });

  tearDown(() async {
    ProductCatalog.instance.endSession();
    FloorPlanState.instance.endSession();
    await AppModeController.instance.setOnlineMode();
    SqliteProductCache.directoryOverride = null;
    ProductRepository.instance.cache = InMemoryProductCache();
    BusinessModuleService.instance.resetToDefault();
    if (tempDir.existsSync()) {
      try {
        tempDir.deleteSync(recursive: true);
      } catch (_) {}
    }
  });

  test('Offline products, categories, search, variations, and pricing persist across SQLite restart',
      () async {
    await ProductRepository.instance.cache.replaceCatalog(
      businessId: _bizId,
      locationId: 10,
      products: _sampleProducts(),
      categories: _sampleCategories(),
      syncedAt: DateTime.now(),
    );

    // Simulate full app close & cold reopen in Offline Mode
    ProductCatalog.instance.endSession();
    ProductRepository.instance.cache = SqliteProductCache();
    await AppModeController.instance.setOfflineMode();

    await ProductCatalog.instance.ensureLoaded();

    expect(ProductCatalog.instance.products.length, 2);
    expect(ProductCatalog.instance.categories.length, 2);
    expect(
      ProductCatalog.instance.filter(categoryName: 'Coffee').map((p) => p.name),
      ['Latte'],
    );
    expect(
      ProductCatalog.instance.filter(query: 'COF-LAT-L').map((p) => p.name),
      ['Latte'],
    );
    final latte = ProductCatalog.instance.productById(101)!;
    expect(latte.variations.length, 2);
    expect(latte.variations.last.price, 5.75);
    expect(ProductCatalog.instance.productById(102)!.price, 3.25);
  });

  test('Offline fallback loads legacy location_id = 0 rows and barcode matches when active location is 10',
      () async {
    await ProductRepository.instance.cache.replaceCatalog(
      businessId: _bizId,
      locationId: 0,
      products: _sampleProducts(),
      categories: _sampleCategories(),
      syncedAt: DateTime.now(),
    );

    ProductCatalog.instance.endSession();
    ProductRepository.instance.cache = SqliteProductCache();
    await LocationService.instance.saveLocation(_loc10);
    await AppModeController.instance.setOfflineMode();

    await ProductCatalog.instance.ensureLoaded();
    expect(ProductCatalog.instance.products.length, 2);
    expect(ProductCatalog.instance.categories.length, 2);

    final scanMatch = await ProductRepository.instance
        .findCachedScanMatchByCode(_bizId, '88001002');
    expect(scanMatch, isNotNull);
    expect(scanMatch!.product.name, 'Latte');
    expect(scanMatch.matchedVariation?.price, 5.75);
  });

  test('Offline fallback loads single stored location (10) even when LocationService is unset',
      () async {
    await ProductRepository.instance.cache.replaceCatalog(
      businessId: _bizId,
      locationId: 10,
      products: _sampleProducts(),
      categories: _sampleCategories(),
      syncedAt: DateTime.now(),
    );

    // Clear location & terminal context before simulated offline restart
    await LocationService.instance.clearLocation(clearPersistent: true);
    await TerminalService.instance.clearTerminal(clearPersistent: true);
    ProductCatalog.instance.endSession();
    ProductRepository.instance.cache = SqliteProductCache();
    await AppModeController.instance.setOfflineMode();

    await ProductCatalog.instance.ensureLoaded();
    expect(ProductCatalog.instance.products.length, 2);
    expect(ProductCatalog.instance.categories.length, 2);
  });

  test('ensureLoaded retries in Offline Mode instead of latching an empty menu forever',
      () async {
    await ProductRepository.instance.cache.replaceCatalog(
      businessId: _bizId,
      locationId: 10,
      products: _sampleProducts(),
      categories: _sampleCategories(),
      syncedAt: DateTime.now(),
    );

    // First load fails to resolve businessId and encounters an empty DB scope
    await LocationService.instance.saveLocation(
      const LocationModel(id: 99, businessId: '999', name: 'Other'),
    );
    ProductCatalog.instance.resolveBusinessId = () async => '999';
    await ProductCatalog.instance.ensureLoaded();
    expect(ProductCatalog.instance.status, ProductCatalogStatus.ready);
    expect(ProductCatalog.instance.products, isEmpty);

    // Once active session context settles in Offline Mode, next ensureLoaded reloads SQLite
    await LocationService.instance.saveLocation(_loc10);
    ProductCatalog.instance.resolveBusinessId = () async => _bizId;
    await ProductCatalog.instance.ensureLoaded();
    expect(ProductCatalog.instance.products.length, 2);
  });

  test('read() hydrates missing inline variations from normalized SQLite tables',
      () async {
    await ProductRepository.instance.cache.replaceCatalog(
      businessId: _bizId,
      locationId: 10,
      products: _sampleProducts(),
      categories: _sampleCategories(),
      syncedAt: DateTime.now(),
    );

    // Strip inline variations from products.payload while keeping product_variations rows
    final dbPath = p.join(tempDir.path, 'pos_product_catalog.db');
    final db = await ffi.databaseFactoryFfi.openDatabase(dbPath);
    final rows = await db.query('products', where: 'id = ?', whereArgs: [101]);
    expect(rows, isNotEmpty);
    final strippedPayload = rows.first['payload']
        .toString()
        .replaceFirst(RegExp(r'"variations":\[.*\]'), '"variations":[]');
    await db.update(
      'products',
      {'payload': strippedPayload},
      where: 'id = ?',
      whereArgs: [101],
    );
    await db.close();

    ProductCatalog.instance.endSession();
    ProductRepository.instance.cache = SqliteProductCache();
    await ProductCatalog.instance.ensureLoaded();

    final latte = ProductCatalog.instance.productById(101)!;
    expect(latte.hasVariations, isTrue);
    expect(latte.variations.length, 2);
    expect(latte.variations.map((v) => v.combinationLabel), ['Regular', 'Large']);
    expect(latte.variations.last.price, 5.75);
  });

  test('Multi-branch safety: does not mix catalogs when two distinct branches exist',
      () async {
    await ProductRepository.instance.cache.replaceCatalog(
      businessId: _bizId,
      locationId: 10,
      products: _sampleProducts(),
      categories: _sampleCategories(),
      syncedAt: DateTime.now(),
    );
    await ProductRepository.instance.cache.replaceCatalog(
      businessId: _bizId,
      locationId: 20,
      products: [
        ProductModel(
          id: 201,
          name: 'Branch 20 Exclusive',
          categoryId: 1,
          categoryName: 'Coffee',
          price: 9.0,
          status: 'Active',
        ),
      ],
      categories: _sampleCategories(),
      syncedAt: DateTime.now(),
    );

    final result = await ProductRepository.instance.cache.read(
      _bizId,
      locationId: 30,
      allowOfflineFallback: true,
    );
    expect(result.products, isEmpty);
  });

  testWidgets('QuickSale and DineIn display SQLite products offline after restart',
      (tester) async {
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(1280, 800);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.runAsync(() async {
      await ProductRepository.instance.cache.replaceCatalog(
        businessId: _bizId,
        locationId: 10,
        products: _sampleProducts(),
        categories: _sampleCategories(),
        syncedAt: DateTime.now(),
      );
      await FloorTableRepository.instance.cache.replaceFloorPlan(
        businessId: _bizId,
        locationId: 10,
        floors: [FloorModel(id: 1, name: 'Main')],
        tables: [
          TableModel(
            id: 1,
            floorId: 1,
            tableName: 'T-01',
            floorName: 'Main',
            status: 'Available',
            pax: 4,
          ),
        ],
        syncedAt: DateTime.now(),
      );

      // Simulate offline restart
      ProductCatalog.instance.endSession();
      FloorPlanState.instance.endSession();
      ProductRepository.instance.cache = SqliteProductCache();
      await AppModeController.instance.setOfflineMode();
      await ProductCatalog.instance.ensureLoaded();
      await FloorPlanState.instance.ensureLoaded();
    });

    await tester.pumpWidget(
      const MaterialApp(home: Scaffold(body: QuickSaleScreen())),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Latte'), findsOneWidget);
    expect(find.text('Croissant'), findsOneWidget);

    await tester.pumpWidget(
      const MaterialApp(home: Scaffold(body: DineInScreen())),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('T-01'), findsOneWidget);
    expect(ProductCatalog.instance.menuProducts.length, 2);

    // Let fake-async expire the in-flight SQLite _guard timeouts cleanly.
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 21));
  });
}
