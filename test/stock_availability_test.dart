import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:flutter_frontend/data/product_cache.dart';
import 'package:flutter_frontend/data/product_repository.dart';
import 'package:flutter_frontend/models/category_model.dart';
import 'package:flutter_frontend/models/product_model.dart';
import 'package:flutter_frontend/models/stock_record_model.dart';
import 'package:flutter_frontend/screens/stock_management_screen.dart';
import 'package:flutter_frontend/services/app_mode_controller.dart';
import 'package:flutter_frontend/services/auth_service.dart';
import 'package:flutter_frontend/services/stock_service.dart';
import 'package:flutter_frontend/state/product_catalog.dart';
import 'package:flutter_frontend/state/stock_store.dart';
import 'package:flutter_frontend/widgets/stock_analytics_view.dart';
import 'package:flutter_frontend/widgets/stock_update_dialog.dart';

class _FakeProductCache implements ProductCache {
  List<ProductModel> products = [];
  Map<String, int> stocks = {};
  String? lastUpdatedStockStatus;
  int? lastUpdatedStock;

  @override
  bool get isPersistent => true;

  @override
  Future<void> open() async {}

  @override
  Future<bool> retainOnly(String businessId, {int? locationId}) async => false;

  @override
  Future<CachedCatalog> read(String businessId, {int? locationId}) async =>
      CachedCatalog(
        products: List<ProductModel>.from(products),
        categories: [CategoryModel(id: 1, name: 'Food')],
        syncedAt: DateTime.now(),
      );

  @override
  Future<void> clear() async {
    products.clear();
    stocks.clear();
  }

  @override
  Future<void> updateStockDirect(
    String businessId,
    int productId,
    int? stock,
    String stockStatus, {
    int? locationId,
    bool? trackStock,
    int? variationId,
  }) async {
    lastUpdatedStock = stock;
    lastUpdatedStockStatus = stockStatus;
    products = products.map((p) {
      if (p.id != productId) return p;
      return p.copyWith(
        stock: stock ?? p.stock,
        stockStatus: stockStatus,
        trackStock: trackStock ?? p.trackStock,
      );
    }).toList();
  }

  @override
  Future<void> upsertStocks(
    String businessId,
    List<({int productId, int? variationId, int stock, String? updatedAt})> entries, {
    int? locationId,
  }) async {
    for (final e in entries) {
      stocks[StockRecord.scopeKey(e.productId, variationId: e.variationId)] = e.stock;
    }
  }

  @override
  Future<Map<String, int>> readStocks(String businessId, {int? locationId}) async =>
      Map<String, int>.from(stocks);

  @override
  Future<void> replaceStocks(
    String businessId,
    Map<String, int> qtyByScopeKey, {
    int? locationId,
  }) async {
    stocks = Map<String, int>.from(qtyByScopeKey);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late _FakeProductCache fakeCache;

  setUp(() async {
    SharedPreferences.setMockInitialValues({
      'auth_token': 'test-token',
      'user_json': jsonEncode({
        'id': 1,
        'business_id': 'B01',
        'username': 'admin',
        'email': 'a@b.com',
        'phone': '1234567890',
        'role': 'Admin',
        'company_name': 'Demo',
        'industry': 'Food',
      }),
      'active_location_id': 1,
      'app_mode': 'offline',
    });
    await AppModeController.instance.init();
    await AppModeController.instance.setOfflineMode();

    fakeCache = _FakeProductCache();
    ProductRepository.instance.cache = fakeCache;
    ProductCatalog.instance.repository = ProductRepository.instance;
    ProductCatalog.instance.resolveBusinessId = () async => 'B01';
    StockStore.instance.resetForTests();
    await AuthService.instance.getStoredUser();
  });

  tearDown(() {
    StockStore.instance.resetForTests();
    StockService.instance.client = http.Client();
  });

  testWidgets('StockManagementScreen shows Availability OutOfStock items under Out of Stock filter', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1400, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    final trackedAvailOut = ProductModel(
      id: 1,
      name: 'Burger Out',
      price: 10,
      categoryName: 'Food',
      trackStock: true,
      stock: 25,
      stockStatus: 'OutOfStock',
    );
    final untrackedAvailOut = ProductModel(
      id: 2,
      name: 'Pasta Out',
      price: 12,
      categoryName: 'Food',
      trackStock: false,
      stockStatus: 'OutOfStock',
    );
    final untrackedIn = ProductModel(
      id: 3,
      name: 'Water In',
      price: 2,
      categoryName: 'Food',
      trackStock: false,
      stockStatus: 'InStock',
    );

    fakeCache.products = [trackedAvailOut, untrackedAvailOut, untrackedIn];
    fakeCache.stocks = {'1:0': 25};
    ProductCatalog.instance.endSession();
    await ProductCatalog.instance.ensureLoaded();
    await StockStore.instance.loadFromSqlite();

    expect(StockStore.instance.isProductOutOfStock(trackedAvailOut), isTrue);
    expect(StockStore.instance.isProductOutOfStock(untrackedAvailOut), isTrue);
    expect(StockStore.instance.isProductOutOfStock(untrackedIn), isFalse);

    await tester.pumpWidget(
      const MaterialApp(
        home: StockManagementScreen(initialViewMode: StockViewMode.grid),
      ),
    );
    await tester.pump(const Duration(milliseconds: 300));

    // Open status dropdown and choose "Out of Stock"
    await tester.tap(find.text('All Stock Status'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Out of Stock').last);
    await tester.pumpAndSettle();

    expect(find.text('Burger Out'), findsOneWidget);
    expect(find.text('Pasta Out'), findsOneWidget);
    expect(find.text('Water In'), findsNothing);
    expect(find.text('Stock: 25 (Unavailable)'), findsOneWidget);
    expect(find.text('Availability: Out of Stock'), findsOneWidget);
  });

  testWidgets('StockAnalyticsView counts Availability OutOfStock items in Out of Stock & Alerts', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1400, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    final trackedAvailOut = ProductModel(
      id: 10,
      name: 'Chef Special',
      price: 20,
      categoryName: 'Food',
      trackStock: true,
      stock: 15,
      stockStatus: 'OutOfStock',
    );
    final untrackedAvailOut = ProductModel(
      id: 11,
      name: 'Daily Soup',
      price: 8,
      categoryName: 'Food',
      trackStock: false,
      stockStatus: 'OutOfStock',
    );

    final items = StockStore.instance.buildCatalogItems([
      trackedAvailOut,
      untrackedAvailOut,
    ]);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: StockAnalyticsView(
              products: [trackedAvailOut, untrackedAvailOut],
              categories: [CategoryModel(id: 1, name: 'Food')],
              stockItems: items,
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    expect(find.text('Chef Special'), findsWidgets);
    expect(find.text('Daily Soup'), findsWidgets);
    expect(find.text('∞'), findsWidgets);
    expect(find.text('Out of Stock'), findsWidgets);
  });

  testWidgets('StockUpdateDialog shows Availability toggle only when showAvailabilityToggle is true', (tester) async {
    final prod = ProductModel(
      id: 20,
      name: 'Pizza',
      price: 15,
      categoryName: 'Food',
      trackStock: true,
      stock: 5,
      stockStatus: 'InStock',
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StockUpdateDialog(
            product: prod,
            showAvailabilityToggle: false,
          ),
        ),
      ),
    );
    expect(find.byKey(const Key('stock_update_availability_section')), findsNothing);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StockUpdateDialog(
            product: prod,
            showAvailabilityToggle: true,
          ),
        ),
      ),
    );
    expect(find.byKey(const Key('stock_update_availability_section')), findsOneWidget);
    expect(find.byKey(const Key('availability_in_stock_btn')), findsOneWidget);
    expect(find.byKey(const Key('availability_out_of_stock_btn')), findsOneWidget);
  });

  testWidgets('StockUpdateDialog updates backend PUT /api/stocks and local SQLite + ProductCatalog', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1280, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await AppModeController.instance.setOnlineMode();

    final prod = ProductModel(
      id: 30,
      name: 'Taco',
      price: 9,
      categoryName: 'Food',
      trackStock: true,
      stock: 12,
      stockStatus: 'InStock',
    );
    fakeCache.products = [prod];
    ProductCatalog.instance.endSession();
    await ProductCatalog.instance.ensureLoaded();

    Map<String, dynamic>? capturedBody;
    StockService.instance.client = MockClient((req) async {
      capturedBody = jsonDecode(req.body) as Map<String, dynamic>;
      return http.Response(
        jsonEncode({
          'success': true,
          'message': 'Stock updated successfully.',
          'data': {
            'business_id': 'B01',
            'location_id': 1,
            'product_id': 30,
            'variation_id': null,
            'product_name': 'Taco',
            'track_stock': true,
            'has_stock_record': true,
            'stock': 12,
            'stock_status': 'OutOfStock',
            'availability_status': 'OutOfStock',
          },
        }),
        200,
      );
    });

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StockUpdateDialog(
            product: prod,
            showAvailabilityToggle: true,
          ),
        ),
      ),
    );

    await tester.tap(find.byKey(const Key('availability_out_of_stock_btn')));
    await tester.pump();
    await tester.tap(find.widgetWithText(ElevatedButton, 'Update Stock'));
    await tester.pumpAndSettle();

    expect(capturedBody?['stock'], 12);
    expect(capturedBody?['stock_status'], 'OutOfStock');
    expect(fakeCache.lastUpdatedStock, 12);
    expect(fakeCache.lastUpdatedStockStatus, 'OutOfStock');
    expect(fakeCache.stocks['30:0'], 12);
    expect(ProductCatalog.instance.findById(30)?.stockStatus, 'OutOfStock');
    expect(StockStore.instance.isProductOutOfStock(ProductCatalog.instance.findById(30)!), isTrue);
  });
}
