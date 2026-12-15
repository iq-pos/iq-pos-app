import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart' as ffi;

import 'package:flutter_frontend/constants/app_constants.dart';
import 'package:flutter_frontend/data/floor_table_cache.dart';
import 'package:flutter_frontend/data/floor_table_repository.dart';
import 'package:flutter_frontend/data/order_sqlite.dart';
import 'package:flutter_frontend/data/product_cache.dart';
import 'package:flutter_frontend/data/product_repository.dart';
import 'package:flutter_frontend/models/category_model.dart';
import 'package:flutter_frontend/models/floor_table_model.dart';
import 'package:flutter_frontend/models/product_model.dart';
import 'package:flutter_frontend/models/terminal_model.dart';
import 'package:flutter_frontend/models/user_model.dart';
import 'package:flutter_frontend/screens/dine_in_screen.dart';
import 'package:flutter_frontend/screens/settings_screen.dart';
import 'package:flutter_frontend/services/business_module_service.dart';
import 'package:flutter_frontend/services/category_service.dart';
import 'package:flutter_frontend/services/coupon_service.dart';
import 'package:flutter_frontend/services/floor_table_service.dart';
import 'package:flutter_frontend/services/order_service.dart';
import 'package:flutter_frontend/services/printer_service.dart';
import 'package:flutter_frontend/services/product_service.dart';
import 'package:flutter_frontend/services/settings_service.dart';
import 'package:flutter_frontend/services/socket_service.dart';
import 'package:flutter_frontend/services/terminal_service.dart';
import 'package:flutter_frontend/state/floor_plan_state.dart';
import 'package:flutter_frontend/state/product_catalog.dart';

const _testUser = UserModel(
  id: 1,
  businessId: '988',
  companyName: 'Test Diner',
  username: 'Admin',
  email: 'admin@test.com',
  phone: '1234567890',
  industry: 'Restaurant',
  role: 'Admin',
);

const _testTerminal = TerminalModel(
  id: 1,
  businessId: '988',
  terminalName: 'Counter 1',
  terminalCode: 'POS-1',
  terminalType: 'Primary',
  status: 'Active',
);

class _MockFloorRepo extends FloorTableRepository {
  _MockFloorRepo() : super.forTesting();

  final floors = [FloorModel(id: 5, name: '1st Floor', tableCount: 1)];
  final tables = [
    TableModel(
      id: 13,
      floorId: 5,
      tableName: 'Table 4',
      floorName: '1st Floor',
      status: 'Reserved',
      pax: 4,
      hasActiveOrder: true,
      activeOrderId: 5236,
      activeOrderNumber: 'ORD-5236',
      businessId: '988',
    ),
  ];

  @override
  Future<CachedFloorPlan> loadCached(String businessId) async => CachedFloorPlan(
        floors: floors,
        tables: tables,
        syncedAt: DateTime.now(),
      );

  @override
  Future<FloorPlanSyncResult> syncAll({required String businessId}) async =>
      FloorPlanSyncResult.success(
        floors: floors,
        tables: tables,
        syncedAt: DateTime.now(),
      );
}

Future<void> _settleUi(WidgetTester tester) async {
  for (var i = 0; i < 16; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    GoogleFonts.config.allowRuntimeFetching = false;
    SettingsService.setMockSqliteDb(null);
    SettingsService.instance.resetSyncInFlight();

    OrderSqlite.instance.skipDbOpenForTest = true;
    await OrderSqlite.instance.clear();

    SharedPreferences.setMockInitialValues({
      AppConstants.prefToken: 'test-jwt',
      AppConstants.prefTerminal: _testTerminal.toJsonString(),
      AppConstants.prefUser: _testUser.toJsonString(),
      SettingsService.prefGridColumnsKey: 4,
      SettingsService.prefTaxKey: 5.0,
      SettingsService.prefShowProductImagesKey: false,
      SettingsService.prefShowPrintQrCartKey: true,
      'smart_ordering_base_url': 'https://iq-smart-ordering.vercel.app',
    });
    await TerminalService.instance.loadStoredTerminal();

    BusinessModuleService.instance.configNotifier.value =
        BusinessModuleService.instance.currentConfig.copyWith(
      businessId: '988',
      moduleDineIn: true,
      moduleQuickSale: true,
      moduleSmartOrdering: true,
    );

    SocketService.instance.skipConnectionForTest = true;
    await SocketService.instance.connect();
  });

  tearDown(() async {
    SettingsService.setMockSqliteDb(null);
    SettingsService.instance.client = http.Client();
    FloorTableService.instance.client = http.Client();
    ProductService.instance.client = http.Client();
    CategoryService.instance.client = http.Client();
    OrderService.instance.client = http.Client();
    CouponService.instance.client = http.Client();
    PrinterService.instance.client = http.Client();
    BusinessModuleService.instance.resetToDefault();
    await FloorPlanState.instance.resetForTests();
  });

  group('QR Order Type Sync & Local Persistence', () {
    test('defaults to Dynamic QR (0) and syncs Static (1) / Dynamic (0) into SQLite & SharedPreferences', () async {
      ffi.sqfliteFfiInit();
      final db = await ffi.databaseFactoryFfi.openDatabase(ffi.inMemoryDatabasePath);
      await db.execute('''
        CREATE TABLE IF NOT EXISTS app_settings (
          key TEXT PRIMARY KEY,
          value TEXT NOT NULL
        )
      ''');
      SettingsService.setMockSqliteDb(db);

      try {
        expect(await SettingsService.instance.getQrOrderType(), equals(0));

        int serverOrderType = 1;
        SettingsService.instance.client = MockClient((request) async {
          if (request.url.path == AppConstants.syncSettingsEndpoint) {
            expect(request.url.queryParameters['business_id'], equals('988'));
            return http.Response(
              jsonEncode({
                'success': true,
                'business_id': '988',
                'tax_percentage': 5.0,
                'order_type': serverOrderType,
                'qr_order_type': serverOrderType,
                'settings': {
                  'tax_percentage': '5.0',
                  'qr_order_type': serverOrderType.toString(),
                },
                'floors': [],
                'tables': [],
                'payment_methods': [],
              }),
              200,
            );
          }
          return http.Response('{"success": true}', 200);
        });

        final syncRes1 = await SettingsService.instance.syncSettings();
        expect(syncRes1['success'], isTrue);
        expect(syncRes1['order_type'], equals(1));
        expect(await SettingsService.instance.getQrOrderType(), equals(1));

        // Verify SQLite & SharedPreferences both persisted 1
        final rows1 = await db.query('app_settings', where: 'key = ?', whereArgs: ['synced_qr_order_type']);
        expect(rows1.first['value'], equals('1'));
        final prefs = await SharedPreferences.getInstance();
        expect(prefs.getInt(SettingsService.prefSyncedQrOrderTypeKey), equals(1));

        // Switch backend config back to Dynamic QR (0) and re-sync
        serverOrderType = 0;
        final syncRes0 = await SettingsService.instance.syncSettings();
        expect(syncRes0['success'], isTrue);
        expect(syncRes0['order_type'], equals(0));
        expect(await SettingsService.instance.getQrOrderType(), equals(0));
      } finally {
        SettingsService.setMockSqliteDb(null);
        await db.close();
      }
    });
  });

  group('POS UI Visibility Based on Synced QR Order Type', () {
    Future<void> setupFloorPlan() async {
      final mockRepo = _MockFloorRepo();
      await FloorPlanState.instance.resetForTests();
      FloorPlanState.instance.repository = mockRepo;
      FloorPlanState.instance.resolveBusinessId = () async => '988';
      await FloorPlanState.instance.ensureLoaded();
    }

    testWidgets('Floor & Table Management hides QR icon & blocks QR popup when Dynamic QR (0) and shows/opens when Static QR (1)', (tester) async {
      await setupFloorPlan();

      final mockClient = MockClient((request) async {
        if (request.url.path.contains('/qr')) {
          return http.Response(
            jsonEncode({
              'success': true,
              'qr_url': 'https://iq-smart-ordering.vercel.app/?tableId=13&business_id=988',
            }),
            200,
          );
        }
        return http.Response('{"success": true, "settings": {}}', 200);
      });
      SettingsService.instance.client = mockClient;
      FloorTableService.instance.client = mockClient;

      tester.view.devicePixelRatio = 1.0;
      tester.view.physicalSize = const Size(1900, 1600);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      // 1. Dynamic QR (0): QR icon hidden, tapping table does NOT open QR popup
      final prefs = await SharedPreferences.getInstance();
      await prefs.setInt(SettingsService.prefSyncedQrOrderTypeKey, 0);
      await prefs.setInt(SettingsService.prefQrOrderTypeKey, 0);

      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: SettingsScreen(initialCategory: SettingsCategory.floorTableManagement),
          ),
        ),
      );
      await _settleUi(tester);

      expect(find.text('Table 4'), findsWidgets);
      expect(find.byIcon(Icons.qr_code_2_rounded), findsNothing);
      await tester.tap(find.text('Table 4').first);
      await _settleUi(tester);
      expect(find.textContaining('Smart Ordering QR'), findsNothing);

      // 2. Static QR (1): QR icon displayed, clicking QR icon opens QR popup
      await prefs.setInt(SettingsService.prefSyncedQrOrderTypeKey, 1);
      await prefs.setInt(SettingsService.prefQrOrderTypeKey, 1);
      SettingsService.instance.syncRevision.value++;
      await _settleUi(tester);

      expect(find.byIcon(Icons.qr_code_2_rounded), findsOneWidget);
      await tester.tap(find.byIcon(Icons.qr_code_2_rounded));
      await _settleUi(tester);
      expect(find.textContaining('Smart Ordering QR'), findsOneWidget);
    });

    testWidgets('Dine-In Table Cart shows print QR icon for Dynamic QR (0) and hides it for Static QR (1)', (tester) async {
      await setupFloorPlan();
      await ProductCatalog.instance.resetForTests();
      final cache = InMemoryProductCache();
      await cache.replaceCatalog(
        businessId: '988',
        categories: [CategoryModel(id: 1, name: 'Mains')],
        products: [ProductModel(id: 1, name: 'Idly', price: 20.0, categoryName: 'Mains')],
        syncedAt: DateTime.now(),
      );
      ProductRepository.instance.cache = cache;
      ProductCatalog.instance.resolveBusinessId = () async => '988';
      await ProductCatalog.instance.ensureLoaded();

      final mockClient = MockClient((request) async {
        final path = request.url.path;
        if (path == '/api/orders') {
          return http.Response(
            jsonEncode({
              'success': true,
              'orders': [
                {
                  'id': 5236,
                  'order_number': 'ORD-5236',
                  'business_id': '988',
                  'order_type': 'DineIn',
                  'order_status': 'KitchenIn',
                  'table_id': 13,
                  'pax': 4,
                  'items': [
                    {'product_id': 1, 'product_name': 'Idly', 'quantity': 2, 'price': 20.0},
                  ],
                  'kitchen_sent_items': [],
                  'void_items': [],
                },
              ],
            }),
            200,
          );
        }
        return http.Response('{"success": true}', 200);
      });
      ProductService.instance.client = mockClient;
      CategoryService.instance.client = mockClient;
      SettingsService.instance.client = mockClient;
      FloorTableService.instance.client = mockClient;
      OrderService.instance.client = mockClient;
      CouponService.instance.client = mockClient;
      PrinterService.instance.client = mockClient;

      tester.view.devicePixelRatio = 1.0;
      tester.view.physicalSize = const Size(1600, 960);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      // 1. Dynamic QR (0) -> Print QR icon visible in Cart
      final prefs = await SharedPreferences.getInstance();
      await prefs.setInt(SettingsService.prefSyncedQrOrderTypeKey, 0);
      await prefs.setInt(SettingsService.prefQrOrderTypeKey, 0);

      await tester.pumpWidget(const MaterialApp(home: Scaffold(body: DineInScreen())));
      await _settleUi(tester);

      await tester.tap(find.text('Table 4'));
      await _settleUi(tester);

      expect(find.byTooltip('Print Smart Ordering QR Code'), findsOneWidget);

      // 2. Static QR (1) + syncRevision -> Print QR icon hidden in Cart
      await prefs.setInt(SettingsService.prefSyncedQrOrderTypeKey, 1);
      await prefs.setInt(SettingsService.prefQrOrderTypeKey, 1);
      SettingsService.instance.syncRevision.value++;
      await _settleUi(tester);

      expect(find.byTooltip('Print Smart Ordering QR Code'), findsNothing);
    });
  });
}
