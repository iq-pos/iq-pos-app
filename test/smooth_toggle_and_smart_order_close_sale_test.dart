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
import 'package:flutter_frontend/models/cash_shift_model.dart';
import 'package:flutter_frontend/models/terminal_model.dart';
import 'package:flutter_frontend/models/user_model.dart';
import 'package:flutter_frontend/screens/view_orders_screen.dart';
import 'package:flutter_frontend/services/business_module_service.dart';
import 'package:flutter_frontend/services/cash_float_service.dart';
import 'package:flutter_frontend/services/settings_service.dart';
import 'package:flutter_frontend/services/terminal_service.dart';
import 'package:flutter_frontend/widgets/cash_float/close_shift_dialog.dart';
import 'package:flutter_frontend/widgets/smooth_sliding_toggle.dart';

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

    BusinessModuleService.instance.updateConfig(
      const BusinessModuleConfig(
        businessId: '100',
        moduleDineIn: true,
        moduleSmartOrdering: true,
      ),
    );
  });

  group('SmoothSlidingToggle Component Tests', () {
    testWidgets('renders items and slides smoothly when tapped', (tester) async {
      int selected = 0;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: StatefulBuilder(
              builder: (context, setState) {
                return SmoothSlidingToggle<int>(
                  items: const [
                    SmoothToggleItem(
                      value: 0,
                      label: 'Tab 1',
                      icon: Icons.home,
                      key: ValueKey('tab_1'),
                    ),
                    SmoothToggleItem(
                      value: 1,
                      label: 'Tab 2',
                      icon: Icons.star,
                      count: 5,
                      key: ValueKey('tab_2'),
                    ),
                  ],
                  selectedValue: selected,
                  itemWidth: 150,
                  height: 44,
                  onValueChanged: (val) {
                    setState(() => selected = val);
                  },
                );
              },
            ),
          ),
        ),
      );

      expect(find.text('Tab 1'), findsOneWidget);
      expect(find.text('Tab 2'), findsOneWidget);
      expect(find.text('5'), findsOneWidget);

      // Verify AnimatedPositioned initial left is 0
      final animatedPosInitial = tester.widget<AnimatedPositioned>(find.byType(AnimatedPositioned));
      expect(animatedPosInitial.left, 0.0);

      // Tap Tab 2
      await tester.tap(find.byKey(const ValueKey('tab_2')));
      // Animate frame-by-frame through transition
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 125)); // Halfway

      // Animate to completion
      await tester.pump(const Duration(milliseconds: 150));
      await tester.pumpAndSettle();

      final animatedPosAfter = tester.widget<AnimatedPositioned>(find.byType(AnimatedPositioned));
      expect(animatedPosAfter.left, 150.0);
    });
  });

  group('ViewOrdersScreen Full-Width Header and Smooth Toggle', () {
    testWidgets('header occupies full width and switches tabs smoothly', (tester) async {
      tester.view.devicePixelRatio = 1.0;
      tester.view.physicalSize = const Size(1280, 800);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(useMaterial3: true),
          home: const ViewOrdersScreen(),
        ),
      );

      for (int i = 0; i < 5; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }

      // Verify the header container width occupies full screen (1280 px)
      final headerContainers = tester.widgetList<Container>(find.byType(Container)).where((c) {
        return c.decoration is BoxDecoration && (c.decoration as BoxDecoration).color == Colors.white;
      });
      expect(headerContainers.isNotEmpty, isTrue);

      final headerBox = tester.renderObject(find.byType(ViewOrdersScreen)) as RenderBox;
      expect(headerBox.size.width, 1280.0);

      // Verify smooth sliding toggle tabs exist
      expect(find.byKey(const ValueKey('tab_kitchen_in')), findsOneWidget);
      expect(find.byKey(const ValueKey('tab_kitchen_in_t')), findsOneWidget);
      expect(find.byKey(const ValueKey('tab_smart_ordering')), findsOneWidget);

      // Smooth switch from Kitchen In to Kitchen In (T)
      await tester.tap(find.byKey(const ValueKey('tab_kitchen_in_t')));
      for (int i = 0; i < 5; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }

      final stack = tester.widget<IndexedStack>(find.byType(IndexedStack));
      expect(stack.index, ViewOrdersTab.kitchenInT.index);

      // Smooth switch from Kitchen In (T) to Smart Ordering
      await tester.tap(find.byKey(const ValueKey('tab_smart_ordering')));
      for (int i = 0; i < 5; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }

      final stackAfter = tester.widget<IndexedStack>(find.byType(IndexedStack));
      expect(stackAfter.index, ViewOrdersTab.smartOrdering.index);
    });
  });

  group('Smart Ordering Ongoing Orders in Close Sale', () {
    test('UncompletedOrdersSummary parses smart ordering counts from JSON', () {
      final json = {
        'dine_in_total': 2,
        'dine_in_pending': 1,
        'dine_in_kitchen_in': 1,
        'takeaway_total': 3,
        'takeaway_pending': 2,
        'takeaway_kitchen_in': 1,
        'smart_ordering_total': 4,
        'smart_ordering_pending': 1,
        'smart_ordering_kitchen_in': 3,
        'other_total': 0,
        'total': 9,
      };

      final summary = UncompletedOrdersSummary.fromJson(json);

      expect(summary.dineInTotal, 2);
      expect(summary.takeawayTotal, 3);
      expect(summary.smartOrderingTotal, 4);
      expect(summary.smartOrderingPending, 1);
      expect(summary.smartOrderingKitchenIn, 3);
      expect(summary.total, 9);
      expect(summary.hasUncompletedOrders, isTrue);
    });

    testWidgets('CloseShiftDialog uncompleted orders dialog displays Smart Ordering card with count and status', (tester) async {
      tester.view.devicePixelRatio = 1.0;
      tester.view.physicalSize = const Size(1280, 800);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      // Mock client that returns uncompleted orders including Smart Ordering
      final mockClient = MockClient((request) async {
        if (request.url.path.contains('/api/cash-float/uncompleted-orders')) {
          return http.Response(
            jsonEncode({
              'success': true,
              'has_uncompleted_orders': true,
              'uncompleted_orders': {
                'dine_in_total': 1,
                'dine_in_pending': 0,
                'dine_in_kitchen_in': 1,
                'takeaway_total': 2,
                'takeaway_pending': 1,
                'takeaway_kitchen_in': 1,
                'smart_ordering_total': 3,
                'smart_ordering_pending': 1,
                'smart_ordering_kitchen_in': 2,
                'other_total': 0,
                'total': 6,
              },
            }),
            200,
          );
        }
        if (request.url.path.contains('/api/cash-float/shifts/active')) {
          return http.Response(
            jsonEncode({
              'success': true,
              'shift': {
                'id': 101,
                'shift_number': 'SHIFT-101',
                'terminal_id': 1,
                'terminal_name': 'Main Terminal',
                'opened_by_user_id': 1,
                'opened_by_username': 'admin',
                'opening_float': 500.0,
                'expected_cash': 500.0,
                'status': 'Open',
                'opened_at': DateTime.now().toIso8601String(),
              },
            }),
            200,
          );
        }
        return http.Response('{"success": true}', 200);
      });

      CashFloatService.instance.client = mockClient;
      CashFloatService.instance.currentShift.value = CashShiftModel(
        id: 101,
        shiftNumber: 'SHIFT-101',
        businessId: '100',
        terminalId: 1,
        terminalName: 'Main Terminal',
        terminalType: 'Primary',
        openedByUserId: 1,
        openedByUsername: 'admin',
        openingFloat: 500.0,
        totalCashIn: 0.0,
        totalCashOut: 0.0,
        totalCashSales: 0.0,
        totalCashRefunds: 0.0,
        totalCardSales: 0.0,
        totalUpiSales: 0.0,
        totalCreditsSales: 0.0,
        totalOtherSales: 0.0,
        expectedCash: 500.0,
        status: 'Open',
        openedAt: DateTime.now(),
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(useMaterial3: true),
          home: const Scaffold(
            body: CloseShiftDialog(),
          ),
        ),
      );

      for (int i = 0; i < 5; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }

      // Tap Close Sale button
      final closeSaleBtn = find.widgetWithText(ElevatedButton, 'Close Sale');
      expect(closeSaleBtn, findsOneWidget);
      await tester.tap(closeSaleBtn);

      for (int i = 0; i < 5; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }

      // Verify the blocking dialog appeared
      expect(find.text('Cannot Close Cash Register'), findsOneWidget);

      // Verify Dine-In card is displayed
      expect(find.text('Dine-In'), findsWidgets);
      // Verify Takeaway card is displayed
      expect(find.text('Takeaway (Quick Sale)'), findsOneWidget);

      // Verify Smart Ordering card is displayed with count 3
      expect(find.text('Smart Ordering'), findsOneWidget);
      expect(find.text('Smart Ordering: 3 orders not yet completed.'), findsOneWidget);
      expect(find.text('Kitchen In: 2'), findsOneWidget);

      // Verify warning message includes Smart Ordering
      expect(
        find.textContaining('Shift closing is blocked while 6 uncompleted orders remain. Complete or cancel all uncompleted orders in Dine-In, Quick Sale, or Smart Ordering, then close the shift.'),
        findsOneWidget,
      );

      // Verify user can dismiss dialog with OK button
      await tester.tap(find.text('OK, Understood'));
      for (int i = 0; i < 5; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }

      expect(find.text('Cannot Close Cash Register'), findsNothing);
    });
  });
}
