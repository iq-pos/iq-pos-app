import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:flutter_frontend/screens/kitchen_in_screen.dart';
import 'package:flutter_frontend/services/cash_float_service.dart';
import 'package:flutter_frontend/services/floor_table_service.dart';
import 'package:flutter_frontend/services/order_service.dart';
import 'package:flutter_frontend/services/settings_service.dart';

late List<Map<String, dynamic>> _kitchenStatusWrites;
late List<String> _kitchenPaymentQueries;
late bool _completed601;

Map<String, dynamic> _dineInOrder({
  required int id,
  required String number,
}) {
  return {
    'id': id,
    'order_number': number,
    'order_type': 'DineIn',
    'order_status': 'KitchenIn',
    'floor_name': 'First Floor',
    'table_name': 'T-05',
    'table_id': 12,
    'grand_total': 450.0,
    'created_at': DateTime.now().subtract(const Duration(minutes: 12)).toUtc().toIso8601String(),
    'items': [
      {
        'product_id': 101,
        'product_name': 'Special Pizza\n> Extra Cheese\n> Olives',
        'quantity': 2,
        'price': 150.0,
      },
      {
        'product_id': 102,
        'product_name': 'Iced Tea\n• Less Sugar',
        'quantity': 3,
        'price': 50.0,
      },
    ],
  };
}

http.Response _json(Map<String, dynamic> body) => http.Response(
      jsonEncode(body),
      200,
      headers: {'content-type': 'application/json; charset=utf-8'},
    );

http.Client _client() {
  return MockClient((request) async {
    final path = request.url.path;

    if (path.startsWith('/api/orders') && request.method == 'GET') {
      return _json({
        'success': true,
        'orders': _completed601
            ? const []
            : [
                _dineInOrder(id: 601, number: 'ORD-600001'),
              ],
      });
    }

    if (path.startsWith('/api/orders') && request.method == 'PUT') {
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      _kitchenStatusWrites.add(body);
      _completed601 = true;
      return http.Response('{"success":true,"message":"ok"}', 200);
    }

    if (path.startsWith('/api/tables/') && request.method == 'PUT') {
      return http.Response('{"success":true}', 200);
    }

    if (path == '/api/payment-methods' && request.method == 'GET') {
      _kitchenPaymentQueries.add(request.url.query);
      return _json({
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
            'id': 3,
            'name': 'Credit / Debit Card',
            'code': 'card',
            'available_in': 'POS',
            'is_enabled': 1,
            'is_permanent': 0,
          },
        ],
      });
    }

    return http.Response('{"success":false}', 404);
  });
}

Future<void> _pump(WidgetTester tester) async {
  tester.view.devicePixelRatio = 1.0;
  tester.view.physicalSize = const Size(1500, 950);
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);

  await tester.pumpWidget(
    const MaterialApp(home: Scaffold(body: KitchenInScreen())),
  );
  await tester.pumpAndSettle();
}

void main() {
  setUp(() {
    _kitchenStatusWrites = [];
    _kitchenPaymentQueries = [];
    _completed601 = false;
    SharedPreferences.setMockInitialValues({});
    CashFloatService.instance.isOpen.value = true;
    final mockClient = _client();
    OrderService.instance.client = mockClient;
    SettingsService.instance.client = mockClient;
    FloorTableService.instance.client = mockClient;
  });

  tearDown(() {
    CashFloatService.instance.isOpen.value = false;
    OrderService.instance.client = http.Client();
    SettingsService.instance.client = http.Client();
    FloorTableService.instance.client = http.Client();
  });

  group('Kitchen In Orders', () {
    testWidgets('shows main order details initially with items collapsed', (tester) async {
      await _pump(tester);

      // Main order information is visible
      expect(find.text('ORD-600001'), findsOneWidget);
      expect(find.text('Kitchen In Orders'), findsOneWidget); // top bar title
      expect(find.text('Kitchen In'), findsOneWidget); // card status badge
      expect(find.text('T-05'), findsNWidgets(2)); // header badge + floor/table chip
      expect(find.text('First Floor'), findsOneWidget);
      expect(find.text('12 min ago'), findsOneWidget);
      expect(find.text('₹450.00'), findsOneWidget);
      expect(find.widgetWithText(ElevatedButton, 'Complete Order'), findsOneWidget);

      // Items are hidden initially
      expect(find.text('Special Pizza'), findsNothing);
      expect(find.text('Iced Tea'), findsNothing);
    });

    testWidgets('expands and collapses item details smoothly when dropdown icon is clicked', (tester) async {
      await _pump(tester);

      // Tap dropdown arrow to expand
      await tester.tap(find.byIcon(Icons.keyboard_arrow_down_rounded));
      await tester.pumpAndSettle();

      // Items, modifiers and prices are now visible
      expect(find.text('Special Pizza'), findsOneWidget);
      expect(find.text('> Extra Cheese'), findsOneWidget);
      expect(find.text('> Olives'), findsOneWidget);
      expect(find.text('Iced Tea'), findsOneWidget);
      expect(find.text('• Less Sugar'), findsOneWidget);
      expect(find.text('₹300.00'), findsOneWidget); // 150 x 2
      expect(find.text('₹150.00'), findsOneWidget); // 50 x 3

      // Tap dropdown arrow again to collapse
      await tester.tap(find.byIcon(Icons.keyboard_arrow_down_rounded));
      await tester.pumpAndSettle();

      // Items are hidden again
      expect(find.text('Special Pizza'), findsNothing);
      expect(find.text('Iced Tea'), findsNothing);
    });

    testWidgets('Complete Order shows POS payment popup and sends selected method', (tester) async {
      await _pump(tester);

      await tester.tap(find.widgetWithText(ElevatedButton, 'Complete Order'));
      await tester.pumpAndSettle();

      expect(find.text('Select Payment Type'), findsOneWidget);
      expect(_kitchenPaymentQueries, ['enabled_only=true&channel=pos']);
      expect(find.text('Cash'), findsOneWidget);
      expect(find.text('Credit / Debit Card'), findsOneWidget);
      expect(_kitchenStatusWrites, isEmpty);

      await tester.tap(find.text('Credit / Debit Card'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Confirm & Complete'));
      await tester.pumpAndSettle();

      expect(_kitchenStatusWrites, [
        {
          'order_status': OrderService.statusCompleted,
          'payment_method': 'Credit / Debit Card',
        },
      ]);
      expect(find.text('ORD-600001'), findsNothing);
    });

    testWidgets('Cancelling payment popup leaves Dine-In order in Kitchen In', (tester) async {
      await _pump(tester);

      await tester.tap(find.widgetWithText(ElevatedButton, 'Complete Order'));
      await tester.pumpAndSettle();

      expect(find.text('Select Payment Type'), findsOneWidget);
      await tester.tap(find.widgetWithText(TextButton, 'Cancel'));
      await tester.pumpAndSettle();

      expect(_kitchenStatusWrites, isEmpty);
      expect(find.text('ORD-600001'), findsOneWidget);
    });
  });
}
