import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:flutter_frontend/constants/app_constants.dart';
import 'package:flutter_frontend/models/terminal_model.dart';
import 'package:flutter_frontend/models/user_model.dart';
import 'package:flutter_frontend/screens/sales_history_screen.dart';
import 'package:flutter_frontend/services/cash_float_service.dart';
import 'package:flutter_frontend/services/order_service.dart';
import 'package:flutter_frontend/services/settings_service.dart';
import 'package:flutter_frontend/services/terminal_service.dart';

const _testUser = UserModel(
  id: 1,
  businessId: '100',
  companyName: 'Test Kitchen',
  username: 'Cashier',
  email: 'cashier@test.com',
  phone: '9999999999',
  industry: 'Restaurant',
  role: 'Admin',
);

const _testTerminal = TerminalModel(
  id: 1,
  businessId: '100',
  terminalName: 'POS-1',
  terminalCode: 'POS-1',
  terminalType: 'Primary',
  status: 'Active',
  printReceipt: false,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  tearDown(() async {
    OrderService.instance.client = http.Client();
    SettingsService.instance.client = http.Client();
    TerminalService.instance.client = http.Client();
    CashFloatService.instance.client = http.Client();
    await TerminalService.instance.clearTerminal();
  });

  testWidgets(
    'SalesHistoryScreen Orders List shows NET AMOUNT header and only Net Amount after refund',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 820);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final client = MockClient((request) async {
        final path = request.url.path;
        if (path.endsWith('/api/orders/stats')) {
          return http.Response(
            jsonEncode({
              'success': true,
              'stats': {
                'all': 3,
                'completed': 3,
                'pending': 0,
                'cancelled': 0,
              },
            }),
            200,
          );
        }
        if (path == '/api/orders') {
          return http.Response(
            jsonEncode({
              'success': true,
              'orders': [
                {
                  'id': 101,
                  'business_id': '100',
                  'order_number': 'ORD-NET-01',
                  'order_type': 'QuickSale',
                  'order_status': 'Completed',
                  'refund_status': 'No Refund',
                  'grand_total': 350.0,
                  'total_refunded_amount': 0.0,
                  'created_at': '2026-12-07T09:00:00Z',
                  'items': [],
                },
                {
                  'id': 102,
                  'business_id': '100',
                  'order_number': 'ORD-NET-02',
                  'order_type': 'DineIn',
                  'table_name': 'T2',
                  'order_status': 'Completed',
                  'refund_status': 'Partially Refunded',
                  'grand_total': 162.0,
                  'total_refunded_amount': 54.0,
                  'created_at': '2026-12-07T09:05:00Z',
                  'items': [],
                },
                {
                  'id': 103,
                  'business_id': '100',
                  'order_number': 'ORD-NET-03',
                  'order_type': 'QuickSale',
                  'order_status': 'Completed',
                  'refund_status': 'Fully Refunded',
                  'grand_total': 200.0,
                  'total_refunded_amount': 200.0,
                  'created_at': '2026-12-07T09:10:00Z',
                  'items': [],
                },
              ],
              'pagination': {'page': 1, 'totalPages': 1, 'total': 3, 'limit': 40},
            }),
            200,
          );
        }
        return http.Response(jsonEncode({'success': true}), 200);
      });

      SharedPreferences.setMockInitialValues({
        AppConstants.prefToken: 'test-token',
        AppConstants.prefUser: jsonEncode(_testUser.toJson()),
        AppConstants.prefTerminal: jsonEncode(_testTerminal.toJson()),
      });
      SettingsService.setMockSqliteDb(null);
      await TerminalService.instance.loadStoredTerminal();
      OrderService.instance.client = client;
      SettingsService.instance.client = client;
      TerminalService.instance.client = client;
      CashFloatService.instance.client = client;

      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(body: SalesHistoryScreen()),
        ),
      );
      await tester.pumpAndSettle();

      // Table column header uses NET AMOUNT
      expect(find.text('NET AMOUNT'), findsOneWidget);
      expect(find.text('TOTAL AMOUNT'), findsNothing);

      // Non-refunded order keeps its full amount (350.00)
      expect(find.text('₹350.00'), findsOneWidget);

      // Partially refunded order shows Net Amount (162 - 54 = 108.00) ONLY
      expect(find.text('₹108.00'), findsOneWidget);
      expect(find.text('₹162.00'), findsNothing);
      expect(find.text('Ref: -₹54.00'), findsNothing);
      expect(find.text('PARTIAL REFUND'), findsOneWidget);

      // Fully refunded order shows Net Amount (200 - 200 = 0.00) ONLY
      expect(find.text('₹0.00'), findsOneWidget);
      expect(find.text('₹200.00'), findsNothing);
      expect(find.text('Ref: -₹200.00'), findsNothing);
      expect(find.text('REFUNDED'), findsOneWidget);

      expect(tester.takeException(), isNull);
    },
  );
}
