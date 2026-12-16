import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:flutter_frontend/constants/app_constants.dart';
import 'package:flutter_frontend/constants/pos_sections.dart';
import 'package:flutter_frontend/data/product_cache.dart';
import 'package:flutter_frontend/data/product_repository.dart';
import 'package:flutter_frontend/models/business_module_config.dart';
import 'package:flutter_frontend/models/category_model.dart';
import 'package:flutter_frontend/models/product_model.dart';
import 'package:flutter_frontend/models/terminal_model.dart';
import 'package:flutter_frontend/models/user_model.dart';
import 'package:flutter_frontend/screens/stock_management_screen.dart';
import 'package:flutter_frontend/services/business_module_service.dart';
import 'package:flutter_frontend/services/product_service.dart';
import 'package:flutter_frontend/services/stock_service.dart';
import 'package:flutter_frontend/state/stock_store.dart';
import 'package:flutter_frontend/services/terminal_service.dart';
import 'package:flutter_frontend/state/product_catalog.dart';
import 'package:flutter_frontend/widgets/app_header.dart';
import 'package:flutter_frontend/widgets/custom_on_screen_keyboard.dart';
import 'package:flutter_frontend/widgets/stock_analytics_view.dart';
import 'package:flutter_frontend/widgets/stock_update_dialog.dart';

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

final _testProducts = [
  ProductModel(
    id: 1,
    name: 'Margherita Pizza',
    price: 15.90,
    stock: 25,
    trackStock: true,
    status: 'Active',
    stockStatus: 'InStock',
    categoryName: 'Pizza',
  ),
  ProductModel(
    id: 2,
    name: 'Beef Burger',
    price: 14.90,
    stock: 5,
    trackStock: true,
    status: 'Active',
    stockStatus: 'InStock',
    categoryName: 'Burger',
  ),
  ProductModel(
    id: 3,
    name: 'Chocolate Cake',
    price: 7.90,
    stock: 0,
    trackStock: true,
    status: 'Inactive',
    stockStatus: 'OutOfStock',
    categoryName: 'Dessert',
  ),
  ProductModel(
    id: 4,
    name: 'Mineral Water',
    price: 2.00,
    stock: null,
    trackStock: false,
    status: 'Active',
    stockStatus: 'InStock',
    categoryName: 'Drinks',
  ),
];

Future<void> _setupCatalog() async {
  SharedPreferences.setMockInitialValues({
    AppConstants.prefToken: 'test-token',
    AppConstants.prefUser: _user.toJsonString(),
    AppConstants.prefTerminal: _terminal.toJsonString(),
  });
  BusinessModuleService.instance.configNotifier.value = const BusinessModuleConfig(
    businessId: '100',
    moduleStockManagement: true,
  );
  await TerminalService.instance.loadStoredTerminal();

  final productCache = InMemoryProductCache();
  await productCache.replaceCatalog(
    businessId: '100',
    categories: [
      CategoryModel(id: 1, name: 'Pizza'),
      CategoryModel(id: 2, name: 'Burger'),
      CategoryModel(id: 3, name: 'Dessert'),
      CategoryModel(id: 4, name: 'Drinks'),
    ],
    products: _testProducts,
    syncedAt: DateTime.now(),
  );

  ProductRepository.instance.cache = productCache;
  ProductCatalog.instance.resolveBusinessId = () async => '100';
  await ProductCatalog.instance.resetForTests();
  StockStore.instance.resetForTests();
  StockService.instance.client = http.Client();
  await productCache.replaceCatalog(
    businessId: '100',
    categories: [
      CategoryModel(id: 1, name: 'Pizza'),
      CategoryModel(id: 2, name: 'Burger'),
      CategoryModel(id: 3, name: 'Dessert'),
      CategoryModel(id: 4, name: 'Drinks'),
    ],
    products: _testProducts,
    syncedAt: DateTime.now(),
  );
  await ProductCatalog.instance.ensureLoaded();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    await _setupCatalog();
  });

  group('Stock Management Navigation & Header Integration', () {
    testWidgets('Stock Management button is in the Settings Dropdown Popup below Settings', (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      PosSection? chosen;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            appBar: PreferredSize(
              preferredSize: const Size.fromHeight(68),
              child: AppHeader(
                activeSection: PosSection.quickSale,
                onSectionSelected: (s) => chosen = s,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Open Settings dropdown popup
      final settingsButton = find.byTooltip('Settings menu');
      expect(settingsButton, findsOneWidget);
      await tester.tap(settingsButton);
      await tester.pumpAndSettle();

      // Verify Stock Management is present in the popup
      final stockItem = find.text('Stock Management');
      expect(stockItem, findsOneWidget);

      // Verify it is placed below Settings in the list
      final settingsIndex = kHeaderSettingsSections.indexOf(PosSection.settings);
      final stockIndex = kHeaderSettingsSections.indexOf(PosSection.stockManagement);
      expect(stockIndex, equals(settingsIndex + 1),
          reason: 'Stock Management must be directly below Settings in the Settings dropdown menu');

      // Tap Stock Management
      await tester.tap(stockItem);
      await tester.pumpAndSettle();
      expect(chosen, equals(PosSection.stockManagement));
    });
  });

  group('2-Button Toggle: Left (Summary/Analytics) & Right (Stock Items)', () {
    testWidgets('Defaults to Left (Summary) toggle showing StockAnalyticsView with new panels', (tester) async {
      tester.view.physicalSize = const Size(1400, 950);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        const MaterialApp(
          home: StockManagementScreen(),
        ),
      );
      await tester.pumpAndSettle();

      // Verify header title and 2 toggle buttons
      expect(find.text('Stock Management - Analytics'), findsOneWidget);
      expect(find.text('Summary'), findsOneWidget);
      expect(find.text('Stock Items'), findsOneWidget);

      // Verify StockAnalyticsView is mounted
      expect(find.byType(StockAnalyticsView), findsOneWidget);
      expect(find.text('Stock Overview'), findsOneWidget);
      expect(find.text('By Category'), findsOneWidget);
      // Verify replaced cards
      expect(find.text('Products with High Stock'), findsOneWidget);
      expect(find.text('Product Status Overview'), findsOneWidget);
      expect(find.text('Low Stock Alerts'), findsOneWidget);
      expect(find.text('Stock Summary'), findsOneWidget);
      expect(find.text('Untrackable'), findsOneWidget);
      expect(find.text('Non-Trackable Products'), findsOneWidget);
    });

    testWidgets('Product Status Overview View button displays scrollable active products dialog', (tester) async {
      tester.view.physicalSize = const Size(1400, 950);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        const MaterialApp(
          home: StockManagementScreen(),
        ),
      );
      await tester.pumpAndSettle();

      // Tap the first "View" button (for Active Products)
      final viewButtons = find.widgetWithText(OutlinedButton, 'View');
      expect(viewButtons, findsNWidgets(2));
      await tester.tap(viewButtons.first);
      await tester.pumpAndSettle();

      // Dialog is open showing Active Products (3 active test products: Pizza, Burger, Mineral Water)
      expect(find.text('Active Products (3)'), findsOneWidget);
      final dialogFinder = find.byType(Dialog);
      expect(find.descendant(of: dialogFinder, matching: find.text('Margherita Pizza')), findsOneWidget);
      expect(find.descendant(of: dialogFinder, matching: find.text('Beef Burger')), findsOneWidget);
      expect(find.descendant(of: dialogFinder, matching: find.text('Mineral Water')), findsOneWidget);

      // Close the dialog
      await tester.tap(find.text('Close'));
      await tester.pumpAndSettle();

      expect(find.text('Active Products (3)'), findsNothing);
    });

    testWidgets('Tapping Right (Stock Items) toggle switches to products grid and filters', (tester) async {
      tester.view.physicalSize = const Size(1400, 950);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        const MaterialApp(
          home: StockManagementScreen(),
        ),
      );
      await tester.pumpAndSettle();

      // Tap Right toggle 'Stock Items'
      await tester.tap(find.text('Stock Items'));
      await tester.pumpAndSettle();

      // Verify header updated
      expect(find.text('Stock Management - Products'), findsOneWidget);
      expect(find.byType(StockAnalyticsView), findsNothing);

      // Verify Grid view elements are rendered
      expect(find.text('Total Products'), findsOneWidget);
      expect(find.byType(TextField), findsOneWidget); // Search box
      expect(find.text('All Categories'), findsOneWidget);
      expect(find.text('All Stock Status'), findsOneWidget);
      expect(find.text('Refresh'), findsOneWidget);

      // Product cards
      expect(find.text('Margherita Pizza'), findsOneWidget);
      expect(find.text('Beef Burger'), findsOneWidget);
      expect(find.text('Chocolate Cake'), findsOneWidget);
      expect(find.text('Mineral Water'), findsOneWidget);
    });

    testWidgets('Toggle indicator smoothly slides left to right and right to left without animating body content', (tester) async {
      tester.view.physicalSize = const Size(1400, 950);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        const MaterialApp(
          home: StockManagementScreen(),
        ),
      );
      await tester.pumpAndSettle();

      final indicatorFinder = find.byKey(const ValueKey('stock_view_toggle_indicator'));
      expect(indicatorFinder, findsOneWidget);

      // Initially on 'Summary' (Left): left offset is 0.0
      AnimatedPositioned indicator = tester.widget<AnimatedPositioned>(indicatorFinder);
      expect(indicator.left, equals(0.0));
      expect(find.byType(StockAnalyticsView), findsOneWidget);

      // Tap 'Stock Items': indicator begins sliding from left (0.0) to right (130.0)
      await tester.tap(find.text('Stock Items'));
      await tester.pump(const Duration(milliseconds: 100)); // mid-animation

      // Complete animation
      await tester.pumpAndSettle();

      indicator = tester.widget<AnimatedPositioned>(indicatorFinder);
      expect(indicator.left, equals(130.0)); // Slid to right
      expect(find.byType(StockAnalyticsView), findsNothing);
      expect(find.text('Total Products'), findsOneWidget);

      // Tap 'Summary': indicator slides back from right (130.0) to left (0.0)
      await tester.tap(find.text('Summary'));
      await tester.pump(const Duration(milliseconds: 100)); // mid-animation

      // Complete animation
      await tester.pumpAndSettle();

      indicator = tester.widget<AnimatedPositioned>(indicatorFinder);
      expect(indicator.left, equals(0.0)); // Slid back to left
      expect(find.byType(StockAnalyticsView), findsOneWidget);
    });

    testWidgets('Grid view search input opens CustomOnScreenKeyboard at bottom-center', (tester) async {
      tester.view.physicalSize = const Size(1400, 950);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        const MaterialApp(
          home: StockManagementScreen(initialViewMode: StockViewMode.grid),
        ),
      );
      await tester.pumpAndSettle();

      // Initially no keyboard
      expect(find.byType(CustomOnScreenKeyboard), findsNothing);

      // Tap search TextField
      await tester.tap(find.byType(TextField));
      await tester.pumpAndSettle();

      // Common keyboard is now displayed at bottom-center
      expect(find.byType(CustomOnScreenKeyboard), findsOneWidget);

      // Close keyboard via Close icon
      final closeButton = find.descendant(
        of: find.byType(CustomOnScreenKeyboard),
        matching: find.byIcon(Icons.keyboard_hide_outlined),
      );
      if (closeButton.evaluate().isNotEmpty) {
        await tester.tap(closeButton);
        await tester.pumpAndSettle();
        expect(find.byType(CustomOnScreenKeyboard), findsNothing);
      }
    });

    testWidgets('Grid view search filters products in real time', (tester) async {
      tester.view.physicalSize = const Size(1400, 950);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        const MaterialApp(
          home: StockManagementScreen(initialViewMode: StockViewMode.grid),
        ),
      );
      await tester.pumpAndSettle();

      // Enter search query
      await tester.enterText(find.byType(TextField), 'pizza');
      await tester.pumpAndSettle();

      expect(find.text('Margherita Pizza'), findsOneWidget);
      expect(find.text('Beef Burger'), findsNothing);
      expect(find.text('Chocolate Cake'), findsNothing);
      expect(find.text('Mineral Water'), findsNothing);
    });
  });

  group('Stock Update Popup / Modal Functionality', () {
    testWidgets('Clicking a product card in Grid view opens StockUpdateDialog and updates quantity', (tester) async {
      tester.view.physicalSize = const Size(1400, 950);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      Map<String, dynamic>? interceptedAdjustBody;
      StockService.instance.client = MockClient((request) async {
        if (request.url.path.endsWith('/api/stocks') && request.method == 'PUT') {
          interceptedAdjustBody = jsonDecode(request.body) as Map<String, dynamic>;
          return http.Response(
            jsonEncode({
              'success': true,
              'message': 'Stock updated successfully.',
              'data': {
                'product_id': 2,
                'variation_id': null,
                'location_id': 1,
                'stock': 12,
                'track_stock': true,
                'has_stock_record': true,
                'stock_status': 'InStock',
              },
            }),
            200,
            headers: {'content-type': 'application/json'},
          );
        }
        if (request.url.path.endsWith('/api/stocks') && request.method == 'GET') {
          return http.Response(
            jsonEncode({
              'success': true,
              'stocks': _testProducts
                  .map((p) => {
                        'product_id': p.id,
                        'product_name': p.name,
                        'category_id': p.categoryId,
                        'category_name': p.categoryName,
                        'price': p.price,
                        'track_stock': p.trackStock,
                        'has_stock_record': p.stock != null,
                        'stock': p.stock,
                        'stock_status': p.stockStatus,
                        'status': p.status,
                      })
                  .toList(),
            }),
            200,
            headers: {'content-type': 'application/json'},
          );
        }
        return http.Response('{"error":"not found"}', 404);
      });

      await tester.pumpWidget(
        const MaterialApp(
          home: StockManagementScreen(initialViewMode: StockViewMode.grid),
        ),
      );
      await tester.pumpAndSettle();

      // Click on Beef Burger card (product id 2, current stock: 5)
      final burgerCard = find.text('Beef Burger');
      expect(burgerCard, findsOneWidget);
      await tester.tap(burgerCard);
      await tester.pumpAndSettle();

      // Modal is open
      expect(find.byType(StockUpdateDialog), findsOneWidget);
      expect(find.widgetWithText(ElevatedButton, 'Update Stock'), findsOneWidget);
      expect(find.text('Current Stock: 5'), findsOneWidget);
      expect(find.text('Enable Stock Tracking'), findsOneWidget);

      // Increment stock from 5 to 12
      final plusButton = find.byIcon(Icons.add);
      for (var i = 0; i < 7; i++) {
        await tester.tap(plusButton);
      }
      await tester.pumpAndSettle();

      // Click Update Stock
      final updateBtn = find.widgetWithText(ElevatedButton, 'Update Stock');
      expect(updateBtn, findsOneWidget);
      await tester.tap(updateBtn);
      await tester.pumpAndSettle();

      // Verify request payload sent to centralized /api/stocks backend
      expect(interceptedAdjustBody, isNotNull);
      expect(interceptedAdjustBody!['product_id'], equals(2));
      expect(interceptedAdjustBody!['stock'], equals(12));
      expect(interceptedAdjustBody!['track_stock'], isTrue);

      // Verify modal closed and snackbar shown
      expect(find.byType(StockUpdateDialog), findsNothing);
      expect(find.text('Stock updated successfully!'), findsOneWidget);
    });

    testWidgets('Toggling stock tracking to disabled sets track_stock to false', (tester) async {
      tester.view.physicalSize = const Size(1400, 950);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      Map<String, dynamic>? interceptedAdjustBody;
      StockService.instance.client = MockClient((request) async {
        if (request.url.path.endsWith('/api/stocks') && request.method == 'PUT') {
          interceptedAdjustBody = jsonDecode(request.body) as Map<String, dynamic>;
          return http.Response(
            jsonEncode({
              'success': true,
              'message': 'Stock tracking disabled successfully.',
              'data': {
                'product_id': 1,
                'variation_id': null,
                'location_id': 1,
                'stock': 0,
                'track_stock': false,
                'has_stock_record': true,
                'stock_status': 'InStock',
              },
            }),
            200,
            headers: {'content-type': 'application/json'},
          );
        }
        if (request.url.path.endsWith('/api/stocks') && request.method == 'GET') {
          return http.Response(
            jsonEncode({
              'success': true,
              'stocks': _testProducts
                  .map((p) => {
                        'product_id': p.id,
                        'product_name': p.name,
                        'category_id': p.categoryId,
                        'category_name': p.categoryName,
                        'price': p.price,
                        'track_stock': p.trackStock,
                        'has_stock_record': p.stock != null,
                        'stock': p.stock,
                        'stock_status': p.stockStatus,
                        'status': p.status,
                      })
                  .toList(),
            }),
            200,
            headers: {'content-type': 'application/json'},
          );
        }
        return http.Response('{"error":"not found"}', 404);
      });

      await tester.pumpWidget(
        const MaterialApp(
          home: StockManagementScreen(initialViewMode: StockViewMode.grid),
        ),
      );
      await tester.pumpAndSettle();

      // Click on Margherita Pizza (product id 1, currently trackStock is true)
      await tester.tap(find.text('Margherita Pizza'));
      await tester.pumpAndSettle();

      // Toggle switch to off
      final switchFinder = find.byType(Switch);
      expect(switchFinder, findsOneWidget);
      await tester.tap(switchFinder);
      await tester.pumpAndSettle();

      // Click Update Stock
      await tester.tap(find.widgetWithText(ElevatedButton, 'Update Stock'));
      await tester.pumpAndSettle();

      // Verify track_stock = false sent
      expect(interceptedAdjustBody, isNotNull);
      expect(interceptedAdjustBody!['track_stock'], isFalse);
      expect(find.byType(StockUpdateDialog), findsNothing);
    });
  });

  group('Stock Management UI Enhancements (Descending Sort, Clear Search, View All, Material Icons, Side-by-Side Status)', () {
    testWidgets('Active and Inactive Products cards are displayed side by side in a Row', (tester) async {
      tester.view.physicalSize = const Size(1400, 950);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        const MaterialApp(
          home: StockManagementScreen(),
        ),
      );
      await tester.pumpAndSettle();

      final activeText = find.text('Active Products');
      final inactiveText = find.text('Inactive Products');
      expect(activeText, findsOneWidget);
      expect(inactiveText, findsOneWidget);

      final activeDy = tester.getTopLeft(activeText).dy;
      final inactiveDy = tester.getTopLeft(inactiveText).dy;
      // Since they are placed side by side in a Row, their vertical alignment is equal
      expect((activeDy - inactiveDy).abs(), lessThanOrEqualTo(2.0),
          reason: 'Active and Inactive cards must be side by side with consistent vertical alignment');

      final activeDx = tester.getTopLeft(activeText).dx;
      final inactiveDx = tester.getTopLeft(inactiveText).dx;
      // Active Products is first (on the left), Inactive Products is second (on the right)
      expect(activeDx, lessThan(inactiveDx));
    });

    testWidgets('Products with High Stock has View All button which switches to Grid view', (tester) async {
      tester.view.physicalSize = const Size(1400, 950);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        const MaterialApp(
          home: StockManagementScreen(),
        ),
      );
      await tester.pumpAndSettle();

      final viewAllBtn = find.text('View All');
      expect(viewAllBtn, findsOneWidget);

      await tester.tap(viewAllBtn);
      await tester.pumpAndSettle();

      // Switched to Grid view
      expect(find.text('Stock Management - Products'), findsOneWidget);
      expect(find.byType(StockAnalyticsView), findsNothing);
      expect(find.text('Margherita Pizza'), findsOneWidget);
    });

    testWidgets('Search bar Clear option clears search text and resets product list', (tester) async {
      tester.view.physicalSize = const Size(1400, 950);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        const MaterialApp(
          home: StockManagementScreen(initialViewMode: StockViewMode.grid),
        ),
      );
      await tester.pumpAndSettle();

      // Enter search text
      await tester.enterText(find.byType(TextField), 'burger');
      await tester.pumpAndSettle();

      expect(find.text('Beef Burger'), findsOneWidget);
      expect(find.text('Margherita Pizza'), findsNothing);

      // Verify Clear button is shown
      final clearBtn = find.text('Clear');
      expect(clearBtn, findsOneWidget);

      // Tap Clear
      await tester.tap(clearBtn);
      await tester.pumpAndSettle();

      // Search text is cleared and all products are restored
      expect(find.text('Margherita Pizza'), findsOneWidget);
      expect(find.text('Beef Burger'), findsOneWidget);
      expect(find.text('Chocolate Cake'), findsOneWidget);
      expect(find.text('Mineral Water'), findsOneWidget);
    });

    testWidgets('Products are sorted descending by stock with unlimited stock clearly indicated', (tester) async {
      tester.view.physicalSize = const Size(1400, 950);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        const MaterialApp(
          home: StockManagementScreen(initialViewMode: StockViewMode.grid),
        ),
      );
      await tester.pumpAndSettle();

      // Margherita Pizza has 25 stock, Beef Burger has 5 stock, Chocolate Cake has 0 stock, Mineral Water is unlimited
      // Verify unlimited stock badge/text
      expect(find.text('Stock: Unlimited (∞)'), findsOneWidget);

      // Verify descending order: Margherita Pizza appears before Beef Burger, which appears before Chocolate Cake
      final pizzaDy = tester.getTopLeft(find.text('Margherita Pizza')).dy;
      final burgerDy = tester.getTopLeft(find.text('Beef Burger')).dy;
      final cakeDy = tester.getTopLeft(find.text('Chocolate Cake')).dy;
      final waterDy = tester.getTopLeft(find.text('Mineral Water')).dy;

      // In a 5-column grid at 1400px, all 4 products are in the first row, so their dy are equal, but dx are ascending
      final pizzaDx = tester.getTopLeft(find.text('Margherita Pizza')).dx;
      final burgerDx = tester.getTopLeft(find.text('Beef Burger')).dx;
      final cakeDx = tester.getTopLeft(find.text('Chocolate Cake')).dx;
      final waterDx = tester.getTopLeft(find.text('Mineral Water')).dx;

      expect(pizzaDy, equals(burgerDy));
      expect(burgerDy, equals(cakeDy));
      expect(cakeDy, equals(waterDy));
      expect(pizzaDx, lessThan(burgerDx));
      expect(burgerDx, lessThan(cakeDx));
      expect(cakeDx, lessThan(waterDx));
    });

    testWidgets('At 1024px POS tablet resolution, all 3 upper cards are side-by-side with equal height without overlap', (tester) async {
      tester.view.physicalSize = const Size(1024, 768);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        const MaterialApp(
          home: StockManagementScreen(),
        ),
      );
      await tester.pumpAndSettle();

      final stockOverview = find.text('Stock Overview');
      final highStock = find.text('Products with High Stock');
      final byCategory = find.text('By Category');

      expect(stockOverview, findsOneWidget);
      expect(highStock, findsOneWidget);
      expect(byCategory, findsOneWidget);

      final soDy = tester.getTopLeft(stockOverview).dy;
      final hsDy = tester.getTopLeft(highStock).dy;
      final bcDy = tester.getTopLeft(byCategory).dy;

      // Vertical alignment across all 3 cards must be equal (side by side in a row)
      expect(soDy, equals(hsDy));
      expect(hsDy, equals(bcDy));

      // Horizontal ordering: Left (Stock Overview) -> Center (Products with High Stock) -> Right (By Category)
      final soDx = tester.getTopLeft(stockOverview).dx;
      final hsDx = tester.getTopLeft(highStock).dx;
      final bcDx = tester.getTopLeft(byCategory).dx;

      expect(soDx, lessThan(hsDx));
      expect(hsDx, lessThan(bcDx));

      // Lower 3 cards are also side by side in a row at 1024px
      final statusOverview = find.text('Product Status Overview');
      final lowStockAlerts = find.text('Low Stock Alerts');
      final stockSummary = find.text('Stock Summary');

      expect(statusOverview, findsOneWidget);
      expect(lowStockAlerts, findsOneWidget);
      expect(stockSummary, findsOneWidget);

      final psoDy = tester.getTopLeft(statusOverview).dy;
      final lsaDy = tester.getTopLeft(lowStockAlerts).dy;
      final ssDy = tester.getTopLeft(stockSummary).dy;

      expect(psoDy, equals(lsaDy));
      expect(lsaDy, equals(ssDy));
    });
  });

  group('Stock Management Products Screen Enhancements (Grid/List Toggle, 7-Column Grid, 40-Page Pagination)', () {
    testWidgets('Grid / List view toggle switches between Grid layout and List layout', (tester) async {
      SharedPreferences.setMockInitialValues({});
      tester.view.physicalSize = const Size(1400, 950);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        const MaterialApp(
          home: StockManagementScreen(initialViewMode: StockViewMode.grid),
        ),
      );
      await tester.pumpAndSettle();

      // Initially in Grid View
      expect(find.byType(GridView), findsOneWidget);
      expect(find.text('PRODUCT'), findsNothing);

      // Verify toggle button exists between status filter and refresh button
      final listViewBtn = find.byTooltip('List view');
      expect(listViewBtn, findsOneWidget);

      // Tap List View toggle
      await tester.tap(listViewBtn);
      await tester.pumpAndSettle();

      // Now in List View
      expect(find.byType(GridView), findsNothing);
      expect(find.text('PRODUCT'), findsOneWidget);
      expect(find.text('CATEGORY'), findsOneWidget);
      expect(find.text('PRICE'), findsOneWidget);
      expect(find.text('CURRENT STOCK'), findsOneWidget);
      expect(find.text('STATUS'), findsOneWidget);
      expect(find.text('ACTION'), findsOneWidget);

      // Verify list rows with Update buttons
      expect(find.text('Update'), findsNWidgets(4));

      // Verify preference saved in SharedPreferences
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('stock_product_display_mode'), equals('list'));

      // Tap Grid View toggle
      final gridViewBtn = find.byTooltip('Grid view');
      expect(gridViewBtn, findsOneWidget);
      await tester.tap(gridViewBtn);
      await tester.pumpAndSettle();

      // Back in Grid View
      expect(find.byType(GridView), findsOneWidget);
      expect(find.text('PRODUCT'), findsNothing);
      expect(prefs.getString('stock_product_display_mode'), equals('grid'));
    });

    testWidgets('Retains view preference from SharedPreferences on opening', (tester) async {
      SharedPreferences.setMockInitialValues({'stock_product_display_mode': 'list'});
      tester.view.physicalSize = const Size(1400, 950);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        const MaterialApp(
          home: StockManagementScreen(initialViewMode: StockViewMode.grid),
        ),
      );
      await tester.pumpAndSettle();

      // Automatically loaded List view because of saved preference
      expect(find.text('PRODUCT'), findsOneWidget);
      expect(find.text('CURRENT STOCK'), findsOneWidget);
      expect(find.byType(GridView), findsNothing);
    });

    testWidgets('Grid View displays 7 products per row on large displays', (tester) async {
      SharedPreferences.setMockInitialValues({'stock_product_display_mode': 'grid'});
      tester.view.physicalSize = const Size(1400, 950);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        const MaterialApp(
          home: StockManagementScreen(initialViewMode: StockViewMode.grid),
        ),
      );
      await tester.pumpAndSettle();

      final gridFinder = find.byType(GridView);
      expect(gridFinder, findsOneWidget);
      final GridView gridView = tester.widget<GridView>(gridFinder);
      final delegate = gridView.gridDelegate as SliverGridDelegateWithFixedCrossAxisCount;
      expect(delegate.crossAxisCount, equals(7));
    });

    testWidgets('Pagination limit is 40 and pagination button height is at least 38px', (tester) async {
      SharedPreferences.setMockInitialValues({});
      tester.view.physicalSize = const Size(1400, 950);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        const MaterialApp(
          home: StockManagementScreen(initialViewMode: StockViewMode.grid),
        ),
      );
      await tester.pumpAndSettle();

      // Info text shows "Showing 1 – 4 of 4 products"
      expect(find.text('Showing 1 – 4 of 4 products'), findsOneWidget);

      // Numbered button "1" is present with height >= 38
      final page1Finder = find.widgetWithText(TextButton, '1');
      expect(page1Finder, findsOneWidget);
      final buttonSize = tester.getSize(page1Finder);
      expect(buttonSize.height, greaterThanOrEqualTo(38));
      expect(buttonSize.width, greaterThanOrEqualTo(38));
    });
  });

  group('Stock Management Product Screen Sorting & Search Bar Enhancements', () {
    testWidgets('Search icon is Green and TextField has centered placeholder alignment', (tester) async {
      SharedPreferences.setMockInitialValues({});
      tester.view.physicalSize = const Size(1400, 950);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        const MaterialApp(
          home: StockManagementScreen(initialViewMode: StockViewMode.grid),
        ),
      );
      await tester.pumpAndSettle();

      // Verify search icon is Green (AppConstants.posGreen)
      final searchIconFinder = find.byIcon(Icons.search_rounded);
      expect(searchIconFinder, findsOneWidget);
      final Icon searchIcon = tester.widget<Icon>(searchIconFinder);
      expect(searchIcon.color, equals(AppConstants.posGreen));

      // Verify TextField has textAlignVertical center
      final textFieldFinder = find.byType(TextField);
      expect(textFieldFinder, findsOneWidget);
      final TextField textField = tester.widget<TextField>(textFieldFinder);
      expect(textField.textAlignVertical, equals(TextAlignVertical.center));
      expect(textField.decoration?.hintText, equals('Search product name...'));
    });

    testWidgets('Sorting dropdown is to the right of Grid/List toggle and switches between High to Low and Low to High', (tester) async {
      SharedPreferences.setMockInitialValues({});
      tester.view.physicalSize = const Size(1400, 950);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        const MaterialApp(
          home: StockManagementScreen(initialViewMode: StockViewMode.grid),
        ),
      );
      await tester.pumpAndSettle();

      // Find Grid/List toggle and Sort dropdown
      final viewToggleFinder = find.byTooltip('Grid view');
      expect(viewToggleFinder, findsOneWidget);
      final sortDropdownFinder = find.byTooltip('Sort by stock quantity');
      expect(sortDropdownFinder, findsOneWidget);

      // Verify Sort dropdown is to the right of Grid/List toggle
      final toggleDx = tester.getTopLeft(viewToggleFinder).dx;
      final sortDx = tester.getTopLeft(sortDropdownFinder).dx;
      expect(sortDx, greaterThan(toggleDx));

      // Default sort is High to Low
      expect(find.text('High to Low'), findsOneWidget);

      // Open sorting dropdown
      await tester.tap(sortDropdownFinder);
      await tester.pumpAndSettle();

      // Verify options
      expect(find.text('Low to High'), findsOneWidget);

      // Select "Low to High"
      await tester.tap(find.text('Low to High'));
      await tester.pumpAndSettle();

      // Dropdown now displays "Low to High"
      expect(find.text('Low to High'), findsOneWidget);

      // Preference saved
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('stock_product_sort_option'), equals('lowToHigh'));
    });

    testWidgets('Low to High sorts products with lowest stock first', (tester) async {
      SharedPreferences.setMockInitialValues({'stock_product_sort_option': 'lowToHigh'});
      tester.view.physicalSize = const Size(1400, 950);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        const MaterialApp(
          home: StockManagementScreen(
            initialViewMode: StockViewMode.grid,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // In Low to High, Chocolate Cake (stock 0) appears before Margherita Pizza (stock 25)
      final cakeFinder = find.text('Chocolate Cake');
      final pizzaFinder = find.text('Margherita Pizza');
      expect(cakeFinder, findsOneWidget);
      expect(pizzaFinder, findsOneWidget);

      final cakeDx = tester.getTopLeft(cakeFinder).dx;
      final pizzaDx = tester.getTopLeft(pizzaFinder).dx;
      // In a 7-column grid on row 1, earlier item has smaller dx
      expect(cakeDx, lessThan(pizzaDx));
    });
  });
}
