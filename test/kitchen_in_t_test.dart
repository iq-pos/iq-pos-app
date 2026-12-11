import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:flutter_frontend/screens/kitchen_in_t_screen.dart';
import 'package:flutter_frontend/services/cash_float_service.dart';
import 'package:flutter_frontend/services/order_service.dart';
import 'package:flutter_frontend/services/settings_service.dart';

/// Query strings the screen asked for, so the terminal_type filter can be
/// asserted rather than assumed.
late List<String> _requestedQueries;

/// Query strings requested from `/api/payment-methods`.
late List<String> _paymentQueries;

/// Status writes the screen sent: (orderId, newStatus, paymentMethod).
late List<List<String?>> _statusWrites;

/// Current server-side status of order 501, so a refetch reflects a write.
late String _order501Status;

Map<String, dynamic> _subQuickSale({
  required int id,
  required String number,
  required String status,
}) {
  return {
    'id': id,
    'order_number': number,
    'order_type': 'QuickSale',
    'order_status': status,
    'terminal_type': 'Sub',
    'terminal_name': 'Waiter Handheld',
    'customer_name': 'Walk-in Ravi',
    'subtotal': 420.0,
    'discount_type': 'percentage',
    'discount_value': 10.0,
    'discount_amount': 42.0,
    'tax_percentage': 5.0,
    'tax_amount': 18.9,
    'grand_total': 396.9,
    'created_at': DateTime.now().toUtc().toIso8601String(),
    'items': [
      {
        'product_id': 7,
        'product_name': 'Combo A\n> Burger\n> Fries',
        'quantity': 3,
        'price': 100.0,
      },
      {
        'product_id': 9,
        'product_name': 'Latte\n• Extra shot (x2)',
        'quantity': 2,
        'price': 60.0,
      },
    ],
  };
}

/// JSON response carrying an explicit UTF-8 charset.
///
/// `http.Response(body, status)` decodes its body as latin-1 when the
/// content-type names no charset, and the modifier bullet ('•') cannot be
/// represented there — the decode throws and the screen sees a failed fetch.
/// The real backend sets `charset=utf-8` (Express `res.json()`), so this only
/// bites in tests, but it bites silently.
http.Response _json(Map<String, dynamic> body) => http.Response(
      jsonEncode(body),
      200,
      headers: {'content-type': 'application/json; charset=utf-8'},
    );

http.Client _client() {
  return MockClient((request) async {
    final path = request.url.path;

    if (path.startsWith('/api/orders') && request.method == 'PUT') {
      final id = path.split('/')[3];
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      final status = body['order_status'] as String;
      final paymentMethod = body['payment_method'] as String?;
      _statusWrites.add([id, status, paymentMethod]);
      if (id == '501') _order501Status = status;
      return http.Response('{"success":true,"message":"ok"}', 200);
    }

    if (path == '/api/payment-methods' && request.method == 'GET') {
      _paymentQueries.add(request.url.query);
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
            'id': 2,
            'name': 'UPI / QR Pay',
            'code': 'upi_qr',
            'available_in': 'POS',
            'is_enabled': 1,
            'is_permanent': 0,
          },
        ],
      });
    }

    if (path.startsWith('/api/orders')) {
      _requestedQueries.add(request.url.query);
      final wanted = request.url.queryParameters['status'] ?? '';

      final orders = <Map<String, dynamic>>[
        if (_order501Status == wanted)
          _subQuickSale(id: 501, number: 'ORD-500001', status: wanted),
      ];

      return _json({
        'success': true,
        'orders': orders,
        'pagination': {
          'total': orders.length,
          'page': 1,
          'limit': 40,
          'totalPages': 1,
        },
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
    const MaterialApp(home: Scaffold(body: KitchenInTScreen())),
  );
  await tester.pumpAndSettle();
}

void main() {
  setUp(() {
    _requestedQueries = [];
    _paymentQueries = [];
    _statusWrites = [];
    _order501Status = OrderService.statusPending;
    SharedPreferences.setMockInitialValues({});
    CashFloatService.instance.isOpen.value = true;
    final mockClient = _client();
    OrderService.instance.client = mockClient;
    SettingsService.instance.client = mockClient;
  });

  tearDown(() {
    CashFloatService.instance.isOpen.value = false;
    OrderService.instance.client = http.Client();
    SettingsService.instance.client = http.Client();
  });

  group('Kitchen In (T)', () {
    testWidgets('asks only for Quick Sale orders', (tester) async {
      await _pump(tester);

      // Both live columns are fetched, and every request is scoped to
      // QuickSale orders.
      expect(_requestedQueries.length, 2);
      for (final q in _requestedQueries) {
        expect(q, contains('order_type=QuickSale'));
      }
      expect(
        _requestedQueries.any((q) => q.contains('status=Pending')),
        isTrue,
      );
      expect(
        _requestedQueries.any((q) => q.contains('status=KitchenIn')),
        isTrue,
      );
    });

    testWidgets('a new order arrives violet with both buttons',
        (tester) async {
      await _pump(tester);

      expect(find.text('ORD-500001'), findsOneWidget);
      expect(find.text('New'), findsOneWidget);
      expect(find.widgetWithText(ElevatedButton, 'Kitchen In'), findsOneWidget);
      expect(
        find.widgetWithText(ElevatedButton, 'Complete Order'),
        findsOneWidget,
      );
    });

    testWidgets('order items are hidden by default and expand/collapse on dropdown tap',
        (tester) async {
      await _pump(tester);

      // Initially items are hidden
      expect(find.text('Combo A'), findsNothing);
      expect(find.text('Latte'), findsNothing);
      expect(find.text('₹396.90'), findsOneWidget); // grand total is visible in main order info

      // Tap the dropdown icon to expand
      await tester.tap(find.byIcon(Icons.keyboard_arrow_down_rounded));
      await tester.pumpAndSettle();

      // Now items, modifiers and sub-prices are visible
      expect(find.text('Combo A'), findsOneWidget);
      expect(find.text('Latte'), findsOneWidget);
      expect(find.text('> Burger'), findsOneWidget);
      expect(find.text('> Fries'), findsOneWidget);
      expect(find.text('• Extra shot (x2)'), findsOneWidget);
      expect(find.text('₹300.00'), findsOneWidget); // 100 x 3
      expect(find.text('₹120.00'), findsOneWidget); // 60 x 2

      // Tap again to collapse
      await tester.tap(find.byIcon(Icons.keyboard_arrow_down_rounded));
      await tester.pumpAndSettle();

      // Items are hidden again
      expect(find.text('Combo A'), findsNothing);
      expect(find.text('Latte'), findsNothing);
    });

    testWidgets('carries the customer and the handheld that rang it',
        (tester) async {
      await _pump(tester);

      expect(find.text('Quick Sale'), findsOneWidget);
      expect(find.text('Walk-in Ravi'), findsOneWidget);
      expect(find.text('Waiter Handheld'), findsOneWidget);
    });

    testWidgets('Kitchen In moves violet to orange and drops that button',
        (tester) async {
      await _pump(tester);

      await tester.tap(find.widgetWithText(ElevatedButton, 'Kitchen In'));
      await tester.pumpAndSettle();

      expect(_statusWrites, [
        ['501', OrderService.statusKitchenIn, null],
      ]);

      // The card stays on the board, now orange, and the move is no longer
      // offered — there is nothing left to move.
      expect(find.text('ORD-500001'), findsOneWidget);
      expect(find.text('New'), findsNothing);
      expect(find.text('Kitchen In'), findsOneWidget); // the status badge
      expect(find.widgetWithText(ElevatedButton, 'Kitchen In'), findsNothing);
      expect(
        find.widgetWithText(ElevatedButton, 'Complete Order'),
        findsOneWidget,
      );
    });

    testWidgets('Complete Order requires payment type selection and clears the board',
        (tester) async {
      await _pump(tester);

      await tester.tap(
        find.widgetWithText(ElevatedButton, 'Complete Order'),
      );
      await tester.pumpAndSettle();

      // Popup opens and queries POS-filtered enabled payment methods.
      expect(find.text('Select Payment Type'), findsOneWidget);
      expect(_paymentQueries, ['enabled_only=true&channel=pos']);
      expect(find.text('Cash'), findsOneWidget);
      expect(find.text('UPI / QR Pay'), findsOneWidget);

      // Nothing written until an explicit payment type is chosen and confirmed.
      expect(_statusWrites, isEmpty);
      await tester.tap(find.text('UPI / QR Pay'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Confirm & Complete'));
      await tester.pumpAndSettle();

      expect(_statusWrites, [
        ['501', OrderService.statusCompleted, 'UPI / QR Pay'],
      ]);
      expect(find.text('ORD-500001'), findsNothing);
      expect(find.text('No Quick Sale Tickets'), findsOneWidget);
    });

    testWidgets('cancelling payment popup keeps the ticket on the board',
        (tester) async {
      await _pump(tester);

      await tester.tap(
        find.widgetWithText(ElevatedButton, 'Complete Order'),
      );
      await tester.pumpAndSettle();

      expect(find.text('Select Payment Type'), findsOneWidget);
      await tester.tap(find.widgetWithText(TextButton, 'Cancel'));
      await tester.pumpAndSettle();

      expect(_statusWrites, isEmpty);
      expect(find.text('ORD-500001'), findsOneWidget);
    });

    testWidgets('Kitchen In -> Complete Order prompts payment type and records Cash',
        (tester) async {
      _order501Status = OrderService.statusKitchenIn;
      await _pump(tester);

      await tester.tap(
        find.widgetWithText(ElevatedButton, 'Complete Order'),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Cash'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Confirm & Complete'));
      await tester.pumpAndSettle();

      expect(_statusWrites, [
        ['501', OrderService.statusCompleted, 'Cash'],
      ]);
      expect(find.text('No Quick Sale Tickets'), findsOneWidget);
    });

    testWidgets('an order already in the kitchen starts orange',
        (tester) async {
      _order501Status = OrderService.statusKitchenIn;
      await _pump(tester);

      expect(find.text('ORD-500001'), findsOneWidget);
      expect(find.text('New'), findsNothing);
      expect(find.widgetWithText(ElevatedButton, 'Kitchen In'), findsNothing);
    });

    testWidgets('renders without overflow', (tester) async {
      await _pump(tester);
      expect(tester.takeException(), isNull);
    });
  });
}
