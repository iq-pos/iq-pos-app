import 'dart:convert';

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
import 'package:flutter_frontend/models/category_model.dart';
import 'package:flutter_frontend/models/floor_table_model.dart';
import 'package:flutter_frontend/models/product_model.dart';
import 'package:flutter_frontend/models/terminal_model.dart';
import 'package:flutter_frontend/models/user_model.dart';
import 'package:flutter_frontend/screens/main_screen.dart';
import 'package:flutter_frontend/screens/terminal_selection_screen.dart';
import 'package:flutter_frontend/services/auth_service.dart';
import 'package:flutter_frontend/services/barcode_scanner_service.dart';
import 'package:flutter_frontend/services/cash_float_service.dart';
import 'package:flutter_frontend/services/category_service.dart';
import 'package:flutter_frontend/services/floor_table_service.dart';
import 'package:flutter_frontend/services/kitchen_auto_print.dart';
import 'package:flutter_frontend/services/notification_center.dart';
import 'package:flutter_frontend/services/order_service.dart';
import 'package:flutter_frontend/services/printer_service.dart';
import 'package:flutter_frontend/services/product_service.dart';
import 'package:flutter_frontend/services/receipt_auto_print.dart';
import 'package:flutter_frontend/services/settings_service.dart';
import 'package:flutter_frontend/services/socket_service.dart';
import 'package:flutter_frontend/services/terminal_service.dart';
import 'package:flutter_frontend/state/floor_plan_state.dart';
import 'package:flutter_frontend/state/product_catalog.dart';
import 'package:flutter_frontend/utils/api_error_helper.dart';
import 'package:flutter_frontend/widgets/api_error_toaster.dart';
import 'package:flutter_frontend/widgets/cash_float/close_shift_dialog.dart';
import 'package:flutter_frontend/widgets/cash_float/drawer_status_pill.dart';
import 'package:flutter_frontend/widgets/cash_float/open_shift_dialog.dart';
import 'package:flutter_frontend/widgets/cash_float/register_closed_dialog.dart';

const _adminUser = UserModel(
  id: 1,
  businessId: '100',
  companyName: 'Test Restaurant',
  username: 'Admin',
  email: 'admin@test.com',
  phone: '1234567890',
  industry: 'Restaurant',
  role: 'Admin',
);

const _primaryTerminal = TerminalModel(
  id: 1,
  businessId: '100',
  terminalName: 'Front Counter',
  terminalCode: 'POS-01',
  terminalType: 'Primary',
  status: 'Active',
  printReceipt: true,
);

class _StubFloorTableRepository extends FloorTableRepository {
  _StubFloorTableRepository() : super.forTesting();

  @override
  Future<CachedFloorPlan> loadCached(String businessId) async {
    return CachedFloorPlan(
      floors: [FloorModel(id: 1, name: 'Main Hall', tableCount: 1)],
      tables: [TableModel(id: 1, floorId: 1, tableName: 'Table 1', status: 'Available')],
      syncedAt: DateTime.now(),
    );
  }

  @override
  Future<FloorPlanSyncResult> syncAll({required String businessId}) async {
    return FloorPlanSyncResult.success(
      floors: [FloorModel(id: 1, name: 'Main Hall', tableCount: 1)],
      tables: [TableModel(id: 1, floorId: 1, tableName: 'Table 1', status: 'Available')],
      syncedAt: DateTime.now(),
    );
  }
}

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 15; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

class _CloseShiftMockHarness {
  bool shiftOpen = true;
  bool blockWithUncompletedOrders = false;
  bool failCloseEndpoint = false;
  int uncompletedChecks = 0;
  int closeCalls = 0;
  int summaryCalls = 0;
  final List<Map<String, dynamic>> closePayloads = [];

  MockClient buildClient() {
    return MockClient((request) async {
      final path = request.url.path;

      if (path.endsWith('/api/cash-float/status')) {
        return http.Response(
          jsonEncode({
            'success': true,
            'isOpen': shiftOpen,
            'activeShift': shiftOpen ? _shiftPayload() : null,
            'primaryTerminal': {
              'id': 1,
              'terminal_name': 'Front Counter',
              'terminal_code': 'POS-01',
              'terminal_type': 'Primary',
              'status': 'Active',
            },
          }),
          200,
        );
      }

      if (path.endsWith('/api/cash-float/current')) {
        return http.Response(
          jsonEncode({
            'success': true,
            'isOpen': shiftOpen,
            'shift': shiftOpen ? _shiftPayload() : null,
          }),
          200,
        );
      }

      if (path.endsWith('/api/cash-float/uncompleted-orders')) {
        uncompletedChecks++;
        if (blockWithUncompletedOrders) {
          return http.Response(
            jsonEncode({
              'success': true,
              'has_uncompleted_orders': true,
              'uncompleted_orders': {
                'dine_in_total': 1,
                'dine_in_pending': 0,
                'dine_in_kitchen_in': 1,
                'takeaway_total': 2,
                'takeaway_pending': 2,
                'takeaway_kitchen_in': 0,
                'other_total': 0,
                'other_pending': 0,
                'other_kitchen_in': 0,
                'total': 3,
              },
            }),
            200,
          );
        }
        return http.Response(
          jsonEncode({
            'success': true,
            'has_uncompleted_orders': false,
            'uncompleted_orders': {
              'dine_in_total': 0,
              'dine_in_pending': 0,
              'dine_in_kitchen_in': 0,
              'takeaway_total': 0,
              'takeaway_pending': 0,
              'takeaway_kitchen_in': 0,
              'other_total': 0,
              'other_pending': 0,
              'other_kitchen_in': 0,
              'total': 0,
            },
          }),
          200,
        );
      }

      if (path.endsWith('/api/cash-float/close') && request.method == 'POST') {
        closeCalls++;
        final payload = jsonDecode(request.body) as Map<String, dynamic>;
        closePayloads.add(payload);
        if (failCloseEndpoint) {
          return http.Response(
            jsonEncode({
              'success': false,
              'message': 'Database error closing shift.',
            }),
            500,
          );
        }
        shiftOpen = false;
        return http.Response(
          jsonEncode({
            'success': true,
            'message': 'Shift closed and reconciled successfully.',
            'shift': {
              'id': 25,
              'shift_number': 'SHIFT-20261111-005',
              'status': 'Closed',
            },
          }),
          200,
        );
      }

      if (path.endsWith('/api/cash-float/summary/25')) {
        summaryCalls++;
        return http.Response(
          jsonEncode({
            'success': true,
            'summary': {
              'shift_number': 'SHIFT-20261111-005',
              'terminal_name': 'Front Counter',
              'status': 'Closed',
              'opening_float': 1000,
              'expected_cash': 3500,
              'actual_cash': 3500,
              'discrepancy': 0,
            },
          }),
          200,
        );
      }

      if (path.endsWith('/api/terminals')) {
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
        );
      }

      if (path.startsWith('/api/payment-methods')) {
        return http.Response(jsonEncode({'success': true, 'payment_methods': []}), 200);
      }
      if (path.startsWith('/api/categories')) {
        return http.Response(jsonEncode({'success': true, 'categories': []}), 200);
      }
      if (path.startsWith('/api/products')) {
        return http.Response(jsonEncode({'success': true, 'products': []}), 200);
      }
      if (path.startsWith('/api/settings')) {
        return http.Response(
          jsonEncode({
            'success': true,
            'settings': {'tax_percentage': '5.0', 'product_grid_columns': 4, 'show_product_images': true},
          }),
          200,
        );
      }
      return http.Response(jsonEncode({'success': true}), 200);
    });
  }

  Map<String, dynamic> _shiftPayload() => {
        'id': 25,
        'shift_number': 'SHIFT-20261111-005',
        'business_id': '100',
        'terminal_id': 1,
        'terminal_name': 'Front Counter',
        'terminal_type': 'Primary',
        'opened_by_user_id': 1,
        'opened_by_username': 'Admin',
        'status': 'Open',
        'opened_at': '2026-11-11T08:00:00.000Z',
        'opening_float': 1000.0,
        'total_cash_in': 0.0,
        'total_cash_out': 0.0,
        'total_cash_sales': 2500.0,
        'total_cash_refunds': 0.0,
        'total_card_sales': 1200.0,
        'total_upi_sales': 800.0,
        'expected_cash': 3500.0,
        'payment_breakdown': [
          {'payment_method': 'Cash', 'order_count': 5, 'total_amount': 2500.0},
          {'payment_method': 'Card', 'order_count': 2, 'total_amount': 1200.0},
          {'payment_method': 'UPI', 'order_count': 3, 'total_amount': 800.0},
        ],
      };
}

Future<void> _mountMainApp(WidgetTester tester, _CloseShiftMockHarness harness) async {
  PrinterService.instance.resetMigrationCache();
  SettingsService.setMockSqliteDb(null);

  final client = harness.buildClient();
  ProductService.instance.client = client;
  CategoryService.instance.client = client;
  SettingsService.instance.client = client;
  FloorTableService.instance.client = client;
  OrderService.instance.client = client;
  CashFloatService.instance.client = client;
  TerminalService.instance.client = client;

  SharedPreferences.setMockInitialValues({
    AppConstants.prefToken: 'test-token-123',
    AppConstants.prefUser: _adminUser.toJsonString(),
    AppConstants.prefTerminal: _primaryTerminal.toJsonString(),
    SettingsService.prefGridColumnsKey: 4,
    SettingsService.prefTaxKey: 5.0,
    SettingsService.prefShowProductImagesKey: true,
  });

  await TerminalService.instance.loadStoredTerminal();
  await CashFloatService.instance.fetchCurrentShift();

  final productCache = InMemoryProductCache();
  ProductRepository.instance.cache = productCache;
  ProductCatalog.instance.resolveBusinessId = () async => '100';
  await ProductCatalog.instance.resetForTests();
  await productCache.replaceCatalog(
    businessId: '100',
    categories: [CategoryModel(id: 1, name: 'Starters')],
    products: [ProductModel(id: 1, name: 'Paneer Tikka', price: 150.0, categoryName: 'Starters')],
    syncedAt: DateTime.now(),
  );
  await ProductCatalog.instance.ensureLoaded();

  final floorState = FloorPlanState.instance;
  floorState.repository = _StubFloorTableRepository();
  floorState.resolveBusinessId = () async => '100';
  await floorState.resetForTests();
  await floorState.ensureLoaded();

  tester.view.devicePixelRatio = 1.0;
  tester.view.physicalSize = const Size(1400, 950);
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);

  await tester.pumpWidget(
    MaterialApp(
      initialRoute: '/main',
      routes: {
        '/login': (_) => const Scaffold(body: Text('LOGIN_SCREEN_SENTINEL')),
        '/terminal': (_) => const TerminalSelectionScreen(),
        '/main': (_) => const MainScreen(),
      },
    ),
  );
  await _settle(tester);
}

void main() {
  tearDown(() async {
    await KitchenAutoPrint.instance.stop();
    ReceiptAutoPrint.instance.stop();
    await NotificationCenter.instance.stop();
    await BarcodeScannerService.instance.stop();
    await SocketService.instance.disconnect();
    ProductService.instance.client = http.Client();
    CategoryService.instance.client = http.Client();
    SettingsService.instance.client = http.Client();
    FloorTableService.instance.client = http.Client();
    OrderService.instance.client = http.Client();
    CashFloatService.instance.client = http.Client();
    TerminalService.instance.client = http.Client();
    await TerminalService.instance.clearTerminal();
    CashFloatService.instance.currentShift.value = null;
    CashFloatService.instance.isOpen.value = false;
  });

  testWidgets(
      'Sidebar Close Sale -> full-screen Close Sale clears terminal session and navigates to TerminalSelectionScreen',
      (tester) async {
    final harness = _CloseShiftMockHarness();
    await _mountMainApp(tester, harness);

    expect(find.byType(MainScreen), findsOneWidget);
    expect(TerminalService.instance.current?.id, 1);
    expect(CashFloatService.instance.isOpen.value, isTrue);

    // Open CloseShiftDialog via sidebar Close Sale action
    await tester.tap(find.text('Close Sale'));
    await _settle(tester);

    expect(find.byType(CloseShiftDialog), findsOneWidget);
    expect(find.byType(AlertDialog), findsNothing);
    expect(find.text('Close Sale & Reconcile Shift'), findsOneWidget);

    // Full-screen 3-section layout + Left Payment Summary + Bottom Right Close Sale button
    final leftFinder = find.byKey(const ValueKey('close_sale_payment_summary_section'));
    final centreFinder = find.byKey(const ValueKey('close_sale_denomination_section'));
    final rightFinder = find.byKey(const ValueKey('close_sale_reconciliation_section'));
    final submitBtnFinder = find.byKey(const ValueKey('close_sale_submit_button'));
    expect(leftFinder, findsOneWidget);
    expect(centreFinder, findsOneWidget);
    expect(rightFinder, findsOneWidget);
    expect(submitBtnFinder, findsOneWidget);
    expect(
      tester.getRect(leftFinder).right,
      lessThanOrEqualTo(tester.getRect(centreFinder).left),
    );
    expect(
      tester.getRect(centreFinder).right,
      lessThanOrEqualTo(tester.getRect(rightFinder).left),
    );
    expect(
      find.descendant(of: leftFinder, matching: find.text('Cash')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: leftFinder, matching: find.text('Card')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: leftFinder, matching: find.text('UPI')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: leftFinder, matching: find.text('₹4500.00')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: submitBtnFinder, matching: find.text('Close Sale')),
      findsOneWidget,
    );

    // Default view shows Enter Flat Amount trigger below the input field
    final flatInputFinder = find.byKey(const ValueKey('manual_actual_cash_input'));
    final flatTriggerFinder = find.byKey(const ValueKey('enter_flat_amount_trigger'));
    expect(flatInputFinder, findsOneWidget);
    expect(flatTriggerFinder, findsOneWidget);
    expect(
      tester.getRect(flatTriggerFinder).top,
      greaterThanOrEqualTo(tester.getRect(flatInputFinder).bottom),
    );
    expect(find.byKey(const ValueKey('close_sale_flat_keypad')), findsNothing);

    // Switch to Denominations and count 7 x ₹500 = ₹3500.00 (balanced)
    await tester.tap(find.text('Use Denominations'));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.enterText(find.byKey(const ValueKey('denom_input_500')), '7');
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('BALANCED'), findsOneWidget);

    await tester.tap(submitBtnFinder);

    // Pump incrementally through close + Z-report fetch + session teardown; must never flash 'No Open Register'
    for (int i = 0; i < 20 && find.byType(TerminalSelectionScreen).evaluate().isEmpty; i++) {
      await tester.pump(const Duration(milliseconds: 50));
      expect(find.text('No Open Register'), findsNothing);
    }
    await _settle(tester);

    expect(harness.uncompletedChecks, 1);
    expect(harness.closeCalls, 1);
    expect(harness.summaryCalls, 1);
    expect(harness.closePayloads.first['actual_cash'], 3500.0);
    expect(harness.closePayloads.first['closing_notes'], 'Normal Close Sale');

    // Must land cleanly on TerminalSelectionScreen with MainScreen & CloseShiftDialog removed
    expect(find.byType(CloseShiftDialog), findsNothing);
    expect(find.byType(MainScreen), findsNothing);
    expect(find.byType(TerminalSelectionScreen), findsOneWidget);
    expect(find.text('Select Your Terminal'), findsOneWidget);
    expect(find.text('Shift closed and reconciled successfully. Z-Report printed.'), findsOneWidget);

    // Terminal session cleared while user auth remains signed in
    expect(TerminalService.instance.current, isNull);
    expect(await TerminalService.instance.loadStoredTerminal(), isNull);
    expect(CashFloatService.instance.isOpen.value, isFalse);
    expect(CashFloatService.instance.currentShift.value, isNull);
    expect(await AuthService.instance.isLoggedIn(), isTrue);
    expect(find.textContaining('Signed in as Admin'), findsOneWidget);

    // Selecting Primary Terminal again prompts OpenShiftDialog for the next shift
    await tester.tap(find.text('Front Counter'));
    await _settle(tester);
    expect(find.byType(OpenShiftDialog), findsOneWidget);
  });

  testWidgets(
      'Sidebar Cash Drawer Close Sale & End Shift (Z-Report) -> Close Sale navigates to TerminalSelectionScreen',
      (tester) async {
    final harness = _CloseShiftMockHarness();
    await _mountMainApp(tester, harness);

    expect(find.byType(MainScreen), findsOneWidget);
    expect(find.byType(DrawerStatusPill), findsNothing);
    expect(find.text('Cash Drawer'), findsOneWidget);
    expect(find.text('Open • ₹3500.00'), findsOneWidget);
    expect(
      tester.getRect(find.text('Cash Drawer')).bottom,
      lessThanOrEqualTo(tester.getRect(find.text('Close Sale')).top),
    );

    // Open sidebar Cash Drawer action sheet and choose Close Sale & End Shift (Z-Report)
    await tester.tap(find.text('Cash Drawer'));
    await _settle(tester);
    await tester.tap(find.text('Close Sale & End Shift (Z-Report)'));
    await _settle(tester);

    expect(find.byType(CloseShiftDialog), findsOneWidget);

    // Default mode is Enter Flat Amount with static numeric keypad triggered on click
    final flatInputFinder = find.byKey(const ValueKey('manual_actual_cash_input'));
    final flatTriggerFinder = find.byKey(const ValueKey('enter_flat_amount_trigger'));
    expect(flatInputFinder, findsOneWidget);
    expect(flatTriggerFinder, findsOneWidget);
    expect(tester.widget<TextField>(flatInputFinder).keyboardType, TextInputType.none);
    expect(find.byKey(const ValueKey('close_sale_flat_keypad')), findsNothing);

    // Clicking the flat amount input opens the custom static numeric keypad below it
    await tester.tap(flatInputFinder);
    await tester.pump(const Duration(milliseconds: 100));
    final keypadFinder = find.byKey(const ValueKey('close_sale_flat_keypad'));
    expect(keypadFinder, findsOneWidget);
    expect(
      tester.getRect(keypadFinder).top,
      greaterThanOrEqualTo(tester.getRect(flatInputFinder).bottom),
    );

    // Enter 3500 via custom static numeric keypad
    for (final digit in ['3', '5', '0', '0']) {
      await tester.tap(find.descendant(of: keypadFinder, matching: find.text(digit)));
      await tester.pump(const Duration(milliseconds: 30));
    }
    expect(find.text('BALANCED'), findsOneWidget);

    // Whitespace-only remarks must still fall back cleanly to default "Normal Close Sale"
    final flatFields = find.descendant(
      of: find.byType(CloseShiftDialog),
      matching: find.byType(TextField),
    );
    await tester.enterText(flatFields.at(1), '   ');
    await tester.pump(const Duration(milliseconds: 100));

    await tester.tap(find.byKey(const ValueKey('close_sale_submit_button')));
    await _settle(tester);

    expect(harness.closeCalls, 1);
    expect(harness.closePayloads.first['closing_notes'], 'Normal Close Sale');
    expect(harness.summaryCalls, 1);
    expect(find.byType(CloseShiftDialog), findsNothing);
    expect(find.byType(MainScreen), findsNothing);
    expect(find.byType(TerminalSelectionScreen), findsOneWidget);
    expect(find.text('Select Your Terminal'), findsOneWidget);
    expect(TerminalService.instance.current, isNull);
    expect(CashFloatService.instance.isOpen.value, isFalse);
    expect(await AuthService.instance.isLoggedIn(), isTrue);
  });

  testWidgets(
      'Failed, blocked, or cancelled shift close stays on MainScreen and preserves current terminal',
      (tester) async {
    final harness = _CloseShiftMockHarness();
    await _mountMainApp(tester, harness);

    // 1. Open CloseShiftDialog and tap Cancel -> stays on MainScreen
    await tester.tap(find.text('Close Sale'));
    await _settle(tester);
    expect(find.byType(CloseShiftDialog), findsOneWidget);

    await tester.tap(find.text('Cancel'));
    await _settle(tester);
    expect(find.byType(CloseShiftDialog), findsNothing);
    expect(find.byType(MainScreen), findsOneWidget);
    expect(find.byType(TerminalSelectionScreen), findsNothing);
    expect(TerminalService.instance.current?.id, 1);

    // 2. Uncompleted orders block -> stays in CloseShiftDialog / MainScreen
    harness.blockWithUncompletedOrders = true;
    await tester.tap(find.text('Close Sale'));
    await _settle(tester);
    await tester.tap(find.byKey(const ValueKey('close_sale_submit_button')));
    await _settle(tester);

    expect(find.text('Cannot Close Cash Register'), findsOneWidget);
    expect(harness.closeCalls, 0);
    await tester.tap(find.text('OK, Understood'));
    await _settle(tester);
    expect(find.byType(CloseShiftDialog), findsOneWidget);
    expect(find.byType(MainScreen, skipOffstage: false), findsOneWidget);
    expect(find.byType(TerminalSelectionScreen), findsNothing);
    expect(TerminalService.instance.current?.id, 1);

    // 3. Variance without closing notes -> shows inline validation error & stays on MainScreen
    harness.blockWithUncompletedOrders = false;
    await tester.tap(find.byKey(const ValueKey('close_sale_submit_button')));
    await _settle(tester);
    expect(
      find.text('Please provide an explanation in closing notes for the cash variance.'),
      findsOneWidget,
    );
    expect(harness.closeCalls, 0);
    expect(find.byType(TerminalSelectionScreen), findsNothing);
    expect(TerminalService.instance.current?.id, 1);

    // 4. Backend /close failure -> shows standardized error toaster & stays on MainScreen
    ApiErrorToaster.resetForTest();
    addTearDown(ApiErrorToaster.resetForTest);
    harness.failCloseEndpoint = true;
    await tester.enterText(find.byKey(const ValueKey('manual_actual_cash_input')), '3500');
    await tester.pump(const Duration(milliseconds: 100));
    await tester.tap(find.byKey(const ValueKey('close_sale_submit_button')));
    await _settle(tester);

    expect(harness.closeCalls, 1);
    expect(harness.summaryCalls, 0);
    expect(harness.closePayloads.first['closing_notes'], 'Normal Close Sale');
    expect(find.text('Normal Close Sale'), findsNothing);
    expect(find.text('Database error closing shift.'), findsNothing);
    expect(find.byKey(const Key('api_error_toaster')), findsOneWidget);
    expect(find.text(ApiErrorHelper.standardErrorMessage), findsOneWidget);
    expect(find.byType(CloseShiftDialog), findsOneWidget);
    expect(find.byType(MainScreen, skipOffstage: false), findsOneWidget);
    expect(find.byType(TerminalSelectionScreen), findsNothing);
    expect(TerminalService.instance.current?.id, 1);
    expect(CashFloatService.instance.isOpen.value, isTrue);
  });

  testWidgets(
      'Sidebar Cash Drawer shows Closed when shift is closed and opens setup prompt without header pill',
      (tester) async {
    final harness = _CloseShiftMockHarness()..shiftOpen = false;
    await _mountMainApp(tester, harness);

    expect(find.byType(MainScreen), findsOneWidget);
    expect(find.byType(DrawerStatusPill), findsNothing);
    expect(find.text('Cash Drawer'), findsOneWidget);
    expect(find.text('Closed'), findsOneWidget);
    expect(
      tester.getRect(find.text('Cash Drawer')).bottom,
      lessThanOrEqualTo(tester.getRect(find.text('Close Sale')).top),
    );

    await tester.tap(find.text('Cash Drawer'));
    await _settle(tester);

    expect(find.byType(CashRegisterSetupDialog), findsOneWidget);
    expect(
      find.text('Please set up the Cash Register before proceeding.'),
      findsOneWidget,
    );

    await tester.tap(find.text('Open Register'));
    await _settle(tester);

    expect(find.byType(TerminalSelectionScreen), findsOneWidget);
    expect(find.byType(MainScreen), findsNothing);
  });
}
