import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:flutter_frontend/constants/app_constants.dart';
import 'package:flutter_frontend/constants/pos_sections.dart';
import 'package:flutter_frontend/models/terminal_model.dart';
import 'package:flutter_frontend/services/cash_float_service.dart';
import 'package:flutter_frontend/services/product_service.dart';
import 'package:flutter_frontend/services/terminal_service.dart';
import 'package:flutter_frontend/utils/api_error_helper.dart';
import 'package:flutter_frontend/widgets/api_error_toaster.dart';
import 'package:flutter_frontend/widgets/cash_float/drawer_status_pill.dart';
import 'package:flutter_frontend/widgets/cash_float/register_closed_dialog.dart';
import 'package:flutter_frontend/widgets/product_sync_required_dialog.dart';
import 'package:flutter_frontend/widgets/quick_sale_dialogs.dart';
import 'package:flutter_frontend/widgets/sidebar_widget.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const primaryTerminal = TerminalModel(
    id: 1,
    businessId: '100',
    terminalName: 'Primary POS',
    terminalCode: 'POS-1',
    terminalType: 'Primary',
    status: 'Active',
  );

  setUp(() async {
    SharedPreferences.setMockInitialValues({
      AppConstants.prefTerminal: primaryTerminal.toJsonString(),
    });
    await TerminalService.instance.loadStoredTerminal();
    CashFloatService.instance.isOpen.value = false;
    CashFloatService.instance.currentShift.value = null;
  });

  test('ProductService parses Open Cash Register from /api/products/sync-status', () async {
    final mockClient = MockClient((request) async {
      return http.Response(
        jsonEncode({
          'success': true,
          'terminal_id': 1,
          'business_id': '100',
          'sync_required': false,
          'pending_count': 0,
          'pending_product_ids': [],
          'message': 'Products are up to date.',
          'productSyncStatus': {
            'status': 'success',
            'sync_required': false,
            'pending_count': 0,
            'pending_product_ids': [],
          },
          'cashRegister': {
            'isOpen': true,
            'status': 'Open',
            'shiftId': 101,
            'shiftNumber': 'SHIFT-001',
            'terminalId': 1,
            'terminalName': 'Primary POS',
            'terminalType': 'Primary',
          },
        }),
        200,
      );
    });

    ProductService.instance.client = mockClient;

    final status = await ProductService.instance.checkSyncStatus(terminalId: 1, businessId: '100');

    expect(status.reachable, isTrue);
    expect(status.syncRequired, isFalse);
    expect(status.isRegisterOpen, isTrue);
    expect(status.registerStatus, 'Open');
    expect(status.cashRegisterData?['shiftNumber'], 'SHIFT-001');

    // In-memory register status should be updated
    expect(CashFloatService.instance.isOpen.value, isTrue);
  });

  test('ProductService parses Closed Cash Register from /api/products/sync-status', () async {
    final mockClient = MockClient((request) async {
      return http.Response(
        jsonEncode({
          'success': true,
          'terminal_id': 1,
          'business_id': '100',
          'sync_required': false,
          'pending_count': 0,
          'pending_product_ids': [],
          'message': 'Products are up to date.',
          'productSyncStatus': {
            'status': 'success',
          },
          'cashRegister': {
            'isOpen': false,
            'status': 'Closed',
            'shiftId': null,
          },
        }),
        200,
      );
    });

    ProductService.instance.client = mockClient;

    final status = await ProductService.instance.checkSyncStatus(terminalId: 1, businessId: '100');

    expect(status.reachable, isTrue);
    expect(status.syncRequired, isFalse);
    expect(status.isRegisterOpen, isFalse);
    expect(status.registerStatus, 'Closed');

    // In-memory register status should be updated to false
    expect(CashFloatService.instance.isOpen.value, isFalse);
  });

  testWidgets('checkProductSyncBeforeProceeding prompts Open Register when register is Closed', (tester) async {
    final mockClient = MockClient((request) async {
      return http.Response(
        jsonEncode({
          'success': true,
          'terminal_id': 1,
          'business_id': '100',
          'sync_required': false,
          'pending_count': 0,
          'pending_product_ids': [],
          'message': 'Products are up to date.',
          'cashRegister': {
            'isOpen': false,
            'status': 'Closed',
            'shiftId': null,
          },
        }),
        200,
      );
    });

    ProductService.instance.client = mockClient;

    ProductSyncGateResult? result;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) {
              return ElevatedButton(
                onPressed: () async {
                  result = await checkProductSyncBeforeProceeding(
                    context,
                    actionTitle: 'Kitchen In',
                  );
                },
                child: const Text('Test Kitchen In'),
              );
            },
          ),
        ),
      ),
    );

    await tester.tap(find.text('Test Kitchen In'));
    await tester.pumpAndSettle();

    // Setup prompt dialog should be shown
    expect(find.byType(CashRegisterSetupDialog), findsOneWidget);
    expect(find.text('Cash Register Closed'), findsOneWidget);
    expect(find.text(RegisterClosedDialog.setupRequiredMessage), findsOneWidget);

    // Cancel / close dialog
    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();

    expect(result, equals(ProductSyncGateResult.cancelled));
  });

  testWidgets('checkProductSyncBeforeProceeding proceeds when register is Open', (tester) async {
    final mockClient = MockClient((request) async {
      return http.Response(
        jsonEncode({
          'success': true,
          'terminal_id': 1,
          'business_id': '100',
          'sync_required': false,
          'pending_count': 0,
          'pending_product_ids': [],
          'message': 'Products are up to date.',
          'cashRegister': {
            'isOpen': true,
            'status': 'Open',
            'shiftId': 50,
          },
        }),
        200,
      );
    });

    ProductService.instance.client = mockClient;

    ProductSyncGateResult? result;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) {
              return ElevatedButton(
                onPressed: () async {
                  result = await checkProductSyncBeforeProceeding(
                    context,
                    actionTitle: 'Complete Order',
                  );
                },
                child: const Text('Test Complete Order'),
              );
            },
          ),
        ),
      ),
    );

    await tester.tap(find.text('Test Complete Order'));
    await tester.pumpAndSettle();

    // Dialog should NOT be shown and result should be upToDate
    expect(find.byType(CashRegisterSetupDialog), findsNothing);
    expect(result, equals(ProductSyncGateResult.upToDate));
  });

  testWidgets('checkProductSyncBeforeProceeding shows internet unavailable message without collapsing UI', (tester) async {
    final mockClient = MockClient((request) async {
      throw http.ClientException('Connection refused');
    });

    ProductService.instance.client = mockClient;

    ProductSyncGateResult? result;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) {
              return ElevatedButton(
                onPressed: () async {
                  result = await checkProductSyncBeforeProceeding(
                    context,
                    actionTitle: 'Kitchen In',
                  );
                },
                child: const Text('Test Kitchen In'),
              );
            },
          ),
        ),
      ),
    );

    await tester.tap(find.text('Test Kitchen In'));
    await tester.pumpAndSettle();

    // Non-disruptive left-side error toaster should be displayed
    expect(find.byKey(const Key('api_error_toaster')), findsOneWidget);
    expect(find.text(ApiErrorHelper.internetUnavailableMessage), findsOneWidget);
    expect(result, equals(ProductSyncGateResult.cancelled));
    ApiErrorToaster.resetForTest();
  });

  testWidgets('Sidebar displays Open and Close labels without cash amount', (tester) async {
    CashFloatService.instance.isOpen.value = false;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SidebarWidget(
            selectedSection: PosSection.dashboard,
            isListView: true,
            primarySections: const [PosSection.dashboard],
            bottomSections: const [PosSection.cashDrawer],
            onSectionSelected: (_) {},
            onToggleToList: () {},
            onToggleToGrid: () {},
          ),
        ),
      ),
    );

    await tester.pumpAndSettle();

    // Should find 'Close'
    expect(find.text('Close'), findsOneWidget);
    // Should NOT find any currency symbols or 'Open •'
    expect(find.textContaining('Open •'), findsNothing);
    expect(find.textContaining('₹'), findsNothing);

    // Switch register to Open
    CashFloatService.instance.isOpen.value = true;
    await tester.pumpAndSettle();

    // Should find 'Open'
    expect(find.text('Open'), findsOneWidget);
    expect(find.textContaining('₹'), findsNothing);
  });

  testWidgets('DrawerStatusPill.openMenu opens Cash Register Overview immediately with green loader, then shows shift details', (tester) async {
    final completer = Completer<http.Response>();
    CashFloatService.instance.client = MockClient((request) => completer.future);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) {
              return ElevatedButton(
                onPressed: () => DrawerStatusPill.openMenu(context, isPrimary: true),
                child: const Text('Open Drawer Menu'),
              );
            },
          ),
        ),
      ),
    );

    await tester.tap(find.text('Open Drawer Menu'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    // Immediately shows Cash Register Overview with green CircularProgressIndicator while API is in flight
    expect(find.text('Cash Register Overview'), findsOneWidget);
    final loaderFinder = find.byKey(const Key('cash_register_overview_loader'));
    expect(loaderFinder, findsOneWidget);
    final indicator = tester.widget<CircularProgressIndicator>(
      find.descendant(
        of: loaderFinder,
        matching: find.byType(CircularProgressIndicator),
      ),
    );
    expect(indicator.color, AppConstants.posGreen);

    // Complete API response with active shift
    completer.complete(
      http.Response(
        jsonEncode({
          'success': true,
          'isOpen': true,
          'shift': {
            'id': 42,
            'shift_number': 'SH-042',
            'terminal_id': 1,
            'terminal_name': 'Main Counter',
            'status': 'Open',
            'opening_float': 500.0,
            'total_cash_sales': 250.0,
            'total_cash_in': 100.0,
            'total_cash_out': 50.0,
            'total_cash_refunds': 0.0,
            'expected_cash': 800.0,
          },
        }),
        200,
      ),
    );
    await tester.pumpAndSettle();

    // Loader disappears and live shift details render inside the same popup
    expect(find.byKey(const Key('cash_register_overview_loader')), findsNothing);
    expect(find.text('Cash Register Overview'), findsOneWidget);
    expect(find.textContaining('SH-042'), findsOneWidget);
    expect(find.text('Opening Float'), findsOneWidget);
    expect(find.text('Cash Sales'), findsOneWidget);
    expect(find.text('Cash In'), findsWidgets);
  });

  testWidgets('DrawerStatusPill.openMenu when offline shows No Internet snackbar and NOT register setup dialog', (tester) async {
    CashFloatService.instance.client = MockClient((request) async {
      throw http.ClientException('Network unreachable');
    });

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) {
              return ElevatedButton(
                onPressed: () => DrawerStatusPill.openMenu(context),
                child: const Text('Open Drawer Menu'),
              );
            },
          ),
        ),
      ),
    );

    await tester.tap(find.text('Open Drawer Menu'));
    await tester.pumpAndSettle();

    // Must show standardized left-side error toaster
    expect(find.byKey(const Key('api_error_toaster')), findsOneWidget);
    expect(find.text(ApiErrorHelper.internetUnavailableMessage), findsOneWidget);
    // Must NOT show CashRegisterSetupDialog or "Please Open the Register" popup
    expect(find.byType(CashRegisterSetupDialog), findsNothing);
    expect(find.text('Cash Register Closed'), findsNothing);
    ApiErrorToaster.resetForTest();
  });

  testWidgets('DrawerStatusPill.openMenu when API confirms register closed shows register setup dialog', (tester) async {
    CashFloatService.instance.client = MockClient((request) async {
      return http.Response(
        jsonEncode({
          'success': true,
          'isOpen': false,
          'shift': null,
        }),
        200,
      );
    });

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) {
              return ElevatedButton(
                onPressed: () => DrawerStatusPill.openMenu(context),
                child: const Text('Open Drawer Menu'),
              );
            },
          ),
        ),
      ),
    );

    await tester.tap(find.text('Open Drawer Menu'));
    await tester.pumpAndSettle();

    // Must show setup prompt dialog
    expect(find.byType(CashRegisterSetupDialog), findsOneWidget);
    expect(find.text('Cash Register Closed'), findsOneWidget);
  });

  testWidgets('QuickSalePlaceOrderDialog layout is compact without extra empty space', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: QuickSalePlaceOrderDialog(
            grandTotal: 150.0,
            onPreCheck: () async {},
          ),
        ),
      ),
    );

    await tester.pumpAndSettle();

    // Verify dialog renders Pending and Complete order action buttons
    expect(find.text('Pending Order'), findsOneWidget);
    expect(find.text('Complete Order'), findsOneWidget);
    expect(find.text('Cancel'), findsOneWidget);

    // Verify there is no Spacer widget in the dialog column
    expect(find.descendant(of: find.byType(QuickSalePlaceOrderDialog), matching: find.byType(Spacer)), findsNothing);
  });
}
