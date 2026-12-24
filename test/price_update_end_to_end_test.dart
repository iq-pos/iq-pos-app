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
import 'package:flutter_frontend/models/modifier_model.dart';
import 'package:flutter_frontend/models/product_model.dart';
import 'package:flutter_frontend/models/terminal_model.dart';
import 'package:flutter_frontend/models/user_model.dart';
import 'package:flutter_frontend/screens/dine_in_screen.dart';
import 'package:flutter_frontend/screens/quick_sale_screen.dart';
import 'package:flutter_frontend/services/cash_float_service.dart';
import 'package:flutter_frontend/services/category_service.dart';
import 'package:flutter_frontend/services/floor_table_service.dart';
import 'package:flutter_frontend/services/image_sync_service.dart';
import 'package:flutter_frontend/services/order_service.dart';
import 'package:flutter_frontend/services/printer_service.dart';
import 'package:flutter_frontend/services/product_service.dart';
import 'package:flutter_frontend/services/settings_service.dart';
import 'package:flutter_frontend/services/terminal_service.dart';
import 'package:flutter_frontend/state/floor_plan_state.dart';
import 'package:flutter_frontend/state/product_catalog.dart';
import 'package:flutter_frontend/utils/cart_signature.dart';
import 'package:flutter_frontend/widgets/cart_line_total.dart';
import 'package:flutter_frontend/widgets/custom_numeric_keypad.dart';

const _testUser = UserModel(
  id: 1,
  businessId: '100',
  companyName: 'Test Kitchen',
  username: 'Cashier',
  email: 'cashier@test.com',
  phone: '9999999999',
  industry: 'Restaurant',
  role: 'Admin',
);

const _testTerminal = TerminalModel(
  id: 1,
  businessId: '100',
  terminalName: 'POS-1',
  terminalCode: 'POS-1',
  terminalType: 'Primary',
  status: 'Active',
  printReceipt: false,
);

Future<void> _tapKeypad(WidgetTester tester, String digits) async {
  final keypad = find.byType(CustomNumericKeypad);
  for (final ch in digits.split('')) {
    await tester.tap(find.descendant(of: keypad, matching: find.text(ch)));
    await tester.pump();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  GoogleFonts.config.allowRuntimeFetching = false;

  late List<Map<String, dynamic>> postedOrders;

  setUp(() async {
    postedOrders = [];
    SharedPreferences.setMockInitialValues({
      AppConstants.prefToken: 'test-token',
      AppConstants.prefUser: jsonEncode(_testUser.toJson()),
      AppConstants.prefTerminal: jsonEncode(_testTerminal.toJson()),
      SettingsService.prefGridColumnsKey: 4,
      SettingsService.prefTaxKey: 0.0,
      SettingsService.prefShowProductImagesKey: false,
      SettingsService.prefDineInTableViewKey: SettingsService.kDineInViewGrid,
    });
    SettingsService.setMockSqliteDb(null);
    OrderSqlite.instance.skipDbOpenForTest = true;
    await OrderSqlite.instance.clear();
    PrinterService.instance.resetMigrationCache();
    await TerminalService.instance.loadStoredTerminal();
    CashFloatService.instance.currentShift.value = null;
    CashFloatService.instance.isOpen.value = true;

    final client = MockClient((req) async {
      final path = req.url.path;
      if (path.startsWith('/api/categories')) {
        return http.Response(
          jsonEncode({
            'success': true,
            'categories': [
              {'id': 1, 'name': 'Drinks', 'status': 'Active'},
            ],
          }),
          200,
        );
      }
      if (path.startsWith('/api/products/sync-status')) {
        return http.Response(
          jsonEncode({'success': true, 'sync_required': false}),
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
                'name': 'Masala Tea',
                'category_id': 1,
                'category_name': 'Drinks',
                'price': 100.0,
                'status': 'Active',
                'stock_status': 'InStock',
                'product_type': 'normal',
              },
            ],
            'pagination': {'total': 1, 'page': 1, 'limit': 100, 'totalPages': 1},
          }),
          200,
        );
      }
      if (path.startsWith('/api/floors')) {
        return http.Response(
          jsonEncode({
            'success': true,
            'floors': [
              {'id': 1, 'name': 'Ground Floor', 'table_count': 1},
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
              {
                'id': 10,
                'floor_id': 1,
                'floor_name': 'Ground Floor',
                'table_name': 'Table 1',
                'pax': 4,
                'status': 'Available',
              },
            ],
          }),
          200,
        );
      }
      if (path == '/api/orders' && req.method == 'POST') {
        final body = jsonDecode(req.body) as Map<String, dynamic>;
        postedOrders.add(body);
        return http.Response(
          jsonEncode({
            'success': true,
            'order_id': 901,
            'order_number': 'ORD-901',
            'grand_total': body['grand_total'],
            'subtotal': body['subtotal'],
            'revision_number': postedOrders.length,
          }),
          201,
        );
      }
      if (path == '/api/orders' && req.method == 'GET') {
        if (postedOrders.isEmpty) {
          return http.Response(jsonEncode({'success': true, 'orders': []}), 200);
        }
        final latest = postedOrders.last;
        return http.Response(
          jsonEncode({
            'success': true,
            'orders': [
              {
                'id': 901,
                'order_number': 'ORD-901',
                'business_id': '100',
                'order_type': 'DineIn',
                'order_status': 'KitchenIn',
                'table_id': 10,
                'table_name': 'Table 1',
                'floor_id': 1,
                'floor_name': 'Ground Floor',
                'pax': 1,
                'subtotal': latest['subtotal'],
                'grand_total': latest['grand_total'],
                'revision_number': postedOrders.length,
                'items': latest['items'],
                'kitchen_sent_items': latest['items'],
              },
            ],
          }),
          200,
        );
      }
      if (path.startsWith('/api/orders/active-table/')) {
        if (postedOrders.isEmpty) {
          return http.Response(jsonEncode({'success': true, 'order': null}), 200);
        }
        final latest = postedOrders.last;
        return http.Response(
          jsonEncode({
            'success': true,
            'order': {
              'id': 901,
              'order_number': 'ORD-901',
              'business_id': '100',
              'order_type': 'DineIn',
              'order_status': 'KitchenIn',
              'table_id': 10,
              'table_name': 'Table 1',
              'floor_id': 1,
              'floor_name': 'Ground Floor',
              'pax': 1,
              'subtotal': latest['subtotal'],
              'grand_total': latest['grand_total'],
              'revision_number': postedOrders.length,
              'items': latest['items'],
              'kitchen_sent_items': latest['items'],
            },
          }),
          200,
        );
      }
      if (path.startsWith('/api/orders/') && path.endsWith('/kitchen-pending')) {
        return http.Response(
          jsonEncode({'success': true, 'pending_items': [], 'items': [], 'sent_items': []}),
          200,
        );
      }
      if (path.startsWith('/api/orders/') && path.endsWith('/status')) {
        return http.Response(jsonEncode({'success': true}), 200);
      }
      if (path == '/api/settings') {
        return http.Response(
          jsonEncode({'success': true, 'settings': {'tax_percentage': '0'}}),
          200,
        );
      }
      if (path.contains('/api/payment-methods')) {
        return http.Response(
          jsonEncode({
            'success': true,
            'payment_methods': [
              {'id': 1, 'name': 'Cash', 'code': 'cash', 'is_enabled': 1, 'available_in': 'Both'},
            ],
          }),
          200,
        );
      }
      return http.Response(jsonEncode({'success': true}), 200);
    });

    OrderService.instance.client = client;
    ProductService.instance.client = client;
    CategoryService.instance.client = client;
    FloorTableService.instance.client = client;
    ImageSyncService.instance.client = client;
    SettingsService.instance.client = client;
    TerminalService.instance.client = client;
    CashFloatService.instance.client = client;
    PrinterService.instance.client = client;

    final productCache = InMemoryProductCache();
    ProductRepository.instance.cache = productCache;
    ProductCatalog.instance.resolveBusinessId = () async => '100';
    await ProductCatalog.instance.resetForTests();
    await productCache.replaceCatalog(
      businessId: '100',
      categories: [CategoryModel(id: 1, name: 'Drinks')],
      products: [
        ProductModel(
          id: 1,
          name: 'Masala Tea',
          price: 100.0,
          categoryId: 1,
          categoryName: 'Drinks',
        ),
      ],
      syncedAt: DateTime.now(),
    );
    await ProductCatalog.instance.ensureLoaded();

    FloorTableRepository.instance.cache = InMemoryFloorTableCache();
    FloorPlanState.instance.repository = FloorTableRepository.instance;
    FloorPlanState.instance.resolveBusinessId = () async => '100';
    await FloorPlanState.instance.resetForTests();
    await FloorPlanState.instance.ensureLoaded();
  });

  tearDown(() async {
    OrderService.instance.client = http.Client();
    ProductService.instance.client = http.Client();
    CategoryService.instance.client = http.Client();
    FloorTableService.instance.client = http.Client();
    ImageSyncService.instance.client = http.Client();
    SettingsService.instance.client = http.Client();
    TerminalService.instance.client = http.Client();
    CashFloatService.instance.client = http.Client();
    PrinterService.instance.client = http.Client();
    await TerminalService.instance.clearTerminal();
  });

  test('reconcileCartItemWithCatalog preserves overridden price on catalog updates', () {
    final oldProd = ProductModel(id: 2, name: 'Burger', price: 100, categoryName: 'Food');
    final newProd = ProductModel(id: 2, name: 'Burger Deluxe', price: 130, categoryName: 'Food');
    final modEntry = SelectedModifierEntry(
      modifierSetId: 10,
      modifierSetName: 'Addons',
      modifierId: 50,
      modifierName: 'Cheese',
      unitPrice: 20,
      quantity: 1,
    );

    final kept = reconcileCartItemWithCatalog(
      product: oldProd,
      modifierEntries: [modEntry],
      comboSelections: const [],
      legacyModifiers: const [],
      currentCustomPrice: 90.0,
      allModifiers: const [],
      allModifierSets: const [],
      productLookup: (_) => newProd,
      isPriceOverridden: true,
    );
    expect(kept.customPrice, 90.0);

    final normal = reconcileCartItemWithCatalog(
      product: oldProd,
      modifierEntries: [modEntry],
      comboSelections: const [],
      legacyModifiers: const [],
      currentCustomPrice: 120.0,
      allModifiers: const [],
      allModifierSets: const [],
      productLookup: (_) => newProd,
      isPriceOverridden: false,
    );
    expect(normal.customPrice, 150.0);
  });

  testWidgets('Quick Sale updates price repeatedly via keypad and sends is_price_overridden=true in order payload', (tester) async {
    tester.view.physicalSize = const Size(1500, 950);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(const MaterialApp(home: Scaffold(body: QuickSaleScreen())));
    await tester.pumpAndSettle();

    // Add 2x Masala Tea (100 * 2 = 200)
    await tester.tap(find.text('Masala Tea').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Masala Tea').first);
    await tester.pumpAndSettle();
    expect(find.text('₹200.00'), findsWidgets);

    // Update price via keypad: 200 -> 150
    await tester.tap(find.byType(CartLineTotal));
    await tester.pumpAndSettle();
    await _tapKeypad(tester, '150');
    await tester.tap(find.widgetWithText(ElevatedButton, 'Update'));
    await tester.pumpAndSettle();
    expect(find.text('₹150.00'), findsWidgets);

    // Update price again via keypad: 150 -> 180
    await tester.tap(find.byType(CartLineTotal));
    await tester.pumpAndSettle();
    await _tapKeypad(tester, '180');
    await tester.tap(find.widgetWithText(ElevatedButton, 'Update'));
    await tester.pumpAndSettle();
    expect(find.text('₹180.00'), findsWidgets);

    // Place Pending order and verify payload sent to POST /api/orders
    await tester.tap(find.text('Place Order'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Pending Order'));
    await tester.pumpAndSettle();

    expect(postedOrders, hasLength(1));
    final sent = postedOrders.single;
    expect(sent['subtotal'], 180.0);
    final item = (sent['items'] as List).single as Map<String, dynamic>;
    expect(item['price'], 90.0);
    expect(item['base_price'], 90.0);
    expect(item['is_price_overridden'], isTrue);
  });

  testWidgets('Dine-In updates price via keypad and sends is_price_overridden=true on Kitchen In', (tester) async {
    tester.view.physicalSize = const Size(1500, 950);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(const MaterialApp(home: Scaffold(body: DineInScreen())));
    await tester.pumpAndSettle();

    // Open Table 1
    await tester.tap(find.text('Table 1').first);
    await tester.pumpAndSettle();
    final proceedBtn = find.text('Proceed');
    if (proceedBtn.evaluate().isNotEmpty) {
      await tester.tap(proceedBtn.first);
      await tester.pumpAndSettle();
    }

    // Add 2x Masala Tea (100 * 2 = 200)
    await tester.tap(find.text('Masala Tea').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Masala Tea').first);
    await tester.pumpAndSettle();
    expect(find.text('₹200.00'), findsWidgets);

    // Update price via keypad: 200 -> 160
    await tester.tap(find.byType(CartLineTotal));
    await tester.pumpAndSettle();
    await _tapKeypad(tester, '160');
    await tester.tap(find.widgetWithText(ElevatedButton, 'Update'));
    await tester.pumpAndSettle();
    expect(find.text('₹160.00'), findsWidgets);

    // Send Kitchen In and verify payload
    await tester.tap(find.text('Kitchen In'));
    await tester.pumpAndSettle();

    expect(postedOrders, hasLength(1));
    final sent = postedOrders.single;
    expect(sent['subtotal'], 160.0);
    final item = (sent['items'] as List).single as Map<String, dynamic>;
    expect(item['price'], 80.0);
    expect(item['base_price'], 80.0);
    expect(item['is_price_overridden'], isTrue);

    // Close Kitchen In confirmation dialog (returns to Floor Plan)
    final closeBtn = find.text('Done');
    if (closeBtn.evaluate().isNotEmpty) {
      await tester.tap(closeBtn.first);
      await tester.pumpAndSettle();
    }

    // Reopen occupied Table 1 (loads KitchenIn order at ₹160.00)
    await tester.tap(find.text('Table 1').last);
    await tester.pumpAndSettle();
    expect(find.text('₹160.00'), findsWidgets);

    // Edit price AGAIN on the occupied table (160 -> 140)
    await tester.tap(find.byType(CartLineTotal));
    await tester.pumpAndSettle();
    await _tapKeypad(tester, '140');
    await tester.tap(find.widgetWithText(ElevatedButton, 'Update'));
    await tester.pumpAndSettle();
    expect(find.text('₹140.00'), findsWidgets);

    // Verify Complete persists the newly edited price (hasPriceEdits = true)
    await tester.tap(find.text('Complete'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cash').first);
    await tester.pumpAndSettle();
    // Wait for receipt preview / confirm button if shown
    final doneReceipt = find.text('Done');
    final confirmPay = find.textContaining('Confirm');
    if (confirmPay.evaluate().isNotEmpty) {
      await tester.tap(confirmPay.last);
      await tester.pumpAndSettle();
    } else if (doneReceipt.evaluate().isNotEmpty) {
      await tester.tap(doneReceipt.last);
      await tester.pumpAndSettle();
    }

    expect(postedOrders.length, greaterThanOrEqualTo(2));
    final updated = postedOrders.last;
    expect(updated['subtotal'], 140.0);
    final updatedItem = (updated['items'] as List).single as Map<String, dynamic>;
    expect(updatedItem['price'], 70.0);
    expect(updatedItem['base_price'], 70.0);
    expect(updatedItem['is_price_overridden'], isTrue);
  });
}
