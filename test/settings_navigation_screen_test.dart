import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:flutter_frontend/models/business_module_config.dart';
import 'package:flutter_frontend/screens/settings_screen.dart';
import 'package:flutter_frontend/services/business_module_service.dart';
import 'package:flutter_frontend/services/floor_table_service.dart';
import 'package:flutter_frontend/services/settings_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  GoogleFonts.config.allowRuntimeFetching = false;

  setUp(() {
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
    SharedPreferences.setMockInitialValues({
      SettingsService.prefGridColumnsKey: 4,
      SettingsService.prefTaxKey: 5.0,
      SettingsService.prefOdsGridColumnsKey: 4,
      SettingsService.prefKdsGridColumnsKey: 1,
      SettingsService.prefKdsOrientationKey: 'Vertical',
      SettingsService.prefRoundOffEnabledKey: true,
      SettingsService.prefRoundOffTypeKey: 'Round Up',
      SettingsService.prefRoundOffValueKey: 0.05,
    });

    final client = MockClient((request) async {
      return http.Response(
        jsonEncode({
          'success': true,
          'settings': {
            'tax_percentage': '5.0',
            'product_grid_columns': '4',
            'ods_card_grid_columns': '4',
            'kds_card_grid_columns': '1',
            'kds_orientation': 'Vertical',
            'round_off_enabled': 'true',
            'round_off_type': 'Round Up',
            'round_off_value': '0.05',
            'show_product_images': 'true',
            'register_with_password': 'false',
            'smart_ordering_base_url': 'https://iq-smart-ordering.vercel.app',
            'report_recipient_email': 'manager@restaurant.com',
          },
          'floors': [],
          'tables': [],
        }),
        200,
      );
    });

    SettingsService.instance.client = client;
    FloorTableService.instance.client = client;
  });

  tearDown(() {
    BusinessModuleService.instance.resetToDefault();
  });

  Future<void> settle(WidgetTester tester, {int ticks = 15}) async {
    await tester.pump();
    for (var i = 0; i < ticks; i++) {
      await tester.pump(const Duration(milliseconds: 80));
    }
    tester.takeException();
  }

  Widget createSettingsScreenWidget({Size size = const Size(1280, 900), SettingsCategory? initialCategory}) {
    return MaterialApp(
      home: Scaffold(
        body: MediaQuery(
          data: MediaQueryData(size: size),
          child: initialCategory != null
              ? SettingsScreen(initialCategory: initialCategory)
              : const SettingsScreen(),
        ),
      ),
    );
  }

  group('Settings & POS Configuration - Card-Based Navigation & Category Separation', () {
    testWidgets('renders right-side navigation section with all 6 category cards on wide screen', (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      await tester.pumpWidget(createSettingsScreenWidget());
      await settle(tester);

      // Navigation section header on the right
      expect(find.text('Settings Categories'), findsOneWidget);
      expect(find.text('Select a section to configure'), findsOneWidget);

      // Verify all 6 categories are present in the navigation section
      expect(find.byKey(const ValueKey('nav_card_syncSettings')), findsOneWidget);
      expect(find.byKey(const ValueKey('nav_card_gridLayout')), findsOneWidget);
      expect(find.byKey(const ValueKey('nav_card_printReceiptSettings')), findsOneWidget);
      expect(find.byKey(const ValueKey('nav_card_floorTableManagement')), findsOneWidget);
      expect(find.byKey(const ValueKey('nav_card_smartOrdering')), findsOneWidget);
      expect(find.byKey(const ValueKey('nav_card_emailSettings')), findsOneWidget);
    });

    testWidgets('default category is Sync Settings and includes Tax Percentage and Round-Off Settings', (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      await tester.pumpWidget(createSettingsScreenWidget());
      await settle(tester);

      // Under Sync Settings:
      // 1. Sync Settings card
      expect(find.text('Sync Settings Now'), findsOneWidget);
      // 2. Tax Percentage Settings moved into Sync Settings
      expect(find.text('Tax Percentage Settings'), findsOneWidget);
      // 3. Round-Off Settings moved into Sync Settings
      expect(find.text('Round-Off Settings'), findsOneWidget);

      // Other sections should NOT be displayed when Sync Settings is active
      expect(find.text('Save Grid Layout'), findsNothing);
      expect(find.text('Create Floor'), findsNothing);
      expect(find.text('Save Smart Ordering Settings'), findsNothing);
      expect(find.text('Report Email'), findsNothing);
    });

    testWidgets('clicking Product, ODS & KDS Grid Layout Settings displays only grid settings', (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      await tester.pumpWidget(createSettingsScreenWidget());
      await settle(tester);

      // Tap on Category 2 in navigation
      final navCard = find.byKey(const ValueKey('nav_card_gridLayout'));
      await tester.tap(navCard);
      await settle(tester);

      // Grid Layout Card should be visible
      expect(find.text('Save Grid Layout'), findsOneWidget);
      expect(find.text('Product Images Visibility'), findsOneWidget);
      expect(find.text('ODS Card Grid (Order Display System)'), findsOneWidget);
      expect(find.text('KDS Card Grid (Kitchen Display System)'), findsOneWidget);

      // Sync settings, Receipt & Tax should NOT be visible
      expect(find.text('Sync Settings Now'), findsNothing);
      expect(find.text('Save Print Receipt Settings'), findsNothing);
      expect(find.text('Tax Percentage Settings'), findsNothing);
      expect(find.text('Round-Off Settings'), findsNothing);
      expect(find.text('Report Email'), findsNothing);
    });

    testWidgets('clicking Print Receipt Settings displays Receipt, Label, and Barcode Label settings cards', (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      await tester.pumpWidget(createSettingsScreenWidget());
      await settle(tester);

      final navCard = find.byKey(const ValueKey('nav_card_printReceiptSettings'));
      await tester.tap(navCard);
      await settle(tester);

      expect(find.text('Save Print Receipt Settings'), findsOneWidget);
      expect(find.text('Label Printing Settings'), findsOneWidget);
      expect(find.text('Barcode Label Printing Settings'), findsOneWidget);
      expect(find.text('Save Grid Layout'), findsNothing);
    });

    testWidgets('clicking Floor & Table Management displays floor management and floor plan cards', (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      await tester.pumpWidget(createSettingsScreenWidget());
      await settle(tester);

      // Tap on Category 3 in navigation
      final navCard = find.byKey(const ValueKey('nav_card_floorTableManagement'));
      await tester.tap(navCard);
      await settle(tester);

      // Floor & Table Management + Floor Plan should be visible
      expect(find.text('Create Floor'), findsOneWidget);
      expect(find.text('Floor Plan Management'), findsOneWidget);

      // Other sections should NOT be visible
      expect(find.text('Sync Settings Now'), findsNothing);
      expect(find.text('Save Grid Layout'), findsNothing);
      expect(find.text('Report Email'), findsNothing);
    });

    testWidgets('clicking Smart Ordering & Customer Settings displays only smart ordering card', (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      await tester.pumpWidget(createSettingsScreenWidget());
      await settle(tester);

      // Tap on Category 4 in navigation
      final navCard = find.byKey(const ValueKey('nav_card_smartOrdering'));
      await tester.tap(navCard);
      await settle(tester);

      // Smart Ordering Card should be visible
      expect(find.text('Save Smart Ordering Settings'), findsOneWidget);
      expect(find.text('Register with Password'), findsOneWidget);
      expect(find.text('Smart Ordering App Web Base URL'), findsOneWidget);

      // Other sections should NOT be visible
      expect(find.text('Sync Settings Now'), findsNothing);
      expect(find.text('Save Grid Layout'), findsNothing);
      expect(find.text('Create Floor'), findsNothing);
      expect(find.text('Report Email'), findsNothing);
    });

    testWidgets('clicking Email Settings displays only email settings card', (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      await tester.pumpWidget(createSettingsScreenWidget());
      await settle(tester);

      // Tap on Category 5 in navigation
      final navCard = find.byKey(const ValueKey('nav_card_emailSettings'));
      await tester.tap(navCard);
      await settle(tester);

      // Email Card should be visible
      expect(find.text('Report Email'), findsOneWidget);
      expect(find.text('Save'), findsOneWidget);

      // Other sections should NOT be visible
      expect(find.text('Sync Settings Now'), findsNothing);
      expect(find.text('Save Grid Layout'), findsNothing);
      expect(find.text('Create Floor'), findsNothing);
      expect(find.text('Save Smart Ordering Settings'), findsNothing);
    });

    testWidgets('on narrow screens (<960px), renders top horizontal scrollable category navigation strip', (tester) async {
      tester.view.physicalSize = const Size(800, 1000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      await tester.pumpWidget(createSettingsScreenWidget(size: const Size(800, 1000)));
      await settle(tester);

      // Right panel header is hidden on narrow screens
      expect(find.text('Settings Categories'), findsNothing);

      // Top scrollable strip chips are visible
      expect(find.byKey(const ValueKey('nav_card_syncSettings')), findsOneWidget);
      expect(find.byKey(const ValueKey('nav_card_gridLayout')), findsOneWidget);
      expect(find.byKey(const ValueKey('nav_card_printReceiptSettings')), findsOneWidget);
      expect(find.byKey(const ValueKey('nav_card_floorTableManagement')), findsOneWidget);
      expect(find.byKey(const ValueKey('nav_card_smartOrdering')), findsOneWidget);
      expect(find.byKey(const ValueKey('nav_card_emailSettings')), findsOneWidget);
    });
  });
}
