import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:flutter_frontend/constants/app_constants.dart';
import 'package:flutter_frontend/data/product_cache.dart';
import 'package:flutter_frontend/data/product_repository.dart';
import 'package:flutter_frontend/models/user_model.dart';
import 'package:flutter_frontend/services/category_service.dart';
import 'package:flutter_frontend/services/image_sync_service.dart';
import 'package:flutter_frontend/services/product_service.dart';
import 'package:flutter_frontend/services/settings_service.dart';
import 'package:flutter_frontend/state/floor_plan_state.dart';
import 'package:flutter_frontend/state/product_catalog.dart';
import 'package:flutter_frontend/utils/api_error_helper.dart';
import 'package:flutter_frontend/widgets/api_error_toaster.dart';
import 'package:flutter_frontend/widgets/refresh_products_button.dart';

const _testUser = UserModel(
  id: 1,
  businessId: '100',
  companyName: 'Test Diner',
  username: 'Alex Manager',
  email: 'alex@test.com',
  phone: '1234567890',
  industry: 'Restaurant',
  role: 'Admin',
);

void main() {
  late List<Uri> interceptedRequests;
  late Completer<void>? requestGate;
  late bool failSettings;

  setUp(() async {
    ApiErrorToaster.resetForTest();
    SettingsService.setMockSqliteDb(null);
    interceptedRequests = [];
    requestGate = null;
    failSettings = false;

    final mockClient = MockClient((request) async {
      interceptedRequests.add(request.url);
      if (requestGate != null) {
        await requestGate!.future;
      }
      final path = request.url.path;

      if (path.startsWith('/api/settings/sync')) {
        if (failSettings) {
          return http.Response(
            jsonEncode({'success': false, 'message': 'Settings sync service offline'}),
            200,
            headers: {'content-type': 'application/json'},
          );
        }
        return http.Response(
          jsonEncode({
            'success': true,
            'synced_at': '2026-11-20T19:30:00Z',
            'tax_percentage': '8.5',
            'round_off_enabled': true,
            'round_off_type': 'Round Up',
            'round_off_value': 1.0,
            'settings': {
              'tax_percentage': '8.5',
              'round_off_enabled': '1',
              'round_off_type': 'Round Up',
              'round_off_value': '1.0',
            },
            'floors': [
              {'id': 1, 'name': 'First Floor', 'table_count': 2},
            ],
            'tables': [
              {
                'id': 1,
                'floor_id': 1,
                'floor_name': 'First Floor',
                'table_name': 'Table 1',
                'status': 'Available',
              },
            ],
            'payment_methods': [
              {'id': 1, 'name': 'Cash', 'status': 'Active'},
              {'id': 2, 'name': 'Card', 'status': 'Active'},
            ],
            'lan_printers': [],
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }

      if (path.startsWith('/api/categories')) {
        return http.Response(
          jsonEncode({
            'success': true,
            'categories': [
              {'id': 1, 'name': 'Mains', 'status': 'Active'},
            ],
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }

      if (path.startsWith('/api/products')) {
        return http.Response(
          jsonEncode({
            'success': true,
            'products': [
              {
                'id': 101,
                'name': 'Paneer Butter Masala',
                'price': 12.5,
                'status': 'Active',
                'stock_status': 'InStock',
                'category_id': 1,
                'category_name': 'Mains',
                'product_type': 'normal',
              },
            ],
            'pagination': {'total': 1, 'page': 1, 'limit': 500, 'totalPages': 1},
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }

      return http.Response('{"success":false}', 404);
    });

    ProductService.instance.client = mockClient;
    CategoryService.instance.client = mockClient;
    SettingsService.instance.client = mockClient;
    ProductRepository.instance.cache = InMemoryProductCache();

    SharedPreferences.setMockInitialValues({
      AppConstants.prefToken: 'test-jwt-token',
      AppConstants.prefUser: _testUser.toJsonString(),
      SettingsService.prefTaxKey: 5.0,
    });

    ImageSyncService.setImagesDirPath(
      Directory.systemTemp.createTempSync('refresh_test_img').path,
    );
    await ProductCatalog.instance.resetForTests();
    await FloorPlanState.instance.resetForTests();
    ProductCatalog.instance.resolveBusinessId = () async => '100';
  });

  Future<void> pumpRefreshWidget(WidgetTester tester) async {
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(800, 600);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: Center(
            child: RefreshProductsButton(showLabel: true),
          ),
        ),
      ),
    );
    await tester.pump();
  }

  testWidgets('clicking Header Refresh button triggers both Product Sync and Settings Sync together',
      (tester) async {
    requestGate = Completer<void>();
    await pumpRefreshWidget(tester);

    expect(find.byType(RefreshProductsButton), findsOneWidget);
    expect(find.text('Refresh'), findsOneWidget);

    // Initial SharedPreferences tax value before sync
    final prefsBefore = await SharedPreferences.getInstance();
    expect(prefsBefore.getDouble(SettingsService.prefTaxKey), 5.0);

    // Tap Refresh button
    await tester.tap(find.byType(RefreshProductsButton));
    await tester.pump();

    // Verify loading label while in-flight
    expect(find.text('Refreshing…'), findsOneWidget);

    // Release gate to let requests finish
    requestGate!.complete();

    // Settle all async futures
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    // Verify both endpoints were called
    final productCalls = interceptedRequests
        .where((u) => u.path.startsWith('/api/products'))
        .toList();
    final settingsCalls = interceptedRequests
        .where((u) => u.path.startsWith('/api/settings/sync'))
        .toList();

    expect(productCalls, isNotEmpty, reason: 'Product Sync API should have been called');
    expect(settingsCalls, isNotEmpty, reason: 'Settings Sync API should have been called');

    // Verify product catalog received items
    expect(ProductCatalog.instance.products.length, 1);
    expect(ProductCatalog.instance.products.first.name, 'Paneer Butter Masala');

    // Verify synchronized settings were saved in SharedPreferences using existing logic
    final prefsAfter = await SharedPreferences.getInstance();
    expect(prefsAfter.getDouble(SettingsService.prefTaxKey), 8.5);
    expect(prefsAfter.getDouble(SettingsService.prefSyncedTaxKey), 8.5);
    expect(prefsAfter.getBool(SettingsService.prefSyncedRoundOffEnabledKey), isTrue);
    expect(prefsAfter.getString(SettingsService.prefSyncedRoundOffTypeKey), 'Round Up');
    expect(prefsAfter.getString(SettingsService.prefSyncedSettingsAt), isNotNull);

    // Verify snackbar displays combined success message
    expect(find.text('Products and settings updated.'), findsOneWidget);
    expect(find.text('Refresh'), findsOneWidget);
  });

  testWidgets('shows standardized left-side error toaster when settings sync fails',
      (tester) async {
    addTearDown(ApiErrorToaster.resetForTest);
    failSettings = true;
    await pumpRefreshWidget(tester);

    await tester.tap(find.byType(RefreshProductsButton));
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    expect(find.byKey(const Key('api_error_toaster')), findsOneWidget);
    expect(find.text(ApiErrorHelper.standardErrorMessage), findsOneWidget);
    expect(find.text('Refresh'), findsOneWidget);
  });
}
