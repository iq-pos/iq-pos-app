import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:flutter_frontend/constants/pos_sections.dart';
import 'package:flutter_frontend/models/cash_shift_model.dart';
import 'package:flutter_frontend/screens/smart_ordering_screen.dart';
import 'package:flutter_frontend/services/auth_service.dart';
import 'package:flutter_frontend/services/cash_float_service.dart';
import 'package:flutter_frontend/services/order_service.dart';
import 'package:flutter_frontend/services/socket_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late List<Uri> recordedUris;

  http.Response jsonResp(Map<String, dynamic> body, {int status = 200}) {
    return http.Response(
      jsonEncode(body),
      status,
      headers: {'content-type': 'application/json; charset=utf-8'},
    );
  }

  setUp(() async {
    SharedPreferences.setMockInitialValues({
      'user_data': jsonEncode({
        'id': 1,
        'business_id': '100',
        'username': 'admin',
        'email': 'admin@example.com',
      }),
      'token': 'test-token',
    });
    recordedUris = [];
  });

  group('Sidebar Navigation & Section Definition', () {
    test('Smart Ordering is placed directly below Kitchen In T in sidebar sections', () {
      final kitchenInTIndex = kSidebarPrimarySections.indexOf(PosSection.kitchenInT);
      final smartOrderingIndex = kSidebarPrimarySections.indexOf(PosSection.smartOrdering);

      expect(kitchenInTIndex, isNonNegative, reason: 'Kitchen In T must be present in sidebar');
      expect(smartOrderingIndex, equals(kitchenInTIndex + 1),
          reason: 'Smart Ordering must be directly below Kitchen In T');
    });

    test('PosSection.smartOrdering has correct title and icon', () {
      expect(PosSection.smartOrdering.title, equals('Smart Ordering'));
      expect(PosSection.smartOrdering.icon, equals(Icons.smartphone_rounded));
    });
  });

  group('OrderService Smart Ordering API calls', () {
    test('getOngoingSmartOrders sends expected params (status=ongoing, order_source=Smart Ordering)', () async {
      final mockClient = MockClient((request) async {
        recordedUris.add(request.url);
        return jsonResp({
          'success': true,
          'orders': [
            {
              'id': 101,
              'order_number': 'SO-101',
              'order_source': 'Smart Ordering',
              'order_status': 'Pending',
              'grand_total': 25.50,
              'items': [],
            }
          ]
        });
      });

      OrderService.instance.client = mockClient;

      final res = await OrderService.instance.getOngoingSmartOrders(businessId: '100');
      expect(res['success'], isTrue);
      expect((res['orders'] as List).length, equals(1));

      expect(recordedUris.isNotEmpty, isTrue);
      final uri = recordedUris.first;
      expect(uri.path, contains('/api/orders'));
      expect(uri.queryParameters['status'], equals('ongoing'));
      expect(uri.queryParameters['order_source'], equals('Smart Ordering'));
      expect(uri.queryParameters['business_id'], equals('100'));
    });

    test('getCompletedSmartOrders sends expected params with business_id, start_time, and end_time', () async {
      final mockClient = MockClient((request) async {
        recordedUris.add(request.url);
        return jsonResp({
          'success': true,
          'orders': [
            {
              'id': 102,
              'order_number': 'SO-102',
              'order_source': 'Smart Ordering',
              'order_status': 'Completed',
              'grand_total': 45.00,
              'payment_method': 'Cash',
              'items': [],
            }
          ]
        });
      });

      OrderService.instance.client = mockClient;

      const startTime = '2026-11-21 09:00:00';
      const endTime = '2026-11-21 13:00:00';

      final res = await OrderService.instance.getCompletedSmartOrders(
        businessId: '100',
        startTime: startTime,
        endTime: endTime,
      );

      expect(res['success'], isTrue);
      expect((res['orders'] as List).length, equals(1));

      expect(recordedUris.isNotEmpty, isTrue);
      final uri = recordedUris.first;
      expect(uri.path, contains('/api/orders'));
      expect(uri.queryParameters['status']?.toLowerCase(), equals('completed'));
      expect(uri.queryParameters['order_source'], equals('Smart Ordering'));
      expect(uri.queryParameters['business_id'], equals('100'));
      expect(uri.queryParameters['start_time'], equals(startTime));
      expect(uri.queryParameters['end_time'], equals(endTime));
    });
  });

  group('SmartOrderingScreen Widget Tests', () {
    testWidgets('Renders toggle options Ongoing Orders and Completed Orders', (tester) async {
      final mockClient = MockClient((request) async {
        recordedUris.add(request.url);
        if (request.url.queryParameters['status']?.toLowerCase() == 'completed') {
          return jsonResp({
            'success': true,
            'orders': [
              {
                'id': 201,
                'order_number': 'SO-COMP-1',
                'order_source': 'Smart Ordering',
                'order_status': 'Completed',
                'grand_total': 30.00,
                'payment_method': 'Card',
                'created_at': DateTime.now().toUtc().toIso8601String(),
                'items': [
                  {
                    'product_id': 1,
                    'product_name': 'Smart Pizza',
                    'quantity': 1,
                    'price': 30.00,
                  }
                ],
              }
            ]
          });
        }
        return jsonResp({
          'success': true,
          'orders': [
            {
              'id': 101,
              'order_number': 'SO-ONG-1',
              'order_source': 'Smart Ordering',
              'order_status': 'Pending',
              'grand_total': 20.00,
              'table_name': 'Table 5',
              'created_at': DateTime.now().toUtc().toIso8601String(),
              'items': [
                {
                  'product_id': 2,
                  'product_name': 'Smart Burger',
                  'quantity': 2,
                  'price': 10.00,
                }
              ],
            }
          ]
        });
      });

      OrderService.instance.client = mockClient;

      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: SmartOrderingScreen(),
          ),
        ),
      );

      await tester.pumpAndSettle();

      // Check header title
      expect(find.byKey(const ValueKey('smart_ordering_header_title')), findsOneWidget);

      // Check toggle tabs
      expect(find.text('Ongoing Orders'), findsOneWidget);
      expect(find.text('Completed Orders'), findsOneWidget);

      // Check Ongoing Order card is displayed
      expect(find.text('SO-ONG-1'), findsOneWidget);
      expect(find.text('Table 5'), findsWidgets);
      expect(find.text('Complete Order'), findsOneWidget);

      // Expand ongoing order card to view items
      await tester.tap(find.byKey(const ValueKey('expand_btn_101')));
      await tester.pumpAndSettle();
      expect(find.text('Smart Burger'), findsOneWidget);

      // Tap on Completed Orders tab
      await tester.tap(find.text('Completed Orders'));
      await tester.pumpAndSettle();

      // Check Completed Order card is displayed
      expect(find.text('SO-COMP-1'), findsOneWidget);
      expect(find.text('Reprint Receipt'), findsOneWidget);

      // Expand completed order card to view items
      await tester.tap(find.byKey(const ValueKey('completed_expand_btn_201')));
      await tester.pumpAndSettle();
      expect(find.text('Smart Pizza'), findsOneWidget);

      // Verify Completed Orders API was invoked with business_id and time params
      final completedReq = recordedUris.firstWhere(
        (u) => u.queryParameters['status']?.toLowerCase() == 'completed',
      );
      expect(completedReq.queryParameters['business_id'], equals('100'));
      expect(completedReq.queryParameters['start_time'], isNotNull);
      expect(completedReq.queryParameters['end_time'], isNotNull);
    });

    testWidgets('Live order event triggers refresh on ongoing orders', (tester) async {
      int ongoingFetchCount = 0;
      final mockClient = MockClient((request) async {
        if (request.url.queryParameters['status'] == 'ongoing') {
          ongoingFetchCount++;
        }
        return jsonResp({
          'success': true,
          'orders': [
            {
              'id': 301,
              'order_number': 'SO-LIVE-1',
              'order_source': 'Smart Ordering',
              'order_status': 'Pending',
              'grand_total': 15.00,
              'created_at': DateTime.now().toUtc().toIso8601String(),
              'items': [],
            }
          ]
        });
      });

      OrderService.instance.client = mockClient;

      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: SmartOrderingScreen(),
          ),
        ),
      );

      await tester.pumpAndSettle();
      expect(ongoingFetchCount, equals(1));
      expect(find.text('SO-LIVE-1'), findsOneWidget);

      // Emit real-time order creation event
      SocketService.instance.emitOrderCreatedForTest(OrderEvent(
        orderId: 302,
        orderNumber: 'SO-LIVE-2',
        terminalId: 1,
        terminalName: 'Smart Ordering Terminal',
        terminalType: 'SmartOrdering',
        orderType: 'QuickSale',
        orderStatus: 'Pending',
        tableId: null,
        tableName: null,
        customerName: 'Smart Guest',
        username: 'smart_ordering',
        itemCount: 1,
        grandTotal: 15.00,
        receivedAt: DateTime.now(),
        orderSource: 'Smart Ordering',
      ));

      // Allow the 300ms Socket.IO refresh debounce timer to fire
      await tester.pump(const Duration(milliseconds: 350));
      await tester.pumpAndSettle();
      // Should have re-fetched ongoing orders
      expect(ongoingFetchCount, greaterThanOrEqualTo(2));
    });
  });
}
