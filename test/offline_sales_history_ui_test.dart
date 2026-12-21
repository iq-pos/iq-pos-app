import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:flutter_frontend/constants/app_constants.dart';
import 'package:flutter_frontend/data/business_details_sqlite.dart';
import 'package:flutter_frontend/data/order_sqlite.dart';
import 'package:flutter_frontend/data/printer_sqlite.dart';
import 'package:flutter_frontend/data/user_sqlite.dart';
import 'package:flutter_frontend/models/business_module_config.dart';
import 'package:flutter_frontend/models/terminal_model.dart';
import 'package:flutter_frontend/models/user_model.dart';
import 'package:flutter_frontend/screens/offline_sales_history_screen.dart';
import 'package:flutter_frontend/screens/user_selection_screen.dart';
import 'package:flutter_frontend/services/app_mode_controller.dart';
import 'package:flutter_frontend/services/auth_service.dart';
import 'package:flutter_frontend/services/business_module_service.dart';
import 'package:flutter_frontend/services/socket_service.dart';
import 'package:flutter_frontend/services/terminal_service.dart';

const _user = UserModel(
  id: 301,
  businessId: '500',
  companyName: 'UI Test Bistro',
  username: 'alex_manager',
  email: 'alex@uitest.pos',
  role: 'Admin',
  status: 'Active',
  expirationDate: '2099-12-31',
);

const _terminal = TerminalModel(
  id: 11,
  businessId: '500',
  locationId: 10,
  terminalName: 'Front Counter',
  terminalCode: 'FC-01',
  terminalType: 'Primary',
  status: 'Active',
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  GoogleFonts.config.allowRuntimeFetching = false;

  setUp(() async {
    SocketService.instance.skipConnectionForTest = true;
    OrderSqlite.instance.skipDbOpenForTest = true;
    UserSqlite.inMemoryOnly = true;
    BusinessDetailsSqlite.inMemoryOnly = true;
    PrinterSqlite.useInMemoryOnlyForTests = true;
    await OrderSqlite.instance.clear();
    await UserSqlite.instance.resetForTests();
    await BusinessDetailsSqlite.instance.closeForTesting();
    BusinessModuleService.instance.setMockConfig(
      BusinessModuleConfig(
        businessId: '500',
        moduleDineIn: true,
        moduleQuickSale: true,
      ),
    );
    SharedPreferences.setMockInitialValues({
      AppConstants.prefToken: 'tok-500',
      AppConstants.prefUser: _user.toJsonString(),
      AppConstants.prefTerminal: _terminal.toJsonString(),
      AppConstants.prefLocationId: 10,
    });
    await TerminalService.instance.loadStoredTerminal();
    await AppModeController.instance.init();
    await AppModeController.instance.setOfflineMode();
  });

  tearDown(() async {
    await SocketService.instance.disconnect();
    await OrderSqlite.instance.clear();
    await UserSqlite.instance.resetForTests();
    await BusinessDetailsSqlite.instance.closeForTesting();
    AuthService.instance.client = http.Client();
    UserSqlite.inMemoryOnly = false;
    BusinessDetailsSqlite.inMemoryOnly = false;
    PrinterSqlite.useInMemoryOnlyForTests = false;
    await AppModeController.instance.setOnlineMode();
  });

  testWidgets('Offline Sign In dialog shows redesigned user card, validation error, and unlocks', (tester) async {
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(1280, 900);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await AuthService.instance.activateSession(
      user: _user,
      token: 'tok-500',
      rawUserJson: {
        ..._user.toJson(),
        'module_dine_in': 1,
        'module_quick_sale': 1,
      },
      offlineSecret: 'open123',
    );
    await TerminalService.instance.selectTerminal(_terminal);
    await AuthService.instance.logout();
    await AppModeController.instance.setOfflineMode();
    AuthService.instance.client = MockClient((_) async {
      throw const SocketException('Offline');
    });

    await tester.pumpWidget(
      MaterialApp(
        initialRoute: '/user-selection',
        routes: {
          '/user-selection': (_) => const UserSelectionScreen(),
          '/main': (_) => const Scaffold(body: Text('MAIN_OK')),
        },
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));

    // Tap cached user card to open Offline Sign In popup.
    await tester.tap(find.text('alex_manager'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.byType(Dialog), findsOneWidget);
    expect(find.text('Offline Sign In'), findsOneWidget);
    expect(find.text('alex@uitest.pos'), findsWidgets);
    expect(find.text('Unlock'), findsOneWidget);
    expect(find.text('Cancel'), findsOneWidget);

    // Wrong password shows styled inline error.
    await tester.enterText(find.byType(TextField), 'wrong');
    await tester.tap(find.widgetWithText(ElevatedButton, 'Unlock'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(
      find.text('Incorrect password for alex_manager.'),
      findsOneWidget,
    );

    // Visibility toggle flips obscureText.
    await tester.tap(find.byIcon(Icons.visibility_off_outlined));
    await tester.pump();
    expect(find.byIcon(Icons.visibility_outlined), findsOneWidget);

    // Correct password unlocks and routes directly to /main.
    await tester.enterText(find.byType(TextField), 'open123');
    await tester.tap(find.widgetWithText(ElevatedButton, 'Unlock'));
    await tester.pump();
    for (int i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(find.text('MAIN_OK'), findsOneWidget);
  });

  testWidgets('OfflineSalesHistoryScreen header card has All status dropdown, right-side actions, filtering, and Order Details dialog', (tester) async {
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(1280, 900);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await OrderSqlite.instance.saveOfflineOrder(
      {
        'client_order_uuid': 'ui-pending-1',
        'business_id': '500',
        'location_id': 10,
        'terminal_id': 11,
        'offline_order_number': 'OFF-UI-101',
        'order_type': 'DineIn',
        'order_status': 'Pending',
        'payment_method': 'Cash',
        'table_name': 'Table T4',
        'customer_name': 'Maya Rao',
        'subtotal': 250.0,
        'discount_amount': 25.0,
        'tax_amount': 11.25,
        'grand_total': 236.25,
        'items': [
          {
            'product_id': 1,
            'product_name': 'Paneer Wrap',
            'variation_name': 'Large',
            'price': 125.0,
            'quantity': 2,
            'total': 250.0,
            'note': 'Extra mint sauce',
          },
        ],
      },
      syncStatus: 'pending',
    );
    await OrderSqlite.instance.saveOfflineOrder(
      {
        'client_order_uuid': 'ui-synced-1',
        'business_id': '500',
        'location_id': 10,
        'terminal_id': 11,
        'offline_order_number': 'OFF-UI-102',
        'order_type': 'QuickSale',
        'order_status': 'Completed',
        'payment_method': 'Card',
        'subtotal': 100.0,
        'grand_total': 100.0,
        'items': [
          {
            'product_id': 2,
            'product_name': 'Cold Brew',
            'price': 100.0,
            'quantity': 1,
            'total': 100.0,
          },
        ],
      },
      syncStatus: 'synced',
    );

    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(body: OfflineSalesHistoryScreen()),
      ),
    );
    await tester.pumpAndSettle();

    // Right-side header action buttons.
    final titleRect = tester.getRect(find.text('Offline Sales History'));
    final refreshRect =
        tester.getRect(find.byKey(const Key('offline_history_refresh_btn')));
    final syncRect =
        tester.getRect(find.byKey(const Key('offline_history_sync_btn')));
    expect(refreshRect.left, greaterThan(titleRect.left));
    expect(syncRect.left, greaterThan(refreshRect.right));

    // Default status filter is All and both orders are visible.
    final statusDropdown = find.byKey(const Key('offline_status_filter_dropdown'));
    expect(
      find.descendant(of: statusDropdown, matching: find.text('All')),
      findsOneWidget,
    );
    expect(find.text('OFF-UI-101'), findsOneWidget);
    expect(find.text('OFF-UI-102'), findsOneWidget);

    // Open status dropdown popup and confirm inner statuses appear cleanly.
    await tester.tap(statusDropdown);
    await tester.pumpAndSettle();
    expect(find.text('FILTER BY STATUS'), findsOneWidget);
    expect(find.text('Out of Stock – Please Update Order'), findsOneWidget);
    expect(find.text('Omitted – Table Occupied'), findsOneWidget);
    expect(find.text('Omitted – Modified Online'), findsOneWidget);
    expect(find.text('Omitted – Closed Online'), findsOneWidget);
    expect(find.text('Failed'), findsOneWidget);

    // Filter to Pending -> hides Synced order.
    await tester.tap(find.text('Pending').last);
    await tester.pumpAndSettle();
    expect(find.text('OFF-UI-101'), findsOneWidget);
    expect(find.text('OFF-UI-102'), findsNothing);

    // Click order row -> opens redesigned Offline Order Details popup.
    await tester.tap(find.text('OFF-UI-101'));
    await tester.pumpAndSettle();
    final dialog = find.byType(Dialog);
    expect(dialog, findsOneWidget);
    expect(find.descendant(of: dialog, matching: find.text('ORDER TYPE')), findsOneWidget);
    expect(find.descendant(of: dialog, matching: find.text('PAYMENT')), findsOneWidget);
    expect(find.descendant(of: dialog, matching: find.text('TABLE')), findsOneWidget);
    expect(find.descendant(of: dialog, matching: find.text('Table T4')), findsOneWidget);
    expect(find.descendant(of: dialog, matching: find.text('Maya Rao')), findsOneWidget);
    expect(find.descendant(of: dialog, matching: find.text('Order Items')), findsOneWidget);
    expect(find.descendant(of: dialog, matching: find.text('Paneer Wrap')), findsOneWidget);
    expect(find.descendant(of: dialog, matching: find.textContaining('Extra mint sauce')), findsOneWidget);
    expect(find.descendant(of: dialog, matching: find.text('Total Amount')), findsOneWidget);
    expect(find.descendant(of: dialog, matching: find.textContaining('236.25')), findsWidgets);

    // Close dialog and verify responsive narrow width has no overflows.
    await tester.tap(find.widgetWithText(OutlinedButton, 'Close'));
    await tester.pumpAndSettle();
    tester.view.physicalSize = const Size(700, 900);
    await tester.pumpAndSettle();
    expect(find.text('OFF-UI-101'), findsOneWidget);
  });
}
