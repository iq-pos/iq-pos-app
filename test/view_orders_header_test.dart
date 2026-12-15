import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart' as ffi;

import 'package:flutter_frontend/data/product_cache.dart';
import 'package:flutter_frontend/data/product_repository.dart';
import 'package:flutter_frontend/models/business_module_config.dart';
import 'package:flutter_frontend/models/terminal_model.dart';
import 'package:flutter_frontend/models/user_model.dart';
import 'package:flutter_frontend/screens/kitchen_in_screen.dart';
import 'package:flutter_frontend/screens/kitchen_in_t_screen.dart';
import 'package:flutter_frontend/screens/main_screen.dart';
import 'package:flutter_frontend/screens/settings_screen.dart';
import 'package:flutter_frontend/screens/smart_ordering_screen.dart';
import 'package:flutter_frontend/screens/view_orders_screen.dart';
import 'package:flutter_frontend/services/business_module_service.dart';
import 'package:flutter_frontend/services/floor_table_service.dart';
import 'package:flutter_frontend/services/order_service.dart';
import 'package:flutter_frontend/services/settings_service.dart';
import 'package:flutter_frontend/services/terminal_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  GoogleFonts.config.allowRuntimeFetching = false;

  late ffi.Database db;

  setUpAll(() async {
    ffi.sqfliteFfiInit();
    db = await ffi.databaseFactoryFfi.openDatabase(ffi.inMemoryDatabasePath);
    await db.execute('''
      CREATE TABLE IF NOT EXISTS app_settings (
        key TEXT PRIMARY KEY,
        value TEXT NOT NULL
      )
    ''');
    await db.execute('''
      CREATE TABLE IF NOT EXISTS floors (
        id INTEGER PRIMARY KEY,
        name TEXT NOT NULL,
        table_count INTEGER DEFAULT 0
      )
    ''');
  });

  tearDownAll(() async {
    SettingsService.setMockSqliteDb(null);
    await db.close();
  });

  setUp(() async {
    SettingsService.setMockSqliteDb(null);
    await db.delete('app_settings');
    await db.delete('floors');

    const mockUser = UserModel(
      id: 1,
      businessId: '100',
      username: 'admin',
      email: 'admin@pos.com',
      role: 'Admin',
    );

    SharedPreferences.setMockInitialValues({
      SettingsService.prefGridColumnsKey: 4,
      SettingsService.prefTaxKey: 5.0,
      SettingsService.prefOdsGridColumnsKey: 4,
      SettingsService.prefKdsGridColumnsKey: 1,
      SettingsService.prefKdsOrientationKey: 'Vertical',
      SettingsService.prefRoundOffEnabledKey: true,
      SettingsService.prefRoundOffTypeKey: 'Round Up',
      SettingsService.prefRoundOffValueKey: 0.05,
      'auth_user': mockUser.toJsonString(),
      'auth_token': 'mock_token',
    });

    ProductRepository.instance.cache = InMemoryProductCache();

    await TerminalService.instance.selectTerminal(
      const TerminalModel(
        id: 1,
        businessId: '100',
        terminalName: 'Main Terminal',
        terminalCode: 'T-01',
        terminalType: TerminalModel.typePrimary,
        status: 'Active',
      ),
    );

    final mockClient = MockClient((request) async {
      return http.Response(
        jsonEncode({
          'success': true,
          'settings': {
            'view_orders_mode': 'individual',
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
          },
          'floors': [],
          'tables': [],
          'orders': [],
          'products': [],
          'categories': [],
        }),
        200,
      );
    });

    SettingsService.instance.client = mockClient;
    FloorTableService.instance.client = mockClient;
    OrderService.instance.client = mockClient;

    BusinessModuleService.instance.setMockConfig(
      const BusinessModuleConfig(
        businessId: '100',
        moduleDineIn: true,
        moduleQuickSale: true,
        moduleSmartOrdering: true,
      ),
    );
  });

  Future<void> settle(WidgetTester tester, {int ticks = 15}) async {
    tester.takeException();
    await tester.pump();
    for (var i = 0; i < ticks; i++) {
      await tester.pump(const Duration(milliseconds: 60));
      tester.takeException();
    }
    tester.takeException();
  }

  group('SettingsService View Orders Mode', () {
    test('defaults to individual view mode', () async {
      final mode = await SettingsService.instance.getViewOrdersMode();
      expect(mode, SettingsService.kViewOrdersModeIndividual);
      expect(SettingsService.instance.cachedViewOrdersMode, SettingsService.kViewOrdersModeIndividual);
    });

    test('sets common view mode and notifies listeners', () async {
      SettingsService.setMockSqliteDb(db);
      int revisions = 0;
      void listener() => revisions++;
      SettingsService.instance.syncRevision.addListener(listener);

      final ok = await SettingsService.instance.setViewOrdersMode(SettingsService.kViewOrdersModeCommon);
      expect(ok, isTrue);

      final mode = await SettingsService.instance.getViewOrdersMode();
      expect(mode, SettingsService.kViewOrdersModeCommon);
      expect(SettingsService.instance.cachedViewOrdersMode, SettingsService.kViewOrdersModeCommon);
      expect(revisions, greaterThanOrEqualTo(1));

      // Verify stored in SQLite
      final rows = await db.query(
        'app_settings',
        where: 'key = ?',
        whereArgs: ['view_orders_mode'],
      );
      expect(rows.first['value'], SettingsService.kViewOrdersModeCommon);

      SettingsService.instance.syncRevision.removeListener(listener);
      SettingsService.setMockSqliteDb(null);
    });
  });

  group('SettingsScreen View Orders Card', () {
    testWidgets('renders View Orders Settings card under gridLayout category', (tester) async {
      tester.view.devicePixelRatio = 1.0;
      tester.view.physicalSize = const Size(1400, 2400);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: SettingsScreen(
              initialCategory: SettingsCategory.gridLayout,
            ),
          ),
        ),
      );
      tester.takeException();
      await settle(tester, ticks: 15);

      expect(find.text('View Orders Settings'), findsOneWidget);
      expect(find.text('Individual View (Default)'), findsOneWidget);
      expect(find.text('Common View'), findsOneWidget);
      expect(find.text('Save View Orders Settings'), findsOneWidget);

      // Tap Common View
      await tester.tap(find.text('Common View'));
      await settle(tester, ticks: 5);

      // Tap Save View Orders Settings
      await tester.tap(find.text('Save View Orders Settings'));
      await settle(tester, ticks: 10);

      expect(SettingsService.instance.cachedViewOrdersMode, SettingsService.kViewOrdersModeCommon);
    });
  });

  group('ViewOrdersScreen Component', () {
    testWidgets('renders common header with tabs and action buttons', (tester) async {
      tester.view.devicePixelRatio = 1.0;
      tester.view.physicalSize = const Size(1280, 800);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: ViewOrdersScreen(),
          ),
        ),
      );
      await settle(tester, ticks: 8);

      // Verify Header Tabs
      expect(find.text('Kitchen In'), findsWidgets);
      expect(find.text('Kitchen In (T)'), findsWidgets);
      expect(find.text('Smart Ordering'), findsWidgets);

      // Verify Header Buttons
      expect(find.text('ODS Mode'), findsOneWidget);
      expect(find.text('KDS Mode'), findsOneWidget);
      expect(find.text('Refresh'), findsWidgets);

      // Verify IndexedStack contains all 3 screens (checking including offstage)
      expect(find.byType(KitchenInScreen, skipOffstage: false), findsOneWidget);
      expect(find.byType(KitchenInTScreen, skipOffstage: false), findsOneWidget);
      expect(find.byType(SmartOrderingScreen, skipOffstage: false), findsOneWidget);

      // Initially index is 0 (Kitchen In is onscreen)
      expect(find.byType(KitchenInScreen), findsOneWidget);
      expect(find.byType(KitchenInTScreen), findsNothing);

      // Switching tabs to Kitchen In (T)
      await tester.tap(find.text('Kitchen In (T)').first);
      await settle(tester, ticks: 5);

      final stack = tester.widget<IndexedStack>(find.byType(IndexedStack));
      expect(stack.index, ViewOrdersTab.kitchenInT.index);
      expect(find.byType(KitchenInTScreen), findsOneWidget);

      // Switching tabs to Smart Ordering
      await tester.tap(find.text('Smart Ordering').first);
      await settle(tester, ticks: 5);

      final stackAfter = tester.widget<IndexedStack>(find.byType(IndexedStack));
      expect(stackAfter.index, ViewOrdersTab.smartOrdering.index);
      expect(find.byType(SmartOrderingScreen), findsOneWidget);
    });
  });

  group('MainScreen Navigation Mode Integration', () {
    testWidgets('sidebar displays individual order screens when in individual view mode', (tester) async {
      tester.view.devicePixelRatio = 1.0;
      tester.view.physicalSize = const Size(1280, 800);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await SettingsService.instance.setViewOrdersMode(SettingsService.kViewOrdersModeIndividual);

      await tester.pumpWidget(
        const MaterialApp(
          home: MainScreen(),
        ),
      );
      await settle(tester, ticks: 10);

      // Individual options should be present in sidebar
      expect(find.text('Kitchen In'), findsWidgets);
      expect(find.text('Kitchen In (T)'), findsWidgets);
      expect(find.text('Smart Ordering'), findsWidgets);
      // View Orders should not be present
      expect(find.text('View Orders'), findsNothing);
    });

    testWidgets('sidebar displays single View Orders option when in common view mode', (tester) async {
      tester.view.devicePixelRatio = 1.0;
      tester.view.physicalSize = const Size(1280, 800);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await SettingsService.instance.setViewOrdersMode(SettingsService.kViewOrdersModeCommon);

      await tester.pumpWidget(
        const MaterialApp(
          home: MainScreen(),
        ),
      );
      await settle(tester, ticks: 10);

      // Single View Orders option should be present in sidebar
      expect(find.text('View Orders'), findsOneWidget);
      // Individual options should be hidden from sidebar
      expect(find.text('Kitchen In (T)'), findsNothing);
    });
  });
}
