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
import 'package:flutter_frontend/data/product_cache.dart';
import 'package:flutter_frontend/data/product_repository.dart';
import 'package:flutter_frontend/models/business_module_config.dart';
import 'package:flutter_frontend/models/user_model.dart';
import 'package:flutter_frontend/screens/category_screen.dart';
import 'package:flutter_frontend/screens/inventory_screen.dart';
import 'package:flutter_frontend/screens/settings_screen.dart';
import 'package:flutter_frontend/services/business_module_service.dart';
import 'package:flutter_frontend/services/category_service.dart';
import 'package:flutter_frontend/services/floor_table_service.dart';
import 'package:flutter_frontend/services/product_service.dart';
import 'package:flutter_frontend/services/settings_service.dart';
import 'package:flutter_frontend/state/floor_plan_state.dart';
import 'package:flutter_frontend/state/product_catalog.dart';
import 'package:flutter_frontend/utils/api_error_helper.dart';
import 'package:flutter_frontend/widgets/api_error_toaster.dart';
import 'package:flutter_frontend/widgets/category_dialog.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final testUser = UserModel(
    id: 1,
    username: 'manager',
    email: 'manager@example.com',
    phone: '9999999999',
    companyName: 'Test Bistro',
    industry: 'Restaurant',
    businessId: '100',
    role: 'admin',
  );

  Finder textFieldByHint(String hint) => find.byWidgetPredicate(
        (w) => w is TextField && w.decoration?.hintText == hint,
      );

  setUp(() async {
    SettingsService.setMockSqliteDb(null);
    SettingsService.instance.resetSyncInFlight();
    ProductRepository.instance.cache = InMemoryProductCache();
    FloorTableRepository.instance.cache = InMemoryFloorTableCache();
    await ProductCatalog.instance.resetForTests();
    await FloorPlanState.instance.resetForTests();
    ProductCatalog.instance.resolveBusinessId = () async => '100';
    FloorPlanState.instance.resolveBusinessId = () async => '100';
    BusinessModuleService.instance.setMockConfig(
      BusinessModuleConfig(
        businessId: '100',
        moduleDineIn: true,
        moduleQuickSale: true,
        moduleAnalyticsDashboard: true,
        modulePrinters: true,
        moduleBarcode: true,
        moduleEmailConfiguration: true,
        moduleStockManagement: true,
        moduleSmartOrdering: true,
      ),
    );

    SharedPreferences.setMockInitialValues({
      AppConstants.prefToken: 'test-token',
      AppConstants.prefUser: testUser.toJsonString(),
      SettingsService.prefTaxKey: 5.0,
      SettingsService.prefSyncedTaxKey: 5.0,
      SettingsService.prefGridColumnsKey: 4,
    });
    ApiErrorToaster.resetForTest();
  });

  tearDown(() {
    ApiErrorToaster.resetForTest();
    BusinessModuleService.instance.resetToDefault();
  });

  group('ApiErrorHelper classification & sanitization', () {
    test('classifies ClientException / SocketException as offline without leaking raw message', () {
      final res1 = ApiErrorHelper.fromException(
        http.ClientException('SocketException: Failed host lookup: api.example.com'),
      );
      expect(res1['success'], isFalse);
      expect(res1['offline'], isTrue);
      expect(res1['errorType'], 'offline');
      expect(res1['message'].toString(), isNot(contains('ClientException')));
      expect(res1['message'].toString(), isNot(contains('SocketException')));

      final res2 = ApiErrorHelper.fromException(
        const SocketException('Network is unreachable'),
      );
      expect(res2['offline'], isTrue);
      expect(ApiErrorHelper.classifyResult(res2), ApiErrorKind.offline);
    });

    test('classifies HTTP 500, HTML error pages, and SQL errors as apiError without leaking technical details', () {
      final res500 = ApiErrorHelper.fromHttpResponse(
        http.Response(
          jsonEncode({'success': false, 'message': 'ER_BAD_FIELD_ERROR: Unknown col'}),
          500,
        ),
      );
      expect(res500['success'], isFalse);
      expect(res500['offline'], isFalse);
      expect(res500['errorType'], 'api_error');
      expect(res500['message'], ApiErrorHelper.somethingWentWrongMessage);

      final resHtml = ApiErrorHelper.fromHttpResponse(
        http.Response('<html><body>502 Bad Gateway</body></html>', 502),
      );
      expect(resHtml['success'], isFalse);
      expect(resHtml['offline'], isFalse);
      expect(resHtml['message'], ApiErrorHelper.somethingWentWrongMessage);
    });

    test('preserves safe non-technical business messages on 4xx while classifying cleanly', () {
      final res409 = ApiErrorHelper.fromHttpResponse(
        http.Response(
          jsonEncode({
            'success': false,
            'message': 'SKU "CHK-01" is already used by "Burger".',
          }),
          409,
        ),
      );
      expect(res409['success'], isFalse);
      expect(res409['message'], contains('already used by'));
    });
  });

  group('Category Management Error Popups', () {
    testWidgets('shows Internet Connection Not Available on offline submit, Something Went Wrong on API failure, and success message when saved', (tester) async {
      tester.view.devicePixelRatio = 1.0;
      tester.view.physicalSize = const Size(1500, 950);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      var mode = 'offline';
      final client = MockClient((req) async {
        if (req.method == 'GET' && req.url.path.startsWith('/api/categories')) {
          return http.Response(
            jsonEncode({'success': true, 'categories': []}),
            200,
          );
        }
        if (req.method == 'GET' && req.url.path.startsWith('/api/products')) {
          return http.Response(
            jsonEncode({'success': true, 'products': [], 'categories': []}),
            200,
          );
        }
        if (req.method == 'POST' && req.url.path.endsWith('/api/categories')) {
          if (mode == 'offline') {
            throw http.ClientException(
              'ClientException with SocketException: Failed host lookup',
            );
          }
          if (mode == 'api_error') {
            return http.Response(
              jsonEncode({'success': false, 'message': 'SQLSTATE[42S22] raw error'}),
              500,
            );
          }
          return http.Response(
            jsonEncode({
              'success': true,
              'message': 'Category added successfully!',
              'category': {
                'id': 11,
                'name': 'Mocktails',
                'description': 'Fresh drinks',
                'status': 'Active',
              },
            }),
            201,
          );
        }
        return http.Response('{"success":true}', 200);
      });

      CategoryService.instance.client = client;
      ProductService.instance.client = client;

      await tester.pumpWidget(const MaterialApp(home: Scaffold(body: CategoryScreen())));
      await tester.pumpAndSettle();

      // Open Add Category popup and enter Category Name
      await tester.tap(find.text('Add Category'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.descendant(
          of: find.byType(CategoryDialog),
          matching: find.byType(TextFormField).first,
        ),
        'Mocktails',
      );
      await tester.pump();

      final dialogSubmitBtn = find.descendant(
        of: find.byType(CategoryDialog),
        matching: find.widgetWithText(ElevatedButton, 'Add Category'),
      );

      // 1. Offline -> standardized left-side slider toaster
      mode = 'offline';
      await tester.tap(dialogSubmitBtn);
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('api_error_toaster')), findsOneWidget);
      expect(find.text(ApiErrorHelper.internetUnavailableMessage), findsOneWidget);
      expect(find.textContaining('ClientException'), findsNothing);
      expect(find.textContaining('SocketException'), findsNothing);

      // Dismiss toaster — form stays open with user's typed text
      await tester.tap(find.byKey(const Key('api_error_toaster_close')));
      await tester.pumpAndSettle();
      expect(find.text('Add New Category'), findsOneWidget);

      // 2. API failure -> standardized left-side slider toaster
      mode = 'api_error';
      await tester.tap(dialogSubmitBtn);
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('api_error_toaster')), findsOneWidget);
      expect(find.text(ApiErrorHelper.standardErrorMessage), findsOneWidget);
      expect(find.textContaining('SQLSTATE'), findsNothing);
      expect(find.textContaining('ClientException'), findsNothing);

      await tester.tap(find.byKey(const Key('api_error_toaster_close')));
      await tester.pumpAndSettle();

      // 3. Success -> closes dialog and shows success message
      mode = 'success';
      await tester.tap(dialogSubmitBtn);
      await tester.pumpAndSettle();

      expect(find.text('Add New Category'), findsNothing);
      expect(find.text('Category added successfully!'), findsOneWidget);
    });
  });

  group('Product Inventory Error Popups', () {
    testWidgets('shows Internet Connection Not Available on offline submit, Something Went Wrong on API failure, and success message when saved', (tester) async {
      tester.view.devicePixelRatio = 1.0;
      tester.view.physicalSize = const Size(1500, 950);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      var mode = 'offline';
      final client = MockClient((req) async {
        if (req.method == 'GET' && req.url.path.startsWith('/api/categories')) {
          return http.Response(
            jsonEncode({
              'success': true,
              'categories': [
                {'id': 1, 'name': 'Mains', 'status': 'Active'},
              ],
            }),
            200,
          );
        }
        if (req.method == 'GET' && req.url.path.startsWith('/api/products')) {
          return http.Response(
            jsonEncode({
              'success': true,
              'products': [],
              'categories': [
                {'id': 1, 'name': 'Mains', 'status': 'Active'},
              ],
            }),
            200,
          );
        }
        if (req.method == 'POST' && req.url.path.endsWith('/api/products')) {
          if (mode == 'offline') {
            throw http.ClientException('Connection refused');
          }
          if (mode == 'api_error') {
            return http.Response(
              jsonEncode({
                'success': false,
                'message': 'SequelizeDatabaseError: internal failure',
              }),
              500,
            );
          }
          return http.Response(
            jsonEncode({
              'success': true,
              'message': 'Product added successfully!',
              'product': {
                'id': 25,
                'name': 'Truffle Fries',
                'price': 9.5,
                'category_id': 1,
                'category_name': 'Mains',
                'status': 'Active',
                'stock_status': 'InStock',
                'product_type': 'normal',
                'modifiers': [],
                'combo_items': [],
              },
            }),
            201,
          );
        }
        return http.Response('{"success":true}', 200);
      });

      CategoryService.instance.client = client;
      ProductService.instance.client = client;

      await tester.pumpWidget(const MaterialApp(home: Scaffold(body: InventoryScreen())));
      await tester.pumpAndSettle();

      // Open Add Product drawer and enter details
      await tester.tap(find.text('Add Product'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Normal Product'));
      await tester.pumpAndSettle();

      await tester.enterText(textFieldByHint('e.g. Deluxe Burger Combo'), 'Truffle Fries');
      await tester.enterText(textFieldByHint('0.00'), '9.50');
      await tester.pump();

      // 1. Offline -> standardized left-side slider toaster
      mode = 'offline';
      final saveBtn = find.widgetWithText(ElevatedButton, 'Save Product');
      await tester.ensureVisible(saveBtn);
      await tester.tap(saveBtn);
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('api_error_toaster')), findsOneWidget);
      expect(find.text(ApiErrorHelper.internetUnavailableMessage), findsOneWidget);
      expect(find.textContaining('ClientException'), findsNothing);

      await tester.tap(find.byKey(const Key('api_error_toaster_close')));
      await tester.pumpAndSettle();

      // 2. API failure -> standardized left-side slider toaster
      mode = 'api_error';
      await tester.tap(saveBtn);
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('api_error_toaster')), findsOneWidget);
      expect(find.text(ApiErrorHelper.standardErrorMessage), findsOneWidget);
      expect(find.textContaining('SequelizeDatabaseError'), findsNothing);

      await tester.tap(find.byKey(const Key('api_error_toaster_close')));
      await tester.pumpAndSettle();

      // 3. Success -> closes drawer and shows success message
      mode = 'success';
      await tester.tap(saveBtn);
      await tester.pumpAndSettle();

      expect(find.text('Product added successfully!'), findsOneWidget);
    });
  });

  group('Settings Screen Error Popups', () {
    Future<void> pumpSettingsScreen(WidgetTester tester) async {
      tester.view.devicePixelRatio = 1.0;
      tester.view.physicalSize = const Size(1500, 1200);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(const MaterialApp(home: Scaffold(body: SettingsScreen())));
      await tester.pumpAndSettle();
    }

    testWidgets('Settings Tax Rate submit shows friendly popups for offline/API error and success on recovery', (tester) async {
      var mode = 'offline';
      final client = MockClient((req) async {
        if (req.method == 'POST' && req.url.path.endsWith('/api/settings')) {
          if (mode == 'offline') {
            throw http.ClientException(
              'ClientException with SocketException: Failed host lookup',
            );
          }
          if (mode == 'api_error') {
            return http.Response('<html>500 Error</html>', 500);
          }
          return http.Response(jsonEncode({'success': true, 'message': 'Saved'}), 200);
        }
        return http.Response(
          jsonEncode({
            'success': true,
            'settings': {'tax_percentage': '5.0'},
            'floors': [],
            'tables': [],
          }),
          200,
        );
      });

      SettingsService.instance.client = client;
      FloorTableService.instance.client = client;

      await pumpSettingsScreen(tester);

      final taxField = find.widgetWithText(TextFormField, '5.0');
      await tester.enterText(taxField, '8.0');
      await tester.pump();

      // 1. Offline -> standardized left-side slider toaster
      mode = 'offline';
      final saveTaxBtn = find.widgetWithText(ElevatedButton, 'Save Tax Rate');
      await tester.ensureVisible(saveTaxBtn);
      await tester.tap(saveTaxBtn);
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('api_error_toaster')), findsOneWidget);
      expect(find.text(ApiErrorHelper.internetUnavailableMessage), findsOneWidget);
      expect(find.textContaining('ClientException'), findsNothing);
      await tester.tap(find.byKey(const Key('api_error_toaster_close')));
      await tester.pumpAndSettle();

      // 2. API failure -> standardized left-side slider toaster
      mode = 'api_error';
      await tester.tap(saveTaxBtn);
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('api_error_toaster')), findsOneWidget);
      expect(find.text(ApiErrorHelper.standardErrorMessage), findsOneWidget);
      await tester.tap(find.byKey(const Key('api_error_toaster_close')));
      await tester.pumpAndSettle();

      // 3. Success -> shows saved confirmation
      mode = 'success';
      await tester.tap(saveTaxBtn);
      await tester.pumpAndSettle();

      expect(find.textContaining('Tax rate saved — 8.0%.'), findsOneWidget);
    });

    testWidgets('Settings Floor Create popup shows friendly popups for offline/API error and success on recovery', (tester) async {
      var mode = 'offline';
      final client = MockClient((req) async {
        if (req.method == 'POST' && req.url.path.contains('/api/floors')) {
          if (mode == 'offline') {
            throw http.ClientException('Network is unreachable');
          }
          if (mode == 'api_error') {
            return http.Response(
              jsonEncode({'success': false, 'message': 'ER_DB_FAILURE'}),
              500,
            );
          }
          return http.Response(
            jsonEncode({
              'success': true,
              'floor': {'id': 7, 'name': 'Terrace', 'table_count': 0},
            }),
            201,
          );
        }
        return http.Response(
          jsonEncode({'success': true, 'floors': [], 'tables': []}),
          200,
        );
      });

      SettingsService.instance.client = client;
      FloorTableService.instance.client = client;

      await pumpSettingsScreen(tester);

      // Navigate to Floor & Table Management category
      await tester.tap(find.text('Floor & Table Management'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Create Floor'));
      await tester.pumpAndSettle();

      await tester.enterText(textFieldByHint('Floor name'), 'Terrace');
      await tester.pump();

      final submitBtn = find.widgetWithText(ElevatedButton, 'Create Floor').last;

      // 1. Offline
      mode = 'offline';
      await tester.tap(submitBtn);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('api_error_toaster')), findsOneWidget);
      expect(find.text(ApiErrorHelper.internetUnavailableMessage), findsOneWidget);
      expect(find.textContaining('ClientException'), findsNothing);
      await tester.tap(find.byKey(const Key('api_error_toaster_close')));
      await tester.pumpAndSettle();

      // 2. API failure
      mode = 'api_error';
      await tester.tap(submitBtn);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('api_error_toaster')), findsOneWidget);
      expect(find.text(ApiErrorHelper.standardErrorMessage), findsOneWidget);
      expect(find.textContaining('ER_DB_FAILURE'), findsNothing);
      await tester.tap(find.byKey(const Key('api_error_toaster_close')));
      await tester.pumpAndSettle();

      // 3. Success
      mode = 'success';
      await tester.tap(submitBtn);
      await tester.pumpAndSettle();

      expect(find.text('Create New Floor'), findsNothing);
      expect(find.text('Floor "Terrace" created successfully.'), findsOneWidget);
    });

    testWidgets('Settings Smart Ordering save shows friendly popups for offline/API error and success on recovery', (tester) async {
      var mode = 'offline';
      final client = MockClient((req) async {
        if (req.method == 'POST' && req.url.path.endsWith('/api/settings')) {
          if (mode == 'offline') {
            throw http.ClientException('Failed host lookup');
          }
          if (mode == 'api_error') {
            return http.Response('{"success":false,"message":"ER_BAD_FIELD_ERROR"}', 500);
          }
          return http.Response('{"success":true,"message":"Saved"}', 200);
        }
        return http.Response('{"success":true,"floors":[],"tables":[]}', 200);
      });

      SettingsService.instance.client = client;
      FloorTableService.instance.client = client;

      await pumpSettingsScreen(tester);

      await tester.tap(find.text('Smart Ordering & Customer Settings'));
      await tester.pumpAndSettle();

      await tester.enterText(
        textFieldByHint('e.g. https://iq-smart-ordering.vercel.app'),
        'https://order.example.com',
      );
      await tester.pump();

      final saveBtn = find.widgetWithText(ElevatedButton, 'Save Smart Ordering Settings');

      // 1. Offline
      mode = 'offline';
      await tester.tap(saveBtn);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('api_error_toaster')), findsOneWidget);
      expect(find.text(ApiErrorHelper.internetUnavailableMessage), findsOneWidget);
      expect(find.textContaining('ClientException'), findsNothing);
      await tester.tap(find.byKey(const Key('api_error_toaster_close')));
      await tester.pumpAndSettle();

      // 2. API failure
      mode = 'api_error';
      await tester.tap(saveBtn);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('api_error_toaster')), findsOneWidget);
      expect(find.text(ApiErrorHelper.standardErrorMessage), findsOneWidget);
      await tester.tap(find.byKey(const Key('api_error_toaster_close')));
      await tester.pumpAndSettle();

      // 3. Success
      mode = 'success';
      await tester.tap(saveBtn);
      await tester.pumpAndSettle();
      expect(find.text('Smart Ordering settings saved successfully.'), findsOneWidget);
    });
  });
}
