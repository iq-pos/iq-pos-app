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
import 'package:flutter_frontend/models/floor_table_model.dart';
import 'package:flutter_frontend/screens/settings_screen.dart';
import 'package:flutter_frontend/screens/terminal_selection_screen.dart';
import 'package:flutter_frontend/services/auth_service.dart';
import 'package:flutter_frontend/services/barcode_scanner_service.dart';
import 'package:flutter_frontend/services/cash_float_service.dart';
import 'package:flutter_frontend/services/floor_table_service.dart';
import 'package:flutter_frontend/services/kitchen_auto_print.dart';
import 'package:flutter_frontend/services/notification_center.dart';
import 'package:flutter_frontend/services/receipt_auto_print.dart';
import 'package:flutter_frontend/services/session.dart';
import 'package:flutter_frontend/services/settings_service.dart';
import 'package:flutter_frontend/services/socket_service.dart';
import 'package:flutter_frontend/services/terminal_service.dart';
import 'package:flutter_frontend/state/floor_plan_state.dart';
import 'package:flutter_frontend/widgets/payment_method_dialog.dart';

class _SyncTestHarness {
  bool shiftOpen = false;
  int currentShiftId = 101;
  double taxRate = 10.0;
  List<Map<String, dynamic>> floors = [
    {'id': 1, 'name': 'Main Hall', 'table_count': 2},
    {'id': 2, 'name': 'Patio', 'table_count': 1},
  ];
  List<Map<String, dynamic>> tables = [
    {'id': 10, 'floor_id': 1, 'floor_name': 'Main Hall', 'table_name': 'T1', 'status': 'Available'},
    {'id': 11, 'floor_id': 1, 'floor_name': 'Main Hall', 'table_name': 'T2', 'status': 'Available'},
    {'id': 20, 'floor_id': 2, 'floor_name': 'Patio', 'table_name': 'P1', 'status': 'Available'},
  ];
  List<Map<String, dynamic>> paymentMethods = [
    {'id': 1, 'name': 'Cash', 'code': 'cash', 'available_in': 'Both', 'is_enabled': 1, 'display_order': 1},
    {'id': 2, 'name': 'Card', 'code': 'card', 'available_in': 'POS', 'is_enabled': 1, 'display_order': 2},
    {'id': 3, 'name': 'Smart Wallet', 'code': 'smart', 'available_in': 'Smart Ordering', 'is_enabled': 1, 'display_order': 3},
    {'id': 4, 'name': 'Disabled Cheque', 'code': 'cheque', 'available_in': 'POS', 'is_enabled': 0, 'display_order': 4},
  ];

  final List<String> requestedPaths = [];

  int countPath(String path) => requestedPaths.where((p) => p == path).length;

  Map<String, dynamic> _shiftJson() => {
        'id': currentShiftId,
        'shift_number': 'SHIFT-20261111-$currentShiftId',
        'business_id': '100',
        'terminal_id': 1,
        'terminal_name': 'Front Counter',
        'terminal_type': 'Primary',
        'opened_by_user_id': 5,
        'opened_by_username': 'cashier1',
        'status': 'Open',
        'opened_at': '2026-11-11T08:00:00.000Z',
        'opening_float': 2000.0,
        'total_cash_in': 0.0,
        'total_cash_out': 0.0,
        'total_cash_sales': 0.0,
        'total_cash_refunds': 0.0,
        'expected_cash': 2000.0,
      };

  MockClient buildClient() {
    return MockClient((request) async {
      final path = request.url.path;
      requestedPaths.add(path);

      if (path == '/api/terminals') {
        return http.Response(
          jsonEncode({
            'success': true,
            'terminals': [
              {
                'id': 1,
                'business_id': '100',
                'terminal_name': 'Front Counter',
                'terminal_code': 'POS-01',
                'terminal_type': 'Primary',
                'status': 'Active',
                'print_receipt': true,
              },
              {
                'id': 2,
                'business_id': '100',
                'terminal_name': 'Waiter Tablet',
                'terminal_code': 'SUB-01',
                'terminal_type': 'Sub',
                'status': 'Active',
                'print_receipt': true,
              },
            ],
          }),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      }

      if (path == '/api/cash-float/status') {
        return http.Response(
          jsonEncode({
            'success': true,
            'isOpen': shiftOpen,
            'activeShift': shiftOpen ? _shiftJson() : null,
            'primaryTerminal': {
              'id': 1,
              'terminal_name': 'Front Counter',
              'terminal_code': 'POS-01',
              'terminal_type': 'Primary',
              'status': 'Active',
            },
          }),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      }

      if (path == '/api/cash-float/open' && request.method == 'POST') {
        shiftOpen = true;
        return http.Response(
          jsonEncode({
            'success': true,
            'shift_id': currentShiftId,
            'shift_number': 'SHIFT-20261111-$currentShiftId',
          }),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      }

      if (path == '/api/cash-float/current') {
        return http.Response(
          jsonEncode({
            'success': true,
            'isOpen': shiftOpen,
            'shift': shiftOpen ? _shiftJson() : null,
          }),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      }

      if (path == AppConstants.syncSettingsEndpoint) {
        return http.Response(
          jsonEncode({
            'success': true,
            'synced_at': '2026-11-11T09:00:00.000Z',
            'settings': {
              'tax_percentage': taxRate.toString(),
              'smart_ordering_base_url': 'https://menu.example.com',
            },
            'tax_percentage': taxRate,
            'floors': floors,
            'tables': tables,
            'payment_methods': paymentMethods,
          }),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      }

      if (path == '/api/settings') {
        return http.Response(
          jsonEncode({
            'success': true,
            'settings': {
              'tax_percentage': taxRate.toString(),
              'register_with_password': 'false',
              'smart_ordering_base_url': 'https://menu.example.com',
            },
          }),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      }

      return http.Response(
        jsonEncode({'success': false, 'message': 'Unexpected call to $path'}),
        404,
      );
    });
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  GoogleFonts.config.allowRuntimeFetching = false;

  late _SyncTestHarness harness;
  late MockClient client;

  Map<String, Object> userPrefs() => {
        AppConstants.prefToken: 'test-token',
        AppConstants.prefUser: jsonEncode({
          'id': 5,
          'business_id': '100',
          'username': 'cashier1',
          'email': 'cashier1@example.com',
          'role': 'Staff',
          'status': 'Active',
        }),
      };

  setUp(() async {
    SettingsService.setMockSqliteDb(null);
    SharedPreferences.setMockInitialValues(userPrefs());

    FloorTableRepository.instance.cache = InMemoryFloorTableCache();
    FloorPlanState.instance.repository = FloorTableRepository.instance;
    FloorPlanState.instance.resolveBusinessId = () async {
      final user = await AuthService.instance.getStoredUser();
      return user?.businessId.trim() ?? '';
    };
    await FloorPlanState.instance.resetForTests();

    harness = _SyncTestHarness();
    client = harness.buildClient();
    TerminalService.instance.client = client;
    CashFloatService.instance.client = client;
    SettingsService.instance.client = client;
    FloorTableService.instance.client = client;
    SocketService.instance.skipConnectionForTest = true;

    await TerminalService.instance.clearTerminal();
    CashFloatService.instance.isOpen.value = false;
    CashFloatService.instance.currentShift.value = null;
  });

  tearDown(() async {
    await KitchenAutoPrint.instance.stop();
    ReceiptAutoPrint.instance.stop();
    await NotificationCenter.instance.stop();
    await BarcodeScannerService.instance.stop();
    await SocketService.instance.disconnect();
    SocketService.instance.skipConnectionForTest = false;

    TerminalService.instance.client = http.Client();
    CashFloatService.instance.client = http.Client();
    SettingsService.instance.client = http.Client();
    FloorTableService.instance.client = http.Client();
    await FloorPlanState.instance.resetForTests();
    await TerminalService.instance.clearTerminal();
    CashFloatService.instance.isOpen.value = false;
    CashFloatService.instance.currentShift.value = null;
  });

  Future<void> settle(WidgetTester tester, {int ticks = 15}) async {
    await tester.pump();
    for (var i = 0; i < ticks; i++) {
      await tester.pump(const Duration(milliseconds: 80));
    }
  }

  Future<void> mountTerminalSelection(WidgetTester tester) async {
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(1200, 1000);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      MaterialApp(
        key: UniqueKey(),
        initialRoute: '/terminal',
        routes: {
          '/terminal': (_) => const TerminalSelectionScreen(),
          '/main': (_) => const Scaffold(body: Text('MAIN_SCREEN_SENTINEL')),
          '/login': (_) => const Scaffold(body: Text('LOGIN_SCREEN_SENTINEL')),
        },
      ),
    );
    await settle(tester);
  }

  testWidgets(
      'opening Cash Register syncs Tables, Taxes, Floors, and Payment Types once into SharedPreferences; Complete Order & logout/re-login trigger 0 extra API calls',
      (tester) async {
    // ── 1. Select Primary Terminal & Open Cash Register ──
    await mountTerminalSelection(tester);
    expect(find.text('Front Counter'), findsOneWidget);

    await tester.tap(find.text('Front Counter'));
    await settle(tester);
    expect(find.text('Open Cash Register'), findsOneWidget);

    await tester.tap(find.text('Open Register & Kick Drawer'));
    await settle(tester);

    expect(find.text('MAIN_SCREEN_SENTINEL'), findsOneWidget);
    expect(harness.countPath('/api/settings/sync'), 1);
    expect(harness.countPath('/api/floors'), 0);
    expect(harness.countPath('/api/tables'), 0);
    expect(harness.countPath('/api/payment-methods'), 0);

    // ── 2. Verify all 4 datasets are stored in SharedPreferences ──
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getDouble(SettingsService.prefSyncedTaxKey), 10.0);
    expect(prefs.getDouble(SettingsService.prefTaxKey), 10.0);
    expect(prefs.containsKey(SettingsService.prefSyncedFloorsKey), isTrue);
    expect(prefs.containsKey(SettingsService.prefSyncedTablesKey), isTrue);
    expect(prefs.containsKey(SettingsService.prefSyncedPaymentMethodsKey), isTrue);
    expect(prefs.containsKey(SettingsService.prefSyncedPosPaymentMethodsKey), isTrue);
    expect(prefs.getInt(SettingsService.prefSyncedShiftIdKey), 101);

    // Verify FloorPlanState & services serve synced data with 0 network calls.
    harness.requestedPaths.clear();
    expect(await SettingsService.instance.getLocalTax(), 10.0);
    expect(await SettingsService.instance.getTaxPercentage(), 10.0);
    expect(FloorPlanState.instance.isReady, isTrue);
    expect(FloorPlanState.instance.floors.map((f) => f.name).toList(), ['Main Hall', 'Patio']);
    expect(FloorPlanState.instance.tables.map((t) => t.tableName).toList(), ['T1', 'T2', 'P1']);
    final floorsRes = await FloorTableService.instance.getFloors();
    expect((floorsRes['floors'] as List<FloorModel>).length, 2);
    final tablesRes = await FloorTableService.instance.getTables(floorId: 1);
    expect((tablesRes['tables'] as List<TableModel>).map((t) => t.tableName).toList(), ['T1', 'T2']);
    expect(harness.requestedPaths, isEmpty);

    // ── 3. Repeated Complete Order -> PaymentMethodSelectionDialog makes 0 API calls ──
    String? chosenPayment = '__UNSET__';
    await tester.pumpWidget(
      MaterialApp(
        key: UniqueKey(),
        home: Scaffold(
          body: Builder(
            builder: (context) => ElevatedButton(
              onPressed: () async {
                chosenPayment = (await showPaymentMethodSelectionDialog(
                  context,
                  orderNumber: 'ORD-101',
                  subtitle: 'Dine-In',
                  grandTotal: 550.0,
                ))?.paymentMethod;
              },
              child: const Text('Complete Order'),
            ),
          ),
        ),
      ),
    );
    await settle(tester);

    for (var i = 0; i < 3; i++) {
      await tester.tap(find.text('Complete Order'));
      await settle(tester);

      expect(find.text('Cash'), findsOneWidget);
      expect(find.text('Card'), findsOneWidget);
      expect(find.text('Smart Wallet'), findsNothing);
      expect(find.text('Disabled Cheque'), findsNothing);

      await tester.tap(find.text('Card'));
      await settle(tester);
      await tester.tap(find.text('Confirm & Complete'));
      await settle(tester);
      expect(chosenPayment, 'Card');
    }

    expect(harness.countPath('/api/payment-methods'), 0);
    expect(harness.countPath('/api/settings/sync'), 0);

    // ── 4. Logout & Re-login while Cash Register is still Open -> 0 Sync Calls ──
    await tester.runAsync(() async {
      await NotificationCenter.instance.stop();
      await signOut();
    });
    expect(await AuthService.instance.getToken(), isNull);
    expect(TerminalService.instance.current, isNull);
    expect(await SettingsService.instance.hasSyncedSettings(), isTrue);

    // Simulate logging back in as Primary Terminal user.
    await prefs.setString(AppConstants.prefToken, 'relogin-token-1');
    await prefs.setString(
      AppConstants.prefUser,
      userPrefs()[AppConstants.prefUser]! as String,
    );
    harness.requestedPaths.clear();

    await mountTerminalSelection(tester);
    await tester.tap(find.text('Front Counter'));
    await settle(tester);

    expect(find.text('MAIN_SCREEN_SENTINEL'), findsOneWidget);
    expect(harness.countPath('/api/settings/sync'), 0);
    expect(harness.countPath('/api/floors'), 0);
    expect(harness.countPath('/api/tables'), 0);
    expect(harness.countPath('/api/payment-methods'), 0);

    // Logout & log back in as Subterminal while Cash Register is Open -> 0 Sync Calls.
    await tester.runAsync(() async {
      await NotificationCenter.instance.stop();
      await signOut();
    });
    await prefs.setString(AppConstants.prefToken, 'relogin-token-2');
    await prefs.setString(
      AppConstants.prefUser,
      userPrefs()[AppConstants.prefUser]! as String,
    );
    harness.requestedPaths.clear();

    await mountTerminalSelection(tester);
    await tester.tap(find.text('Waiter Tablet'));
    await settle(tester);

    expect(find.text('MAIN_SCREEN_SENTINEL'), findsOneWidget);
    expect(harness.countPath('/api/settings/sync'), 0);
    expect(harness.countPath('/api/floors'), 0);
    expect(harness.countPath('/api/tables'), 0);
    expect(harness.countPath('/api/payment-methods'), 0);
    expect(
      (await SettingsService.instance.getPaymentMethods(enabledOnly: true, channel: 'pos'))
          .map((m) => m['name'])
          .toList(),
      ['Cash', 'Card'],
    );
    expect(harness.requestedPaths, [
      '/api/locations',
      '/api/terminals',
      '/api/cash-float/status',
      '/api/floors/statuses',
    ]);

    // ── 5. Close Z-Report & Re-open a New Cash Register Shift -> Syncs Once Again ──
    await tester.runAsync(() => leaveTerminalSession());
    harness.shiftOpen = false;
    harness.currentShiftId = 202;
    harness.taxRate = 18.0;
    harness.floors = [
      ...harness.floors,
      {'id': 3, 'name': 'Rooftop', 'table_count': 1},
    ];
    harness.tables = [
      ...harness.tables,
      {'id': 30, 'floor_id': 3, 'floor_name': 'Rooftop', 'table_name': 'R1', 'status': 'Available'},
    ];
    harness.paymentMethods = [
      ...harness.paymentMethods,
      {'id': 5, 'name': 'Voucher', 'code': 'voucher', 'available_in': 'POS', 'is_enabled': 1, 'display_order': 5},
    ];
    harness.requestedPaths.clear();

    await mountTerminalSelection(tester);
    await tester.tap(find.text('Front Counter'));
    await settle(tester);
    expect(find.text('Open Cash Register'), findsOneWidget);

    await tester.tap(find.text('Open Register & Kick Drawer'));
    await settle(tester);

    expect(find.text('MAIN_SCREEN_SENTINEL'), findsOneWidget);
    expect(harness.countPath('/api/settings/sync'), 1);
    expect(harness.countPath('/api/floors'), 0);
    expect(harness.countPath('/api/tables'), 0);
    expect(harness.countPath('/api/payment-methods'), 0);
    expect(await SettingsService.instance.getLocalTax(), 18.0);
    expect(await SettingsService.instance.getLastSyncedShiftId(), 202);
    expect(FloorPlanState.instance.floors.map((f) => f.name).toList(), ['Main Hall', 'Patio', 'Rooftop']);
    expect(
      (await SettingsService.instance.getLocalPaymentMethods(enabledOnly: true, channel: 'pos'))
          .map((m) => m['name'])
          .toList(),
      ['Cash', 'Card', 'Voucher'],
    );
  });

  testWidgets(
      'SettingsScreen Card 0 renders synced Taxes, Floors, Tables, and Payment Types from SharedPreferences and manual sync updates them',
      (tester) async {
    await SettingsService.instance.syncSettings(shiftId: 101);
    harness.requestedPaths.clear();

    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(1400, 2800);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      MaterialApp(
        key: UniqueKey(),
        home: const Scaffold(body: SettingsScreen()),
      ),
    );
    await settle(tester);

    expect(harness.countPath('/api/settings/sync'), 0);
    expect(find.text('10.0%'), findsOneWidget);
    expect(find.text('2 floors'), findsOneWidget);
    expect(find.text('3 tables'), findsOneWidget);
    expect(find.text('4 types'), findsOneWidget);

    // Update backend payload and trigger manual "Sync Settings Now".
    harness.taxRate = 14.5;
    harness.floors = [
      ...harness.floors,
      {'id': 3, 'name': 'Terrace', 'table_count': 1},
    ];
    harness.tables = [
      ...harness.tables,
      {'id': 30, 'floor_id': 3, 'floor_name': 'Terrace', 'table_name': 'TR1', 'status': 'Available'},
    ];
    harness.paymentMethods = [
      ...harness.paymentMethods,
      {'id': 5, 'name': 'Meal Pass', 'code': 'meal_pass', 'available_in': 'POS', 'is_enabled': 1, 'display_order': 5},
    ];
    harness.requestedPaths.clear();

    await tester.tap(find.text('Sync Settings Now'));
    await settle(tester);

    expect(harness.countPath('/api/settings/sync'), 1);
    expect(find.text('14.5%'), findsOneWidget);
    expect(find.text('3 floors'), findsOneWidget);
    expect(find.text('4 tables'), findsOneWidget);
    expect(find.text('5 types'), findsOneWidget);
    expect(find.text('Settings synced and saved to local storage.'), findsOneWidget);
  });
}
