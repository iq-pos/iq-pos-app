import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:flutter_frontend/constants/app_constants.dart';
import 'package:flutter_frontend/data/floor_table_cache.dart';
import 'package:flutter_frontend/data/floor_table_repository.dart';
import 'package:flutter_frontend/data/product_cache.dart';
import 'package:flutter_frontend/data/product_repository.dart';
import 'package:flutter_frontend/models/cash_shift_model.dart';
import 'package:flutter_frontend/models/terminal_model.dart';
import 'package:flutter_frontend/models/user_model.dart';
import 'package:flutter_frontend/printing/esc_pos.dart';
import 'package:flutter_frontend/screens/cash_shifts_screen.dart';
import 'package:flutter_frontend/screens/main_screen.dart';
import 'package:flutter_frontend/services/cash_float_service.dart';
import 'package:flutter_frontend/services/category_service.dart';
import 'package:flutter_frontend/services/floor_table_service.dart';
import 'package:flutter_frontend/services/order_service.dart';
import 'package:flutter_frontend/services/printer_service.dart';
import 'package:flutter_frontend/services/product_service.dart';
import 'package:flutter_frontend/services/settings_service.dart';
import 'package:flutter_frontend/services/terminal_service.dart';
import 'package:flutter_frontend/state/floor_plan_state.dart';
import 'package:flutter_frontend/state/product_catalog.dart';
import 'package:flutter_frontend/widgets/app_dropdown.dart';
import 'package:flutter_frontend/widgets/cash_float/cash_movement_dialog.dart';
import 'package:flutter_frontend/widgets/cash_float/close_shift_dialog.dart';
import 'package:flutter_frontend/widgets/cash_float/drawer_status_pill.dart';
import 'package:flutter_frontend/widgets/date_range_picker_popup.dart';

const _user = UserModel(
  id: 19,
  businessId: '988',
  companyName: 'Test Restaurant',
  username: 'santhosh',
  email: 'santhosh@test.com',
  phone: '9999999999',
  industry: 'Restaurant',
  role: 'Admin',
);

const _primaryTerminal = TerminalModel(
  id: 3,
  businessId: '988',
  terminalName: 'New Terminal',
  terminalCode: '35252',
  terminalType: 'Primary',
  status: 'Active',
  printReceipt: true,
);

void _assertNoException(WidgetTester tester, String stage) {
  final err = tester.takeException();
  if (err != null) {
    if (err is FlutterError) {
      fail('Unexpected Flutter exception at [$stage]:\n${err.diagnostics.map((d) => d.toStringDeep()).join('\n')}');
    }
    fail('Unexpected Flutter exception at [$stage]: $err');
  }
}

MockClient _createMockClient({
  double expectedCash = 3500.0,
  List<Map<String, dynamic>>? recordedTransactions,
}) {
  return MockClient((request) async {
    final path = request.url.path;

    if (path.endsWith('/api/cash-float/status')) {
      return http.Response(
        jsonEncode({
          'success': true,
          'isOpen': true,
          'activeShift': {
            'id': 16,
            'shift_number': 'SHIFT-20261110-005',
            'terminal_id': 3,
            'terminal_name': 'New Terminal',
            'terminal_type': 'Primary',
            'opened_by_user_id': 19,
            'opened_by_username': 'santhosh',
            'status': 'Open',
            'opened_at': '2026-11-10T03:50:51.000Z',
            'opening_float': '1000.00',
            'total_cash_in': '0.00',
            'total_cash_out': '0.00',
            'total_cash_sales': (expectedCash - 1000.0).toStringAsFixed(2),
            'total_cash_refunds': '0.00',
            'expected_cash': expectedCash.toStringAsFixed(2),
          },
          'primaryTerminal': {
            'id': 3,
            'terminal_name': 'New Terminal',
            'terminal_code': '35252',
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
          'isOpen': true,
          'shift': {
            'id': 16,
            'shift_number': 'SHIFT-20261110-005',
            'business_id': '988',
            'terminal_id': 3,
            'terminal_name': 'New Terminal',
            'terminal_type': 'Primary',
            'opened_by_user_id': 19,
            'opened_by_username': 'santhosh',
            'status': 'Open',
            'opened_at': '2026-11-10T03:50:51.000Z',
            'opening_float': 1000,
            'total_cash_in': 0,
            'total_cash_out': 0,
            'total_cash_sales': expectedCash - 1000.0,
            'total_cash_refunds': 0,
            'expected_cash': expectedCash,
          },
        }),
        200,
      );
    }

    if (path.endsWith('/api/cash-float/transaction') && request.method == 'POST') {
      final decoded = jsonDecode(request.body) as Map<String, dynamic>;
      recordedTransactions?.add(decoded);
      return http.Response(
        jsonEncode({
          'success': true,
          'message': '${decoded['transaction_type']} recorded successfully.',
          'transaction_id': 99,
          'amount': decoded['amount'],
        }),
        201,
      );
    }

    if (path.endsWith('/api/cash-float/shifts')) {
      return http.Response(
        jsonEncode({
          'success': true,
          'total': 2,
          'page': 1,
          'limit': 100,
          'shifts': [
            {
              'id': 16,
              'shift_number': 'SHIFT-20261110-005',
              'business_id': '988',
              'terminal_id': 3,
              'terminal_name': 'New Terminal',
              'terminal_type': 'Primary',
              'opened_by_user_id': 19,
              'opened_by_username': 'santhosh',
              'status': 'Open',
              'opened_at': '2026-11-10T03:50:51.000Z',
              'opening_float': '1000.00',
              'total_cash_in': '0.00',
              'total_cash_out': '0.00',
              'total_cash_sales': '2500.00',
              'total_cash_refunds': '0.00',
              'expected_cash': '3500.00',
              'actual_cash': null,
              'discrepancy': null,
            },
            {
              'id': 15,
              'shift_number': 'SHIFT-20261110-004',
              'business_id': '988',
              'terminal_id': 3,
              'terminal_name': 'New Terminal',
              'terminal_type': 'Primary',
              'opened_by_user_id': 19,
              'opened_by_username': 'santhosh',
              'closed_by_user_id': 19,
              'closed_by_username': 'santhosh',
              'status': 'Closed',
              'opened_at': '2026-11-10T03:36:52.000Z',
              'closed_at': '2026-11-10T03:41:55.000Z',
              'opening_float': '2000.00',
              'total_cash_in': '0.00',
              'total_cash_out': '256.00',
              'total_cash_sales': '82.61',
              'total_cash_refunds': '0.00',
              'expected_cash': '1826.61',
              'actual_cash': '1826.61',
              'discrepancy': '0.00',
            },
          ],
        }),
        200,
      );
    }

    if (path.endsWith('/api/cash-float/shifts/16')) {
      return http.Response(
        jsonEncode({
          'success': true,
          'shift': {'id': 16},
          'transactions': [
            {
              'id': 35,
              'shift_id': 16,
              'business_id': '988',
              'terminal_id': 3,
              'transaction_type': 'Opening Float',
              'amount': '1000.00',
              'reason': 'Initial Opening Float',
              'user_id': 19,
              'username': 'santhosh',
              'created_at': '2026-11-10T03:50:51.000Z',
            }
          ],
          'orders': [
            {
              'id': 4678,
              'order_number': 'ORD-741150',
              'payment_method': 'Cash',
              'grand_total': '2500.00',
              'order_status': 'Completed',
              'created_at': '2026-11-10T04:43:56.000Z',
              'username': 'santhosh',
            }
          ],
          'refunds': [],
        }),
        200,
      );
    }

    if (path.endsWith('/api/cash-float/daily-consolidated')) {
      return http.Response(
        jsonEncode({
          'success': true,
          'date': '2026-11-10',
          'total_shifts': 2,
          'closed_shifts_count': 1,
          'summary': {
            'total_opening_float': 3000,
            'total_cash_in': 0,
            'total_cash_out': 256,
            'total_cash_sales': 2582.61,
            'total_cash_refunds': 0,
            'total_card_sales': 0,
            'total_upi_sales': 0,
            'total_expected_cash': 5326.61,
            'total_actual_cash': 1826.61,
            'total_discrepancy': 0,
          },
          'shifts': [
            {
              'id': 16,
              'shift_number': 'SHIFT-20261110-005',
              'terminal_name': 'New Terminal',
              'opened_by_username': 'santhosh',
              'closed_by_username': null,
              'status': 'Open',
              'expected_cash': '3500.00',
              'actual_cash': null,
              'discrepancy': null,
            },
            {
              'id': 15,
              'shift_number': 'SHIFT-20261110-004',
              'terminal_name': 'New Terminal',
              'opened_by_username': 'santhosh',
              'closed_by_username': 'santhosh',
              'status': 'Closed',
              'expected_cash': '1826.61',
              'actual_cash': '1826.61',
              'discrepancy': '0.00',
            },
          ],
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
              'id': 3,
              'business_id': '988',
              'terminal_name': 'New Terminal',
              'terminal_code': '35252',
              'terminal_type': 'Primary',
              'status': 'Active',
              'print_receipt': 1,
            },
          ],
        }),
        200,
      );
    }

    if (path.endsWith('/api/categories')) {
      return http.Response(jsonEncode({'success': true, 'categories': []}), 200);
    }
    if (path.endsWith('/api/products')) {
      return http.Response(jsonEncode({'success': true, 'products': []}), 200);
    }
    if (path.endsWith('/api/payment-methods')) {
      return http.Response(jsonEncode({'success': true, 'payment_methods': []}), 200);
    }

    if (path.endsWith('/api/cash-float/terminal-report')) {
      return http.Response(
        jsonEncode({
          'success': true,
          'date': '2026-11-10',
          'total_shifts': 1,
          'terminals': [],
          'selected_terminal': null,
          'shifts': [],
          'transactions': [],
          'orders': [],
          'refunds': [],
        }),
        200,
      );
    }

    return http.Response('{"success":false}', 404);
  });
}

Future<void> _setupServices({
  double expectedCash = 3500.0,
  List<Map<String, dynamic>>? recordedTransactions,
}) async {
  SharedPreferences.setMockInitialValues({
    AppConstants.prefToken: 'test-token',
    AppConstants.prefUser: _user.toJsonString(),
    SettingsService.prefGridColumnsKey: 4,
    SettingsService.prefTaxKey: 5.0,
  });
  PrinterService.instance.resetMigrationCache();
  SettingsService.setMockSqliteDb(null);
  ProductRepository.instance.cache = InMemoryProductCache();
  FloorTableRepository.instance.cache = InMemoryFloorTableCache();
  await ProductCatalog.instance.resetForTests();
  await FloorPlanState.instance.resetForTests();
  await TerminalService.instance.selectTerminal(_primaryTerminal);

  final mock = _createMockClient(
    expectedCash: expectedCash,
    recordedTransactions: recordedTransactions,
  );
  CashFloatService.instance.client = mock;
  TerminalService.instance.client = mock;
  ProductService.instance.client = mock;
  CategoryService.instance.client = mock;
  FloorTableService.instance.client = mock;
  OrderService.instance.client = mock;
  SettingsService.instance.client = mock;

  await CashFloatService.instance.fetchCurrentShift();
}

void main() {
  tearDown(() {
    CashFloatService.instance.client = http.Client();
    TerminalService.instance.client = http.Client();
    ProductService.instance.client = http.Client();
    CategoryService.instance.client = http.Client();
    FloorTableService.instance.client = http.Client();
    OrderService.instance.client = http.Client();
    SettingsService.instance.client = http.Client();
  });

  testWidgets(
      'Issue 2: CashShiftsScreen renders cleanly via Settings and DrawerStatusPill without black screen or exceptions',
      (tester) async {
    await _setupServices(expectedCash: 3500.0);

    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(1400, 900);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark().copyWith(
          scaffoldBackgroundColor: AppConstants.backgroundDark,
        ),
        home: const MainScreen(),
      ),
    );
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump(const Duration(milliseconds: 300));
    _assertNoException(tester, 'initial MainScreen');

    // 1. Open via Settings -> Cash Register Shifts
    await tester.tap(find.text('Settings'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cash Register Shifts'));
    await tester.pumpAndSettle();
    _assertNoException(tester, 'Settings -> Cash Register Shifts');

    expect(find.byType(CashShiftsScreen), findsOneWidget);
    expect(find.text('Cash Register Shifts & Reports'), findsOneWidget);
    expect(find.text('Shift #SHIFT-20261110-005'), findsOneWidget);
    expect(find.text('Shift #SHIFT-20261110-004'), findsOneWidget);

    // 2. Switch to Daily Consolidated Report tab
    await tester.tap(find.text('Daily Consolidated Report'));
    await tester.pumpAndSettle();
    _assertNoException(tester, 'Daily Consolidated Report tab');

    final now = DateTime.now();
    final todayStr =
        '${now.year.toString().padLeft(4, '0')}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';
    expect(find.text('Total Shifts'), findsOneWidget);
    expect(find.text('Shift Breakdown for $todayStr'), findsOneWidget);
    expect(find.text('SHIFT-20261110-005'), findsOneWidget);
    expect(find.text('SHIFT-20261110-004'), findsOneWidget);

    // 3. Switch back and open View Breakdown & Transactions modal
    await tester.tap(find.text('Shift History'));
    await tester.pumpAndSettle();
    _assertNoException(tester, 'Back to Shift History tab');

    await tester.tap(find.text('View Breakdown & Transactions').first);
    await tester.pumpAndSettle();
    _assertNoException(tester, 'View Breakdown modal');

    expect(find.text('ORD-741150'), findsOneWidget);
    expect(find.text('Initial Opening Float'), findsOneWidget);

    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();
    _assertNoException(tester, 'Close breakdown modal');

    // 4. Open via sidebar Cash Drawer option -> View Shift History & Consolidated Reports
    expect(find.byType(DrawerStatusPill), findsNothing);
    await tester.tap(find.text('Cash Drawer'));
    await tester.pumpAndSettle();
    _assertNoException(tester, 'Open sidebar Cash Drawer action sheet');

    await tester.tap(find.text('View Shift History & Consolidated Reports'));
    await tester.pumpAndSettle();
    _assertNoException(tester, 'Sidebar Cash Drawer -> CashShiftsScreen');

    expect(find.text('Cash Register Shifts & Reports'), findsWidgets);
  });

  testWidgets(
      'Issue 1: Cashout exceeding available drawer balance shows popup and blocks backend call; valid cashout up to balance succeeds',
      (tester) async {
    final recorded = <Map<String, dynamic>>[];
    await _setupServices(expectedCash: 3500.0, recordedTransactions: recorded);

    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(1400, 900);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (ctx) => Center(
              child: ElevatedButton(
                onPressed: () => CashMovementDialog.show(ctx, initialType: 'Cash Out'),
                child: const Text('OPEN_DIALOG'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('OPEN_DIALOG'));
    await tester.pumpAndSettle();
    _assertNoException(tester, 'CashMovementDialog mount');

    // 1. Attempt Cash Out of 4000 when drawer balance is 3500 -> blocked with popup
    final amountField = find.byType(TextField).first;
    await tester.enterText(amountField, '4000');
    await tester.tap(find.text('Record & Kick Drawer'));
    await tester.pumpAndSettle();
    _assertNoException(tester, 'Overdraft cashout popup');

    expect(find.text('The cash drawer does not have sufficient balance.'), findsOneWidget);
    expect(recorded, isEmpty);

    // Dismiss popup with OK and verify dialog remains open
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    _assertNoException(tester, 'Dismiss insufficient balance popup');

    expect(find.text('The cash drawer does not have sufficient balance.'), findsNothing);
    expect(find.text('Cash Drawer Movement'), findsOneWidget);
    expect(recorded, isEmpty);

    // 2. Attempt Safe Drop of 3500.01 -> also blocked
    await tester.tap(find.text('Safe Drop'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, '3500.01');
    await tester.tap(find.text('Record & Kick Drawer'));
    await tester.pumpAndSettle();

    expect(find.text('The cash drawer does not have sufficient balance.'), findsOneWidget);
    expect(recorded, isEmpty);
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();

    // 3. Switch back to Cash Out and enter exact available balance (3500) -> succeeds
    await tester.tap(find.text('Cash Out'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, '3500');
    await tester.tap(find.text('Record & Kick Drawer'));
    await tester.pumpAndSettle();
    _assertNoException(tester, 'Valid exact-balance cashout');

    expect(find.text('The cash drawer does not have sufficient balance.'), findsNothing);
    expect(recorded.length, 1);
    expect(recorded.first['transaction_type'], 'Cash Out');
    expect(recorded.first['amount'], 3500.0);
  });

  testWidgets(
      'Issue 1: Cash In allows any positive amount and negative/zero drawer balance blocks Cash Out cleanly',
      (tester) async {
    final recorded = <Map<String, dynamic>>[];
    await _setupServices(expectedCash: -361.43, recordedTransactions: recorded);

    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(1400, 900);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (ctx) => Center(
              child: ElevatedButton(
                onPressed: () => CashMovementDialog.show(ctx, initialType: 'Cash Out'),
                child: const Text('OPEN_DIALOG'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('OPEN_DIALOG'));
    await tester.pumpAndSettle();

    // Positive Cash Out on negative drawer balance -> blocked with popup
    await tester.enterText(find.byType(TextField).first, '100');
    await tester.tap(find.text('Record & Kick Drawer'));
    await tester.pumpAndSettle();

    expect(find.text('The cash drawer does not have sufficient balance.'), findsOneWidget);
    expect(recorded, isEmpty);

    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();

    // Switching to Cash In allows adding 4000 without balance restriction
    await tester.tap(find.text('Cash In'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, '4000');
    await tester.tap(find.text('Record & Kick Drawer'));
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump(const Duration(milliseconds: 500));
    _assertNoException(tester, 'Cash In submit');

    expect(recorded.length, 1);
    expect(recorded.first['transaction_type'], 'Cash In');
    expect(recorded.first['amount'], 4000.0);
  });

  testWidgets(
      'Issue 1 E2E: Opening Cash Out from DrawerStatusPill uses parent context safely and blocks overdraft',
      (tester) async {
    final recorded = <Map<String, dynamic>>[];
    await _setupServices(expectedCash: 3500.0, recordedTransactions: recorded);

    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(1400, 900);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: Center(child: DrawerStatusPill()),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.textContaining('Drawer: '));
    await tester.pumpAndSettle();
    _assertNoException(tester, 'DrawerStatusPill sheet open');

    await tester.tap(
      find.ancestor(
        of: find.byIcon(Icons.remove_circle_outline_rounded),
        matching: find.byType(InkWell),
      ),
    );
    await tester.pumpAndSettle();
    _assertNoException(tester, 'CashMovementDialog from DrawerStatusPill');

    await tester.enterText(find.byType(TextField).first, '4000');
    await tester.tap(find.text('Record & Kick Drawer'));
    await tester.pumpAndSettle();

    expect(find.text('The cash drawer does not have sufficient balance.'), findsOneWidget);
    expect(recorded, isEmpty);

    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    _assertNoException(tester, 'After dismissing overdraft alert');
  });

  test('Issue 2 models & ESC/POS helpers safely parse MySQL stringified decimals', () {
    final tx = CashFloatTransactionModel.fromJson({
      'id': '35',
      'shift_id': '16',
      'business_id': 988,
      'terminal_id': '3',
      'transaction_type': 'Opening Float',
      'amount': '1000.50',
      'reason': 'Initial Opening Float',
      'user_id': '19',
      'username': 'santhosh',
      'created_at': '2026-11-10T03:50:51.000Z',
    });
    expect(tx.id, 35);
    expect(tx.amount, 1000.5);

    final zBytes = buildShiftZReport(
      businessName: 'Test Restaurant',
      summary: {
        'shift_number': 'SHIFT-20261110-005',
        'terminal_name': 'New Terminal',
        'opening_float': '1000.00',
        'cash_in': '0.00',
        'cash_out': '0.00',
        'cash_sales': '2500.00',
        'cash_refunds': '0.00',
        'expected_cash': '3500.00',
        'actual_cash': '3500.00',
        'discrepancy': '0.00',
      },
    );
    expect(zBytes, isNotEmpty);

    final dailyBytes = buildDailyConsolidatedReport(
      businessName: 'Test Restaurant',
      targetDate: '2026-11-10',
      summary: {
        'total_shifts': 2,
        'total_opening_float': '3000.00',
        'total_cash_in': '0.00',
        'total_cash_out': '256.00',
        'total_cash_sales': '2582.61',
        'total_cash_refunds': '0.00',
        'total_expected_cash': '5326.61',
        'total_actual_cash': '1826.61',
        'total_discrepancy': '0.00',
      },
      shifts: [
        {
          'id': 16,
          'shift_number': 'SHIFT-20261110-005',
          'status': 'Open',
          'expected_cash': '3500.00',
          'actual_cash': null,
          'discrepancy': null,
        },
        {
          'id': 15,
          'shift_number': 'SHIFT-20261110-004',
          'status': 'Closed',
          'expected_cash': '1826.61',
          'actual_cash': '1826.61',
          'discrepancy': '0.00',
        },
      ],
    );
    expect(dailyBytes, isNotEmpty);
  });

  test('Z-Report ESC/POS output includes accurate Expected in Drawer, Cash Sales, Gross Sales, and Net Sales', () {
    final openReprintBytes = buildShiftZReport(
      businessName: 'Test Restaurant',
      summary: {
        'shift_number': 'SHIFT-20261110-001',
        'terminal_name': 'New Terminal',
        'status': 'Open',
        'opened_at': '2026-11-10T06:33:12.000Z',
        'closed_at': null,
        'opened_by': 'santhosh',
        'closed_by': null,
        'opening_float': 2000.0,
        'cash_in': 500.0,
        'cash_out': 500.0,
        'cash_sales': 1425.09,
        'cash_order_count': 3,
        'cash_refunds': 0.0,
        'cash_refund_count': 0,
        'card_sales': 100.0,
        'card_order_count': 1,
        'upi_sales': 50.0,
        'upi_order_count': 1,
        'other_sales': 25.0,
        'other_order_count': 1,
        'gross_sales': 1600.09,
        'total_refunds': 0.0,
        'net_sales': 1600.09,
        'expected_cash': 3425.09,
      },
    );

    final openText = utf8.decode(openReprintBytes, allowMalformed: true);
    expect(openText, contains('Expected in Drawer:'));
    expect(openText, contains('Rs 3425.09'));
    expect(openText, contains('(+) Cash Sales (3 orders):'));
    expect(openText, contains('Rs 1425.09'));
    expect(openText, contains('Other Non-Cash (1 orders):'));
    expect(openText, contains('Rs 25.00'));
    expect(openText, contains('Gross Sales:'));
    expect(openText, contains('Rs 1600.09'));
    expect(openText, contains('Net Sales:'));
    expect(openText, contains('In Progress'));
    expect(openText, contains('Active'));

    // Fallback check when gross_sales/net_sales/expected_cash are omitted and total_refunds includes non-cash refunds
    final fallbackBytes = buildShiftZReport(
      businessName: 'Test Restaurant',
      summary: {
        'shift_number': 'SHIFT-20261110-002',
        'terminal_name': 'New Terminal',
        'status': 'Closed',
        'opening_float': 0.0,
        'cash_in': 1000.0,
        'cash_out': 300.0,
        'cash_sales': 800.0,
        'cash_order_count': 2,
        'cash_refunds': 100.0,
        'cash_refund_count': 1,
        'total_refunds': 150.0,
        'card_sales': 400.0,
        'card_order_count': 1,
        'upi_sales': 300.0,
        'upi_order_count': 1,
        'other_sales': 250.0,
        'other_order_count': 1,
      },
    );

    final fallbackText = utf8.decode(fallbackBytes, allowMalformed: true);
    expect(fallbackText, contains('Rs 1400.00')); // Expected in Drawer
    expect(fallbackText, contains('Rs 1750.00')); // Gross Sales
    expect(fallbackText, contains('Rs 150.00'));  // Total Refunds
    expect(fallbackText, contains('Rs 1600.00')); // Net Sales

    final dailyBytes = buildDailyConsolidatedReport(
      businessName: 'Test Restaurant',
      targetDate: '2026-11-10',
      summary: {
        'total_shifts': 1,
        'total_opening_float': 2000.0,
        'total_cash_in': 500.0,
        'total_cash_out': 500.0,
        'total_cash_sales': 1425.09,
        'total_cash_refunds': 0.0,
        'total_refunds': 50.0,
        'total_card_sales': 100.0,
        'total_upi_sales': 50.0,
        'total_other_sales': 25.0,
        'total_gross_sales': 1600.09,
        'total_net_sales': 1550.09,
        'total_expected_cash': 3425.09,
        'total_actual_cash': 0.0,
        'total_discrepancy': 0.0,
      },
      shifts: [],
    );
    final dailyText = utf8.decode(dailyBytes, allowMalformed: true);
    expect(dailyText, contains('Net Expected Cash:'));
    expect(dailyText, contains('Rs 3425.09'));
    expect(dailyText, contains('Total Gross Sales:'));
    expect(dailyText, contains('Rs 1600.09'));
    expect(dailyText, contains('Total Net Sales:'));
    expect(dailyText, contains('Rs 1550.09'));
  });

  testWidgets(
      'CashShiftsScreen breakdown modal refreshes summary figures from /shifts/:id details payload',
      (tester) async {
    await _setupServices(expectedCash: 3500.0);

    // Override client to return updated live metrics on /shifts/16 even if initial list had older values
    CashFloatService.instance.client = MockClient((request) async {
      final path = request.url.path;
      if (path.endsWith('/api/terminals')) {
        return http.Response(jsonEncode({'success': true, 'terminals': []}), 200);
      }
      if (path.endsWith('/api/cash-float/shifts')) {
        return http.Response(
          jsonEncode({
            'success': true,
            'total': 1,
            'shifts': [
              {
                'id': 16,
                'shift_number': 'SHIFT-20261110-001',
                'business_id': '988',
                'terminal_id': 3,
                'terminal_name': 'New Terminal',
                'terminal_type': 'Primary',
                'opened_by_user_id': 19,
                'opened_by_username': 'santhosh',
                'status': 'Open',
                'opened_at': '2026-11-10T06:33:12.000Z',
                'opening_float': 2000.0,
                'total_cash_in': 500.0,
                'total_cash_out': 500.0,
                'total_cash_sales': 1425.09,
                'total_cash_refunds': 0.0,
                'expected_cash': 3425.09,
              }
            ],
          }),
          200,
        );
      }
      if (path.endsWith('/api/cash-float/shifts/16')) {
        return http.Response(
          jsonEncode({
            'success': true,
            'shift': {
              'id': 16,
              'shift_number': 'SHIFT-20261110-001',
              'business_id': '988',
              'terminal_id': 3,
              'terminal_name': 'New Terminal',
              'terminal_type': 'Primary',
              'opened_by_user_id': 19,
              'opened_by_username': 'santhosh',
              'status': 'Open',
              'opened_at': '2026-11-10T06:33:12.000Z',
              'opening_float': 2000.0,
              'total_cash_in': 500.0,
              'total_cash_out': 500.0,
              'total_cash_sales': 1525.09,
              'total_cash_refunds': 0.0,
              'expected_cash': 3525.09,
            },
            'transactions': [],
            'orders': [],
            'refunds': [],
          }),
          200,
        );
      }
      if (path.endsWith('/api/cash-float/daily-consolidated')) {
        return http.Response(
          jsonEncode({
            'success': true,
            'date': '2026-11-10',
            'summary': {
              'total_opening_float': 2000.0,
              'total_cash_in': 500.0,
              'total_cash_out': 500.0,
              'total_cash_sales': 1425.09,
              'total_cash_refunds': 0.0,
              'total_expected_cash': 3425.09,
              'total_actual_cash': 0.0,
              'total_discrepancy': 0.0,
            },
            'shifts': [],
          }),
          200,
        );
      }
      return http.Response('{"success":false}', 404);
    });

    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(1400, 900);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(const MaterialApp(home: CashShiftsScreen()));
    await tester.pumpAndSettle();
    _assertNoException(tester, 'CashShiftsScreen initial load');

    expect(find.text('₹1425.09'), findsWidgets);
    expect(find.text('₹3425.09'), findsWidgets);

    await tester.tap(find.text('View Breakdown & Transactions'));
    await tester.pumpAndSettle();
    _assertNoException(tester, 'Breakdown refreshed metrics');

    expect(find.descendant(of: find.byType(Dialog), matching: find.text('₹1525.09')), findsWidgets);
    expect(find.descendant(of: find.byType(Dialog), matching: find.text('₹3525.09')), findsOneWidget);
  });

  test('Terminal-scoped Z-Report ESC/POS output formats TERMINAL Z-REPORT and exact payment_breakdown lines', () {
    final termBytes = buildShiftZReport(
      businessName: 'Test Restaurant',
      summary: {
        'shift_number': 'SHIFT-20261110-001',
        'terminal_name': 'New Sub Terminal',
        'terminal_type': 'Sub',
        'is_terminal_report': true,
        'status': 'Open',
        'opened_at': '2026-11-10T06:33:12.000Z',
        'opened_by': 'santhosh',
        'opening_float': 0.0,
        'cash_in': 0.0,
        'cash_out': 0.0,
        'cash_sales': 1100.0,
        'cash_order_count': 1,
        'cash_refunds': 0.0,
        'cash_refund_count': 0,
        'other_sales': 450.0,
        'other_order_count': 2,
        'gross_sales': 1550.0,
        'total_refunds': 0.0,
        'net_sales': 1550.0,
        'expected_cash': 1100.0,
        'payment_breakdown': [
          {'payment_method': 'Cash', 'order_count': 1, 'total_amount': 1100.0},
          {'payment_method': 'Google Pay', 'order_count': 2, 'total_amount': 450.0},
        ],
      },
    );

    final termText = utf8.decode(termBytes, allowMalformed: true);
    expect(termText, contains('TERMINAL Z-REPORT'));
    expect(termText, contains('TERMINAL SHIFT (SUB)'));
    expect(termText, contains('New Sub Terminal (Sub)'));
    expect(termText, contains('--- PAYMENT DETAILS ---'));
    expect(termText, contains('Cash (1 orders):'));
    expect(termText, contains('Rs 1100.00'));
    expect(termText, contains('Google Pay (2 orders):'));
    expect(termText, contains('Rs 450.00'));
    expect(termText, contains('Gross Sales:'));
    expect(termText, contains('Rs 1550.00'));
    expect(termText, contains('Expected in Drawer:'));
  });

  testWidgets(
      'Enhancement: Terminal Shift Report tab sits right of Daily Consolidated, shows all Primary & Subterminals, filters on selection, and scopes View Details Z-Report',
      (tester) async {
    await _setupServices(expectedCash: 3425.09);

    final requestedUris = <Uri>[];

    final primaryTermReport = {
      'terminal_id': 3,
      'terminal_name': 'New Terminal',
      'terminal_code': '35252',
      'terminal_type': 'Primary',
      'status': 'Active',
      'summary': {
        'shift_count': 1,
        'evaluated_shifts_count': 1,
        'order_count': 2,
        'refund_count': 0,
        'opening_float': 2000.0,
        'cash_in': 500.0,
        'cash_out': 500.0,
        'cash_sales': 325.09,
        'cash_order_count': 2,
        'non_cash_sales': 0.0,
        'non_cash_order_count': 0,
        'total_refunds': 0.0,
        'gross_sales': 325.09,
        'net_sales': 325.09,
        'expected_cash': 2325.09,
        'payment_breakdown': [
          {'payment_method': 'Cash', 'order_count': 2, 'total_amount': 325.09},
        ],
      },
      'shifts': [
        {
          'id': 1,
          'shift_number': 'SHIFT-20261110-001',
          'terminal_id': 3,
          'terminal_name': 'New Terminal',
          'terminal_type': 'Primary',
          'opened_by_user_id': 19,
          'opened_by_username': 'santhosh',
          'status': 'Open',
          'opened_at': '2026-11-10T06:33:12.000Z',
          'opening_float': 2000.0,
          'total_cash_in': 500.0,
          'total_cash_out': 500.0,
          'total_cash_sales': 325.09,
          'total_card_sales': 0.0,
          'total_upi_sales': 0.0,
          'total_other_sales': 0.0,
          'total_cash_refunds': 0.0,
          'expected_cash': 2325.09,
          'total_order_count': 2,
          'has_activity': true,
        },
      ],
    };

    final sub4TermReport = {
      'terminal_id': 4,
      'terminal_name': 'New Terminal EEE',
      'terminal_code': 'SUB-444',
      'terminal_type': 'Sub',
      'status': 'Active',
      'summary': {
        'shift_count': 0,
        'evaluated_shifts_count': 1,
        'order_count': 0,
        'refund_count': 0,
        'opening_float': 0.0,
        'cash_in': 0.0,
        'cash_out': 0.0,
        'cash_sales': 0.0,
        'cash_order_count': 0,
        'non_cash_sales': 0.0,
        'non_cash_order_count': 0,
        'total_refunds': 0.0,
        'gross_sales': 0.0,
        'net_sales': 0.0,
        'expected_cash': 0.0,
        'payment_breakdown': [],
      },
      'shifts': [
        {
          'id': 1,
          'shift_number': 'SHIFT-20261110-001',
          'terminal_id': 4,
          'terminal_name': 'New Terminal EEE',
          'terminal_type': 'Sub',
          'opened_by_user_id': 19,
          'opened_by_username': 'santhosh',
          'status': 'Open',
          'opened_at': '2026-11-10T06:33:12.000Z',
          'opening_float': 0.0,
          'total_cash_in': 0.0,
          'total_cash_out': 0.0,
          'total_cash_sales': 0.0,
          'total_card_sales': 0.0,
          'total_upi_sales': 0.0,
          'total_other_sales': 0.0,
          'total_cash_refunds': 0.0,
          'expected_cash': 0.0,
          'total_order_count': 0,
          'has_activity': false,
        },
      ],
    };

    final sub5TermReport = {
      'terminal_id': 5,
      'terminal_name': 'New Sub Terminal',
      'terminal_code': 'SUB-555',
      'terminal_type': 'Sub',
      'status': 'Active',
      'summary': {
        'shift_count': 1,
        'evaluated_shifts_count': 1,
        'order_count': 2,
        'refund_count': 0,
        'opening_float': 0.0,
        'cash_in': 0.0,
        'cash_out': 0.0,
        'cash_sales': 1100.0,
        'cash_order_count': 1,
        'non_cash_sales': 450.0,
        'non_cash_order_count': 1,
        'total_refunds': 0.0,
        'gross_sales': 1550.0,
        'net_sales': 1550.0,
        'expected_cash': 1100.0,
        'payment_breakdown': [
          {'payment_method': 'Cash', 'order_count': 1, 'total_amount': 1100.0},
          {'payment_method': 'Google Pay', 'order_count': 1, 'total_amount': 450.0},
        ],
      },
      'shifts': [
        {
          'id': 1,
          'shift_number': 'SHIFT-20261110-001',
          'terminal_id': 5,
          'terminal_name': 'New Sub Terminal',
          'terminal_type': 'Sub',
          'opened_by_user_id': 19,
          'opened_by_username': 'santhosh',
          'status': 'Open',
          'opened_at': '2026-11-10T06:33:12.000Z',
          'opening_float': 0.0,
          'total_cash_in': 0.0,
          'total_cash_out': 0.0,
          'total_cash_sales': 1100.0,
          'total_card_sales': 0.0,
          'total_upi_sales': 0.0,
          'total_other_sales': 450.0,
          'total_cash_refunds': 0.0,
          'expected_cash': 1100.0,
          'total_order_count': 2,
          'has_activity': true,
        },
      ],
    };

    final mockClient = MockClient((request) async {
      requestedUris.add(request.url);
      final path = request.url.path;
      final qp = request.url.queryParameters;

      if (path.endsWith('/api/terminals')) {
        return http.Response(
          jsonEncode({
            'success': true,
            'terminals': [
              {
                'id': 3,
                'business_id': '988',
                'terminal_name': 'New Terminal',
                'terminal_code': '35252',
                'terminal_type': 'Primary',
                'status': 'Active',
                'print_receipt': 1,
              },
              {
                'id': 4,
                'business_id': '988',
                'terminal_name': 'New Terminal EEE',
                'terminal_code': 'SUB-444',
                'terminal_type': 'Sub',
                'status': 'Active',
                'print_receipt': 0,
              },
              {
                'id': 5,
                'business_id': '988',
                'terminal_name': 'New Sub Terminal',
                'terminal_code': 'SUB-555',
                'terminal_type': 'Sub',
                'status': 'Active',
                'print_receipt': 0,
              },
            ],
          }),
          200,
        );
      }

      if (path.endsWith('/api/cash-float/shifts')) {
        return http.Response(
          jsonEncode({'success': true, 'total': 1, 'shifts': []}),
          200,
        );
      }

      if (path.endsWith('/api/cash-float/daily-consolidated')) {
        return http.Response(
          jsonEncode({
            'success': true,
            'date': '2026-11-10',
            'summary': {'total_expected_cash': 3425.09},
            'shifts': [],
          }),
          200,
        );
      }

      if (path.endsWith('/api/cash-float/terminal-report')) {
        final tid = qp['terminalId'];
        if (tid == '5') {
          return http.Response(
            jsonEncode({
              'success': true,
              'date': '2026-11-10',
              'total_shifts': 1,
              'terminals': [primaryTermReport, sub4TermReport, sub5TermReport],
              'selected_terminal': sub5TermReport,
              'shifts': sub5TermReport['shifts'],
              'transactions': [],
              'orders': [
                {
                  'id': 4686,
                  'order_number': 'ORD-182466',
                  'shift_id': 1,
                  'shift_number': 'SHIFT-20261110-001',
                  'order_type': 'DineIn',
                  'payment_method': 'Cash',
                  'grand_total': '1100.00',
                  'order_status': 'Completed',
                  'terminal_id': 5,
                  'terminal_name': 'New Sub Terminal',
                  'terminal_type': 'Sub',
                  'created_at': '2026-11-10T07:10:00.000Z',
                },
                {
                  'id': 4690,
                  'order_number': 'ORD-SUB5GP',
                  'shift_id': 1,
                  'shift_number': 'SHIFT-20261110-001',
                  'order_type': 'QuickSale',
                  'payment_method': 'Google Pay',
                  'grand_total': '450.00',
                  'order_status': 'Completed',
                  'terminal_id': 5,
                  'terminal_name': 'New Sub Terminal',
                  'terminal_type': 'Sub',
                  'created_at': '2026-11-10T07:20:00.000Z',
                },
              ],
              'refunds': [],
            }),
            200,
          );
        }

        return http.Response(
          jsonEncode({
            'success': true,
            'date': '2026-11-10',
            'total_shifts': 1,
            'terminals': [primaryTermReport, sub4TermReport, sub5TermReport],
            'selected_terminal': null,
            'shifts': [],
            'transactions': [],
            'orders': [],
            'refunds': [],
          }),
          200,
        );
      }

      if (path.endsWith('/api/cash-float/shifts/1')) {
        final tid = qp['terminalId'];
        if (tid == '5') {
          return http.Response(
            jsonEncode({
              'success': true,
              'shift': {
                'id': 1,
                'shift_number': 'SHIFT-20261110-001',
                'business_id': '988',
                'terminal_id': 5,
                'terminal_name': 'New Sub Terminal',
                'terminal_type': 'Sub',
                'opened_by_user_id': 19,
                'opened_by_username': 'santhosh',
                'status': 'Open',
                'opened_at': '2026-11-10T06:33:12.000Z',
                'opening_float': 0.0,
                'total_cash_in': 0.0,
                'total_cash_out': 0.0,
                'total_cash_sales': 1100.0,
                'total_card_sales': 0.0,
                'total_upi_sales': 0.0,
                'total_other_sales': 450.0,
                'total_cash_refunds': 0.0,
                'expected_cash': 1100.0,
              },
              'selected_terminal': {
                'id': 5,
                'terminal_name': 'New Sub Terminal',
                'terminal_type': 'Sub',
              },
              'summary': {
                'terminal_id': 5,
                'terminal_name': 'New Sub Terminal',
                'terminal_type': 'Sub',
                'is_terminal_report': true,
                'gross_sales': 1550.0,
                'total_refunds': 0.0,
                'net_sales': 1550.0,
                'expected_cash': 1100.0,
                'payment_breakdown': [
                  {'payment_method': 'Cash', 'order_count': 1, 'total_amount': 1100.0},
                  {'payment_method': 'Google Pay', 'order_count': 1, 'total_amount': 450.0},
                ],
              },
              'transactions': [],
              'orders': [
                {
                  'id': 4686,
                  'order_number': 'ORD-182466',
                  'payment_method': 'Cash',
                  'grand_total': '1100.00',
                  'order_status': 'Completed',
                  'created_at': '2026-11-10T07:10:00.000Z',
                },
                {
                  'id': 4690,
                  'order_number': 'ORD-SUB5GP',
                  'payment_method': 'Google Pay',
                  'grand_total': '450.00',
                  'order_status': 'Completed',
                  'created_at': '2026-11-10T07:20:00.000Z',
                },
              ],
              'refunds': [],
            }),
            200,
          );
        }
      }

      if (path.endsWith('/api/cash-float/summary/1')) {
        return http.Response(
          jsonEncode({
            'success': true,
            'summary': {
              'shift_id': 1,
              'shift_number': 'SHIFT-20261110-001',
              'terminal_id': 5,
              'terminal_name': 'New Sub Terminal',
              'terminal_type': 'Sub',
              'is_terminal_report': true,
              'status': 'Open',
              'opening_float': 0.0,
              'cash_in': 0.0,
              'cash_out': 0.0,
              'cash_sales': 1100.0,
              'cash_order_count': 1,
              'cash_refunds': 0.0,
              'other_sales': 450.0,
              'other_order_count': 1,
              'gross_sales': 1550.0,
              'total_refunds': 0.0,
              'net_sales': 1550.0,
              'expected_cash': 1100.0,
              'payment_breakdown': [
                {'payment_method': 'Cash', 'order_count': 1, 'total_amount': 1100.0},
                {'payment_method': 'Google Pay', 'order_count': 1, 'total_amount': 450.0},
              ],
            },
          }),
          200,
        );
      }

      return http.Response('{"success":false}', 404);
    });

    CashFloatService.instance.client = mockClient;
    TerminalService.instance.client = mockClient;

    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(1280, 800);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(const MaterialApp(home: CashShiftsScreen()));
    await tester.pumpAndSettle();
    _assertNoException(tester, 'CashShiftsScreen init with terminal reports');

    // Verify Terminal Shift Report tab sits to the RIGHT of Daily Consolidated Report
    final dailyTab = find.text('Daily Consolidated Report');
    final termTab = find.text('Terminal Shift Report');
    expect(dailyTab, findsOneWidget);
    expect(termTab, findsOneWidget);
    expect(
      tester.getTopLeft(termTab).dx,
      greaterThan(tester.getTopRight(dailyTab).dx),
    );

    // Tap Terminal Shift Report tab -> displays all Primary and Subterminals
    await tester.tap(termTab);
    await tester.pumpAndSettle();
    _assertNoException(tester, 'Switch to Terminal Shift Report tab');

    expect(find.text('New Terminal'), findsWidgets);
    expect(find.text('New Terminal EEE'), findsWidgets);
    expect(find.text('New Sub Terminal'), findsWidgets);
    expect(find.text('Primary'), findsWidgets);
    expect(find.text('Sub'), findsWidgets);
    expect(find.text('3 Primary & Subterminals'), findsOneWidget);

    // Select Subterminal #5 ('New Sub Terminal') -> strictly filtered shift details & transactions
    await tester.tap(find.text('New Sub Terminal').first);
    await tester.pumpAndSettle();
    _assertNoException(tester, 'Select New Sub Terminal');

    expect(
      requestedUris.any((u) =>
          u.path.endsWith('/api/cash-float/terminal-report') &&
          u.queryParameters['terminalId'] == '5'),
      isTrue,
    );
    expect(find.text('Payment Breakdown — New Sub Terminal'), findsOneWidget);
    expect(find.text('Transactions & Orders — New Sub Terminal (2)'), findsOneWidget);
    expect(find.text('ORD-182466'), findsOneWidget);
    expect(find.text('ORD-SUB5GP'), findsOneWidget);
    // Primary order / float must not leak into Subterminal 5 detail
    expect(find.text('ORD-585290'), findsNothing);
    expect(find.text('No cash drawer movements recorded for New Sub Terminal on this date.'), findsOneWidget);

    // Click View Details -> opens Terminal Z-Report strictly scoped to New Sub Terminal (#5)
    final viewDetailsBtn = find.text('View Details').first;
    await tester.ensureVisible(viewDetailsBtn);
    await tester.tap(viewDetailsBtn);
    await tester.pumpAndSettle();
    _assertNoException(tester, 'Open View Details Z-Report for Subterminal 5');

    expect(
      requestedUris.any((u) =>
          u.path.endsWith('/api/cash-float/shifts/1') &&
          u.queryParameters['terminalId'] == '5'),
      isTrue,
    );
    expect(find.text('Terminal Z-Report — New Sub Terminal (Sub)'), findsOneWidget);
    expect(find.text('Payment Details — New Sub Terminal'), findsOneWidget);
    expect(find.text('Transactions & Orders — New Sub Terminal (2)'), findsWidgets);
    expect(find.descendant(of: find.byType(Dialog), matching: find.text('ORD-182466')), findsOneWidget);
    expect(find.descendant(of: find.byType(Dialog), matching: find.text('ORD-SUB5GP')), findsOneWidget);
    expect(find.descendant(of: find.byType(Dialog), matching: find.text('Google Pay')), findsNWidgets(2));
    expect(find.descendant(of: find.byType(Dialog), matching: find.text('₹1550.00')), findsWidgets);

    // Trigger Print Z-Report -> must request /api/cash-float/summary/1?terminalId=5
    final printZBtn = find.descendant(of: find.byType(Dialog), matching: find.text('Print Z-Report'));
    expect(printZBtn, findsOneWidget);
    await tester.tap(printZBtn);
    await tester.pumpAndSettle();
    _assertNoException(tester, 'Trigger terminal Print Z-Report');
    expect(
      requestedUris.any((u) =>
          u.path.endsWith('/api/cash-float/summary/1') &&
          u.queryParameters['terminalId'] == '5'),
      isTrue,
    );

    // Close dialog and navigate back to All Terminals overview
    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();
    _assertNoException(tester, 'Close Terminal Z-Report dialog');

    await tester.ensureVisible(find.text('Back to All Terminals'));
    await tester.tap(find.text('Back to All Terminals'));
    await tester.pumpAndSettle();
    _assertNoException(tester, 'Back to All Terminals');
    expect(find.textContaining('Separate Shift Reports by Terminal'), findsOneWidget);
  });

  testWidgets(
      'UI Improvements: Removes list icon beside POS icon/sidebar, uses styled AppDropdown popups, and renders cleanly across viewports',
      (tester) async {
    await _setupServices(expectedCash: 3500.0);

    final recordedUris = <Uri>[];
    final mockClient = MockClient((request) async {
      recordedUris.add(request.url);
      final path = request.url.path;
      final qp = request.url.queryParameters;

      if (path.endsWith('/api/cash-float/status')) {
        return http.Response(
          jsonEncode({
            'success': true,
            'isOpen': true,
            'activeShift': {
              'id': 1,
              'shift_number': 'SHIFT-20261110-001',
              'terminal_id': 3,
              'terminal_name': 'New Terminal',
              'terminal_type': 'Primary',
              'opened_by_user_id': 19,
              'opened_by_username': 'santhosh',
              'status': 'Open',
              'opened_at': '2026-11-10T06:33:12.000Z',
              'opening_float': '1000.00',
              'total_cash_in': '100.00',
              'total_cash_out': '50.00',
              'total_cash_sales': '2500.00',
              'total_cash_refunds': '0.00',
              'expected_cash': '3550.00',
            },
            'primaryTerminal': {
              'id': 3,
              'terminal_name': 'New Terminal',
              'terminal_code': '35252',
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
            'isOpen': true,
            'shift': {
              'id': 1,
              'shift_number': 'SHIFT-20261110-001',
              'business_id': '988',
              'terminal_id': 3,
              'terminal_name': 'New Terminal',
              'terminal_type': 'Primary',
              'opened_by_user_id': 19,
              'opened_by_username': 'santhosh',
              'status': 'Open',
              'opened_at': '2026-11-10T06:33:12.000Z',
              'opening_float': 1000.0,
              'total_cash_in': 100.0,
              'total_cash_out': 50.0,
              'total_cash_sales': 2500.0,
              'total_cash_refunds': 0.0,
              'expected_cash': 3550.0,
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
                'id': 3,
                'business_id': '988',
                'terminal_name': 'New Terminal',
                'terminal_code': '35252',
                'terminal_type': 'Primary',
                'status': 'Active',
                'print_receipt': 1,
              },
              {
                'id': 5,
                'business_id': '988',
                'terminal_name': 'New Sub Terminal',
                'terminal_code': '77412',
                'terminal_type': 'Sub',
                'status': 'Active',
                'print_receipt': 0,
              },
            ],
          }),
          200,
        );
      }

      if (path.endsWith('/api/cash-float/shifts')) {
        final shifts = [
          {
            'id': 1,
            'shift_number': 'SHIFT-20261110-001',
            'business_id': '988',
            'terminal_id': 3,
            'terminal_name': 'New Terminal',
            'terminal_type': 'Primary',
            'opened_by_user_id': 19,
            'opened_by_username': 'santhosh',
            'status': 'Open',
            'opened_at': '2026-11-10T06:33:12.000Z',
            'opening_float': '1000.00',
            'total_cash_in': '100.00',
            'total_cash_out': '50.00',
            'total_cash_sales': '2500.00',
            'total_cash_refunds': '0.00',
            'expected_cash': '3550.00',
            'actual_cash': null,
            'discrepancy': null,
          },
          {
            'id': 2,
            'shift_number': 'SHIFT-20261110-002',
            'business_id': '988',
            'terminal_id': 5,
            'terminal_name': 'New Sub Terminal',
            'terminal_type': 'Sub',
            'opened_by_user_id': 19,
            'opened_by_username': 'santhosh',
            'closed_by_user_id': 19,
            'closed_by_username': 'santhosh',
            'status': 'Closed',
            'opened_at': '2026-11-10T05:00:00.000Z',
            'closed_at': '2026-11-10T06:30:00.000Z',
            'opening_float': '0.00',
            'total_cash_in': '0.00',
            'total_cash_out': '0.00',
            'total_cash_sales': '1100.00',
            'total_cash_refunds': '0.00',
            'expected_cash': '1100.00',
            'actual_cash': '1100.00',
            'discrepancy': '0.00',
          },
        ].where((s) {
          if (qp['terminalId'] != null && s['terminal_id'].toString() != qp['terminalId']) {
            return false;
          }
          if (qp['status'] != null && s['status'] != qp['status']) {
            return false;
          }
          return true;
        }).toList();

        return http.Response(
          jsonEncode({
            'success': true,
            'total': shifts.length,
            'page': 1,
            'limit': 100,
            'shifts': shifts,
          }),
          200,
        );
      }

      if (path.endsWith('/api/cash-float/shifts/1')) {
        return http.Response(
          jsonEncode({
            'success': true,
            'shift': {
              'id': 1,
              'shift_number': 'SHIFT-20261110-001',
              'terminal_id': 3,
              'terminal_name': 'New Terminal',
              'terminal_type': 'Primary',
              'opened_by_username': 'santhosh',
              'status': 'Open',
              'opened_at': '2026-11-10T06:33:12.000Z',
              'opening_float': 1000.0,
              'total_cash_in': 100.0,
              'total_cash_out': 50.0,
              'total_cash_sales': 2500.0,
              'total_card_sales': 500.0,
              'total_upi_sales': 0.0,
              'total_other_sales': 0.0,
              'total_cash_refunds': 100.0,
              'expected_cash': 3450.0,
            },
            'summary': {
              'gross_sales': 3000.0,
              'total_refunds': 100.0,
              'net_sales': 2900.0,
              'expected_cash': 3450.0,
              'payment_breakdown': [
                {'payment_method': 'Cash', 'order_count': 2, 'total_amount': 2500.0},
                {'payment_method': 'Card', 'order_count': 1, 'total_amount': 500.0},
              ],
            },
            'transactions': [
              {
                'transaction_type': 'Cash In',
                'amount': '100.00',
                'reason': 'Change Float',
                'username': 'santhosh',
                'created_at': '2026-11-10T06:40:00.000Z',
              },
            ],
            'orders': [
              {
                'order_number': 'ORD-UI-001',
                'payment_method': 'Cash',
                'order_status': 'Completed',
                'grand_total': '2500.00',
                'created_at': '2026-11-10T07:00:00.000Z',
              },
            ],
            'refunds': [
              {
                'refund_number': 'REF-001',
                'refund_payment_method': 'Cash',
                'refund_reason': 'Customer cancelled item',
                'refund_total_amount': '100.00',
                'created_at': '2026-11-10T07:10:00.000Z',
              },
            ],
          }),
          200,
        );
      }

      if (path.endsWith('/api/cash-float/daily-consolidated')) {
        return http.Response(
          jsonEncode({
            'success': true,
            'date': '2026-11-10',
            'total_shifts': 2,
            'summary': {
              'total_opening_float': 1000.0,
              'total_cash_in': 100.0,
              'total_cash_out': 50.0,
              'total_cash_sales': 3600.0,
              'total_cash_refunds': 100.0,
              'total_expected_cash': 4550.0,
              'total_actual_cash': 1100.0,
              'total_discrepancy': 0.0,
            },
            'shifts': [
              {
                'id': 1,
                'shift_number': 'SHIFT-20261110-001',
                'terminal_name': 'New Terminal',
                'opened_by_username': 'santhosh',
                'closed_by_username': null,
                'status': 'Open',
                'expected_cash': '3450.00',
                'actual_cash': null,
                'discrepancy': null,
              },
            ],
          }),
          200,
        );
      }

      if (path.endsWith('/api/cash-float/terminal-report')) {
        final tid = int.tryParse(qp['terminalId'] ?? '');
        final primary = {
          'terminal_id': 3,
          'terminal_name': 'New Terminal',
          'terminal_code': '35252',
          'terminal_type': 'Primary',
          'status': 'Active',
          'summary': {
            'shift_count': 1,
            'evaluated_shifts_count': 1,
            'order_count': 1,
            'cash_order_count': 1,
            'non_cash_order_count': 0,
            'opening_float': 1000.0,
            'cash_in': 100.0,
            'cash_out': 50.0,
            'cash_sales': 2500.0,
            'non_cash_sales': 0.0,
            'total_refunds': 100.0,
            'refund_count': 1,
            'expected_cash': 3450.0,
            'gross_sales': 2500.0,
            'net_sales': 2400.0,
            'payment_breakdown': [
              {'payment_method': 'Cash', 'order_count': 1, 'total_amount': 2500.0},
            ],
          },
          'shifts': [
            {
              'id': 1,
              'shift_number': 'SHIFT-20261110-001',
              'terminal_id': 3,
              'terminal_name': 'New Terminal',
              'terminal_type': 'Primary',
              'opened_by_user_id': 19,
              'opened_by_username': 'santhosh',
              'status': 'Open',
              'opened_at': '2026-11-10T06:33:12.000Z',
              'opening_float': '1000.00',
              'total_cash_in': '100.00',
              'total_cash_out': '50.00',
              'total_cash_sales': '2500.00',
              'total_card_sales': '0.00',
              'total_upi_sales': '0.00',
              'total_other_sales': '0.00',
              'total_cash_refunds': '100.00',
              'expected_cash': '3450.00',
              'total_order_count': 1,
            },
          ],
        };
        final sub = {
          'terminal_id': 5,
          'terminal_name': 'New Sub Terminal',
          'terminal_code': '77412',
          'terminal_type': 'Sub',
          'status': 'Active',
          'summary': {
            'shift_count': 1,
            'evaluated_shifts_count': 1,
            'order_count': 1,
            'cash_order_count': 1,
            'non_cash_order_count': 0,
            'opening_float': 0.0,
            'cash_in': 0.0,
            'cash_out': 0.0,
            'cash_sales': 1100.0,
            'non_cash_sales': 0.0,
            'total_refunds': 0.0,
            'refund_count': 0,
            'expected_cash': 1100.0,
            'gross_sales': 1100.0,
            'net_sales': 1100.0,
            'payment_breakdown': [
              {'payment_method': 'Cash', 'order_count': 1, 'total_amount': 1100.0},
            ],
          },
          'shifts': primary['shifts'],
        };

        return http.Response(
          jsonEncode({
            'success': true,
            'date': '2026-11-10',
            'total_shifts': 1,
            'terminals': [primary, sub],
            'selected_terminal': tid == 5 ? sub : (tid == 3 ? primary : null),
            'shifts': tid == null ? [] : primary['shifts'],
            'transactions': tid == null
                ? []
                : [
                    {
                      'shift_number': 'SHIFT-20261110-001',
                      'transaction_type': 'Cash In',
                      'reason': 'Float top-up',
                      'username': 'santhosh',
                      'amount': '100.00',
                      'created_at': '2026-11-10T06:40:00.000Z',
                    },
                  ],
            'orders': tid == null
                ? []
                : [
                    {
                      'order_number': 'ORD-UI-SUB',
                      'shift_number': 'SHIFT-20261110-001',
                      'order_type': 'QuickSale',
                      'payment_method': 'Cash',
                      'order_status': 'Completed',
                      'grand_total': '1100.00',
                      'created_at': '2026-11-10T07:05:00.000Z',
                    },
                  ],
            'refunds': tid == null
                ? []
                : [
                    {
                      'refund_number': 'REF-TERM-1',
                      'shift_number': 'SHIFT-20261110-001',
                      'refund_payment_method': 'Cash',
                      'refund_reason': 'Returned drink',
                      'refund_total_amount': '100.00',
                      'created_at': '2026-11-10T07:12:00.000Z',
                    },
                  ],
          }),
          200,
        );
      }

      if (path.endsWith('/api/categories')) {
        return http.Response(jsonEncode({'success': true, 'categories': []}), 200);
      }
      if (path.endsWith('/api/products')) {
        return http.Response(jsonEncode({'success': true, 'products': []}), 200);
      }
      if (path.endsWith('/api/payment-methods')) {
        return http.Response(jsonEncode({'success': true, 'payment_methods': []}), 200);
      }

      return http.Response('{"success":false}', 404);
    });

    CashFloatService.instance.client = mockClient;
    TerminalService.instance.client = mockClient;
    ProductService.instance.client = mockClient;
    CategoryService.instance.client = mockClient;
    FloorTableService.instance.client = mockClient;
    OrderService.instance.client = mockClient;
    SettingsService.instance.client = mockClient;

    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(1400, 900);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    // 1. Open CashShiftsScreen inside MainScreen via Settings
    await tester.pumpWidget(const MaterialApp(home: MainScreen()));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();
    _assertNoException(tester, 'MainScreen initial mount at 1400x900');

    await tester.tap(find.text('Settings'));
    await tester.pumpAndSettle();
    _assertNoException(tester, 'Settings screen at 1400x900');
    await tester.tap(find.text('Cash Register Shifts'));
    await tester.pumpAndSettle();
    _assertNoException(tester, 'Open CashShiftsScreen inside MainScreen');

    final cashShiftsFinder = find.byType(CashShiftsScreen);
    expect(cashShiftsFinder, findsOneWidget);

    // Verify the leftover list/menu icon beside the left sidebar & POS icon is removed
    expect(
      find.descendant(
        of: cashShiftsFinder,
        matching: find.byIcon(Icons.menu_rounded),
      ),
      findsNothing,
    );

    // Verify Cash Drawer lives in the sidebar above Close Sale and no DrawerStatusPill
    // is rendered in AppHeader or CashShiftsScreen inside MainScreen
    expect(
      find.descendant(
        of: cashShiftsFinder,
        matching: find.byType(DrawerStatusPill),
      ),
      findsNothing,
    );
    expect(find.byType(DrawerStatusPill), findsNothing);
    expect(
      tester.getRect(find.text('Cash Drawer')).bottom,
      lessThanOrEqualTo(tester.getRect(find.text('Close Sale')).top),
    );

    // Verify left alignment of TabBar and first tab at the 24px gutter (no M3 52px indent)
    final screenLeft = tester.getTopLeft(cashShiftsFinder).dx;
    final tabBarLeft = tester.getTopLeft(find.byType(TabBar).first).dx;
    expect(tabBarLeft - screenLeft, closeTo(24.0, 1.0));
    final firstTabBoxLeft = tester.getTopLeft(find.byType(Tab).first).dx;
    expect(firstTabBoxLeft - screenLeft, closeTo(42.0, 1.0));
    final firstTabLeft = tester.getTopLeft(find.text('Active Shift')).dx;
    expect(firstTabLeft - screenLeft, lessThan(75.0));

    // Verify styled AppDropdown popups replaced native DropdownButton in Shift History
    expect(find.byType(DropdownButton<int?>), findsNothing);
    expect(find.byType(DropdownButton<String>), findsNothing);
    expect(find.byType(AppDropdown<int?>), findsOneWidget);
    expect(find.byType(AppDropdown<String>), findsOneWidget);

    // Select Terminal via styled AppDropdown popup -> filters by terminalId=5
    await tester.tap(find.byType(AppDropdown<int?>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('New Sub Terminal').last);
    await tester.pumpAndSettle();
    _assertNoException(tester, 'Tab 1 Terminal AppDropdown selection');

    expect(
      recordedUris.any((u) =>
          u.path.endsWith('/api/cash-float/shifts') &&
          u.queryParameters['terminalId'] == '5'),
      isTrue,
    );

    // Select Status via styled AppDropdown popup -> filters by status=Open
    await tester.tap(find.byType(AppDropdown<String>));
    await tester.pumpAndSettle();
    expect(find.text('Open Shifts'), findsOneWidget);
    expect(find.text('Closed Shifts'), findsOneWidget);
    await tester.tap(find.text('Open Shifts').last);
    await tester.pumpAndSettle();
    _assertNoException(tester, 'Tab 1 Status AppDropdown selection');

    expect(
      recordedUris.any((u) =>
          u.path.endsWith('/api/cash-float/shifts') &&
          u.queryParameters['terminalId'] == '5' &&
          u.queryParameters['status'] == 'Open'),
      isTrue,
    );

    // Switch to Tab 3 (Terminal Shift Report) and select via AppDropdown<int?>
    await tester.tap(find.text('Terminal Shift Report'));
    await tester.pumpAndSettle();
    _assertNoException(tester, 'Tab 3 open inside MainScreen');

    expect(find.byType(DropdownButton<int?>), findsNothing);
    expect(find.byType(AppDropdown<int?>), findsOneWidget);

    await tester.tap(find.byType(AppDropdown<int?>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('New Sub Terminal').last);
    await tester.pumpAndSettle();
    _assertNoException(tester, 'Tab 3 Terminal AppDropdown selection');

    expect(find.text('Transactions & Orders — New Sub Terminal (1)'), findsOneWidget);
    expect(find.text('Cash Drawer Movements — New Sub Terminal (1)'), findsOneWidget);
    expect(find.text('Refunds — New Sub Terminal (1)'), findsOneWidget);
  });

  testWidgets(
      'UI Improvements: CashShiftsScreen tabs, tables, and Z-Report modal adapt cleanly across 1024x768, 1280x800, and 1400x900',
      (tester) async {
    await _setupServices(expectedCash: 3500.0);

    final mockClient = MockClient((request) async {
      final path = request.url.path;
      final qp = request.url.queryParameters;

      if (path.endsWith('/api/terminals')) {
        return http.Response(
          jsonEncode({
            'success': true,
            'terminals': [
              {
                'id': 3,
                'business_id': '988',
                'terminal_name': 'New Terminal',
                'terminal_code': '35252',
                'terminal_type': 'Primary',
                'status': 'Active',
                'print_receipt': 1,
              },
              {
                'id': 5,
                'business_id': '988',
                'terminal_name': 'New Sub Terminal',
                'terminal_code': '77412',
                'terminal_type': 'Sub',
                'status': 'Active',
                'print_receipt': 0,
              },
            ],
          }),
          200,
        );
      }

      if (path.endsWith('/api/cash-float/shifts')) {
        return http.Response(
          jsonEncode({
            'success': true,
            'total': 1,
            'page': 1,
            'limit': 100,
            'shifts': [
              {
                'id': 1,
                'shift_number': 'SHIFT-20261110-001',
                'business_id': '988',
                'terminal_id': 3,
                'terminal_name': 'New Terminal',
                'terminal_type': 'Primary',
                'opened_by_user_id': 19,
                'opened_by_username': 'santhosh',
                'status': 'Open',
                'opened_at': '2026-11-10T06:33:12.000Z',
                'opening_float': '1000.00',
                'total_cash_in': '100.00',
                'total_cash_out': '50.00',
                'total_cash_sales': '2500.00',
                'total_cash_refunds': '100.00',
                'expected_cash': '3450.00',
                'actual_cash': null,
                'discrepancy': null,
              },
            ],
          }),
          200,
        );
      }

      if (path.endsWith('/api/cash-float/shifts/1')) {
        return http.Response(
          jsonEncode({
            'success': true,
            'shift': {
              'id': 1,
              'shift_number': 'SHIFT-20261110-001',
              'terminal_id': 3,
              'terminal_name': 'New Terminal',
              'terminal_type': 'Primary',
              'opened_by_username': 'santhosh',
              'status': 'Open',
              'opened_at': '2026-11-10T06:33:12.000Z',
              'opening_float': 1000.0,
              'total_cash_in': 100.0,
              'total_cash_out': 50.0,
              'total_cash_sales': 2500.0,
              'total_card_sales': 500.0,
              'total_upi_sales': 0.0,
              'total_other_sales': 0.0,
              'total_cash_refunds': 100.0,
              'expected_cash': 3450.0,
            },
            'summary': {
              'gross_sales': 3000.0,
              'total_refunds': 100.0,
              'net_sales': 2900.0,
              'expected_cash': 3450.0,
              'payment_breakdown': [
                {'payment_method': 'Cash', 'order_count': 2, 'total_amount': 2500.0},
                {'payment_method': 'Card', 'order_count': 1, 'total_amount': 500.0},
              ],
            },
            'transactions': [
              {
                'transaction_type': 'Cash In',
                'amount': '100.00',
                'reason': 'Change Float',
                'username': 'santhosh',
                'created_at': '2026-11-10T06:40:00.000Z',
              },
            ],
            'orders': [
              {
                'order_number': 'ORD-UI-001',
                'payment_method': 'Cash',
                'order_status': 'Completed',
                'grand_total': '2500.00',
                'created_at': '2026-11-10T07:00:00.000Z',
              },
            ],
            'refunds': [
              {
                'refund_number': 'REF-001',
                'refund_payment_method': 'Cash',
                'refund_reason': 'Customer cancelled item',
                'refund_total_amount': '100.00',
                'created_at': '2026-11-10T07:10:00.000Z',
              },
            ],
          }),
          200,
        );
      }

      if (path.endsWith('/api/cash-float/daily-consolidated')) {
        return http.Response(
          jsonEncode({
            'success': true,
            'date': '2026-11-10',
            'total_shifts': 1,
            'summary': {
              'total_opening_float': 1000.0,
              'total_cash_in': 100.0,
              'total_cash_out': 50.0,
              'total_cash_sales': 2500.0,
              'total_cash_refunds': 100.0,
              'total_expected_cash': 3450.0,
              'total_actual_cash': 0.0,
              'total_discrepancy': 0.0,
            },
            'shifts': [
              {
                'id': 1,
                'shift_number': 'SHIFT-20261110-001',
                'terminal_name': 'New Terminal',
                'opened_by_username': 'santhosh',
                'closed_by_username': null,
                'status': 'Open',
                'expected_cash': '3450.00',
                'actual_cash': null,
                'discrepancy': null,
              },
            ],
          }),
          200,
        );
      }

      if (path.endsWith('/api/cash-float/terminal-report')) {
        final tid = int.tryParse(qp['terminalId'] ?? '');
        final primary = {
          'terminal_id': 3,
          'terminal_name': 'New Terminal',
          'terminal_code': '35252',
          'terminal_type': 'Primary',
          'status': 'Active',
          'summary': {
            'shift_count': 1,
            'evaluated_shifts_count': 1,
            'order_count': 1,
            'cash_order_count': 1,
            'non_cash_order_count': 0,
            'opening_float': 1000.0,
            'cash_in': 100.0,
            'cash_out': 50.0,
            'cash_sales': 2500.0,
            'non_cash_sales': 0.0,
            'total_refunds': 100.0,
            'refund_count': 1,
            'expected_cash': 3450.0,
            'gross_sales': 2500.0,
            'net_sales': 2400.0,
            'payment_breakdown': [
              {'payment_method': 'Cash', 'order_count': 1, 'total_amount': 2500.0},
            ],
          },
          'shifts': [
            {
              'id': 1,
              'shift_number': 'SHIFT-20261110-001',
              'terminal_id': 3,
              'terminal_name': 'New Terminal',
              'terminal_type': 'Primary',
              'opened_by_user_id': 19,
              'opened_by_username': 'santhosh',
              'status': 'Open',
              'opened_at': '2026-11-10T06:33:12.000Z',
              'opening_float': '1000.00',
              'total_cash_in': '100.00',
              'total_cash_out': '50.00',
              'total_cash_sales': '2500.00',
              'total_card_sales': '0.00',
              'total_upi_sales': '0.00',
              'total_other_sales': '0.00',
              'total_cash_refunds': '100.00',
              'expected_cash': '3450.00',
              'total_order_count': 1,
            },
          ],
        };
        final sub = {
          'terminal_id': 5,
          'terminal_name': 'New Sub Terminal',
          'terminal_code': '77412',
          'terminal_type': 'Sub',
          'status': 'Active',
          'summary': {
            'shift_count': 1,
            'evaluated_shifts_count': 1,
            'order_count': 1,
            'cash_order_count': 1,
            'non_cash_order_count': 0,
            'opening_float': 0.0,
            'cash_in': 0.0,
            'cash_out': 0.0,
            'cash_sales': 1100.0,
            'non_cash_sales': 0.0,
            'total_refunds': 0.0,
            'refund_count': 0,
            'expected_cash': 1100.0,
            'gross_sales': 1100.0,
            'net_sales': 1100.0,
            'payment_breakdown': [
              {'payment_method': 'Cash', 'order_count': 1, 'total_amount': 1100.0},
            ],
          },
          'shifts': primary['shifts'],
        };

        return http.Response(
          jsonEncode({
            'success': true,
            'date': '2026-11-10',
            'total_shifts': 1,
            'terminals': [primary, sub],
            'selected_terminal': tid == 5 ? sub : null,
            'shifts': tid == 5 ? primary['shifts'] : [],
            'transactions': tid == 5
                ? [
                    {
                      'shift_number': 'SHIFT-20261110-001',
                      'transaction_type': 'Cash In',
                      'reason': 'Float top-up',
                      'username': 'santhosh',
                      'amount': '100.00',
                      'created_at': '2026-11-10T06:40:00.000Z',
                    },
                  ]
                : [],
            'orders': tid == 5
                ? [
                    {
                      'order_number': 'ORD-UI-SUB',
                      'shift_number': 'SHIFT-20261110-001',
                      'order_type': 'QuickSale',
                      'payment_method': 'Cash',
                      'order_status': 'Completed',
                      'grand_total': '1100.00',
                      'created_at': '2026-11-10T07:05:00.000Z',
                    },
                  ]
                : [],
            'refunds': tid == 5
                ? [
                    {
                      'refund_number': 'REF-TERM-1',
                      'shift_number': 'SHIFT-20261110-001',
                      'refund_payment_method': 'Cash',
                      'refund_reason': 'Returned drink',
                      'refund_total_amount': '100.00',
                      'created_at': '2026-11-10T07:12:00.000Z',
                    },
                  ]
                : [],
          }),
          200,
        );
      }

      return http.Response('{"success":false}', 404);
    });

    CashFloatService.instance.client = mockClient;
    TerminalService.instance.client = mockClient;

    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(1024, 768);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(const MaterialApp(home: CashShiftsScreen()));
    await tester.pumpAndSettle();
    _assertNoException(tester, 'CashShiftsScreen init at 1024x768');

    for (final viewport in const [Size(1024, 768), Size(1280, 800), Size(1400, 900)]) {
      tester.view.physicalSize = viewport;
      await tester.pumpAndSettle();
      _assertNoException(tester, 'Shift History tab at $viewport');

      final viewBreakdownBtn = find.text('View Breakdown & Transactions').first;
      await tester.ensureVisible(viewBreakdownBtn);
      await tester.pumpAndSettle();
      if (tester.getRect(viewBreakdownBtn).bottom >= viewport.height - 8) {
        await tester.drag(find.byType(ListView).first, const Offset(0, -180));
        await tester.pumpAndSettle();
      }
      await tester.tap(viewBreakdownBtn);
      await tester.pumpAndSettle();
      _assertNoException(tester, 'Breakdown modal at $viewport');
      expect(find.text('ORD-UI-001'), findsOneWidget);
      expect(find.text('REF-001'), findsOneWidget);

      await tester.tap(find.text('Close'));
      await tester.pumpAndSettle();
      _assertNoException(tester, 'Close breakdown modal at $viewport');

      await tester.tap(find.text('Daily Consolidated Report'));
      await tester.pumpAndSettle();
      _assertNoException(tester, 'Daily Consolidated tab at $viewport');

      await tester.tap(find.text('Terminal Shift Report'));
      await tester.pumpAndSettle();
      _assertNoException(tester, 'Terminal Shift Report overview at $viewport');

      await tester.tap(find.byType(AppDropdown<int?>));
      await tester.pumpAndSettle();
      await tester.tap(find.text('New Sub Terminal').last);
      await tester.pumpAndSettle();
      _assertNoException(tester, 'Terminal Shift Report selected detail at $viewport');

      expect(find.text('Transactions & Orders — New Sub Terminal (1)'), findsOneWidget);
      expect(find.text('Refunds — New Sub Terminal (1)'), findsOneWidget);

      final backToAllBtn = find.text('Back to All Terminals');
      await tester.ensureVisible(backToAllBtn);
      await tester.tap(backToAllBtn);
      await tester.pumpAndSettle();
      _assertNoException(tester, 'Back to All Terminals at $viewport');

      await tester.tap(find.text('Shift History'));
      await tester.pumpAndSettle();
    }
  });

  testWidgets(
      'Issue 2 (Close Shift UI): Denomination, Flat Total, and Closing Notes inputs override dark theme with light visible styling and work end-to-end',
      (tester) async {
    final recordedClosePayloads = <Map<String, dynamic>>[];
    await _setupServices(expectedCash: 3500.0);

    final mockClient = MockClient((request) async {
      final path = request.url.path;
      if (path.endsWith('/api/cash-float/current')) {
        return http.Response(
          jsonEncode({
            'success': true,
            'isOpen': true,
            'shift': {
              'id': 16,
              'shift_number': 'SHIFT-20261110-005',
              'business_id': '988',
              'terminal_id': 3,
              'terminal_name': 'New Terminal',
              'terminal_type': 'Primary',
              'opened_by_user_id': 19,
              'opened_by_username': 'santhosh',
              'status': 'Open',
              'opened_at': '2026-11-10T03:50:51.000Z',
              'opening_float': 1000,
              'total_cash_in': 0,
              'total_cash_out': 0,
              'total_cash_sales': 2500,
              'total_cash_refunds': 0,
              'expected_cash': 3500,
            },
          }),
          200,
        );
      }
      if (path.endsWith('/api/cash-float/close') && request.method == 'POST') {
        final decoded = jsonDecode(request.body) as Map<String, dynamic>;
        recordedClosePayloads.add(decoded);
        return http.Response(
          jsonEncode({
            'success': true,
            'message': 'Shift closed.',
            'shift': {'id': 16, 'status': 'Closed'},
          }),
          200,
        );
      }
      if (path.endsWith('/api/cash-float/summary/16')) {
        return http.Response(
          jsonEncode({
            'success': true,
            'summary': {
              'shift_number': 'SHIFT-20261110-005',
              'terminal_name': 'New Terminal',
              'status': 'Closed',
              'opening_float': 1000,
              'cash_in': 0,
              'cash_out': 0,
              'cash_sales': 2500,
              'cash_refunds': 0,
              'expected_cash': 3500,
              'actual_cash': 3500,
              'discrepancy': 0,
            },
          }),
          200,
        );
      }
      return http.Response('{"success":false}', 404);
    });
    CashFloatService.instance.client = mockClient;
    await CashFloatService.instance.fetchCurrentShift();

    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(1280, 800);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final darkAppTheme = ThemeData.dark().copyWith(
      scaffoldBackgroundColor: AppConstants.backgroundDark,
      textTheme: ThemeData.dark().textTheme.apply(
        bodyColor: AppConstants.textPrimary,
        displayColor: AppConstants.textPrimary,
      ),
      inputDecorationTheme: const InputDecorationTheme(
        filled: true,
        fillColor: AppConstants.inputFill,
      ),
    );

    await tester.pumpWidget(
      MaterialApp(
        theme: darkAppTheme,
        home: Scaffold(
          body: Builder(
            builder: (ctx) => Center(
              child: ElevatedButton(
                onPressed: () => CloseShiftDialog.show(ctx),
                child: const Text('OPEN_CLOSE_SHIFT'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('OPEN_CLOSE_SHIFT'));
    await tester.pumpAndSettle();
    _assertNoException(tester, 'CloseShiftDialog mount under ThemeData.dark()');

    // 1. Check viewport responsiveness without overflow across desktop/tablet sizes
    //    and verify full-screen 3-section layout (Payment Summary | Cash Denomination | Cash Reconciliation)
    expect(find.byType(AlertDialog), findsNothing);
    for (final viewport in const [Size(1024, 768), Size(1400, 900), Size(1280, 800)]) {
      tester.view.physicalSize = viewport;
      await tester.pumpAndSettle();
      _assertNoException(tester, 'CloseShiftDialog at $viewport');

      final leftRect = tester.getRect(find.byKey(const ValueKey('close_sale_payment_summary_section')));
      final centreRect = tester.getRect(find.byKey(const ValueKey('close_sale_denomination_section')));
      final rightRect = tester.getRect(find.byKey(const ValueKey('close_sale_reconciliation_section')));
      final submitRect = tester.getRect(find.byKey(const ValueKey('close_sale_submit_button')));

      expect(leftRect.right, lessThanOrEqualTo(centreRect.left));
      expect(centreRect.right, lessThanOrEqualTo(rightRect.left));
      expect(submitRect.top, greaterThanOrEqualTo(rightRect.top));
      expect(submitRect.bottom, lessThanOrEqualTo(rightRect.bottom));
    }

    const expectedInputFill = Color(0xFFF9FAFB);
    const expectedBorderColor = Color(0xFFD1D5DB);

    // 2. Verify Enter Flat Amount is displayed by default below the input field,
    //    suppresses the system keyboard, and opens the custom static numeric keypad on click.
    final flatInputFinder = find.byKey(const ValueKey('manual_actual_cash_input'));
    final flatTriggerFinder = find.byKey(const ValueKey('enter_flat_amount_trigger'));
    expect(flatInputFinder, findsOneWidget);
    expect(flatTriggerFinder, findsOneWidget);
    expect(
      tester.getRect(flatTriggerFinder).top,
      greaterThanOrEqualTo(tester.getRect(flatInputFinder).bottom),
    );
    expect(find.byKey(const ValueKey('close_sale_flat_keypad')), findsNothing);

    final initialFields = tester.widgetList<TextField>(find.byType(TextField)).toList();
    final initialDecorators = tester.widgetList<InputDecorator>(find.byType(InputDecorator)).toList();
    expect(initialFields.length, 2); // Flat Amount + Closing Notes
    expect(initialFields.first.keyboardType, TextInputType.none);
    expect(initialFields.first.showCursor, isTrue);
    expect(initialFields.first.style?.color, AppConstants.posGreenDark);
    expect(initialDecorators.first.decoration.filled, isTrue);
    expect(initialDecorators.first.decoration.fillColor, expectedInputFill);
    expect(initialDecorators.first.decoration.fillColor, isNot(equals(AppConstants.inputFill)));
    expect(
      (initialDecorators.first.decoration.enabledBorder! as OutlineInputBorder).borderSide.color,
      expectedBorderColor,
    );
    expect(
      (initialDecorators.first.decoration.focusedBorder! as OutlineInputBorder).borderSide.color,
      AppConstants.posGreen,
    );

    // Clicking 'Enter Flat Amount' opens the custom static numeric keypad below the input field
    await tester.tap(flatTriggerFinder);
    await tester.pumpAndSettle();
    _assertNoException(tester, 'Open custom static numeric keypad via Enter Flat Amount');

    final flatKeypadFinder = find.byKey(const ValueKey('close_sale_flat_keypad'));
    expect(flatKeypadFinder, findsOneWidget);
    expect(find.byKey(const ValueKey('enter_flat_amount_trigger')), findsNothing);
    expect(
      tester.getRect(flatKeypadFinder).top,
      greaterThanOrEqualTo(tester.getRect(flatInputFinder).bottom),
    );

    // Verify zero overflow across all desktop viewports with the static keypad open
    for (final viewport in const [Size(1024, 768), Size(1280, 800), Size(1400, 900)]) {
      tester.view.physicalSize = viewport;
      await tester.pumpAndSettle();
      _assertNoException(tester, 'CloseShiftDialog with static keypad at $viewport');
    }

    // Enter 3600 via static numeric keypad buttons and verify OVER (+₹100.00)
    for (final digit in ['3', '6', '0', '0']) {
      await tester.tap(find.descendant(of: flatKeypadFinder, matching: find.text(digit)));
      await tester.pumpAndSettle();
    }
    expect(find.text('OVER (+₹100.00)'), findsOneWidget);

    // 3. Switch to Use Denominations and verify all 9 denomination fields + Closing Notes field (10 TextFields total)
    await tester.tap(find.text('Use Denominations'));
    await tester.pumpAndSettle();
    _assertNoException(tester, 'Switch to Use Denominations');

    final textFieldWidgets = tester.widgetList<TextField>(find.byType(TextField)).toList();
    final decoratorWidgets = tester.widgetList<InputDecorator>(find.byType(InputDecorator)).toList();
    expect(textFieldWidgets.length, 10);
    expect(decoratorWidgets.length, 10);

    for (int i = 0; i < textFieldWidgets.length; i++) {
      final tf = textFieldWidgets[i];
      final dec = decoratorWidgets[i].decoration;

      expect(dec.filled, isTrue, reason: 'Field $i should be explicitly filled');
      expect(dec.fillColor, expectedInputFill, reason: 'Field $i must use light fill instead of dark inputFill');
      expect(dec.fillColor, isNot(equals(AppConstants.inputFill)));

      expect(tf.style?.color, AppConstants.posTextDark, reason: 'Field $i text must be dark and legible');
      expect(tf.cursorColor, AppConstants.posGreen);

      expect(dec.enabledBorder, isA<OutlineInputBorder>());
      final enabledOutline = dec.enabledBorder! as OutlineInputBorder;
      expect(enabledOutline.borderSide.color, expectedBorderColor);

      expect(dec.focusedBorder, isA<OutlineInputBorder>());
      final focusedOutline = dec.focusedBorder! as OutlineInputBorder;
      expect(focusedOutline.borderSide.color, AppConstants.posGreen);
      expect(focusedOutline.borderSide.width, 1.5);

      expect(dec.hintStyle?.color, AppConstants.posTextLight);

      if (i < 9) {
        expect(tf.inputFormatters, isNotNull);
        expect(
          tf.inputFormatters!.any((f) => f == FilteringTextInputFormatter.digitsOnly),
          isTrue,
          reason: 'Denomination field $i should restrict input to digits',
        );
      }
    }

    // Verify all 9 denomination labels exist
    for (final denom in [500, 200, 100, 50, 20, 10, 5, 2, 1]) {
      expect(find.text('₹$denom'), findsOneWidget);
    }

    // 4. Enter denomination counts: 5 x ₹500 (= ₹2500) + 10 x ₹100 (= ₹1000) => ₹3500.00 BALANCED
    await tester.enterText(find.byType(TextField).at(0), '5');
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).at(2), '10');
    await tester.pumpAndSettle();
    _assertNoException(tester, 'Denomination entries');

    expect(find.text('= ₹2500'), findsOneWidget);
    expect(find.text('= ₹1000'), findsOneWidget);
    expect(find.text('₹3500.00'), findsWidgets);
    expect(find.text('BALANCED'), findsOneWidget);

    // 5. Switch back to Enter Flat Amount (prefilled with 3500.00) and click input to open static keypad
    await tester.tap(find.text('Enter Flat Amount'));
    await tester.pumpAndSettle();
    _assertNoException(tester, 'Switch to Enter Flat Amount');
    expect(find.byKey(const ValueKey('enter_flat_amount_trigger')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('manual_actual_cash_input')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('close_sale_flat_keypad')), findsOneWidget);

    // 6. Switch back to Denominations (retaining ₹3500.00 counts), enter closing notes, and submit
    await tester.tap(find.text('Use Denominations'));
    await tester.pumpAndSettle();
    expect(find.text('BALANCED'), findsOneWidget);

    await tester.enterText(find.byType(TextField).at(9), 'Handover verified');
    await tester.pumpAndSettle();
    expect(find.text('Handover verified'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('close_sale_submit_button')));
    for (int i = 0; i < 20 && find.byType(CloseShiftDialog).evaluate().isNotEmpty; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    await tester.pumpAndSettle();
    _assertNoException(tester, 'Submit CloseShiftDialog');

    expect(recordedClosePayloads.length, 1);
    expect(find.byType(CloseShiftDialog), findsNothing);
    expect(recordedClosePayloads.first['actual_cash'], 3500.0);
    expect(recordedClosePayloads.first['closing_notes'], 'Handover verified');
    expect(recordedClosePayloads.first['denominations_json'], {'500': 5, '100': 10});
  });

  testWidgets(
      'Issue 2 (Close Shift UI): No Open Register fallback alert uses legible light styling under dark theme',
      (tester) async {
    await _setupServices(expectedCash: 0.0);
    final mockClient = MockClient((request) async {
      if (request.url.path.endsWith('/api/cash-float/current')) {
        return http.Response(jsonEncode({'success': true, 'isOpen': false}), 200);
      }
      return http.Response('{"success":false}', 404);
    });
    CashFloatService.instance.client = mockClient;
    CashFloatService.instance.currentShift.value = null;
    CashFloatService.instance.isOpen.value = false;

    final darkAppTheme = ThemeData.dark().copyWith(
      textTheme: ThemeData.dark().textTheme.apply(
        bodyColor: AppConstants.textPrimary,
        displayColor: AppConstants.textPrimary,
      ),
      inputDecorationTheme: const InputDecorationTheme(
        filled: true,
        fillColor: AppConstants.inputFill,
      ),
    );

    await tester.pumpWidget(
      MaterialApp(
        theme: darkAppTheme,
        home: Scaffold(
          body: Builder(
            builder: (ctx) => Center(
              child: ElevatedButton(
                onPressed: () => CloseShiftDialog.show(ctx),
                child: const Text('OPEN_CLOSE_SHIFT'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('OPEN_CLOSE_SHIFT'));
    await tester.pumpAndSettle();
    _assertNoException(tester, 'CloseShiftDialog when no shift is open');

    expect(find.text('No Open Register'), findsOneWidget);
    final alertDialog = tester.widget<AlertDialog>(find.byType(AlertDialog));
    expect(alertDialog.backgroundColor, Colors.white);
    final titleText = tester.widget<Text>(find.text('No Open Register'));
    expect(titleText.style?.color, AppConstants.posTextDark);
  });

  testWidgets(
      'UI Improvement (Denomination Steppers): Displays - and + buttons per denomination, edits quantity, and auto-calculates totals',
      (tester) async {
    await _setupServices(expectedCash: 2500.0);

    final recordedClosePayloads = <Map<String, dynamic>>[];
    final mockClient = MockClient((request) async {
      final path = request.url.path;
      if (path.endsWith('/api/cash-float/current')) {
        return http.Response(
          jsonEncode({
            'success': true,
            'isOpen': true,
            'shift': {
              'id': 16,
              'shift_number': 'SHIFT-20261110-005',
              'business_id': '988',
              'terminal_id': 3,
              'terminal_name': 'New Terminal',
              'terminal_type': 'Primary',
              'opened_by_user_id': 19,
              'opened_by_username': 'santhosh',
              'status': 'Open',
              'opened_at': '2026-11-10T03:50:51.000Z',
              'opening_float': 1000,
              'total_cash_in': 0,
              'total_cash_out': 0,
              'total_cash_sales': 1500,
              'total_cash_refunds': 0,
              'expected_cash': 2500,
            },
          }),
          200,
        );
      }
      if (path.endsWith('/api/cash-float/uncompleted-orders')) {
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
              'total': 0,
            },
          }),
          200,
        );
      }
      if (path.endsWith('/api/cash-float/close') && request.method == 'POST') {
        recordedClosePayloads.add(jsonDecode(request.body) as Map<String, dynamic>);
        return http.Response(
          jsonEncode({
            'success': true,
            'message': 'Shift closed.',
            'shift': {'id': 16, 'status': 'Closed'},
          }),
          200,
        );
      }
      if (path.endsWith('/api/cash-float/summary/16')) {
        return http.Response(
          jsonEncode({
            'success': true,
            'summary': {
              'shift_number': 'SHIFT-20261110-005',
              'terminal_name': 'New Terminal',
              'status': 'Closed',
              'opening_float': 1000,
              'expected_cash': 2500,
              'actual_cash': 2500,
              'discrepancy': 0,
            },
          }),
          200,
        );
      }
      return http.Response('{"success":false}', 404);
    });
    CashFloatService.instance.client = mockClient;
    await CashFloatService.instance.fetchCurrentShift();

    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(1024, 768);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      MaterialApp(
        routes: {
          '/terminal': (_) => const Scaffold(body: Text('TERMINAL_SELECTION_SENTINEL')),
        },
        home: Scaffold(
          body: Builder(
            builder: (ctx) => Center(
              child: ElevatedButton(
                onPressed: () => CloseShiftDialog.show(ctx),
                child: const Text('OPEN_CLOSE_SHIFT'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('OPEN_CLOSE_SHIFT'));
    await tester.pumpAndSettle();
    _assertNoException(tester, 'Denomination stepper dialog mount at 1024x768');

    // Switch to Use Denominations mode to exercise per-denomination steppers
    await tester.tap(find.text('Use Denominations'));
    await tester.pumpAndSettle();

    // Every denomination must show both - and + stepper buttons and a quantity TextField
    for (final denom in [500, 200, 100, 50, 20, 10, 5, 2, 1]) {
      expect(find.byKey(ValueKey('denom_dec_$denom')), findsOneWidget);
      expect(find.byKey(ValueKey('denom_input_$denom')), findsOneWidget);
      expect(find.byKey(ValueKey('denom_inc_$denom')), findsOneWidget);
    }

    // Tapping '-' when quantity is 0 must stay at 0 (no negative count)
    await tester.tap(find.byKey(const ValueKey('denom_dec_500')));
    await tester.pumpAndSettle();
    expect(
      tester.widget<TextField>(find.byKey(const ValueKey('denom_input_500'))).controller?.text,
      '',
    );
    expect(find.text('₹0.00'), findsWidgets);

    // Tap '+' twice on ₹500 -> quantity becomes 2 and auto-calculates 2 x 500 = ₹1000
    await tester.tap(find.byKey(const ValueKey('denom_inc_500')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('denom_inc_500')));
    await tester.pumpAndSettle();
    _assertNoException(tester, 'Tap + twice on ₹500');

    expect(
      tester.widget<TextField>(find.byKey(const ValueKey('denom_input_500'))).controller?.text,
      '2',
    );
    expect(find.text('= ₹1000'), findsOneWidget);
    expect(find.text('₹1000.00'), findsWidgets); // Opening Cash + Actual Counted Cash
    expect(find.text('SHORT (-₹1500.00)'), findsOneWidget);

    // Tap '+' once on ₹200 -> 1 x ₹200 (= ₹200), then tap '-' -> back to 0 (= ₹0)
    await tester.tap(find.byKey(const ValueKey('denom_inc_200')));
    await tester.pumpAndSettle();
    expect(find.text('₹1200.00'), findsWidgets);
    await tester.tap(find.byKey(const ValueKey('denom_dec_200')));
    await tester.pumpAndSettle();
    expect(
      tester.widget<TextField>(find.byKey(const ValueKey('denom_input_200'))).controller?.text,
      '',
    );
    expect(find.text('₹1000.00'), findsWidgets);

    // Mix keyboard quantity input and stepper adjustments:
    // Type non-digit + '14' in ₹100 (digitsOnly leaves '14'), then tap '+' -> 15 x ₹100 = ₹1500
    // Combined total = 2 x ₹500 (₹1000) + 15 x ₹100 (₹1500) => ₹2500.00 BALANCED!
    await tester.enterText(find.byKey(const ValueKey('denom_input_100')), '-14abc');
    await tester.pumpAndSettle();
    expect(
      tester.widget<TextField>(find.byKey(const ValueKey('denom_input_100'))).controller?.text,
      '14',
    );
    await tester.tap(find.byKey(const ValueKey('denom_inc_100')));
    await tester.pumpAndSettle();

    expect(
      tester.widget<TextField>(find.byKey(const ValueKey('denom_input_100'))).controller?.text,
      '15',
    );
    expect(find.text('= ₹1500'), findsOneWidget);
    expect(find.text('₹2500.00'), findsWidgets);
    expect(find.text('BALANCED'), findsOneWidget);

    // Responsive check across all desktop viewports with active steppers
    for (final viewport in const [Size(1024, 768), Size(1280, 800), Size(1400, 900)]) {
      tester.view.physicalSize = viewport;
      await tester.pumpAndSettle();
      _assertNoException(tester, 'Denomination stepper layout at $viewport');
    }

    // Submit shift and verify integer note counts + total are sent cleanly
    await tester.tap(find.byKey(const ValueKey('close_sale_submit_button')));
    await tester.pumpAndSettle();
    _assertNoException(tester, 'Submit CloseShiftDialog after stepper counts');

    expect(recordedClosePayloads.length, 1);
    expect(recordedClosePayloads.first['actual_cash'], 2500.0);
    expect(recordedClosePayloads.first['denominations_json'], {'500': 2, '100': 15});
    expect(recordedClosePayloads.first['closing_notes'], 'Normal Close Sale');
    expect(find.text('TERMINAL_SELECTION_SENTINEL'), findsOneWidget);
  });

  testWidgets(
      'Enhancement: Shift History Quick Range uses styled AppDropdown popup and filters shifts across presets and custom range',
      (tester) async {
    await _setupServices(expectedCash: 3500.0);

    final recordedShiftQueries = <Map<String, String>>[];
    final mockClient = MockClient((request) async {
      final path = request.url.path;
      if (path.endsWith('/api/terminals')) {
        return http.Response(jsonEncode({'success': true, 'terminals': []}), 200);
      }
      if (path.endsWith('/api/cash-float/shifts')) {
        recordedShiftQueries.add(Map<String, String>.from(request.url.queryParameters));
        return http.Response(
          jsonEncode({'success': true, 'total': 0, 'page': 1, 'limit': 100, 'shifts': []}),
          200,
        );
      }
      if (path.endsWith('/api/cash-float/daily-consolidated')) {
        return http.Response(
          jsonEncode({'success': true, 'date': '2026-11-10', 'summary': {}, 'shifts': []}),
          200,
        );
      }
      if (path.endsWith('/api/cash-float/terminal-report')) {
        return http.Response(
          jsonEncode({
            'success': true,
            'date': '2026-11-10',
            'terminals': [],
            'selected_terminal': null,
            'shifts': [],
            'transactions': [],
            'orders': [],
            'refunds': [],
          }),
          200,
        );
      }
      return http.Response('{"success":false}', 404);
    });

    CashFloatService.instance.client = mockClient;
    TerminalService.instance.client = mockClient;

    String fmt(DateTime d) =>
        '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final todayStr = fmt(today);
    final yesterdayStr = fmt(today.subtract(const Duration(days: 1)));
    final last7StartStr = fmt(today.subtract(const Duration(days: 6)));
    final last30StartStr = fmt(today.subtract(const Duration(days: 29)));

    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(1280, 800);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(const MaterialApp(home: CashShiftsScreen()));
    await tester.pumpAndSettle();
    _assertNoException(tester, 'CashShiftsScreen init with Quick Range dropdown');

    // Quick Range dropdown is present and defaults to 'Today'; chip row options are not shown permanently
    final quickRangeDropdown = find.byKey(const ValueKey('shift_history_quick_range_dropdown'));
    expect(quickRangeDropdown, findsOneWidget);
    expect(find.byType(AppDropdown<ShiftQuickRange?>), findsOneWidget);
    expect(find.text('QUICK RANGE'), findsOneWidget);
    expect(find.text('Today'), findsOneWidget);
    expect(find.text('Yesterday'), findsNothing);
    expect(find.text('Last 7 Days'), findsNothing);
    expect(find.text('Last 30 Days'), findsNothing);
    expect(find.text('All Time'), findsNothing);
    expect(find.text('Custom Range'), findsOneWidget);

    // Initial request uses Today
    expect(recordedShiftQueries.last['startDate'], todayStr);
    expect(recordedShiftQueries.last['endDate'], todayStr);

    // 1. Open Quick Range dropdown popup -> all 5 presets render cleanly
    await tester.tap(quickRangeDropdown);
    await tester.pumpAndSettle();
    _assertNoException(tester, 'Open Quick Range dropdown popup');

    expect(find.text('Today'), findsNWidgets(2)); // closed field + popup row
    expect(find.text('Yesterday'), findsOneWidget);
    expect(find.text('Last 7 Days'), findsOneWidget);
    expect(find.text('Last 30 Days'), findsOneWidget);
    expect(find.text('All Time'), findsOneWidget);

    // Select Yesterday
    await tester.tap(find.text('Yesterday').last);
    await tester.pumpAndSettle();
    _assertNoException(tester, 'Select Yesterday from Quick Range popup');
    expect(recordedShiftQueries.last['startDate'], yesterdayStr);
    expect(recordedShiftQueries.last['endDate'], yesterdayStr);
    expect(find.descendant(of: quickRangeDropdown, matching: find.text('Yesterday')), findsOneWidget);

    // 2. Select Last 7 Days
    await tester.tap(quickRangeDropdown);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Last 7 Days').last);
    await tester.pumpAndSettle();
    expect(recordedShiftQueries.last['startDate'], last7StartStr);
    expect(recordedShiftQueries.last['endDate'], todayStr);

    // 3. Select Last 30 Days
    await tester.tap(quickRangeDropdown);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Last 30 Days').last);
    await tester.pumpAndSettle();
    expect(recordedShiftQueries.last['startDate'], last30StartStr);
    expect(recordedShiftQueries.last['endDate'], todayStr);

    // 4. Select All Time
    await tester.tap(quickRangeDropdown);
    await tester.pumpAndSettle();
    await tester.tap(find.text('All Time').last);
    await tester.pumpAndSettle();
    expect(recordedShiftQueries.last['startDate'], '2025-01-01');
    expect(recordedShiftQueries.last['endDate'], todayStr);

    // 5. Pick custom date range -> Quick Range shows 'Custom Range' hint and Date Range shows selected dates
    await tester.tap(find.text('Custom Range'));
    await tester.pumpAndSettle();
    expect(find.text('Select Date Range'), findsOneWidget);
    await tester.tap(find.text('14 Days'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Apply'));
    await tester.pumpAndSettle();
    _assertNoException(tester, 'Apply 14 Days custom range');

    final custom14Start = fmt(today.subtract(const Duration(days: 13)));
    expect(recordedShiftQueries.last['startDate'], custom14Start);
    expect(recordedShiftQueries.last['endDate'], todayStr);
    expect(find.descendant(of: quickRangeDropdown, matching: find.text('Custom Range')), findsOneWidget);
    expect(find.text('$custom14Start  →  $todayStr'), findsOneWidget);

    // 6. Re-select Today from Quick Range dropdown -> restores Today and resets Date Range label
    await tester.tap(quickRangeDropdown);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Today').last);
    await tester.pumpAndSettle();
    expect(recordedShiftQueries.last['startDate'], todayStr);
    expect(recordedShiftQueries.last['endDate'], todayStr);
    expect(find.descendant(of: quickRangeDropdown, matching: find.text('Today')), findsOneWidget);
    expect(find.text('Custom Range'), findsOneWidget);

    // 7. Verify responsive wrapping across 1024x768, 1280x800, 1400x900 with zero overflow
    for (final viewport in const [Size(1024, 768), Size(1280, 800), Size(1400, 900)]) {
      tester.view.physicalSize = viewport;
      await tester.pumpAndSettle();
      _assertNoException(tester, 'Quick Range bar layout at $viewport');
    }
  });

  testWidgets(
      'Enhancement: Shift History View Breakdown displays date on the right side of time in Cash Movements & Float Adjustments',
      (tester) async {
    await _setupServices(expectedCash: 4200.0);

    const utcIso1 = '2026-11-10T03:50:51.000Z';
    const utcIso2 = '2026-11-09T20:00:00.000Z';
    const naiveTs = '2026-11-10 14:35:00';

    final local1 = DateTime.parse(utcIso1).toLocal();
    final local2 = DateTime.parse(utcIso2).toLocal();
    final naiveDt = DateTime.parse(naiveTs);

    String fmtTime(DateTime d) =>
        '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
    String fmtDate(DateTime d) =>
        '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

    final mockClient = MockClient((request) async {
      final path = request.url.path;
      if (path.endsWith('/api/terminals')) {
        return http.Response(jsonEncode({'success': true, 'terminals': []}), 200);
      }
      if (path.endsWith('/api/cash-float/shifts')) {
        return http.Response(
          jsonEncode({
            'success': true,
            'total': 1,
            'shifts': [
              {
                'id': 21,
                'shift_number': 'SHIFT-20261110-021',
                'business_id': '988',
                'terminal_id': 3,
                'terminal_name': 'New Terminal',
                'terminal_type': 'Primary',
                'opened_by_user_id': 19,
                'opened_by_username': 'santhosh',
                'status': 'Open',
                'opened_at': utcIso1,
                'opening_float': 1000.0,
                'total_cash_in': 700.0,
                'total_cash_out': 200.0,
                'total_cash_sales': 2700.0,
                'total_cash_refunds': 0.0,
                'expected_cash': 4200.0,
              },
            ],
          }),
          200,
        );
      }
      if (path.endsWith('/api/cash-float/shifts/21')) {
        return http.Response(
          jsonEncode({
            'success': true,
            'shift': {
              'id': 21,
              'shift_number': 'SHIFT-20261110-021',
              'business_id': '988',
              'terminal_id': 3,
              'terminal_name': 'New Terminal',
              'terminal_type': 'Primary',
              'opened_by_username': 'santhosh',
              'status': 'Open',
              'opened_at': utcIso1,
              'opening_float': 1000.0,
              'total_cash_in': 700.0,
              'total_cash_out': 200.0,
              'total_cash_sales': 2700.0,
              'total_card_sales': 0.0,
              'total_upi_sales': 0.0,
              'total_other_sales': 0.0,
              'total_cash_refunds': 0.0,
              'expected_cash': 4200.0,
            },
            'transactions': [
              {
                'id': 1,
                'transaction_type': 'Opening Float',
                'amount': '1000.00',
                'reason': 'Initial Opening Float',
                'username': 'santhosh',
                'created_at': utcIso1,
              },
              {
                'id': 2,
                'transaction_type': 'Cash In',
                'amount': '700.00',
                'reason': 'Change Drawer Refill',
                'username': 'santhosh',
                'created_at': utcIso2,
              },
              {
                'id': 3,
                'transaction_type': 'Cash Out',
                'amount': '200.00',
                'reason': 'Supplier Petty Cash',
                'username': 'santhosh',
                'created_at': naiveTs,
              },
            ],
            'orders': [],
            'refunds': [],
          }),
          200,
        );
      }
      if (path.endsWith('/api/cash-float/daily-consolidated')) {
        return http.Response(jsonEncode({'success': true, 'summary': {}, 'shifts': []}), 200);
      }
      if (path.endsWith('/api/cash-float/terminal-report')) {
        return http.Response(
          jsonEncode({
            'success': true,
            'terminals': [],
            'selected_terminal': null,
            'shifts': [],
            'transactions': [],
            'orders': [],
            'refunds': [],
          }),
          200,
        );
      }
      return http.Response('{"success":false}', 404);
    });

    CashFloatService.instance.client = mockClient;
    TerminalService.instance.client = mockClient;

    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(1280, 800);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(const MaterialApp(home: CashShiftsScreen()));
    await tester.pumpAndSettle();

    await tester.tap(find.text('View Breakdown & Transactions'));
    await tester.pumpAndSettle();
    _assertNoException(tester, 'Open View Breakdown modal for Cash Movement time & date check');

    final dialogFinder = find.byType(Dialog);
    expect(dialogFinder, findsOneWidget);
    expect(
      find.descendant(of: dialogFinder, matching: find.text('Cash Movements & Float Adjustments')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: dialogFinder, matching: find.text('TIME & DATE')),
      findsOneWidget,
    );

    // Assert every movement/adjustment row displays date strictly on the RIGHT side of time on the same line
    for (final dt in [local1, local2, naiveDt]) {
      final timeStr = fmtTime(dt);
      final dateStr = fmtDate(dt);

      final timeFinder = find.descendant(of: dialogFinder, matching: find.text(timeStr));
      final dateFinder = find.descendant(of: dialogFinder, matching: find.text(dateStr));

      expect(timeFinder, findsWidgets, reason: 'Expected time $timeStr in breakdown popup');
      expect(dateFinder, findsWidgets, reason: 'Expected date $dateStr in breakdown popup');

      // Find the Row pairing this time and date and assert left-to-right ordering
      bool foundPairedRow = false;
      for (int i = 0; i < timeFinder.evaluate().length; i++) {
        final tRect = tester.getRect(timeFinder.at(i));
        for (int j = 0; j < dateFinder.evaluate().length; j++) {
          final dRect = tester.getRect(dateFinder.at(j));
          if ((dRect.center.dy - tRect.center.dy).abs() < 4.0) {
            expect(
              dRect.left,
              greaterThan(tRect.right),
              reason: 'Date ($dateStr) must appear to the right of time ($timeStr)',
            );
            foundPairedRow = true;
          }
        }
      }
      expect(foundPairedRow, isTrue, reason: 'Time $timeStr and Date $dateStr should share a row');
    }

    // Verify zero overflow across 1024x768, 1280x800, 1400x900 with the modal open
    for (final viewport in const [Size(1024, 768), Size(1280, 800), Size(1400, 900)]) {
      tester.view.physicalSize = viewport;
      await tester.pumpAndSettle();
      _assertNoException(tester, 'Breakdown Cash Movement time & date at $viewport');
    }
  });

  testWidgets(
      'Enhancement: Terminal Shift Report uses the same CompactDateRangePickerPopup as Shift History and filters by startDate/endDate',
      (tester) async {
    await _setupServices(expectedCash: 2500.0);

    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    String fmt(DateTime d) =>
        '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

    final todayStr = fmt(today);
    final custom14Start = fmt(today.subtract(const Duration(days: 13)));
    final firstOfMonthStr = fmt(DateTime(today.year, today.month, 1));

    final recordedTerminalQueries = <Map<String, String>>[];
    final recordedDailyQueries = <Map<String, String>>[];

    final mockClient = MockClient((request) async {
      final path = request.url.path;
      final qp = request.url.queryParameters;

      if (path.endsWith('/api/terminals')) {
        return http.Response(
          jsonEncode({
            'success': true,
            'terminals': [
              {
                'id': 3,
                'business_id': '988',
                'terminal_name': 'New Terminal',
                'terminal_code': '35252',
                'terminal_type': 'Primary',
                'status': 'Active',
                'print_receipt': 1,
              },
              {
                'id': 5,
                'business_id': '988',
                'terminal_name': 'New Sub Terminal',
                'terminal_code': '77412',
                'terminal_type': 'Sub',
                'status': 'Active',
                'print_receipt': 0,
              },
            ],
          }),
          200,
        );
      }

      if (path.endsWith('/api/cash-float/shifts')) {
        return http.Response(jsonEncode({'success': true, 'total': 0, 'shifts': []}), 200);
      }

      if (path.endsWith('/api/cash-float/daily-consolidated')) {
        recordedDailyQueries.add(Map<String, String>.from(qp));
        return http.Response(
          jsonEncode({
            'success': true,
            'summary': {
              'total_opening_float': 0.0,
              'total_cash_in': 0.0,
              'total_cash_out': 0.0,
              'total_cash_sales': 0.0,
              'total_cash_refunds': 0.0,
              'total_expected_cash': 0.0,
              'total_actual_cash': 0.0,
              'total_discrepancy': 0.0,
            },
            'shifts': [],
          }),
          200,
        );
      }

      if (path.endsWith('/api/cash-float/terminal-report')) {
        recordedTerminalQueries.add(Map<String, String>.from(qp));
        final start = qp['startDate'] ?? qp['date'] ?? todayStr;
        final end = qp['endDate'] ?? qp['date'] ?? todayStr;
        final isMultiDay = start != end;
        final selTermId = qp['terminalId'] != null ? int.tryParse(qp['terminalId']!) : null;

        final term3 = {
          'terminal_id': 3,
          'terminal_name': 'New Terminal',
          'terminal_code': '35252',
          'terminal_type': 'Primary',
          'status': 'Active',
          'print_receipt': 1,
          'summary': {
            'shift_count': isMultiDay ? 3 : 1,
            'evaluated_shifts_count': isMultiDay ? 3 : 1,
            'order_count': isMultiDay ? 6 : 1,
            'refund_count': 0,
            'movement_count': 0,
            'opening_float': 1000.0,
            'cash_in': 0.0,
            'cash_out': 0.0,
            'cash_sales': isMultiDay ? 4200.0 : 500.0,
            'cash_order_count': isMultiDay ? 4 : 1,
            'non_cash_sales': isMultiDay ? 1200.0 : 0.0,
            'non_cash_order_count': isMultiDay ? 2 : 0,
            'total_refunds': 0.0,
            'expected_cash': isMultiDay ? 5200.0 : 1500.0,
            'gross_sales': isMultiDay ? 5400.0 : 500.0,
            'net_sales': isMultiDay ? 5400.0 : 500.0,
            'payment_breakdown': [],
          },
          'shifts': [],
        };

        final term5 = {
          'terminal_id': 5,
          'terminal_name': 'New Sub Terminal',
          'terminal_code': '77412',
          'terminal_type': 'Sub',
          'status': 'Active',
          'print_receipt': 0,
          'summary': {
            'shift_count': isMultiDay ? 2 : 0,
            'evaluated_shifts_count': isMultiDay ? 2 : 0,
            'order_count': isMultiDay ? 3 : 0,
            'refund_count': 0,
            'movement_count': 0,
            'opening_float': 0.0,
            'cash_in': 0.0,
            'cash_out': 0.0,
            'cash_sales': 0.0,
            'cash_order_count': 0,
            'non_cash_sales': isMultiDay ? 900.0 : 0.0,
            'non_cash_order_count': isMultiDay ? 3 : 0,
            'total_refunds': 0.0,
            'expected_cash': 0.0,
            'gross_sales': isMultiDay ? 900.0 : 0.0,
            'net_sales': isMultiDay ? 900.0 : 0.0,
            'payment_breakdown': [],
          },
          'shifts': [],
        };

        return http.Response(
          jsonEncode({
            'success': true,
            'date': start,
            'startDate': start,
            'endDate': end,
            'terminals': [term3, term5],
            'selected_terminal': selTermId == 5 ? term5 : (selTermId == 3 ? term3 : null),
            'shifts': [],
            'transactions': [],
            'orders': [],
            'refunds': [],
          }),
          200,
        );
      }

      return http.Response('{"success":false}', 404);
    });

    CashFloatService.instance.client = mockClient;
    TerminalService.instance.client = mockClient;

    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(1280, 800);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(const MaterialApp(home: CashShiftsScreen()));
    await tester.pumpAndSettle();

    // Initial request from Terminal Shift Report sends startDate & endDate for today (not legacy single 'date')
    expect(recordedTerminalQueries, isNotEmpty);
    expect(recordedTerminalQueries.last['startDate'], todayStr);
    expect(recordedTerminalQueries.last['endDate'], todayStr);
    expect(recordedTerminalQueries.last.containsKey('date'), isFalse);

    // Switch to Terminal Shift Report tab
    await tester.tap(find.text('Terminal Shift Report'));
    await tester.pumpAndSettle();
    _assertNoException(tester, 'Switch to Terminal Shift Report tab');

    // Old single-day stepper must NOT appear in Terminal Shift Report
    expect(find.byTooltip('Previous Day'), findsNothing);
    expect(find.byTooltip('Next Day'), findsNothing);

    final terminalRangeField = find.byKey(const ValueKey('terminal_report_date_range_field'));
    expect(terminalRangeField, findsOneWidget);
    expect(
      find.descendant(of: terminalRangeField, matching: find.text('$todayStr  →  $todayStr')),
      findsOneWidget,
    );
    expect(find.text('Separate Shift Reports by Terminal ($todayStr)'), findsOneWidget);

    // 1. Open date range picker popup -> must be the same CompactDateRangePickerPopup as Shift History
    await tester.tap(terminalRangeField);
    await tester.pumpAndSettle();
    _assertNoException(tester, 'Open CompactDateRangePickerPopup in Terminal Shift Report');
    expect(find.byType(CompactDateRangePickerPopup), findsOneWidget);
    expect(find.text('Select Date Range'), findsOneWidget);

    // Verify popup renders cleanly across all desktop viewports while open
    for (final viewport in const [Size(1024, 768), Size(1280, 800), Size(1400, 900)]) {
      tester.view.physicalSize = viewport;
      await tester.pumpAndSettle();
      _assertNoException(tester, 'CompactDateRangePickerPopup open at $viewport');
    }
    tester.view.physicalSize = const Size(1280, 800);
    await tester.pumpAndSettle();

    // Select '14 Days' preset and click Apply
    await tester.tap(find.text('14 Days'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Apply'));
    await tester.pumpAndSettle();
    _assertNoException(tester, 'Apply 14 Days range in Terminal Shift Report');

    expect(recordedTerminalQueries.last['startDate'], custom14Start);
    expect(recordedTerminalQueries.last['endDate'], todayStr);
    expect(
      find.descendant(of: terminalRangeField, matching: find.text('$custom14Start  →  $todayStr')),
      findsOneWidget,
    );
    expect(
      find.text('Separate Shift Reports by Terminal ($custom14Start  →  $todayStr)'),
      findsOneWidget,
    );

    // 2. Select 'New Sub Terminal' -> preserves multi-day startDate/endDate and shows range-aware empty/header text
    final termDropdown = find.byType(AppDropdown<int?>);
    expect(termDropdown, findsOneWidget);
    await tester.tap(termDropdown);
    await tester.pumpAndSettle();
    await tester.tap(find.text('New Sub Terminal').last);
    await tester.pumpAndSettle();
    _assertNoException(tester, 'Filter to New Sub Terminal with active date range');

    expect(recordedTerminalQueries.last['terminalId'], '5');
    expect(recordedTerminalQueries.last['startDate'], custom14Start);
    expect(recordedTerminalQueries.last['endDate'], todayStr);
    expect(
      find.text('Shift Details for New Sub Terminal ($custom14Start  →  $todayStr)'),
      findsOneWidget,
    );
    expect(
      find.text('No shifts opened between $custom14Start and $todayStr for New Sub Terminal.'),
      findsOneWidget,
    );
    expect(
      find.text('No cash drawer movements recorded for New Sub Terminal in this date range.'),
      findsOneWidget,
    );
    expect(
      find.text('No transactions recorded on New Sub Terminal in this date range.'),
      findsOneWidget,
    );

    // Return to All Terminals
    await tester.ensureVisible(find.text('Back to All Terminals'));
    await tester.tap(find.text('Back to All Terminals'));
    await tester.pumpAndSettle();

    // 3. Pick a single day on the calendar (day 1 of the current month) -> resets back to single-day range
    await tester.ensureVisible(terminalRangeField);
    await tester.pumpAndSettle();
    await tester.tap(terminalRangeField);
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(of: find.byType(CompactDateRangePickerPopup), matching: find.text('1')).first,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Apply'));
    await tester.pumpAndSettle();
    _assertNoException(tester, 'Select single calendar day in Terminal Shift Report');

    expect(recordedTerminalQueries.last['startDate'], firstOfMonthStr);
    expect(recordedTerminalQueries.last['endDate'], firstOfMonthStr);
    expect(
      find.descendant(of: terminalRangeField, matching: find.text('$firstOfMonthStr  →  $firstOfMonthStr')),
      findsOneWidget,
    );
    expect(find.text('Separate Shift Reports by Terminal ($firstOfMonthStr)'), findsOneWidget);

    // 4. Changing Daily Consolidated Report date must NOT alter Terminal Shift Report's selected date range
    final termQueriesBeforeDailyChange = recordedTerminalQueries.length;
    await tester.tap(find.text('Daily Consolidated Report'));
    await tester.pumpAndSettle();
    final dailyRangeField = find.byKey(const ValueKey('daily_consolidated_date_range_field'));
    expect(dailyRangeField, findsOneWidget);
    await tester.tap(dailyRangeField);
    await tester.pumpAndSettle();
    expect(find.byType(CompactDateRangePickerPopup), findsOneWidget);
    await tester.tap(find.text('7 Days'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Apply'));
    await tester.pumpAndSettle();
    expect(recordedDailyQueries.length, greaterThanOrEqualTo(2));
    expect(recordedTerminalQueries.length, termQueriesBeforeDailyChange);

    // Switch back to Terminal Shift Report -> date range remained $firstOfMonthStr  →  $firstOfMonthStr
    await tester.tap(find.text('Terminal Shift Report'));
    await tester.pumpAndSettle();
    expect(
      find.descendant(of: terminalRangeField, matching: find.text('$firstOfMonthStr  →  $firstOfMonthStr')),
      findsOneWidget,
    );

    // 5. Verify responsive bar & cards layout across viewports
    for (final viewport in const [Size(1024, 768), Size(1280, 800), Size(1400, 900)]) {
      tester.view.physicalSize = viewport;
      await tester.pumpAndSettle();
      _assertNoException(tester, 'Terminal Shift Report date range layout at $viewport');
    }
  });

  testWidgets(
      'Close Shift Validation: Blocks closing and shows Dine-In & Takeaway uncompleted counts in a popup before Z-Report',
      (tester) async {
    int closeAttempts = 0;
    int summaryCalls = 0;
    int uncompletedCalls = 0;

    Map<String, dynamic> uncompletedPayload = {
      'dine_in_total': 2,
      'dine_in_pending': 0,
      'dine_in_kitchen_in': 2,
      'takeaway_total': 5,
      'takeaway_pending': 3,
      'takeaway_kitchen_in': 2,
      'other_total': 0,
      'other_pending': 0,
      'other_kitchen_in': 0,
      'total': 7,
    };

    await _setupServices(expectedCash: 3500.0);

    final mockClient = MockClient((request) async {
      final path = request.url.path;
      if (path.endsWith('/api/cash-float/current')) {
        return http.Response(
          jsonEncode({
            'success': true,
            'isOpen': true,
            'shift': {
              'id': 16,
              'shift_number': 'SHIFT-20261110-005',
              'business_id': '988',
              'terminal_id': 3,
              'terminal_name': 'New Terminal',
              'terminal_type': 'Primary',
              'opened_by_user_id': 19,
              'opened_by_username': 'santhosh',
              'status': 'Open',
              'opened_at': '2026-11-10T03:50:51.000Z',
              'opening_float': 1000,
              'total_cash_in': 0,
              'total_cash_out': 0,
              'total_cash_sales': 2500,
              'total_cash_refunds': 0,
              'expected_cash': 3500,
            },
          }),
          200,
        );
      }
      if (path.endsWith('/api/cash-float/uncompleted-orders') && request.method == 'GET') {
        uncompletedCalls++;
        final total = (uncompletedPayload['total'] as num?)?.toInt() ?? 0;
        return http.Response(
          jsonEncode({
            'success': true,
            'has_uncompleted_orders': total > 0,
            'uncompleted_orders': uncompletedPayload,
          }),
          200,
        );
      }
      if (path.endsWith('/api/cash-float/close') && request.method == 'POST') {
        closeAttempts++;
        final total = (uncompletedPayload['total'] as num?)?.toInt() ?? 0;
        if (total > 0) {
          return http.Response(
            jsonEncode({
              'success': false,
              'has_uncompleted_orders': true,
              'message': 'Cannot close shift while uncompleted orders remain.',
              'uncompleted_orders': uncompletedPayload,
            }),
            400,
          );
        }
        return http.Response(
          jsonEncode({
            'success': true,
            'message': 'Shift closed.',
            'shift': {'id': 16, 'status': 'Closed'},
          }),
          200,
        );
      }
      if (path.endsWith('/api/cash-float/summary/16')) {
        summaryCalls++;
        return http.Response(
          jsonEncode({
            'success': true,
            'summary': {
              'shift_number': 'SHIFT-20261110-005',
              'terminal_name': 'New Terminal',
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
      return http.Response('{"success":false}', 404);
    });

    CashFloatService.instance.client = mockClient;
    await CashFloatService.instance.fetchCurrentShift();

    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(1280, 800);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final darkAppTheme = ThemeData.dark().copyWith(
      scaffoldBackgroundColor: AppConstants.backgroundDark,
      textTheme: ThemeData.dark().textTheme.apply(
        bodyColor: AppConstants.textPrimary,
        displayColor: AppConstants.textPrimary,
      ),
    );

    await tester.pumpWidget(
      MaterialApp(
        theme: darkAppTheme,
        home: Scaffold(
          body: Builder(
            builder: (ctx) => Center(
              child: ElevatedButton(
                onPressed: () => CloseShiftDialog.show(ctx),
                child: const Text('OPEN_CLOSE_SHIFT'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('OPEN_CLOSE_SHIFT'));
    await tester.pumpAndSettle();

    // 1. Click Save, Close & Print Z-Report without even entering notes first -> uncompleted orders popup blocks immediately!
    await tester.tap(find.byKey(const ValueKey('close_sale_submit_button')));
    await tester.pumpAndSettle();
    _assertNoException(tester, 'Uncompleted orders blocking popup open');

    expect(uncompletedCalls, 1);
    expect(closeAttempts, 0);
    expect(summaryCalls, 0);
    expect(CashFloatService.instance.isOpen.value, isTrue);

    expect(find.text('Cannot Close Cash Register'), findsOneWidget);
    expect(find.text('Dine-In: 2 orders not yet completed.'), findsOneWidget);
    expect(find.text('Takeaway: 5 orders not yet completed.'), findsOneWidget);
    expect(find.text('Kitchen In: 2'), findsNWidgets(2));
    expect(find.text('Pending: 0'), findsOneWidget);
    expect(find.text('Pending: 3'), findsOneWidget);

    // Verify light visible dialog contrast under ThemeData.dark() and responsive layout
    final blockingDialog = tester.widgetList<AlertDialog>(find.byType(AlertDialog)).last;
    expect(blockingDialog.backgroundColor, Colors.white);
    expect(
      tester.widget<Text>(find.text('Cannot Close Cash Register')).style?.color,
      AppConstants.posTextDark,
    );

    for (final viewport in const [Size(1024, 768), Size(1400, 900), Size(1280, 800)]) {
      tester.view.physicalSize = viewport;
      await tester.pumpAndSettle();
      _assertNoException(tester, 'Uncompleted orders popup at $viewport');
    }

    // Dismiss popup -> CloseShiftDialog remains open & shift still open
    await tester.tap(find.text('OK, Understood'));
    await tester.pumpAndSettle();
    expect(find.byType(CloseShiftDialog), findsOneWidget);
    expect(CashFloatService.instance.isOpen.value, isTrue);

    // 2. Clear Takeaway orders (Dine-In still has 1 order) -> STILL blocked with singular wording!
    uncompletedPayload = {
      'dine_in_total': 1,
      'dine_in_pending': 0,
      'dine_in_kitchen_in': 1,
      'takeaway_total': 0,
      'takeaway_pending': 0,
      'takeaway_kitchen_in': 0,
      'other_total': 0,
      'other_pending': 0,
      'other_kitchen_in': 0,
      'total': 1,
    };
    await tester.tap(find.byKey(const ValueKey('close_sale_submit_button')));
    await tester.pumpAndSettle();
    _assertNoException(tester, 'Single Dine-In order blocking popup');

    expect(find.text('Dine-In: 1 order not yet completed.'), findsOneWidget);
    expect(find.text('Takeaway: 0 orders not yet completed.'), findsOneWidget);
    expect(closeAttempts, 0);
    expect(CashFloatService.instance.isOpen.value, isTrue);

    await tester.tap(find.text('OK, Understood'));
    await tester.pumpAndSettle();

    // 3. Race condition fallback: precheck shows 0, then concurrent Takeaway order hits /close -> backend 400 triggers popup!
    bool simulatedRaceTriggered = false;
    CashFloatService.instance.client = MockClient((request) async {
      final path = request.url.path;
      if (path.endsWith('/api/cash-float/uncompleted-orders')) {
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
              'total': 0,
            },
          }),
          200,
        );
      }
      if (path.endsWith('/api/cash-float/close') && request.method == 'POST') {
        closeAttempts++;
        if (!simulatedRaceTriggered) {
          simulatedRaceTriggered = true;
          return http.Response(
            jsonEncode({
              'success': false,
              'has_uncompleted_orders': true,
              'message': 'Cannot close Cash Register shift while uncompleted orders exist (Takeaway: 2 orders not yet completed).',
              'uncompleted_orders': {
                'dine_in_total': 0,
                'dine_in_pending': 0,
                'dine_in_kitchen_in': 0,
                'takeaway_total': 2,
                'takeaway_pending': 2,
                'takeaway_kitchen_in': 0,
                'total': 2,
              },
            }),
            400,
          );
        }
        return http.Response(
          jsonEncode({
            'success': true,
            'message': 'Shift closed.',
            'shift': {'id': 16, 'status': 'Closed'},
          }),
          200,
        );
      }
      if (path.endsWith('/api/cash-float/summary/16')) {
        summaryCalls++;
        return http.Response(
          jsonEncode({
            'success': true,
            'summary': {
              'shift_number': 'SHIFT-20261110-005',
              'terminal_name': 'New Terminal',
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
      return http.Response('{"success":false}', 404);
    });

    // Enter exact cash (₹3500 flat cash) so variance check passes into /close
    await tester.enterText(find.byKey(const ValueKey('manual_actual_cash_input')), '3500');
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('close_sale_submit_button')));
    await tester.pumpAndSettle();
    _assertNoException(tester, 'Race-condition close 400 blocking popup');

    expect(closeAttempts, 1);
    expect(summaryCalls, 0);
    expect(CashFloatService.instance.isOpen.value, isTrue);
    expect(find.text('Cannot Close Cash Register'), findsOneWidget);
    expect(find.text('Dine-In: 0 orders not yet completed.'), findsOneWidget);
    expect(find.text('Takeaway: 2 orders not yet completed.'), findsOneWidget);

    await tester.tap(find.text('OK, Understood'));
    await tester.pumpAndSettle();

    // 4. Finally all orders completed -> Save, Close & Print Z-Report closes shift & prints Z-Report
    await tester.tap(find.byKey(const ValueKey('close_sale_submit_button')));
    for (int i = 0; i < 20 && find.byType(CloseShiftDialog).evaluate().isNotEmpty; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    await tester.pumpAndSettle();
    _assertNoException(tester, 'Submit close after uncompleted orders cleared');

    expect(closeAttempts, 2);
    expect(summaryCalls, 1);
    expect(find.byType(CloseShiftDialog), findsNothing);
    expect(CashFloatService.instance.isOpen.value, isFalse);
  });

  testWidgets(
      'Enhancement: Daily Consolidated Report uses CompactDateRangePickerPopup calendar selector and filters by startDate/endDate',
      (tester) async {
    await _setupServices(expectedCash: 2500.0);

    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    String fmt(DateTime d) =>
        '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

    final todayStr = fmt(today);
    final custom14Start = fmt(today.subtract(const Duration(days: 13)));
    final firstOfMonthStr = fmt(DateTime(today.year, today.month, 1));
    final secondOfMonthStr = fmt(DateTime(today.year, today.month, 2));

    final recordedDailyQueries = <Map<String, String>>[];

    final mockClient = MockClient((request) async {
      final path = request.url.path;
      final qp = request.url.queryParameters;

      if (path.endsWith('/api/terminals')) {
        return http.Response(jsonEncode({'success': true, 'terminals': []}), 200);
      }

      if (path.endsWith('/api/cash-float/shifts')) {
        return http.Response(jsonEncode({'success': true, 'total': 0, 'shifts': []}), 200);
      }

      if (path.endsWith('/api/cash-float/terminal-report')) {
        return http.Response(
          jsonEncode({
            'success': true,
            'terminals': [],
            'shifts': [],
            'transactions': [],
            'orders': [],
            'refunds': [],
          }),
          200,
        );
      }

      if (path.endsWith('/api/cash-float/daily-consolidated')) {
        recordedDailyQueries.add(Map<String, String>.from(qp));
        final start = qp['startDate'] ?? qp['date'] ?? todayStr;
        final end = qp['endDate'] ?? qp['date'] ?? todayStr;
        final isEmptyDay = start == firstOfMonthStr && end == firstOfMonthStr;
        final isSecondDay = start == secondOfMonthStr && end == secondOfMonthStr;
        final isMultiDay = start != end;

        if (isEmptyDay || isSecondDay) {
          return http.Response(
            jsonEncode({
              'success': true,
              'date': start,
              'start_date': start,
              'end_date': end,
              'total_shifts': 0,
              'closed_shifts_count': 0,
              'summary': {
                'total_opening_float': 0.0,
                'total_cash_in': 0.0,
                'total_cash_out': 0.0,
                'total_cash_sales': 0.0,
                'total_cash_refunds': 0.0,
                'total_expected_cash': 0.0,
                'total_actual_cash': 0.0,
                'total_discrepancy': 0.0,
              },
              'shifts': [],
            }),
            200,
          );
        }

        return http.Response(
          jsonEncode({
            'success': true,
            'date': start,
            'start_date': start,
            'end_date': end,
            'total_shifts': isMultiDay ? 2 : 1,
            'closed_shifts_count': isMultiDay ? 2 : 1,
            'summary': {
              'total_opening_float': isMultiDay ? 2000.0 : 1000.0,
              'total_cash_in': 0.0,
              'total_cash_out': 0.0,
              'total_cash_sales': isMultiDay ? 3500.0 : 1200.0,
              'total_cash_refunds': 0.0,
              'total_expected_cash': isMultiDay ? 5500.0 : 2200.0,
              'total_actual_cash': isMultiDay ? 5500.0 : 2200.0,
              'total_discrepancy': 0.0,
            },
            'shifts': [
              {
                'id': 101,
                'shift_number': 'SHIFT-DC-001',
                'terminal_name': 'Primary Terminal',
                'opened_by_username': 'cashier1',
                'closed_by_username': 'cashier1',
                'status': 'Closed',
                'expected_cash': 2200.0,
                'actual_cash': 2200.0,
                'discrepancy': 0.0,
              },
              if (isMultiDay)
                {
                  'id': 102,
                  'shift_number': 'SHIFT-DC-002',
                  'terminal_name': 'Sub Terminal',
                  'opened_by_username': 'cashier2',
                  'closed_by_username': 'cashier2',
                  'status': 'Closed',
                  'expected_cash': 3300.0,
                  'actual_cash': 3300.0,
                  'discrepancy': 0.0,
                },
            ],
          }),
          200,
        );
      }

      return http.Response('{"success":false}', 404);
    });

    CashFloatService.instance.client = mockClient;
    TerminalService.instance.client = mockClient;

    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(1280, 800);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(const MaterialApp(home: CashShiftsScreen()));
    await tester.pumpAndSettle();

    // Initial request sends startDate & endDate for today (no legacy single 'date')
    expect(recordedDailyQueries, isNotEmpty);
    expect(recordedDailyQueries.last['startDate'], todayStr);
    expect(recordedDailyQueries.last['endDate'], todayStr);
    expect(recordedDailyQueries.last.containsKey('date'), isFalse);

    // Switch to Daily Consolidated Report tab
    await tester.tap(find.text('Daily Consolidated Report'));
    await tester.pumpAndSettle();
    _assertNoException(tester, 'Switch to Daily Consolidated Report tab');

    // Old single-day stepper controls must NOT appear
    expect(find.byTooltip('Previous Day'), findsNothing);
    expect(find.byTooltip('Next Day'), findsNothing);
    expect(find.text('Today'), findsNothing);

    final dailyRangeField = find.byKey(const ValueKey('daily_consolidated_date_range_field'));
    expect(dailyRangeField, findsOneWidget);
    expect(
      find.descendant(of: dailyRangeField, matching: find.text('$todayStr  →  $todayStr')),
      findsOneWidget,
    );
    expect(find.text('Shift Breakdown for $todayStr'), findsOneWidget);
    expect(find.text('SHIFT-DC-001'), findsOneWidget);

    // 1. Open calendar popup -> must be CompactDateRangePickerPopup
    await tester.tap(dailyRangeField);
    await tester.pumpAndSettle();
    _assertNoException(tester, 'Open CompactDateRangePickerPopup in Daily Consolidated Report');
    expect(find.byType(CompactDateRangePickerPopup), findsOneWidget);
    expect(find.text('Select Date Range'), findsOneWidget);

    // Select '14 Days' preset + Apply -> queries range and updates header + rows
    await tester.tap(find.text('14 Days'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Apply'));
    await tester.pumpAndSettle();
    _assertNoException(tester, 'Apply 14 Days range in Daily Consolidated Report');

    expect(recordedDailyQueries.last['startDate'], custom14Start);
    expect(recordedDailyQueries.last['endDate'], todayStr);
    expect(
      find.descendant(of: dailyRangeField, matching: find.text('$custom14Start  →  $todayStr')),
      findsOneWidget,
    );
    expect(find.text('Shift Breakdown for $custom14Start  →  $todayStr'), findsOneWidget);
    expect(find.text('SHIFT-DC-002'), findsOneWidget);

    // 2. Select an empty single calendar day (day 1 or day 2 of current month; use day 1 if today!=1 else day 2?
    // Wait: if today is already the 1st of the month and day 1 shows empty, both single-day and range empty copy work.)
    final targetDayLabel = today.day == 1 ? '2' : '1';
    final targetSingleStr = today.day == 1 ? secondOfMonthStr : firstOfMonthStr;
    await tester.ensureVisible(dailyRangeField);
    await tester.tap(dailyRangeField);
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(of: find.byType(CompactDateRangePickerPopup), matching: find.text(targetDayLabel)).first,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Apply'));
    await tester.pumpAndSettle();
    _assertNoException(tester, 'Select single calendar day in Daily Consolidated Report');

    expect(recordedDailyQueries.last['startDate'], targetSingleStr);
    expect(recordedDailyQueries.last['endDate'], targetSingleStr);
    expect(
      find.descendant(of: dailyRangeField, matching: find.text('$targetSingleStr  →  $targetSingleStr')),
      findsOneWidget,
    );
    expect(find.text('No cash shift records found for this date.'), findsOneWidget);

    // 3. Verify responsive layout across desktop viewports
    for (final viewport in const [Size(1024, 768), Size(1280, 800), Size(1400, 900)]) {
      tester.view.physicalSize = viewport;
      await tester.pumpAndSettle();
      _assertNoException(tester, 'Daily Consolidated Report date range layout at $viewport');
    }
  });
}
