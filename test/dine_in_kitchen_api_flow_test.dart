import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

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
import 'package:flutter_frontend/services/app_mode_controller.dart';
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
import 'package:flutter_frontend/utils/api_error_helper.dart';

const _testUser = UserModel(
  id: 1,
  businessId: '100',
  companyName: 'Test Restaurant',
  username: 'Admin',
  email: 'admin@test.com',
  phone: '1234567890',
  industry: 'Restaurant',
  role: 'Admin',
);

const _testTerminal = TerminalModel(
  id: 1,
  businessId: '100',
  terminalName: 'POS 1',
  terminalCode: 'POS-1',
  terminalType: 'Primary',
  status: 'Active',
);

class _MockFloorTableRepository extends FloorTableRepository {
  _MockFloorTableRepository() : super.forTesting();

  List<FloorModel> mockFloors = [
    FloorModel(id: 1, name: 'Main Hall', tableCount: 2),
  ];

  List<TableModel> mockTables = [
    TableModel(
      id: 1,
      floorId: 1,
      tableName: 'Table 1',
      status: 'Reserved',
      pax: 4,
      hasActiveOrder: true,
      activeOrderId: 101,
      activeOrderNumber: 'ORD-101',
      businessId: '100',
    ),
    TableModel(
      id: 2,
      floorId: 1,
      tableName: 'Table 2',
      status: 'Reserved',
      pax: 4,
      hasActiveOrder: true,
      activeOrderId: 102,
      activeOrderNumber: 'ORD-102',
      businessId: '100',
    ),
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

Map<String, dynamic> _buildOrderPayload({
  required int id,
  required String orderNumber,
  required int tableId,
  String businessId = '100',
  List<Map<String, dynamic>> items = const [],
  List<Map<String, dynamic>> kitchenSentItems = const [],
  List<Map<String, dynamic>> voidItems = const [],
  String discountType = 'none',
  double discountValue = 0.0,
  String? appliedCouponCode,
  int? appliedCouponId,
}) {
  return {
    'id': id,
    'order_number': orderNumber,
    'business_id': businessId,
    'order_type': 'DineIn',
    'order_status': 'KitchenIn',
    'table_id': tableId,
    'pax': 2,
    'items': items,
    'kitchen_sent_items': kitchenSentItems,
    'void_items': voidItems,
    'discount_type': discountType,
    'discount_value': discountValue,
    'applied_coupon_id': appliedCouponId,
    'applied_coupon_code': appliedCouponCode,
  };
}

Future<void> _settleUi(WidgetTester tester) async {
  for (var i = 0; i < 16; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late _MockFloorTableRepository mockFloorRepo;
  late Future<http.Response> Function(http.Request request) ordersHandler;

  http.Client createMockClient() {
    return MockClient((request) async {
      final path = request.url.path;

      if (path == '/api/orders') {
        return ordersHandler(request);
      }

      if (path.startsWith('/api/categories')) {
        return http.Response(
          jsonEncode({
            'success': true,
            'categories': [
              {'id': 1, 'name': 'Starters', 'status': 'Active'},
              {'id': 2, 'name': 'Mains', 'status': 'Active'},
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
              {
                'id': 2,
                'name': 'Margherita Pizza',
                'price': 14.0,
                'status': 'Active',
                'stock_status': 'InStock',
                'category_id': 2,
                'category_name': 'Mains',
                'product_type': 'normal',
              },
              {
                'id': 3,
                'name': 'Classic Burger',
                'price': 12.0,
                'status': 'Active',
                'stock_status': 'InStock',
                'category_id': 2,
                'category_name': 'Mains',
                'product_type': 'normal',
              },
            ],
            'pagination': {'total': 3, 'page': 1, 'limit': 100, 'totalPages': 1},
          }),
          200,
        );
      }

      if (path.startsWith('/api/settings')) {
        return http.Response(
          jsonEncode({
            'success': true,
            'settings': {'tax_percentage': '5.0'},
          }),
          200,
        );
      }

      if (path.startsWith('/api/coupons')) {
        return http.Response(jsonEncode({'success': true, 'coupons': []}), 200);
      }

      if (path.startsWith('/api/printers') ||
          path.startsWith('/api/receipt-routing') ||
          path.startsWith('/api/printer-groups')) {
        return http.Response(
          jsonEncode({
            'success': true,
            'printers': [],
            'groups': [],
            'rules': [],
          }),
          200,
        );
      }

      if (path.startsWith('/api/tables')) {
        return http.Response(
          jsonEncode({
            'success': true,
            'tables': mockFloorRepo.mockTables.map((t) => t.toJson()).toList(),
          }),
          200,
        );
      }

      return http.Response(jsonEncode({'success': true}), 200);
    });
  }

  setUp(() async {
    SettingsService.setMockSqliteDb(null);
    OrderSqlite.instance.skipDbOpenForTest = true;
    await OrderSqlite.instance.clear();

    SharedPreferences.setMockInitialValues({
      AppConstants.prefToken: 'test-token',
      AppConstants.prefTerminal: _testTerminal.toJsonString(),
      AppConstants.prefUser: _testUser.toJsonString(),
      SettingsService.prefGridColumnsKey: 4,
      SettingsService.prefTaxKey: 5.0,
      SettingsService.prefShowProductImagesKey: false,
    });
    await TerminalService.instance.loadStoredTerminal();
    await AppModeController.instance.init();
    await AppModeController.instance.setOnlineMode();

    ordersHandler = (request) async => http.Response(
      jsonEncode({'success': true, 'orders': []}),
      200,
    );

    final client = createMockClient();
    ProductService.instance.client = client;
    CategoryService.instance.client = client;
    SettingsService.instance.client = client;
    FloorTableService.instance.client = client;
    OrderService.instance.client = client;
    CouponService.instance.client = client;
    PrinterService.instance.client = client;

    BusinessModuleService.instance.configNotifier.value =
        BusinessModuleService.instance.currentConfig.copyWith(businessId: '100');

    SocketService.instance.skipConnectionForTest = true;
    await SocketService.instance.connect();

    await ProductCatalog.instance.resetForTests();
    final productCache = InMemoryProductCache();
    await productCache.replaceCatalog(
      businessId: '100',
      categories: [
        CategoryModel(id: 1, name: 'Starters'),
        CategoryModel(id: 2, name: 'Mains'),
      ],
      products: [
        ProductModel(
          id: 1,
          name: 'Paneer Tikka',
          price: 10.0,
          categoryName: 'Starters',
        ),
        ProductModel(
          id: 2,
          name: 'Margherita Pizza',
          price: 14.0,
          categoryName: 'Mains',
        ),
        ProductModel(
          id: 3,
          name: 'Classic Burger',
          price: 12.0,
          categoryName: 'Mains',
        ),
      ],
      syncedAt: DateTime.now(),
    );
    ProductRepository.instance.cache = productCache;
    ProductCatalog.instance.resolveBusinessId = () async => '100';
    await ProductCatalog.instance.ensureLoaded();

    mockFloorRepo = _MockFloorTableRepository();
    await FloorPlanState.instance.resetForTests();
    FloorPlanState.instance.repository = mockFloorRepo;
    FloorPlanState.instance.resolveBusinessId = () async => '100';
    await FloorPlanState.instance.ensureLoaded();
  });

  tearDown(() async {
    await AppModeController.instance.setOnlineMode();
    OrderSqlite.directoryOverride = null;
    OrderSqlite.instance.skipDbOpenForTest = false;
    await SocketService.instance.disconnect();
    SocketService.instance.skipConnectionForTest = false;
    final defaultClient = http.Client();
    ProductService.instance.client = defaultClient;
    CategoryService.instance.client = defaultClient;
    SettingsService.instance.client = defaultClient;
    FloorTableService.instance.client = defaultClient;
    OrderService.instance.client = defaultClient;
    CouponService.instance.client = defaultClient;
    PrinterService.instance.client = defaultClient;
  });

  group('OrderService.getActiveOrderForTable & OrderSqlite', () {
    test('fetches from backend API instead of stale SQLite when online and refreshes cache', () async {
      // Seed stale SQLite data for table 1
      await OrderSqlite.instance.saveOrderFromMap({
        'id': 101,
        'order_number': 'ORD-101',
        'business_id': '100',
        'order_type': 'DineIn',
        'order_status': 'KitchenIn',
        'table_id': 1,
        'items': [
          {'product_id': 1, 'product_name': 'Stale SQLite Dish', 'quantity': 1, 'price': 9.0},
        ],
      });

      int apiCalls = 0;
      ordersHandler = (request) async {
        apiCalls++;
        expect(request.url.queryParameters['table_id'], '1');
        expect(request.url.queryParameters['status'], 'KitchenIn');
        expect(request.url.queryParameters['order_type'], 'DineIn');
        expect(request.url.queryParameters['business_id'], '100');
        return http.Response(
          jsonEncode({
            'success': true,
            'orders': [
              _buildOrderPayload(
                id: 101,
                orderNumber: 'ORD-101',
                tableId: 1,
                items: [
                  {'product_id': 2, 'product_name': 'Fresh API Pizza', 'quantity': 2, 'price': 14.0},
                ],
                voidItems: [
                  {'product_id': 1, 'product_name': 'Paneer Tikka', 'price': 10.0, 'quantity': 1},
                ],
                kitchenSentItems: [
                  {'product_id': 2, 'product_name': 'Fresh API Pizza', 'price': 14.0, 'quantity': 2},
                ],
              ),
            ],
          }),
          200,
        );
      };

      final result = await OrderService.instance.getActiveOrderForTable(1, businessId: '100');
      expect(apiCalls, 1);
      expect(result, isNotNull);
      expect((result!['items'] as List).first['product_name'], 'Fresh API Pizza');
      expect((result['void_items'] as List).length, 1);

      // Verify local SQLite cache was updated with fresh API order
      final cached = await OrderSqlite.instance.getActiveOrderForTable(1, businessId: '100');
      expect(cached, isNotNull);
      expect((cached!['items'] as List).first['product_name'], 'Fresh API Pizza');
    });

    test('does not fall back to SQLite when API succeeds with empty orders and clears stale SQLite rows', () async {
      await OrderSqlite.instance.saveOrderFromMap({
        'id': 101,
        'order_number': 'ORD-101',
        'business_id': '100',
        'order_type': 'DineIn',
        'order_status': 'KitchenIn',
        'table_id': 1,
        'items': [
          {'product_id': 1, 'product_name': 'Old Voided Dish', 'quantity': 1, 'price': 10.0},
        ],
      });

      ordersHandler = (request) async => http.Response(
        jsonEncode({'success': true, 'orders': []}),
        200,
      );

      final result = await OrderService.instance.getActiveOrderForTable(1, businessId: '100');
      expect(result, isNull);

      final cachedAfter = await OrderSqlite.instance.getActiveOrderForTable(1, businessId: '100');
      expect(cachedAfter, isNull);
    });

    test('rejects mismatched table_id from API response', () async {
      ordersHandler = (request) async => http.Response(
        jsonEncode({
          'success': true,
          'orders': [
            _buildOrderPayload(
              id: 999,
              orderNumber: 'ORD-999',
              tableId: 2,
              items: [
                {'product_id': 2, 'product_name': 'Wrong Table Dish', 'quantity': 1, 'price': 14.0},
              ],
            ),
          ],
        }),
        200,
      );

      final result = await OrderService.instance.getActiveOrderForTable(1, businessId: '100');
      expect(result, isNull);
    });

    test('reads SQLite only in explicit Offline Mode and never falls back in Online Mode', () async {
      await OrderSqlite.instance.saveOrderFromMap({
        'id': 10,
        'order_number': 'ORD-10',
        'business_id': '100',
        'order_type': 'DineIn',
        'order_status': 'KitchenIn',
        'table_id': 1,
        'items': [
          {'product_id': 1, 'product_name': 'Older Dish', 'quantity': 1, 'price': 10.0},
        ],
      });
      await OrderSqlite.instance.saveOrderFromMap({
        'id': 11,
        'order_number': 'ORD-11',
        'business_id': '100',
        'order_type': 'DineIn',
        'order_status': 'KitchenIn',
        'table_id': 1,
        'items': [
          {'product_id': 2, 'product_name': 'Newest Offline Dish', 'quantity': 2, 'price': 14.0},
        ],
      });
      await OrderSqlite.instance.saveOrderFromMap({
        'id': 99,
        'order_number': 'ORD-99',
        'business_id': '200',
        'order_type': 'DineIn',
        'order_status': 'KitchenIn',
        'table_id': 1,
        'items': [
          {'product_id': 3, 'product_name': 'Other Business Dish', 'quantity': 1, 'price': 12.0},
        ],
      });

      ordersHandler = (request) async {
        throw const SocketException('No internet');
      };

      // Online Mode + Internet Unavailable: never fall back to SQLite.
      final onlineResult = await OrderService.instance.getActiveOrderForTableResult(
        1,
        businessId: '100',
      );
      expect(onlineResult['success'], isFalse);
      expect(onlineResult['offline'], isTrue);
      expect(onlineResult['message'], ApiErrorHelper.internetUnavailableMessage);
      expect(
        await OrderService.instance.getActiveOrderForTable(1, businessId: '100'),
        isNull,
      );

      // Explicit Offline Mode: read local SQLite without HTTP and respect businessId & newest id DESC.
      await AppModeController.instance.setOfflineMode();
      final biz100 = await OrderService.instance.getActiveOrderForTable(1, businessId: '100');
      expect(biz100, isNotNull);
      expect(biz100!['id'], 11);
      expect((biz100['items'] as List).first['product_name'], 'Newest Offline Dish');

      final biz200 = await OrderService.instance.getActiveOrderForTable(1, businessId: '200');
      expect(biz200, isNotNull);
      expect(biz200!['id'], 99);
    });

    test('FloorPlanState clears cached SQLite order when order is completed or cancelled via live event', () async {
      await OrderSqlite.instance.saveOrderFromMap({
        'id': 101,
        'order_number': 'ORD-101',
        'business_id': '100',
        'order_type': 'DineIn',
        'order_status': 'KitchenIn',
        'table_id': 1,
        'items': [
          {'product_id': 1, 'product_name': 'Paneer Tikka', 'quantity': 1, 'price': 10.0},
        ],
      });

      await FloorPlanState.instance.handleLiveOrderEvent(
        OrderEvent(
          orderId: 101,
          orderNumber: 'ORD-101',
          terminalId: 2,
          terminalName: 'POS 2',
          terminalType: 'Primary',
          orderType: 'DineIn',
          orderStatus: 'Completed',
          tableId: 1,
          tableName: 'Table 1',
          customerName: null,
          username: 'Waiter',
          itemCount: 1,
          grandTotal: 10.5,
          receivedAt: DateTime.now(),
        ),
      );

      final cached = await OrderSqlite.instance.getActiveOrderForTable(1, businessId: '100');
      expect(cached, isNull);
    });

    test('OrderSqlite persists, scopes by business_id, updates kitchen state, and clears active rows in real SQLite', () async {
      final tempDir = await Directory.systemTemp.createTemp('pos_sqlite_test_');
      try {
        await OrderSqlite.instance.close();
        OrderSqlite.directoryOverride = tempDir.path;
        OrderSqlite.instance.skipDbOpenForTest = false;
        await OrderSqlite.instance.clear();

        await OrderSqlite.instance.saveOrderFromMap({
          'id': 201,
          'order_number': 'ORD-201',
          'business_id': '100',
          'order_type': 'DineIn',
          'order_status': 'KitchenIn',
          'table_id': 3,
          'items': [
            {'product_id': 1, 'product_name': 'Paneer Tikka', 'quantity': 2, 'price': 10.0},
          ],
        });
        await OrderSqlite.instance.saveOrderFromMap({
          'id': 202,
          'order_number': 'ORD-202',
          'business_id': '200',
          'order_type': 'DineIn',
          'order_status': 'KitchenIn',
          'table_id': 3,
          'items': [
            {'product_id': 2, 'product_name': 'Other Biz Pizza', 'quantity': 1, 'price': 14.0},
          ],
        });

        await OrderSqlite.instance.updateOrderKitchenState(
          201,
          kitchenSentItems: [
            {'product_id': 1, 'product_name': 'Paneer Tikka', 'quantity': 2, 'price': 10.0},
          ],
          voidItems: [
            {'product_id': 3, 'product_name': 'Classic Burger', 'price': 12.0, 'quantity': 1},
          ],
        );

        // Query SQLite DB directly while persistent is active
        expect(OrderSqlite.instance.isPersistent, isTrue);

        final loaded100 = await OrderSqlite.instance.getActiveOrderForTable(3, businessId: '100');
        expect(loaded100, isNotNull);
        expect(loaded100!['id'], 201);
        expect((loaded100['kitchen_sent_items'] as List).length, 1);
        expect((loaded100['void_items'] as List).length, 1);

        final loaded200 = await OrderSqlite.instance.getActiveOrderForTable(3, businessId: '200');
        expect(loaded200, isNotNull);
        expect(loaded200!['id'], 202);

        await OrderSqlite.instance.clearActiveOrdersForTable(3, businessId: '100');
        expect(await OrderSqlite.instance.getActiveOrderForTable(3, businessId: '100'), isNull);
        expect(await OrderSqlite.instance.getActiveOrderForTable(3, businessId: '200'), isNotNull);

        await OrderSqlite.instance.clear();
      } finally {
        await OrderSqlite.instance.close();
        OrderSqlite.directoryOverride = null;
        OrderSqlite.instance.skipDbOpenForTest = true;
        if (await tempDir.exists()) {
          await tempDir.delete(recursive: true);
        }
      }
    });
  });

  group('DineInScreen API-first cart behavior', () {
    Future<void> pumpDineIn(WidgetTester tester) async {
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
      await _settleUi(tester);
    }

    testWidgets(
      'opening a KitchenIn table fetches latest API order every time without duplicating products, and updates when another terminal edits',
      (tester) async {
        int table1FetchCount = 0;
        ordersHandler = (request) async {
          if (request.url.queryParameters['table_id'] == '1') {
            table1FetchCount++;
            if (table1FetchCount == 1) {
              return http.Response(
                jsonEncode({
                  'success': true,
                  'orders': [
                    _buildOrderPayload(
                      id: 101,
                      orderNumber: 'ORD-101',
                      tableId: 1,
                      items: [
                        {'product_id': 1, 'product_name': 'Paneer Tikka', 'quantity': 2, 'price': 10.0},
                      ],
                      kitchenSentItems: [
                        {'product_id': 1, 'product_name': 'Paneer Tikka', 'quantity': 2, 'price': 10.0},
                      ],
                    ),
                  ],
                }),
                200,
              );
            }
            // Second fetch simulates another terminal adding Margherita Pizza + modifying qty
            return http.Response(
              jsonEncode({
                'success': true,
                'orders': [
                  _buildOrderPayload(
                    id: 101,
                    orderNumber: 'ORD-101',
                    tableId: 1,
                    items: [
                      {'product_id': 1, 'product_name': 'Paneer Tikka', 'quantity': 2, 'price': 10.0},
                      {'product_id': 2, 'product_name': 'Margherita Pizza', 'quantity': 1, 'price': 14.0},
                    ],
                    kitchenSentItems: [
                      {'product_id': 1, 'product_name': 'Paneer Tikka', 'quantity': 2, 'price': 10.0},
                      {'product_id': 2, 'product_name': 'Margherita Pizza', 'quantity': 1, 'price': 14.0},
                    ],
                  ),
                ],
              }),
              200,
            );
          }
          return http.Response(jsonEncode({'success': true, 'orders': []}), 200);
        };

        await pumpDineIn(tester);

        // Open Table 1 first time
        await tester.tap(find.text('Table 1'));
        await _settleUi(tester);

        expect(table1FetchCount, 1);
        // Cart + product grid both show 'Paneer Tikka' -> once in menu card + once in cart row = 2
        expect(find.text('Paneer Tikka'), findsNWidgets(2));
        expect(find.text('2'), findsAtLeastNWidgets(1));

        // Back to tables (clears temporary cart)
        await tester.tap(find.byIcon(Icons.arrow_back_rounded));
        await _settleUi(tester);

        // Reopen Table 1 -> fetches API again, shows updated items, no duplicates
        await tester.tap(find.text('Table 1'));
        await _settleUi(tester);

        expect(table1FetchCount, 2);
        expect(find.text('Paneer Tikka'), findsNWidgets(2));
        expect(find.text('Margherita Pizza'), findsNWidgets(2));
      },
    );

    testWidgets(
      'switching tables clears previous table cart and empty API response shows empty table instead of SQLite data',
      (tester) async {
        // Put stale cached data for Table 2 in SQLite (simulating completed/voided remotely)
        await OrderSqlite.instance.saveOrderFromMap({
          'id': 102,
          'order_number': 'ORD-102',
          'business_id': '100',
          'order_type': 'DineIn',
          'order_status': 'KitchenIn',
          'table_id': 2,
          'items': [
            {'product_id': 3, 'product_name': 'Classic Burger', 'quantity': 3, 'price': 12.0},
          ],
        });

        ordersHandler = (request) async {
          final tid = request.url.queryParameters['table_id'];
          if (tid == '1') {
            return http.Response(
              jsonEncode({
                'success': true,
                'orders': [
                  _buildOrderPayload(
                    id: 101,
                    orderNumber: 'ORD-101',
                    tableId: 1,
                    items: [
                      {'product_id': 1, 'product_name': 'Paneer Tikka', 'quantity': 2, 'price': 10.0},
                    ],
                  ),
                ],
              }),
              200,
            );
          }
          // Table 2 returns empty active order from API
          return http.Response(jsonEncode({'success': true, 'orders': []}), 200);
        };

        await pumpDineIn(tester);

        // Open Table 1
        await tester.tap(find.text('Table 1'));
        await _settleUi(tester);
        expect(find.text('Paneer Tikka'), findsNWidgets(2)); // grid + cart

        // Back to table grid and open Table 2
        await tester.tap(find.byIcon(Icons.arrow_back_rounded));
        await _settleUi(tester);
        await tester.tap(find.text('Table 2'));
        await _settleUi(tester);

        // Table 2 cart must NOT contain Table 1's Paneer Tikka (only 1 widget in product grid!)
        // and must NOT resurrect Table 2's old SQLite Classic Burger (only 1 widget in product grid!)
        expect(find.text('Paneer Tikka'), findsOneWidget);
        expect(find.text('Classic Burger'), findsOneWidget);
        expect(find.text('Cart is empty'), findsOneWidget);
      },
    );

    testWidgets(
      'rapid table taps ignore stale Table 1 response and display Table 2 order',
      (tester) async {
        final table1Completer = Completer<http.Response>();
        ordersHandler = (request) async {
          final tid = request.url.queryParameters['table_id'];
          if (tid == '1') {
            return table1Completer.future;
          }
          return http.Response(
            jsonEncode({
              'success': true,
              'orders': [
                _buildOrderPayload(
                  id: 102,
                  orderNumber: 'ORD-102',
                  tableId: 2,
                  items: [
                    {'product_id': 2, 'product_name': 'Margherita Pizza', 'quantity': 1, 'price': 14.0},
                  ],
                ),
              ],
            }),
            200,
          );
        };

        await pumpDineIn(tester);

        // Tap Table 1 (inflight), then immediately tap Table 2
        await tester.tap(find.text('Table 1'));
        await tester.pump();
        await tester.tap(find.text('Table 2'));
        await _settleUi(tester);

        // Complete Table 1's delayed API response after Table 2 already opened
        table1Completer.complete(
          http.Response(
            jsonEncode({
              'success': true,
              'orders': [
                _buildOrderPayload(
                  id: 101,
                  orderNumber: 'ORD-101',
                  tableId: 1,
                  items: [
                    {'product_id': 1, 'product_name': 'Paneer Tikka', 'quantity': 4, 'price': 10.0},
                  ],
                ),
              ],
            }),
            200,
          ),
        );
        await _settleUi(tester);

        // Table 2 remains open with Margherita Pizza; Table 1's Paneer Tikka never leaks in
        expect(find.text('Table 2'), findsOneWidget);
        expect(find.text('Margherita Pizza'), findsNWidgets(2));
        expect(find.text('Paneer Tikka'), findsOneWidget);
      },
    );

    testWidgets(
      'Socket.IO update refreshes open cart when clean, and preserves unsaved local edits',
      (tester) async {
        int serverVersion = 1;
        ordersHandler = (request) async {
          final items = serverVersion == 1
              ? [
                  {'product_id': 1, 'product_name': 'Paneer Tikka', 'quantity': 1, 'price': 10.0},
                ]
              : [
                  {'product_id': 1, 'product_name': 'Paneer Tikka', 'quantity': 1, 'price': 10.0},
                  {'product_id': 2, 'product_name': 'Margherita Pizza', 'quantity': 1, 'price': 14.0},
                ];
          return http.Response(
            jsonEncode({
              'success': true,
              'orders': [
                _buildOrderPayload(
                  id: 101,
                  orderNumber: 'ORD-101',
                  tableId: 1,
                  items: items,
                  kitchenSentItems: items,
                ),
              ],
            }),
            200,
          );
        };

        await pumpDineIn(tester);
        await tester.tap(find.text('Table 1'));
        await _settleUi(tester);
        expect(find.text('Paneer Tikka'), findsNWidgets(2));
        expect(find.text('Margherita Pizza'), findsOneWidget);

        // 1. Clean open cart receives Socket.IO update from Sub-terminal -> reloads API
        serverVersion = 2;
        SocketService.instance.emitOrderChangedForTest(
          OrderEvent(
            orderId: 101,
            orderNumber: 'ORD-101',
            terminalId: 2,
            terminalName: 'Handheld',
            terminalType: 'Sub',
            orderType: 'DineIn',
            orderStatus: 'KitchenIn',
            tableId: 1,
            tableName: 'Table 1',
            customerName: null,
            username: 'Waiter',
            itemCount: 2,
            grandTotal: 25.2,
            receivedAt: DateTime.now(),
          ),
        );
        await _settleUi(tester);
        expect(find.text('Margherita Pizza'), findsNWidgets(2));

        // 2. Cashier makes a local unsaved edit (taps Classic Burger in menu grid)
        await tester.tap(find.text('Classic Burger').first);
        await _settleUi(tester);
        expect(find.text('Classic Burger'), findsNWidgets(2));

        // Server flips back to version 1 + emits Socket.IO event -> must NOT wipe unsaved Classic Burger
        serverVersion = 1;
        SocketService.instance.emitOrderChangedForTest(
          OrderEvent(
            orderId: 101,
            orderNumber: 'ORD-101',
            terminalId: 2,
            terminalName: 'Handheld',
            terminalType: 'Sub',
            orderType: 'DineIn',
            orderStatus: 'KitchenIn',
            tableId: 1,
            tableName: 'Table 1',
            customerName: null,
            username: 'Waiter',
            itemCount: 1,
            grandTotal: 10.5,
            receivedAt: DateTime.now(),
          ),
        );
        await _settleUi(tester);
        expect(find.text('Classic Burger'), findsNWidgets(2));
      },
    );

    testWidgets(
      'explicit offline mode reads SQLite cached order including off-catalogue modifier/combo sub-lines while online mode refuses fallback',
      (tester) async {
        await OrderSqlite.instance.saveOrderFromMap({
          'id': 101,
          'order_number': 'ORD-101',
          'business_id': '100',
          'order_type': 'DineIn',
          'order_status': 'KitchenIn',
          'table_id': 1,
          'items': [
            {
              'product_id': 999,
              'product_name': 'Custom Combo\n> Fries\n> Coke',
              'quantity': 1,
              'price': 15.0,
            },
          ],
          'kitchen_sent_items': [
            {
              'product_id': 999,
              'product_name': 'Custom Combo\n> Fries\n> Coke',
              'quantity': 1,
              'price': 15.0,
            },
          ],
        });

        ordersHandler = (request) async {
          throw const SocketException('No internet');
        };

        // Online Mode + Internet Unavailable: shows connectivity error instead of SQLite fallback.
        await pumpDineIn(tester);
        await tester.tap(find.text('Table 1'));
        await _settleUi(tester);
        expect(find.text('Custom Combo'), findsNothing);
        expect(find.text(ApiErrorHelper.internetUnavailableMessage), findsWidgets);

        // Dismiss popup if open before switching to explicit Offline Mode.
        final okBtn = find.text('OK');
        if (okBtn.evaluate().isNotEmpty) {
          await tester.tap(okBtn.first);
          await _settleUi(tester);
        }

        // Explicit Offline Mode: opens locally stored SQLite order.
        await AppModeController.instance.setOfflineMode();
        await tester.tap(find.text('Table 1'));
        await _settleUi(tester);

        expect(find.text('Custom Combo'), findsOneWidget);
        expect(find.text('> Fries'), findsOneWidget);
        expect(find.text('> Coke'), findsOneWidget);
      },
    );
  });
}
