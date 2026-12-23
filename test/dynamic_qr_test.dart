import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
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
import 'package:flutter_frontend/printing/esc_pos.dart';
import 'package:flutter_frontend/screens/dine_in_screen.dart';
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
import 'package:flutter_frontend/widgets/smart_order_qr_dialog.dart';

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
      pax: 2,
      hasActiveOrder: true,
      activeOrderId: 5236,
      activeOrderNumber: 'ORD-476471',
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
      'smart_ordering_base_url': 'https://iq-smart-order.vercel.app',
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

  tearDown(() {
    SettingsService.instance.client = http.Client();
    BusinessModuleService.instance.resetToDefault();
  });

  group('Dynamic QR Separation & Token Generation Tests', () {
    test('Static buildSmartOrderingUrl remains unchanged while optional token param works', () {
      final staticUrl = SettingsService.buildSmartOrderingUrl(
        baseUrl: 'https://iq-smart-order.vercel.app',
        tableId: 13,
        businessId: '988',
      );
      expect(staticUrl, equals('https://iq-smart-order.vercel.app/?tableId=13&business_id=988'));
      expect(staticUrl.contains('token='), isFalse);

      final dynamicUrl = SettingsService.buildSmartOrderingUrl(
        baseUrl: 'https://iq-smart-order.vercel.app',
        tableId: 13,
        businessId: '988',
        token: 'tok_abc_123',
      );
      expect(
        dynamicUrl,
        equals('https://iq-smart-order.vercel.app/?tableId=13&business_id=988&token=tok_abc_123'),
      );
    });

    test('getTableQR hits static endpoint while createDynamicTableQR generates unique token via dynamic-qr', () async {
      int counter = 0;
      final hitPaths = <String>[];

      SettingsService.instance.client = MockClient((request) async {
        hitPaths.add('${request.method} ${request.url.path}');
        if (request.url.path == '/api/tables/13/qr') {
          return http.Response(
            jsonEncode({
              'success': true,
              'table_id': 13,
              'business_id': '988',
              'qr_url': 'https://iq-smart-order.vercel.app/?tableId=13&business_id=988',
            }),
            200,
          );
        }
        if (request.url.path == '/api/tables/13/dynamic-qr') {
          counter++;
          final token = 'dyn_token_$counter';
          return http.Response(
            jsonEncode({
              'success': true,
              'is_dynamic': true,
              'token': token,
              'table_id': 13,
              'business_id': '988',
              'order_id': 5236,
              'qr_url': 'https://iq-smart-order.vercel.app/?tableId=13&business_id=988&token=$token',
            }),
            201,
          );
        }
        return http.Response('Not found', 404);
      });

      final staticRes = await SettingsService.instance.getTableQR(13, businessId: '988');
      expect(staticRes?['qr_url'], equals('https://iq-smart-order.vercel.app/?tableId=13&business_id=988'));
      expect(staticRes?['token'], isNull);

      final dyn1 = await SettingsService.instance.createDynamicTableQR(
        13,
        businessId: '988',
        orderId: 5236,
      );
      final dyn2 = await SettingsService.instance.createDynamicTableQR(
        13,
        businessId: '988',
        orderId: 5236,
      );

      expect(dyn1?['is_dynamic'], isTrue);
      expect(dyn1?['token'], equals('dyn_token_1'));
      expect(dyn2?['token'], equals('dyn_token_2'));
      expect(dyn1?['qr_url'], contains('token=dyn_token_1'));
      expect(dyn2?['qr_url'], contains('token=dyn_token_2'));
      expect(hitPaths, equals([
        'GET /api/tables/13/qr',
        'POST /api/tables/13/dynamic-qr',
        'POST /api/tables/13/dynamic-qr',
      ]));
    });

    test('getDynamicQrBaseUrl and createDynamicTableQR use https://iq-smart-order.vercel.app when unset or localhost', () async {
      // Explicit localhost setting falls back to static LAN Dynamic QR base URL
      SharedPreferences.setMockInitialValues({
        AppConstants.prefToken: 'tok-test',
        AppConstants.prefUser: _testUser.toJsonString(),
        'smart_ordering_base_url': 'http://localhost',
      });
      expect(
        await SettingsService.instance.getDynamicQrBaseUrl(),
        equals(AppConstants.dynamicQrBaseUrl),
      );

      // Unset storage also resolves to https://iq-smart-order.vercel.app
      SharedPreferences.setMockInitialValues({
        AppConstants.prefToken: 'tok-test',
        AppConstants.prefUser: _testUser.toJsonString(),
      });
      expect(
        await SettingsService.instance.getDynamicQrBaseUrl(),
        equals('https://iq-smart-order.vercel.app'),
      );

      Map<String, dynamic>? capturedBody;
      SettingsService.instance.client = MockClient((request) async {
        if (request.url.path == '/api/tables/13/dynamic-qr') {
          capturedBody = jsonDecode(request.body) as Map<String, dynamic>;
          return http.Response(
            jsonEncode({
              'success': true,
              'is_dynamic': true,
              'token': 'lan_tok_1',
              'qr_url': 'https://iq-smart-order.vercel.app/?tableId=13&business_id=988&token=lan_tok_1',
            }),
            201,
          );
        }
        return http.Response('Not found', 404);
      });

      final dyn = await SettingsService.instance.createDynamicTableQR(
        13,
        businessId: '988',
      );
      expect(capturedBody?['base_url'], equals('https://iq-smart-order.vercel.app'));
      expect(
        dyn?['qr_url'],
        startsWith('https://iq-smart-order.vercel.app/'),
      );

      // Explicit non-local domain in settings is preserved
      SharedPreferences.setMockInitialValues({
        AppConstants.prefToken: 'tok-test',
        AppConstants.prefUser: _testUser.toJsonString(),
        'smart_ordering_base_url': 'https://order.example.com/',
      });
      expect(
        await SettingsService.instance.getDynamicQrBaseUrl(),
        equals('https://order.example.com'),
      );
    });

    testWidgets('SmartOrderQrDialog does NOT fall back to Static QR when requireDynamicToken fails', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SmartOrderQrDialog(
              title: 'Table 4 · Dynamic Ordering QR',
              subtitle: 'Dynamic QR',
              fetchQr: () async => {
                'success': false,
                'message': 'Dynamic QR endpoint unavailable',
              },
              defaultUrl: 'https://iq-smart-order.vercel.app/?tableId=13&business_id=988',
              requireDynamicToken: true,
              placardTitle: 'Table 4',
              placardSubtitle: 'Floor: 1st Floor',
              fileNamePrefix: 'table-13-dynamic-qr',
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Displays error and Retry, does NOT render QR code view for Static fallback
      expect(find.byType(QrCodeView), findsNothing);
      expect(find.text('Dynamic QR endpoint unavailable'), findsOneWidget);
      expect(find.text('Retry'), findsOneWidget);

      // Print button must be disabled
      final printBtn = tester.widget<ElevatedButton>(
        find.ancestor(
          of: find.text('Print QR Playcard'),
          matching: find.byType(ElevatedButton),
        ),
      );
      expect(printBtn.onPressed, isNull);
    });

    testWidgets('POS Dine-In -> Select Table -> Cart -> Print QR generates Dynamic QR (never calls Static QR)', (tester) async {
      final mockRepo = _MockFloorRepo();
      await ProductCatalog.instance.resetForTests();
      final cache = InMemoryProductCache();
      await cache.replaceCatalog(
        businessId: '988',
        categories: [CategoryModel(id: 1, name: 'Mains')],
        products: [
          ProductModel(id: 1, name: 'Idly', price: 20.0, categoryName: 'Mains'),
        ],
        syncedAt: DateTime.now(),
      );
      ProductRepository.instance.cache = cache;
      ProductCatalog.instance.resolveBusinessId = () async => '988';
      await ProductCatalog.instance.ensureLoaded();

      await FloorPlanState.instance.resetForTests();
      FloorPlanState.instance.repository = mockRepo;
      FloorPlanState.instance.resolveBusinessId = () async => '988';
      await FloorPlanState.instance.ensureLoaded();

      int dynamicCallCount = 0;
      bool staticEndpointCalled = false;
      final generatedTokens = <String>[];

      final client = MockClient((request) async {
        final path = request.url.path;
        if (path == '/api/tables/13/qr') {
          staticEndpointCalled = true;
          return http.Response('{"success": true}', 200);
        }
        if (path == '/api/tables/13/dynamic-qr') {
          dynamicCallCount++;
          final tok = 'unique_pos_tok_$dynamicCallCount';
          generatedTokens.add(tok);
          return http.Response(
            jsonEncode({
              'success': true,
              'is_dynamic': true,
              'token': tok,
              'table_id': 13,
              'table_name': 'Table 4',
              'floor_name': '1st Floor',
              'business_id': '988',
              'order_id': 5236,
              'qr_url': 'https://iq-smart-order.vercel.app/?tableId=13&business_id=988&token=$tok',
            }),
            201,
          );
        }
        if (path == '/api/orders') {
          return http.Response(
            jsonEncode({
              'success': true,
              'orders': [
                {
                  'id': 5236,
                  'order_number': 'ORD-476471',
                  'business_id': '988',
                  'order_type': 'DineIn',
                  'order_status': 'KitchenIn',
                  'table_id': 13,
                  'pax': 2,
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
        if (path.startsWith('/api/categories')) {
          return http.Response('{"success": true, "categories": [{"id": 1, "name": "Mains", "status": "Active"}]}', 200);
        }
        if (path.startsWith('/api/products')) {
          return http.Response('{"success": true, "products": [{"id": 1, "name": "Idly", "price": 20.0, "status": "Active", "stock_status": "InStock", "category_id": 1, "product_type": "normal"}], "pagination": {"total": 1, "page": 1, "limit": 100, "totalPages": 1}}', 200);
        }
        if (path.startsWith('/api/printers') || path.startsWith('/api/receipt-routing') || path.startsWith('/api/printer-groups')) {
          return http.Response('{"success": true, "printers": [], "groups": [], "rules": []}', 200);
        }
        if (path.startsWith('/api/coupons')) {
          return http.Response('{"success": true, "coupons": []}', 200);
        }
        if (path.startsWith('/api/tables')) {
          return http.Response(jsonEncode({'success': true, 'tables': mockRepo.tables.map((t) => t.toJson()).toList()}), 200);
        }
        return http.Response('{"success": true}', 200);
      });

      ProductService.instance.client = client;
      CategoryService.instance.client = client;
      SettingsService.instance.client = client;
      FloorTableService.instance.client = client;
      OrderService.instance.client = client;
      CouponService.instance.client = client;
      PrinterService.instance.client = client;

      tester.view.physicalSize = const Size(1600, 960);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      await tester.pumpWidget(const MaterialApp(home: Scaffold(body: DineInScreen())));
      await _settleUi(tester);

      // Select Table 4 -> opens Cart view
      await tester.tap(find.text('Table 4'));
      await _settleUi(tester);

      // Click Print QR icon in Cart header
      final printQrIcon = find.byTooltip('Print Smart Ordering QR Code');
      expect(printQrIcon, findsOneWidget);
      await tester.tap(printQrIcon);
      await _settleUi(tester);

      expect(staticEndpointCalled, isFalse);
      expect(dynamicCallCount, equals(1));
      expect(find.byType(SmartOrderQrDialog), findsOneWidget);
      expect(find.byType(QrCodeView), findsOneWidget);
      final qrWidget1 = tester.widget<QrCodeView>(find.byType(QrCodeView));
      expect(qrWidget1.data, contains('tableId=13'));
      expect(qrWidget1.data, contains('business_id=988'));
      expect(qrWidget1.data, contains('token=unique_pos_tok_1'));

      // Close and tap Print QR again -> generates second unique token
      await tester.tap(find.text('Close'));
      await _settleUi(tester);

      await tester.tap(printQrIcon);
      await _settleUi(tester);

      expect(dynamicCallCount, equals(2));
      expect(staticEndpointCalled, isFalse);
      final qrWidget2 = tester.widget<QrCodeView>(find.byType(QrCodeView));
      expect(qrWidget2.data, contains('token=unique_pos_tok_2'));
      expect(generatedTokens.toSet().length, equals(2));
    });

    test('Existing ESC/POS QR receipt layout encodes Dynamic QR URL without exposing token text', () async {
      const dynUrl = 'https://iq-smart-order.vercel.app/?tableId=13&business_id=988&token=tok_layout_999';
      final buffer = await buildQrPlacardBuffer(
        businessName: 'Test Diner',
        title: 'Table 4',
        subtitle: 'Floor: 1st Floor',
        qrUrl: dynUrl,
        placardType: 'SMART ORDERING TABLE PLACARD',
      );
      final text = latin1.decode(buffer, allowInvalid: true);
      expect(text.contains('TEST DINER'), isTrue);
      expect(text.contains('TABLE 4'), isTrue);
      expect(text.contains('Floor: 1st Floor'), isTrue);
      expect(text.contains('SMART ORDERING TABLE PLACARD'), isTrue);
      expect(text.contains('$dynUrl\n'), isFalse);
    });
  });
}
