import 'dart:convert';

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
import 'package:flutter_frontend/models/product_model.dart';
import 'package:flutter_frontend/models/terminal_model.dart';
import 'package:flutter_frontend/models/user_model.dart';
import 'package:flutter_frontend/screens/dine_in_screen.dart';
import 'package:flutter_frontend/screens/quick_sale_screen.dart';
import 'package:flutter_frontend/services/barcode_scanner_service.dart';
import 'package:flutter_frontend/services/cash_float_service.dart';
import 'package:flutter_frontend/services/category_service.dart';
import 'package:flutter_frontend/services/floor_table_service.dart';
import 'package:flutter_frontend/services/kitchen_auto_print.dart';
import 'package:flutter_frontend/services/notification_center.dart';
import 'package:flutter_frontend/services/order_service.dart';
import 'package:flutter_frontend/services/product_service.dart';
import 'package:flutter_frontend/services/receipt_auto_print.dart';
import 'package:flutter_frontend/services/settings_service.dart';
import 'package:flutter_frontend/services/socket_service.dart';
import 'package:flutter_frontend/services/terminal_service.dart';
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

const _terminal = TerminalModel(
  id: 1,
  businessId: '100',
  terminalName: 'Main Terminal',
  terminalCode: 'POS-01',
  terminalType: 'Primary',
  status: 'Active',
  printReceipt: true,
);

http.Response _json(Map<String, dynamic> body, {int statusCode = 200}) =>
    http.Response(
      jsonEncode(body),
      statusCode,
      headers: {'content-type': 'application/json; charset=utf-8'},
    );

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 30; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

Future<void> _setupPosState({
  required MockClient client,
}) async {
  OrderSqlite.instance.skipDbOpenForTest = true;
  SettingsService.setMockSqliteDb(null);
  OrderService.instance.client = client;
  ProductService.instance.client = client;
  CategoryService.instance.client = client;
  SettingsService.instance.client = client;
  FloorTableService.instance.client = client;
  CashFloatService.instance.client = client;
  TerminalService.instance.client = client;

  SharedPreferences.setMockInitialValues({
    AppConstants.prefToken: 'test-token',
    AppConstants.prefUser: _user.toJsonString(),
    AppConstants.prefTerminal: _terminal.toJsonString(),
    SettingsService.prefGridColumnsKey: 4,
    SettingsService.prefTaxKey: 5.0,
    SettingsService.prefShowProductImagesKey: true,
    SettingsService.prefDineInTableViewKey: SettingsService.kDineInViewGrid,
  });

  await TerminalService.instance.loadStoredTerminal();
  CashFloatService.instance.currentShift.value = null;
  CashFloatService.instance.isOpen.value = true;

  final productCache = InMemoryProductCache();
  ProductRepository.instance.cache = productCache;
  ProductCatalog.instance.resolveBusinessId = () async => '100';
  await ProductCatalog.instance.resetForTests();
  await productCache.replaceCatalog(
    businessId: '100',
    categories: [CategoryModel(id: 1, name: 'Mains')],
    products: [
      ProductModel(
        id: 1,
        name: 'Paneer Tikka',
        price: 100.0,
        categoryId: 1,
        categoryName: 'Mains',
      ),
    ],
    syncedAt: DateTime.now(),
  );
  await ProductCatalog.instance.ensureLoaded();

  final floorState = FloorPlanState.instance;
  FloorTableRepository.instance.cache = InMemoryFloorTableCache();
  floorState.repository = FloorTableRepository.instance;
  floorState.resolveBusinessId = () async => '100';
  await floorState.resetForTests();
  await floorState.ensureLoaded();
}

http.Client _mockPosClient(List<String> requestPaths) {
  return MockClient((request) async {
    requestPaths.add(request.url.path);
    final path = request.url.path;

    if (path.endsWith('/api/products/sync-status')) {
      return _json({
        'success': true,
        'terminal_id': 1,
        'sync_required': false,
        'pending_count': 0,
        'pending_product_ids': const [],
        'register_open': true,
      });
    }
    if (path.startsWith('/api/floors')) {
      return _json({
        'success': true,
        'floors': [
          {'id': 1, 'name': 'Main Hall', 'table_count': 1},
        ],
      });
    }
    if (path.startsWith('/api/tables')) {
      return _json({
        'success': true,
        'tables': [
          {
            'id': 1,
            'floor_id': 1,
            'floor_name': 'Main Hall',
            'table_name': 'T1',
            'status': 'Available',
          },
        ],
      });
    }
    if (path.startsWith('/api/settings')) {
      return _json({
        'success': true,
        'settings': {
          'tax_percentage': '5.0',
          'product_grid_columns': 4,
          'show_product_images': true,
        },
      });
    }
    return _json({'success': true});
  });
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  tearDown(() async {
    await KitchenAutoPrint.instance.stop();
    ReceiptAutoPrint.instance.stop();
    await NotificationCenter.instance.stop();
    await BarcodeScannerService.instance.stop();
    await SocketService.instance.disconnect();
    OrderService.instance.client = http.Client();
    ProductService.instance.client = http.Client();
    CategoryService.instance.client = http.Client();
    SettingsService.instance.client = http.Client();
    FloorTableService.instance.client = http.Client();
    CashFloatService.instance.client = http.Client();
    TerminalService.instance.client = http.Client();
    await TerminalService.instance.clearTerminal();
    CashFloatService.instance.currentShift.value = null;
    CashFloatService.instance.isOpen.value = false;
  });

  testWidgets(
      'Adding products to QuickSale cart does NOT call GET /api/products/sync-status, while Place Order still checks it',
      (tester) async {
    final requestPaths = <String>[];
    await _setupPosState(
      client: _mockPosClient(requestPaths) as MockClient,
    );

    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(1500, 950);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      const MaterialApp(home: Scaffold(body: QuickSaleScreen())),
    );
    await _settle(tester);

    requestPaths.clear();

    // Tap product twice to add to cart and increment quantity
    await tester.tap(find.text('Paneer Tikka').first);
    await _settle(tester);
    await tester.tap(find.text('Paneer Tikka').first);
    await _settle(tester);

    // Product was added to cart (2 * ₹100 + 5% tax = ₹210.00)
    expect(find.text('₹210.00'), findsOneWidget);
    expect(find.text('Place Order'), findsOneWidget);

    // Must NOT call GET /api/products/sync-status when adding products to cart
    expect(
      requestPaths.where((p) => p.endsWith('/api/products/sync-status')),
      isEmpty,
    );

    // Place Order continues to check sync-status as expected
    await tester.tap(find.text('Place Order'));
    await _settle(tester);
    expect(
      requestPaths.where((p) => p.endsWith('/api/products/sync-status')),
      isNotEmpty,
    );
  });

  testWidgets(
      'Adding products to DineIn table cart does NOT call GET /api/products/sync-status, while Kitchen In still checks it',
      (tester) async {
    final requestPaths = <String>[];
    await _setupPosState(
      client: _mockPosClient(requestPaths) as MockClient,
    );

    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(1500, 950);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      const MaterialApp(home: Scaffold(body: DineInScreen())),
    );
    await _settle(tester);

    await tester.tap(find.text('T1'));
    await _settle(tester);
    await tester.tap(find.text('Proceed'));
    await _settle(tester);

    requestPaths.clear();

    // Add Paneer Tikka to the table cart
    await tester.tap(find.text('Paneer Tikka').first);
    await _settle(tester);

    expect(find.text('₹105.00'), findsOneWidget);
    expect(find.text('Kitchen In'), findsOneWidget);

    // Must NOT call GET /api/products/sync-status when adding products to table cart
    expect(
      requestPaths.where((p) => p.endsWith('/api/products/sync-status')),
      isEmpty,
    );

    // Kitchen In continues to check sync-status as expected
    await tester.tap(find.text('Kitchen In'));
    await _settle(tester);
    expect(
      requestPaths.where((p) => p.endsWith('/api/products/sync-status')),
      isNotEmpty,
    );
  });
}
