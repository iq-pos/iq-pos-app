import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:flutter_frontend/constants/app_constants.dart';
import 'package:flutter_frontend/data/business_details_sqlite.dart';
import 'package:flutter_frontend/data/floor_table_cache.dart';
import 'package:flutter_frontend/data/floor_table_repository.dart';
import 'package:flutter_frontend/models/business_module_config.dart';
import 'package:flutter_frontend/models/user_model.dart';
import 'package:flutter_frontend/screens/main_screen.dart';
import 'package:flutter_frontend/services/business_module_service.dart';
import 'package:flutter_frontend/services/cash_float_service.dart';
import 'package:flutter_frontend/services/settings_service.dart';
import 'package:flutter_frontend/state/floor_plan_state.dart';
import 'package:flutter_frontend/state/product_catalog.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  GoogleFonts.config.allowRuntimeFetching = false;

  late List<String> requestedUrls;

  setUp(() async {
    requestedUrls = [];

    BusinessModuleService.instance.setMockConfig(
      BusinessModuleConfig(
        businessId: '001',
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

    SettingsService.setMockSqliteDb(null);
    SettingsService.instance.resetSyncInFlight();
    FloorTableRepository.instance.cache = InMemoryFloorTableCache();
    BusinessDetailsSqlite.inMemoryOnly = true;

    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    await prefs.clear();
    await prefs.setString(AppConstants.prefToken, 'valid_mock_jwt_token');
    await prefs.setString(
      AppConstants.prefUser,
      jsonEncode(
        UserModel(
          id: 1,
          businessId: '001',
          companyName: 'Test Restaurant',
          username: 'admin001',
          email: 'admin001@example.com',
          role: 'Admin',
        ).toJson(),
      ),
    );
    // Pre-populate locally stored settings (SQLite / SharedPreferences)
    await prefs.setInt(SettingsService.prefGridColumnsKey, 5);
    await prefs.setDouble(SettingsService.prefTaxKey, 8.5);
    await prefs.setBool(SettingsService.prefRoundOffEnabledKey, true);
    await prefs.setString(SettingsService.prefRoundOffTypeKey, 'Round Up');
    await prefs.setDouble(SettingsService.prefRoundOffValueKey, 0.10);
    await prefs.setBool(SettingsService.prefShowProductImagesKey, true);
    await prefs.setBool(SettingsService.prefShowPrintQrCartKey, true);

    final mockClient = MockClient((request) async {
      requestedUrls.add(request.url.path);

      if (request.url.path.contains('/api/settings/sync')) {
        return http.Response(
          jsonEncode({
            'success': true,
            'settings': {
              'tax_percentage': '8.5',
              'product_grid_columns': '5',
              'round_off_enabled': 'true',
              'round_off_type': 'Round Up',
              'round_off_value': '0.10',
              'show_print_qr_cart': 'true',
              'show_product_images': 'true',
            },
            'floors': [],
            'tables': [],
            'payment_methods': [],
            'lan_printers': [],
          }),
          200,
        );
      }

      if (request.url.path == '/api/settings') {
        return http.Response(
          jsonEncode({
            'success': true,
            'settings': {
              'tax_percentage': '8.5',
              'show_print_qr_cart': 'true',
              'smart_ordering_base_url': 'https://iq-smart-ordering.vercel.app',
              'register_with_password': 'false',
            },
          }),
          200,
        );
      }

      if (request.url.path.contains('/api/orders')) {
        return http.Response('{"success": true, "orders": []}', 200);
      }

      if (request.url.path.contains('/api/cash-float')) {
        return http.Response('{"success": true, "status": "closed"}', 200);
      }

      return http.Response('{"success": true}', 200);
    });

    SettingsService.instance.client = mockClient;
    BusinessModuleService.instance.client = mockClient;
    CashFloatService.instance.client = mockClient;
  });

  tearDown(() {
    BusinessModuleService.instance.resetToDefault();
    BusinessDetailsSqlite.inMemoryOnly = false;
  });

  Future<void> settle(WidgetTester tester, {int ticks = 15}) async {
    await tester.pump();
    for (var i = 0; i < ticks; i++) {
      await tester.pump(const Duration(milliseconds: 60));
    }
    tester.takeException();
  }

  group('Issue: Unnecessary Settings API Call during Screen Navigation', () {
    test(
      'Settings getters retrieve directly from local storage without hitting network',
      () async {
        // Clear any recorded calls
        requestedUrls.clear();

        // Retrieve settings directly using SettingsService getters
        final tax = await SettingsService.instance.getTaxPercentage();
        final roundOff = await SettingsService.instance.getRoundOffSettings();
        final cols = await SettingsService.instance.getProductGridColumns();
        final showImages = await SettingsService.instance.getShowProductImages();
        final showQr = await SettingsService.instance.getShowPrintQrInCart();
        final fpMode = await SettingsService.instance.getFloorPlanMode();
        final tableView = await SettingsService.instance.getDineInTableView();

        expect(tax, equals(8.5));
        expect(roundOff.enabled, isTrue);
        expect(roundOff.type, equals('Round Up'));
        expect(roundOff.value, equals(0.10));
        expect(cols, equals(5));
        expect(showImages, isTrue);
        expect(showQr, isTrue);
        expect(fpMode, equals(SettingsService.kFloorPlanModeFixed));
        expect(tableView, equals(SettingsService.kDineInViewGrid));

        // ZERO network calls made for reading settings
        final settingsApiRequests = requestedUrls.where((u) => u.contains('/api/settings')).toList();
        expect(
          settingsApiRequests,
          isEmpty,
          reason: 'Retrieving settings data directly from local storage must not make Settings API requests.',
        );
      },
    );

    testWidgets(
      'Navigating between Dine-In and Quick Sale does NOT call the Settings API',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        // Ensure catalogs and floor plans are preloaded as they would be after app startup
        await ProductCatalog.instance.ensureLoaded();
        await FloorPlanState.instance.ensureLoaded();

        // Clear request list before navigation begins
        requestedUrls.clear();

        // 1. Mount MainScreen initially on Quick Sale
        await tester.pumpWidget(
          const MaterialApp(
            home: MainScreen(),
          ),
        );
        await settle(tester);

        // Verify Quick Sale is displayed
        expect(find.text('Quick Sale'), findsWidgets);

        // Ensure no Settings API requests happened during initial Quick Sale mount
        var settingsCallsDuringQuickSale = requestedUrls.where((u) => u.contains('/api/settings')).toList();
        expect(
          settingsCallsDuringQuickSale,
          isEmpty,
          reason: 'Mounting Quick Sale should not trigger Settings API call',
        );

        // 2. Navigate to Dine In screen via Sidebar / Navigation
        final dineInButton = find.text('Dine In');
        expect(dineInButton, findsWidgets);
        await tester.tap(dineInButton.first);
        await settle(tester);

        // Verify Dine In is displayed
        expect(find.text('Dine In'), findsWidgets);

        // Verify Settings API was NOT called when switching to Dine In
        var settingsCallsAfterDineIn = requestedUrls.where((u) => u.contains('/api/settings')).toList();
        expect(
          settingsCallsAfterDineIn,
          isEmpty,
          reason: 'Navigating to Dine In must not call the Settings API',
        );

        // 3. Navigate back to Quick Sale screen
        final quickSaleButton = find.text('Quick Sale');
        await tester.tap(quickSaleButton.first);
        await settle(tester);

        // Verify Settings API was NOT called when switching back to Quick Sale
        var settingsCallsAfterQuickSale = requestedUrls.where((u) => u.contains('/api/settings')).toList();
        expect(
          settingsCallsAfterQuickSale,
          isEmpty,
          reason: 'Navigating back to Quick Sale must not call the Settings API',
        );

        // 4. Navigate to Dine In once more to verify repeated navigation
        await tester.tap(dineInButton.first);
        await settle(tester);

        // Verify Settings API was STILL NOT called across multiple navigations
        var totalSettingsCalls = requestedUrls.where((u) => u.contains('/api/settings')).toList();
        expect(
          totalSettingsCalls,
          isEmpty,
          reason: 'Switching repeatedly between Dine In and Quick Sale must issue zero Settings API calls',
        );
      },
    );

    test(
      'Settings API is ONLY called when explicitly requested for sync or refresh',
      () async {
        requestedUrls.clear();

        // Explicit syncSettings call (e.g. Header Refresh button, Settings screen sync, or initial sync)
        final syncResult = await SettingsService.instance.syncSettings();
        expect(syncResult['success'], isTrue);

        final syncCalls = requestedUrls.where((u) => u.contains('/api/settings/sync')).toList();
        expect(syncCalls, hasLength(1), reason: 'Settings API should only be called during explicit syncSettings()');
      },
    );
  });
}
