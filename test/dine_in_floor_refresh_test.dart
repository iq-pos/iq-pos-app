import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:flutter_frontend/constants/app_constants.dart';
import 'package:flutter_frontend/data/floor_table_cache.dart';
import 'package:flutter_frontend/data/floor_table_repository.dart';
import 'package:flutter_frontend/data/product_cache.dart';
import 'package:flutter_frontend/data/product_repository.dart';
import 'package:flutter_frontend/models/category_model.dart';
import 'package:flutter_frontend/models/floor_table_model.dart';
import 'package:flutter_frontend/models/product_model.dart';
import 'package:flutter_frontend/models/user_model.dart';
import 'package:flutter_frontend/screens/dine_in_screen.dart';
import 'package:flutter_frontend/services/category_service.dart';
import 'package:flutter_frontend/services/floor_table_service.dart';
import 'package:flutter_frontend/services/product_service.dart';
import 'package:flutter_frontend/services/settings_service.dart';
import 'package:flutter_frontend/state/floor_plan_state.dart';
import 'package:flutter_frontend/state/product_catalog.dart';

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

class _MockFloorTableRepository extends FloorTableRepository {
  _MockFloorTableRepository() : super.forTesting();

  List<FloorModel> mockFloors = [
    FloorModel(id: 1, name: 'Main Hall', tableCount: 2),
  ];
  List<TableModel> mockTables = [
    TableModel(id: 1, floorId: 1, tableName: 'Table 1', status: 'Available'),
    TableModel(id: 2, floorId: 1, tableName: 'Table 2', status: 'Reserved'),
  ];

  @override
  Future<CachedFloorPlan> loadCached(String businessId) async {
    return CachedFloorPlan(
      floors: mockFloors,
      tables: mockTables,
      syncedAt: DateTime.now(),
    );
  }

  @override
  Future<FloorPlanSyncResult> syncAll({required String businessId}) async {
    return FloorPlanSyncResult.success(
      floors: mockFloors,
      tables: mockTables,
      syncedAt: DateTime.now(),
    );
  }
}

http.Client _mockClient() {
  return MockClient((request) async {
    final path = request.url.path;

    if (path.startsWith('/api/categories')) {
      return http.Response(
        jsonEncode({
          'success': true,
          'categories': [
            {'id': 1, 'name': 'Starters', 'status': 'Active'},
          ],
        }),
        200,
      );
    }

    if (path.startsWith('/api/products')) {
      return http.Response(
        jsonEncode({
          'success': true,
          'products': [
            {
              'id': 1,
              'name': 'Paneer Tikka',
              'price': 10.0,
              'status': 'Active',
              'stock_status': 'InStock',
              'category_id': 1,
              'category_name': 'Starters',
              'product_type': 'normal',
            },
          ],
          'pagination': {'total': 1, 'page': 1, 'limit': 500, 'totalPages': 1},
        }),
        200,
      );
    }

    if (path.startsWith('/api/settings')) {
      return http.Response(
        jsonEncode({
          'success': true,
          'settings': {
            'tax_percentage': '5.0',
            'product_grid_columns': 4,
            'show_product_images': true,
          },
        }),
        200,
      );
    }

    if (path.startsWith('/api/floors')) {
      return http.Response(
        jsonEncode({
          'success': true,
          'floors': [
            {'id': 1, 'name': 'Main Hall', 'table_count': 2},
          ],
        }),
        200,
      );
    }

    if (path.startsWith('/api/tables')) {
      return http.Response(
        jsonEncode({
          'success': true,
          'tables': [
            {'id': 1, 'floor_id': 1, 'table_name': 'Table 1', 'status': 'Available'},
            {'id': 2, 'floor_id': 1, 'table_name': 'Table 2', 'status': 'Reserved'},
          ],
        }),
        200,
      );
    }

    return http.Response('{"success":true}', 200);
  });
}

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 20; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

void main() {
  late _MockFloorTableRepository mockFloorRepo;

  setUp(() async {
    SettingsService.setMockSqliteDb(null);
    final client = _mockClient();
    ProductService.instance.client = client;
    CategoryService.instance.client = client;
    SettingsService.instance.client = client;
    FloorTableService.instance.client = client;

    SharedPreferences.setMockInitialValues({
      AppConstants.prefToken: 'test-token',
      AppConstants.prefUser: _user.toJsonString(),
      SettingsService.prefGridColumnsKey: 4,
      SettingsService.prefTaxKey: 5.0,
      SettingsService.prefShowProductImagesKey: true,
    });

    await ProductCatalog.instance.resetForTests();
    final productCache = InMemoryProductCache();
    await productCache.replaceCatalog(
      businessId: '100',
      categories: [CategoryModel(id: 1, name: 'Starters')],
      products: [ProductModel(id: 1, name: 'Paneer Tikka', price: 10.0, categoryName: 'Starters')],
      syncedAt: DateTime.now(),
    );
    ProductRepository.instance.cache = productCache;
    ProductCatalog.instance.resolveBusinessId = () async => '100';
    await ProductCatalog.instance.ensureLoaded();

    mockFloorRepo = _MockFloorTableRepository();
    final floorState = FloorPlanState.instance;
    await floorState.resetForTests();
    floorState.repository = mockFloorRepo;
    floorState.resolveBusinessId = () async => '100';
    await floorState.ensureLoaded();
  });

  testWidgets('Floor Card contains Refresh button and updates tables on tap',
      (WidgetTester tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: DineInScreen(),
        ),
      ),
    );
    await _settle(tester);

    // Verify initial floors & tables
    expect(find.text('Floor'), findsOneWidget);
    expect(find.text('Main Hall'), findsOneWidget);
    expect(find.text('Table 1'), findsOneWidget);
    expect(find.text('Table 2'), findsOneWidget);

    // Verify the Refresh button is rendered inside Floor Card
    final refreshBtn = find.widgetWithText(InkWell, 'Refresh');
    expect(refreshBtn, findsOneWidget);

    // Now simulate the backend adding a new table "Table 3" to Main Hall
    mockFloorRepo.mockTables = [
      TableModel(id: 1, floorId: 1, tableName: 'Table 1', status: 'Available'),
      TableModel(id: 2, floorId: 1, tableName: 'Table 2', status: 'Reserved'),
      TableModel(id: 3, floorId: 1, tableName: 'Table 3', status: 'Available'),
    ];

    // Tap Refresh
    await tester.tap(refreshBtn);
    await _settle(tester);

    // Verify Table 3 appears immediately on screen without reopening the app
    expect(find.text('Table 3'), findsOneWidget);
    expect(find.text('Floor plan and tables updated.'), findsOneWidget);
  });
}
