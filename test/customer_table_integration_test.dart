import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:flutter_frontend/constants/app_constants.dart';
import 'package:flutter_frontend/models/dashboard_model.dart';
import 'package:flutter_frontend/models/receipt_model.dart';
import 'package:flutter_frontend/services/customer_service.dart';
import 'package:flutter_frontend/services/order_service.dart';
import 'package:flutter_frontend/services/settings_service.dart';
import 'package:flutter_frontend/widgets/add_customer_dialog.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SettingsService.setMockSqliteDb(null);
    SharedPreferences.setMockInitialValues({
      AppConstants.prefToken: 'test-token',
      AppConstants.prefUser: jsonEncode({
        'id': 1,
        'business_id': '100',
        'username': 'Admin',
        'email': 'admin@test.com',
        'role': 'Admin',
      }),
    });
  });

  group('CustomerDialogResult Tests', () {
    test('CustomerDialogResult holds customer_id, name, phone, credits, and points', () {
      const result = CustomerDialogResult(
        id: 101,
        name: 'Jane Doe',
        phone: '9876543210',
        credits: 250.0,
        points: 40,
      );

      expect(result.id, 101);
      expect(result.name, 'Jane Doe');
      expect(result.phone, '9876543210');
      expect(result.credits, 250.0);
      expect(result.points, 40);
      expect(result.isRemoved, isFalse);
    });

    test('CustomerDialogResult defaults credits to null and 0 for new customer', () {
      const result = CustomerDialogResult(
        id: 102,
        name: 'New Customer',
        phone: '9876543211',
        credits: 0.0,
      );
      expect(result.credits, 0.0);
    });

    test('CustomerDialogResult with isRemoved: true indicates customer removal', () {
      const result = CustomerDialogResult(isRemoved: true);
      expect(result.id, isNull);
      expect(result.name, isNull);
      expect(result.phone, isNull);
      expect(result.credits, isNull);
      expect(result.isRemoved, isTrue);
    });
  });

  group('OrderService customer_id integration', () {
    test('placeOrder includes customer_id in request payload when provided', () async {
      Map<String, dynamic>? capturedBody;

      final mockClient = MockClient((request) async {
        if (request.url.path.endsWith('/api/orders')) {
          capturedBody = jsonDecode(request.body) as Map<String, dynamic>;
          return http.Response(
            jsonEncode({
              'success': true,
              'order_id': 501,
              'order_number': 'ORD-501',
              'customer_id': 101,
              'customer_name': 'Jane Doe',
              'customer_phone': '9876543210',
            }),
            201,
            headers: {'content-type': 'application/json'},
          );
        }
        return http.Response('{"success": false}', 404);
      });

      OrderService.instance.client = mockClient;

      final res = await OrderService.instance.placeOrder(
        items: [
          {'product_id': 1, 'quantity': 1, 'price': 100.0, 'total': 100.0}
        ],
        subtotal: 100.0,
        discountType: 'none',
        discountValue: 0.0,
        discountAmount: 0.0,
        taxPercentage: 5.0,
        taxAmount: 5.0,
        grandTotal: 105.0,
        customerId: 101,
        customerName: 'Jane Doe',
        customerPhone: '9876543210',
      );

      expect(res['success'], isTrue);
      expect(capturedBody, isNotNull);
      expect(capturedBody!['customer_id'], 101);
      expect(capturedBody!['customer_name'], 'Jane Doe');
      expect(capturedBody!['customer_phone'], '9876543210');
    });

    test('updateOrderStatus includes customer_id in request payload when provided', () async {
      Map<String, dynamic>? capturedBody;

      final mockClient = MockClient((request) async {
        if (request.url.path.contains('/api/orders/501/status')) {
          capturedBody = jsonDecode(request.body) as Map<String, dynamic>;
          return http.Response(
            jsonEncode({
              'success': true,
              'order_id': 501,
              'customer_id': 101,
            }),
            200,
            headers: {'content-type': 'application/json'},
          );
        }
        return http.Response('{"success": false}', 404);
      });

      OrderService.instance.client = mockClient;

      final res = await OrderService.instance.updateOrderStatus(
        501,
        'Completed',
        customerId: 101,
        customerName: 'Jane Doe',
        customerPhone: '9876543210',
      );

      expect(res['success'], isTrue);
      expect(capturedBody, isNotNull);
      expect(capturedBody!['customer_id'], 101);
      expect(capturedBody!['customer_name'], 'Jane Doe');
      expect(capturedBody!['customer_phone'], '9876543210');
    });
  });

  group('Order & Receipt parsing with centralized customer table', () {
    test('ReceiptOrder parses customerName and customerPhone from backend response', () {
      final orderJson = {
        'id': 501,
        'order_number': 'ORD-501',
        'customer_id': 101,
        'customer_name': 'Jane Doe',
        'customer_phone': '9876543210',
        'order_type': 'QuickSale',
        'subtotal': 100.0,
        'grand_total': 105.0,
        'tax_amount': 5.0,
        'payment_method': 'Cash',
        'created_at': DateTime.now().toIso8601String(),
        'items': [],
      };

      final receiptOrder = ReceiptOrder.fromOrderMap(orderJson);
      expect(receiptOrder.customerName, 'Jane Doe');
      expect(receiptOrder.customerPhone, '9876543210');
    });

    test('RecentOrder parses customerName from centralized customer join', () {
      final dashboardJson = {
        'id': 501,
        'order_number': 'ORD-501',
        'customer_id': 101,
        'customer_name': 'Jane Doe',
        'table_name': null,
        'order_type': 'QuickSale',
        'grand_total': 105.0,
        'payment_method': 'Cash',
        'payment_status': 'Paid',
        'order_status': 'Completed',
        'created_at': DateTime.now().toIso8601String(),
      };

      final dashboardOrder = RecentOrder.fromJson(dashboardJson);
      expect(dashboardOrder.customerName, 'Jane Doe');
    });
  });

  group('Customer Credits Service Integration', () {
    test('topupCredits sends correct payload to /api/customer/credits/topup', () async {
      Map<String, dynamic>? capturedBody;

      final mockClient = MockClient((request) async {
        if (request.url.path.endsWith('/api/customer/credits/topup')) {
          capturedBody = jsonDecode(request.body) as Map<String, dynamic>;
          return http.Response(
            jsonEncode({
              'success': true,
              'message': 'Credit top-up successful.',
              'transaction': {
                'id': 1,
                'customer_id': 101,
                'amount': 500.0,
                'payment_method': 'Cash',
                'created_at': DateTime.now().toIso8601String(),
              },
              'customer': {
                'id': 101,
                'name': 'Jane Doe',
                'phone': '9876543210',
                'credits': 500.0,
              },
            }),
            201,
            headers: {'content-type': 'application/json'},
          );
        }
        return http.Response('{"success": false}', 404);
      });

      CustomerService.instance.client = mockClient;

      final res = await CustomerService.instance.topupCredits(
        customerId: 101,
        amount: 500.0,
        paymentMethod: 'Cash',
      );

      expect(res['success'], isTrue);
      expect(capturedBody, isNotNull);
      expect(capturedBody!['customer_id'], 101);
      expect(capturedBody!['amount'], 500.0);
      expect(capturedBody!['payment_method'], 'Cash');
      expect(capturedBody!.containsKey('payment_reference'), isFalse);
      expect(res['customer']['credits'], 500.0);
    });

    test('getCreditTransactions retrieves credit top-up history', () async {
      final mockClient = MockClient((request) async {
        if (request.url.path.contains('/api/customer/credits/transactions/101')) {
          return http.Response(
            jsonEncode({
              'success': true,
              'customer': {
                'id': 101,
                'name': 'Jane Doe',
                'credits': 500.0,
              },
              'transactions': [
                {
                  'id': 1,
                  'customer_id': 101,
                  'amount': 500.0,
                  'payment_method': 'Cash',
                  'created_at': DateTime.now().toIso8601String(),
                }
              ],
            }),
            200,
            headers: {'content-type': 'application/json'},
          );
        }
        return http.Response('{"success": false}', 404);
      });

      CustomerService.instance.client = mockClient;

      final res = await CustomerService.instance.getCreditTransactions(101);
      expect(res['success'], isTrue);
      expect(res['customer']['credits'], 500.0);
      expect(res['transactions'], isList);
      expect((res['transactions'] as List).length, 1);
    });
  });
}
