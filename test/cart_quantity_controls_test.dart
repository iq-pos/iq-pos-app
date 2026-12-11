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
import 'package:flutter_frontend/services/image_sync_service.dart';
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
import 'package:flutter_frontend/widgets/cart_line_total.dart';
import 'package:flutter_frontend/widgets/cart_quantity_dialog.dart';
import 'package:flutter_frontend/widgets/custom_numeric_keypad.dart';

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
  for (var i = 0; i < 20; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

Future<void> _setupPosEnvironment({int? stockLimit}) async {
  OrderSqlite.instance.skipDbOpenForTest = true;
  SettingsService.setMockSqliteDb(null);

  final client = MockClient((request) async {
    final path = request.url.path;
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
          'show_product_images': false,
        },
      });
    }
    return _json({'success': true});
  });

  OrderService.instance.client = client;
  ProductService.instance.client = client;
  CategoryService.instance.client = client;
  SettingsService.instance.client = client;
  FloorTableService.instance.client = client;
  CashFloatService.instance.client = client;
  TerminalService.instance.client = client;
  ImageSyncService.instance.client = client;

  SharedPreferences.setMockInitialValues({
    AppConstants.prefToken: 'test-token',
    AppConstants.prefUser: _user.toJsonString(),
    AppConstants.prefTerminal: _terminal.toJsonString(),
    SettingsService.prefGridColumnsKey: 4,
    SettingsService.prefTaxKey: 5.0,
    SettingsService.prefShowProductImagesKey: false,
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
    categories: [CategoryModel(id: 1, name: 'Drinks')],
    products: [
      ProductModel(
        id: 1,
        name: 'Orange Juice',
        price: 80.0,
        categoryId: 1,
        categoryName: 'Drinks',
        trackStock: stockLimit != null,
        stock: stockLimit,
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

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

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
    ImageSyncService.instance.client = http.Client();
    await TerminalService.instance.clearTerminal();
    CashFloatService.instance.currentShift.value = null;
    CashFloatService.instance.isOpen.value = false;
  });

  group('CartItemControls & Update Quantity Dialog', () {
    testWidgets(
      'displays capsule with -, bordered qty box, +, total, trash and opens Update Quantity popup',
      (tester) async {
        tester.view.devicePixelRatio = 1.0;
        tester.view.physicalSize = const Size(1200, 800);
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        var qty = 1;
        var unitPrice = 80.0;
        var removed = false;

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Center(
                child: SizedBox(
                  width: 460,
                  child: StatefulBuilder(
                    builder: (context, setState) {
                      return Row(
                        children: [
                          const Expanded(child: Text('Orange Juice')),
                          CartItemControls(
                            productName: 'Orange Juice',
                            quantity: qty,
                            unitPrice: unitPrice,
                            lineTotal: unitPrice * qty,
                            maxQuantity: 10,
                            onDecrement: () => setState(() {
                              if (qty > 1) qty--;
                            }),
                            onIncrement: () => setState(() => qty++),
                            onQuantityChanged: (v) => setState(() => qty = v),
                            onTotalChanged: (t) =>
                                setState(() => unitPrice = t / qty),
                            onRemove: () => setState(() => removed = true),
                          ),
                        ],
                      );
                    },
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byIcon(Icons.remove), findsOneWidget);
        expect(find.byIcon(Icons.add), findsOneWidget);
        expect(find.byIcon(Icons.delete_outline_rounded), findsOneWidget);
        expect(find.byType(CartLineTotal), findsOneWidget);
        expect(
          find.descendant(
            of: find.byKey(const ValueKey('cart_qty_box')),
            matching: find.text('1'),
          ),
          findsOneWidget,
        );
        expect(find.text('₹80.00'), findsOneWidget);

        final totalBeforeDx = tester.getTopLeft(find.byType(CartLineTotal)).dx;

        // Open Update Quantity dialog by tapping the quantity box.
        await tester.tap(find.byKey(const ValueKey('cart_qty_box')));
        await tester.pumpAndSettle();

        expect(find.text('Update Quantity'), findsOneWidget);
        expect(find.text('Orange Juice'), findsWidgets);
        expect(find.text('Unit Price:'), findsOneWidget);
        expect(find.text('New Line Total:'), findsOneWidget);
        expect(find.byType(CustomNumericKeypad), findsOneWidget);

        // Quick preset '5' updates live preview total cleanly before applying.
        await tester.tap(
          find
              .descendant(
                of: find.byType(Dialog),
                matching: find.text('5'),
              )
              .first,
        );
        await tester.pumpAndSettle();
        expect(find.text('₹400.00'), findsOneWidget);

        // Exceeding stock limit (10) shows inline error without closing dialog.
        await tester.tap(
          find.descendant(
            of: find.byType(Dialog),
            matching: find.text('20'),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(ElevatedButton, 'Apply'));
        await tester.pumpAndSettle();
        expect(find.text('Only 10 available in stock'), findsOneWidget);
        expect(find.text('Update Quantity'), findsOneWidget);

        // Clear via 'C' keypad button and test min-1 validation on empty field.
        await tester.tap(
          find.descendant(
            of: find.byType(CustomNumericKeypad),
            matching: find.text('C'),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(ElevatedButton, 'Apply'));
        await tester.pumpAndSettle();
        expect(find.text('Enter a valid quantity (min 1)'), findsOneWidget);

        // Enter 12? Wait: stock cap is 10, so enter 10 via keypad ('1' then '0').
        await tester.tap(
          find.descendant(
            of: find.byType(CustomNumericKeypad),
            matching: find.text('1'),
          ).last,
        );
        await tester.pumpAndSettle();
        await tester.tap(
          find.descendant(
            of: find.byType(CustomNumericKeypad),
            matching: find.text('0'),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(ElevatedButton, 'Apply'));
        await tester.pumpAndSettle();

        expect(find.text('Update Quantity'), findsNothing);
        expect(
          find.descendant(
            of: find.byKey(const ValueKey('cart_qty_box')),
            matching: find.text('10'),
          ),
          findsOneWidget,
        );
        expect(find.text('₹800.00'), findsOneWidget);
        // Fixed-width qty box keeps total aligned horizontally!
        expect(tester.getTopLeft(find.byType(CartLineTotal)).dx, totalBeforeDx);

        // Cancel preserves current quantity.
        await tester.tap(find.byKey(const ValueKey('cart_qty_box')));
        await tester.pumpAndSettle();
        await tester.tap(
          find
              .descendant(
                of: find.byType(Dialog),
                matching: find.text('3'),
              )
              .first,
        );
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(TextButton, 'Cancel'));
        await tester.pumpAndSettle();
        expect(
          find.descendant(
            of: find.byKey(const ValueKey('cart_qty_box')),
            matching: find.text('10'),
          ),
          findsOneWidget,
        );

        // Remove triggers callback.
        await tester.tap(find.byIcon(Icons.delete_outline_rounded));
        await tester.pumpAndSettle();
        expect(removed, isTrue);
      },
    );
  });

  group('QuickSale & DineIn Cart Quantity Box Integration', () {
    testWidgets(
      'QuickSale cart displays new controls pill and updates qty via Update Quantity dialog',
      (tester) async {
        await _setupPosEnvironment();
        tester.view.devicePixelRatio = 1.0;
        tester.view.physicalSize = const Size(1500, 950);
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await tester.pumpWidget(
          const MaterialApp(home: Scaffold(body: QuickSaleScreen())),
        );
        await _settle(tester);

        await tester.tap(find.text('Orange Juice').first);
        await _settle(tester);

        expect(find.byType(CartItemControls), findsOneWidget);
        expect(
          find.descendant(
            of: find.byKey(const ValueKey('cart_qty_box')),
            matching: find.text('1'),
          ),
          findsOneWidget,
        );
        expect(find.text('₹80.00'), findsWidgets);

        await tester.tap(find.byKey(const ValueKey('cart_qty_box')));
        await _settle(tester);
        expect(find.text('Update Quantity'), findsOneWidget);

        await tester.tap(
          find
              .descendant(
                of: find.byType(Dialog),
                matching: find.text('5'),
              )
              .first,
        );
        await _settle(tester);
        await tester.tap(find.widgetWithText(ElevatedButton, 'Apply'));
        await _settle(tester);

        expect(find.text('Update Quantity'), findsNothing);
        expect(
          find.descendant(
            of: find.byKey(const ValueKey('cart_qty_box')),
            matching: find.text('5'),
          ),
          findsOneWidget,
        );
        expect(find.text('₹400.00'), findsWidgets);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'DineIn cart displays new controls pill and updates qty via Update Quantity dialog',
      (tester) async {
        await _setupPosEnvironment();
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

        await tester.tap(find.text('Orange Juice').first);
        await _settle(tester);

        expect(find.byType(CartItemControls), findsOneWidget);
        expect(
          find.descendant(
            of: find.byKey(const ValueKey('cart_qty_box')),
            matching: find.text('1'),
          ),
          findsOneWidget,
        );

        await tester.tap(find.byKey(const ValueKey('cart_qty_box')));
        await _settle(tester);
        expect(find.text('Update Quantity'), findsOneWidget);

        await tester.tap(
          find.descendant(
            of: find.byType(CustomNumericKeypad),
            matching: find.text('4'),
          ),
        );
        await _settle(tester);
        await tester.tap(find.widgetWithText(ElevatedButton, 'Apply'));
        await _settle(tester);

        expect(find.text('Update Quantity'), findsNothing);
        expect(
          find.descendant(
            of: find.byKey(const ValueKey('cart_qty_box')),
            matching: find.text('4'),
          ),
          findsOneWidget,
        );
        expect(find.text('₹320.00'), findsWidgets);
        expect(tester.takeException(), isNull);
      },
    );
  });
}
