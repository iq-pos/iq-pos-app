import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:flutter_frontend/models/receipt_model.dart';
import 'package:flutter_frontend/printing/esc_pos.dart';
import 'package:flutter_frontend/services/order_service.dart';
import 'package:flutter_frontend/services/settings_service.dart';
import 'package:flutter_frontend/utils/api_error_helper.dart';
import 'package:flutter_frontend/widgets/payment_method_dialog.dart';

http.Response _utf8Json(Map<String, dynamic> body, {int statusCode = 200}) =>
    http.Response(
      jsonEncode(body),
      statusCode,
      headers: {'content-type': 'application/json; charset=utf-8'},
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  tearDown(() {
    SettingsService.instance.client = http.Client();
    OrderService.instance.client = http.Client();
  });

  group('SettingsService POS Payment Methods', () {
    test('requests enabled_only=true&channel=pos from Admin Panel API', () async {
      Uri? capturedUri;
      SettingsService.instance.client = MockClient((request) async {
        capturedUri = request.url;
        return _utf8Json({
          'success': true,
          'payment_methods': [
            {
              'id': 1,
              'name': 'Cash',
              'code': 'cash',
              'available_in': 'Both',
              'is_enabled': 1,
              'is_permanent': 1,
            },
            {
              'id': 5,
              'name': 'Razorpay UPI',
              'code': 'razorpay_upi',
              'available_in': 'POS',
              'is_enabled': 1,
              'is_permanent': 0,
            },
          ],
        });
      });

      final res = await SettingsService.instance.fetchPaymentMethodsWithStatus(
        enabledOnly: true,
        channel: 'pos',
      );

      expect(capturedUri?.path, '/api/payment-methods');
      expect(capturedUri?.queryParameters['enabled_only'], 'true');
      expect(capturedUri?.queryParameters['channel'], 'pos');
      expect(res['success'], isTrue);
      final methods = res['payment_methods'] as List<Map<String, dynamic>>;
      expect(methods.length, 2);
      expect(methods.map((m) => m['name']).toList(), ['Cash', 'Razorpay UPI']);
    });

    test('never falls back to hardcoded payment methods on HTTP error', () async {
      SettingsService.instance.client = MockClient(
        (_) async => _utf8Json({'success': false, 'message': 'DB down'}, statusCode: 500),
      );

      final res = await SettingsService.instance.fetchPaymentMethodsWithStatus(
        enabledOnly: true,
        channel: 'pos',
      );

      expect(res['success'], isFalse);
      expect(res['offline'], isFalse);
      expect(res['payment_methods'], isEmpty);
      expect(res['message'], ApiErrorHelper.somethingWentWrongMessage);
    });
  });

  group('OrderService.updateOrderStatus', () {
    test('includes payment_method when supplied and omits when null', () async {
      final recordedPayloads = <Map<String, dynamic>>[];
      OrderService.instance.client = MockClient((request) async {
        recordedPayloads.add(jsonDecode(request.body) as Map<String, dynamic>);
        return _utf8Json({'success': true});
      });

      await OrderService.instance.updateOrderStatus(10, OrderService.statusKitchenIn);
      await OrderService.instance.updateOrderStatus(
        10,
        OrderService.statusCompleted,
        paymentMethod: 'Corporate Wallet',
      );

      expect(recordedPayloads[0].containsKey('payment_method'), isFalse);
      expect(recordedPayloads[0]['order_status'], OrderService.statusKitchenIn);
      expect(recordedPayloads[1]['order_status'], OrderService.statusCompleted);
      expect(recordedPayloads[1]['payment_method'], 'Corporate Wallet');
    });
  });

  group('PaymentMethodSelectionDialog', () {
    Future<String?> openDialog(WidgetTester tester) async {
      String? result = '__UNSET__';
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => ElevatedButton(
                onPressed: () async {
                  result = (await showPaymentMethodSelectionDialog(
                    context,
                    orderNumber: 'ORD-707',
                    subtitle: 'Quick Sale',
                    grandTotal: 250.0,
                  ))?.paymentMethod;
                },
                child: const Text('Open Popup'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open Popup'));
      await tester.pumpAndSettle();
      return result;
    }

    testWidgets('shows POS methods, requires selection, and returns selected name',
        (tester) async {
      SettingsService.instance.client = MockClient((request) async {
        return _utf8Json({
          'success': true,
          'payment_methods': [
            {'id': 1, 'name': 'Cash', 'code': 'cash', 'available_in': 'Both'},
            {'id': 2, 'name': 'Sodexo Meal', 'code': 'sodexo', 'available_in': 'POS'},
          ],
        });
      });

      String? captured = '__UNSET__';
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => ElevatedButton(
                onPressed: () async {
                  captured = (await showPaymentMethodSelectionDialog(
                    context,
                    orderNumber: 'ORD-707',
                    subtitle: 'Quick Sale',
                    grandTotal: 250.0,
                  ))?.paymentMethod;
                },
                child: const Text('Open Popup'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open Popup'));
      await tester.pumpAndSettle();

      expect(find.text('Select Payment Type'), findsOneWidget);
      expect(find.text('Cash'), findsOneWidget);
      expect(find.text('Sodexo Meal'), findsOneWidget);

      // Confirm button must remain disabled until user taps a method.
      await tester.tap(find.text('Confirm & Complete'));
      await tester.pumpAndSettle();
      expect(find.text('Select Payment Type'), findsOneWidget);
      expect(captured, '__UNSET__');

      // Select method and confirm.
      await tester.tap(find.text('Sodexo Meal'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Confirm & Complete'));
      await tester.pumpAndSettle();

      expect(find.text('Select Payment Type'), findsNothing);
      expect(captured, 'Sodexo Meal');
    });

    testWidgets('shows Admin configuration warning when 0 POS payment methods exist',
        (tester) async {
      SettingsService.instance.client = MockClient(
        (_) async => _utf8Json({'success': true, 'payment_methods': []}),
      );

      await openDialog(tester);

      expect(find.text('No POS Payment Types Configured'), findsOneWidget);
      expect(find.text('Cash'), findsNothing);
      expect(find.text('Card'), findsNothing);
    });

    testWidgets('shows retry error UI without hardcoded fallback on network error',
        (tester) async {
      var calls = 0;
      SettingsService.instance.client = MockClient((_) async {
        calls++;
        if (calls == 1) {
          return _utf8Json({'success': false, 'message': 'Offline'}, statusCode: 503);
        }
        return _utf8Json({
          'success': true,
          'payment_methods': [
            {'id': 1, 'name': 'Cash', 'code': 'cash', 'available_in': 'Both'},
          ],
        });
      });

      await openDialog(tester);

      expect(find.text('Could Not Load Payment Types'), findsOneWidget);
      expect(find.text('Retry'), findsOneWidget);
      expect(find.text('Cash'), findsNothing);

      await tester.tap(find.text('Retry'));
      await tester.pumpAndSettle();

      expect(find.text('Cash'), findsOneWidget);
    });

    testWidgets(
        'reads synced payment types from SharedPreferences with ZERO /api/payment-methods API calls across repeated order completions',
        (tester) async {
      await SettingsService.instance.saveSyncedPaymentMethods([
        {'id': 1, 'name': 'Cash', 'code': 'cash', 'available_in': 'Both', 'is_enabled': 1, 'display_order': 1},
        {'id': 2, 'name': 'UPI / QR Pay', 'code': 'upi', 'available_in': 'POS', 'is_enabled': 1, 'display_order': 2},
        {'id': 3, 'name': 'Web Wallet', 'code': 'web_wallet', 'available_in': 'Smart Ordering', 'is_enabled': 1, 'display_order': 3},
        {'id': 4, 'name': 'Legacy Card', 'code': 'card', 'available_in': 'POS', 'is_enabled': 0, 'display_order': 4},
      ]);

      var apiCalls = 0;
      SettingsService.instance.client = MockClient((request) async {
        apiCalls++;
        return _utf8Json({'success': false, 'message': 'Should not be called'}, statusCode: 500);
      });

      String? captured = '__UNSET__';
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => ElevatedButton(
                onPressed: () async {
                  captured = (await showPaymentMethodSelectionDialog(
                    context,
                    orderNumber: 'ORD-707',
                    subtitle: 'Quick Sale',
                    grandTotal: 250.0,
                  ))?.paymentMethod;
                },
                child: const Text('Open Popup'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open Popup'));
      await tester.pumpAndSettle();

      expect(captured, '__UNSET__');
      expect(find.text('Select Payment Type'), findsOneWidget);
      expect(find.text('Cash'), findsOneWidget);
      expect(find.text('UPI / QR Pay'), findsOneWidget);
      expect(find.text('Web Wallet'), findsNothing);
      expect(find.text('Legacy Card'), findsNothing);
      expect(apiCalls, 0);

      await tester.tap(find.text('UPI / QR Pay'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Confirm & Complete'));
      await tester.pumpAndSettle();
      expect(captured, 'UPI / QR Pay');

      // Re-open PaymentMethodSelectionDialog for a second Complete Order click -> still 0 API calls.
      await tester.tap(find.text('Open Popup'));
      await tester.pumpAndSettle();
      expect(find.text('Cash'), findsOneWidget);
      expect(find.text('UPI / QR Pay'), findsOneWidget);
      expect(apiCalls, 0);
    });

    testWidgets(
        'caches first fetched payment methods into SharedPreferences so subsequent Complete Order opens avoid repeated API calls',
        (tester) async {
      var apiCalls = 0;
      SettingsService.instance.client = MockClient((request) async {
        apiCalls++;
        return _utf8Json({
          'success': true,
          'payment_methods': [
            {'id': 1, 'name': 'Cash', 'code': 'cash', 'available_in': 'Both', 'is_enabled': 1},
            {'id': 2, 'name': 'Card', 'code': 'card', 'available_in': 'POS', 'is_enabled': 1},
          ],
        });
      });

      await openDialog(tester);
      expect(apiCalls, 1);
      expect(find.text('Cash'), findsOneWidget);
      expect(find.text('Card'), findsOneWidget);

      await tester.tap(find.text('Card'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Confirm & Complete'));
      await tester.pumpAndSettle();

      // Open again -> reads locally cached SharedPreferences with 0 additional API calls
      await tester.tap(find.text('Open Popup'));
      await tester.pumpAndSettle();
      expect(find.text('Cash'), findsOneWidget);
      expect(find.text('Card'), findsOneWidget);
      expect(apiCalls, 1);
    });
  });

  group('ReceiptOrder & ESC/POS paymentMethod', () {
    test('ReceiptOrder.fromOrderMap captures payment_method and prints Payment line',
        () async {
      final order = ReceiptOrder.fromOrderMap({
        'order_number': 'ORD-900',
        'order_status': 'Completed',
        'subtotal': 100,
        'discount_amount': 0,
        'tax_amount': 5,
        'tax_percentage': 5,
        'grand_total': 105,
        'payment_method': 'UPI / QR Pay',
      });
      expect(order.paymentMethod, 'UPI / QR Pay');

      final bytesWithPayment = await buildReceiptBuffer(
        ReceiptData(
          businessName: 'Test Kitchen',
          paperSize: PaperSize.mm80,
          order: order,
          items: const [
            ReceiptItem(cartItemId: 1, quantity: 1, name: 'Dosa', lineTotal: 100),
          ],
        ),
      );
      final asciiWithPayment = String.fromCharCodes(bytesWithPayment);
      expect(asciiWithPayment, contains('Payment'));
      expect(asciiWithPayment, contains('UPI / QR Pay'));

      final bytesWithoutPayment = await buildReceiptBuffer(
        ReceiptData(
          businessName: 'Test Kitchen',
          paperSize: PaperSize.mm80,
          order: ReceiptOrder(
            orderNumber: 'ORD-900',
            subtotal: 100,
            total: 105,
          ),
          items: const [
            ReceiptItem(cartItemId: 1, quantity: 1, name: 'Dosa', lineTotal: 100),
          ],
        ),
      );
      final asciiWithoutPayment = String.fromCharCodes(bytesWithoutPayment);
      expect(asciiWithoutPayment.contains('UPI / QR Pay'), isFalse);
      expect(asciiWithoutPayment.contains('Payment'), isFalse);
    });
  });
}

