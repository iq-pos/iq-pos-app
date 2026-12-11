import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:flutter_frontend/screens/kitchen_in_screen.dart';
import 'package:flutter_frontend/screens/kitchen_in_t_screen.dart';
import 'package:flutter_frontend/screens/kitchen_mode_screen.dart';
import 'package:flutter_frontend/services/order_service.dart';
import 'package:flutter_frontend/services/settings_service.dart';
import 'package:flutter_frontend/services/socket_service.dart';

late List<String> _requestedQueries;
late List<String> _ticketApiCalls;
late List<List<String>> _statusWrites;

Map<String, dynamic> _mockDineInOrder({
  required int id,
  required String number,
  String status = 'KitchenIn',
  String floor = '1st Floor',
  String table = 'Table 1',
}) {
  return {
    'id': id,
    'ticket_id': id,
    'order_id': id,
    'order_number': number,
    'order_type': 'DineIn',
    'order_status': status,
    'kitchen_ticket_status': status,
    'floor_id': 1,
    'floor_name': floor,
    'table_id': 10,
    'table_name': table,
    'subtotal': 300.0,
    'discount_type': 'percentage',
    'discount_value': 0.0,
    'discount_amount': 0.0,
    'tax_percentage': 5.0,
    'tax_amount': 15.0,
    'grand_total': 315.0,
    'created_at': DateTime.now().toUtc().subtract(const Duration(minutes: 5)).toIso8601String(),
    'items': [
      {
        'product_id': 1,
        'product_name': 'Butter Chicken\n• Extra butter',
        'quantity': 2,
        'price': 150.0,
      },
    ],
  };
}

Map<String, dynamic> _mockQuickSaleOrder({
  required int id,
  required String number,
  required String status,
  String customer = 'Walk-in John',
  String terminal = 'Main Counter',
}) {
  return {
    'id': id,
    'ticket_id': id,
    'order_id': id,
    'order_number': number,
    'order_type': 'QuickSale',
    'order_status': status,
    'kitchen_ticket_status': status,
    'terminal_type': 'Primary',
    'terminal_name': terminal,
    'customer_name': customer,
    'subtotal': 200.0,
    'discount_type': 'percentage',
    'discount_value': 0.0,
    'discount_amount': 0.0,
    'tax_percentage': 5.0,
    'tax_amount': 10.0,
    'grand_total': 210.0,
    'created_at': DateTime.now().toUtc().subtract(const Duration(minutes: 2)).toIso8601String(),
    'items': [
      {
        'product_id': 2,
        'product_name': 'Paneer Tikka\n> Mint Chutney',
        'quantity': 1,
        'price': 200.0,
      },
    ],
  };
}

http.Response _json(Map<String, dynamic> body) => http.Response(
      jsonEncode(body),
      200,
      headers: {'content-type': 'application/json; charset=utf-8'},
    );

http.Client _createMockClient({
  List<Map<String, dynamic>>? dineInOrders,
  List<Map<String, dynamic>>? qsPendingOrders,
  List<Map<String, dynamic>>? qsKitchenOrders,
}) {
  return MockClient((request) async {
    final path = request.url.path;

    if (path.startsWith('/api/orders/') && path.endsWith('/kitchen-print')) {
      return _json({'success': true, 'claimed': true});
    }

    if (path.startsWith('/api/kitchen-tickets/') && path.endsWith('/ready')) {
      final id = path.split('/')[3];
      _statusWrites.add([id, 'Ready']);
      return _json({'success': true, 'message': 'ready'});
    }

    if (path.startsWith('/api/kitchen-tickets/') && path.endsWith('/close')) {
      final id = path.split('/')[3];
      _statusWrites.add([id, 'Closed']);
      return _json({'success': true, 'message': 'closed'});
    }

    if ((path.startsWith('/api/kitchen-tickets/') || path.startsWith('/api/orders/')) && request.method == 'PUT') {
      final id = path.split('/')[3];
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      final status = (body['status'] ?? body['order_status']) as String;
      _statusWrites.add([id, status]);
      return _json({'success': true, 'message': 'ok'});
    }

    if (path.startsWith('/api/tables/') && request.method == 'PUT') {
      return _json({'success': true, 'message': 'table updated'});
    }

    if (path.startsWith('/api/kitchen-tickets') || path.startsWith('/api/orders')) {
      if (path.startsWith('/api/kitchen-tickets')) {
        _ticketApiCalls.add(request.url.toString());
      }
      _requestedQueries.add(request.url.query);
      final orderType = request.url.queryParameters['order_type'] ?? '';

      final resolvedDineIn = dineInOrders ?? [_mockDineInOrder(id: 101, number: 'DIN-001')];
      final resolvedQuickSale = (qsPendingOrders != null || qsKitchenOrders != null)
          ? [
              ...?qsPendingOrders,
              ...?qsKitchenOrders,
            ]
          : [
              _mockQuickSaleOrder(id: 201, number: 'QS-001', status: 'Pending'),
              _mockQuickSaleOrder(id: 202, number: 'QS-002', status: 'KitchenIn'),
            ];

      List<Map<String, dynamic>> orders = [];
      if (orderType == 'DineIn') {
        orders = resolvedDineIn;
      } else if (orderType == 'QuickSale') {
        orders = resolvedQuickSale;
      } else {
        orders = [...resolvedDineIn, ...resolvedQuickSale];
      }

      return _json({
        'success': true,
        'orders': orders,
        'tickets': orders,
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

Future<void> _pumpScreen(WidgetTester tester, Widget widget) async {
  tester.view.devicePixelRatio = 1.0;
  tester.view.physicalSize = const Size(1600, 1000);
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);

  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(body: widget),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    SocketService.instance.skipConnectionForTest = true;
    _requestedQueries = [];
    _ticketApiCalls = [];
    _statusWrites = [];
    final client = _createMockClient();
    OrderService.instance.client = client;
    SettingsService.instance.client = client;
  });

  tearDown(() {
    SocketService.instance.skipConnectionForTest = false;
  });

  group('Kitchen Mode Navigation Buttons', () {
    testWidgets('KitchenInScreen opens KitchenModeScreen defaulting to Both and allows manual switching', (tester) async {
      await _pumpScreen(tester, const KitchenInScreen());

      expect(find.widgetWithText(ElevatedButton, 'Kitchen Mode'), findsOneWidget);
      expect(find.widgetWithText(OutlinedButton, 'Refresh'), findsOneWidget);

      // Tap Kitchen Mode button and verify KitchenModeScreen opens on Both by default
      await tester.tap(find.widgetWithText(ElevatedButton, 'Kitchen Mode'));
      await tester.pumpAndSettle();

      expect(find.text('Kitchen Mode'), findsWidgets);
      expect(find.text('Exit Kitchen Mode'), findsOneWidget);
      expect(find.text('Both'), findsWidgets);
      expect(find.text('DIN-001'), findsOneWidget);
      expect(find.text('QS-001'), findsOneWidget);

      // User can manually switch between Dine In, Quick Sale, and Both
      await tester.tap(find.text('Dine In').first);
      await tester.pumpAndSettle();
      expect(find.text('DIN-001'), findsOneWidget);
      expect(find.text('QS-001'), findsNothing);

      await tester.tap(find.text('Quick Sale').first);
      await tester.pumpAndSettle();
      expect(find.text('QS-001'), findsOneWidget);
      expect(find.text('DIN-001'), findsNothing);

      await tester.tap(find.text('Both').first);
      await tester.pumpAndSettle();
      expect(find.text('DIN-001'), findsOneWidget);
      expect(find.text('QS-001'), findsOneWidget);
    });

    testWidgets('KitchenInTScreen opens KitchenModeScreen defaulting to Both and allows manual switching', (tester) async {
      await _pumpScreen(tester, const KitchenInTScreen());

      expect(find.widgetWithText(ElevatedButton, 'Kitchen Mode'), findsOneWidget);
      expect(find.widgetWithText(OutlinedButton, 'Refresh'), findsOneWidget);

      // Tap Kitchen Mode button and verify KitchenModeScreen opens on Both by default
      await tester.tap(find.widgetWithText(ElevatedButton, 'Kitchen Mode'));
      await tester.pumpAndSettle();

      expect(find.text('Kitchen Mode'), findsWidgets);
      expect(find.text('Exit Kitchen Mode'), findsOneWidget);
      expect(find.text('Both'), findsWidgets);
      expect(find.text('DIN-001'), findsOneWidget);
      expect(find.text('QS-001'), findsOneWidget);

      // User can manually switch to Quick Sale or Dine In
      await tester.tap(find.text('Quick Sale').first);
      await tester.pumpAndSettle();
      expect(find.text('QS-001'), findsOneWidget);
      expect(find.text('DIN-001'), findsNothing);
    });
  });

  group('KitchenModeScreen Tabs and Unified View', () {
    testWidgets('Initializes with specified tab and displays all 3 tabs at top', (tester) async {
      await _pumpScreen(tester, const KitchenModeScreen(initialTab: KitchenModeTab.both));

      expect(find.text('Dine In'), findsWidgets);
      expect(find.text('Quick Sale'), findsWidgets);
      expect(find.text('Both'), findsWidgets);
      expect(find.text('Live KDS'), findsOneWidget);
      expect(find.text('Exit Kitchen Mode'), findsOneWidget);
    });

    testWidgets('Both tab combines Dine In and Quick Sale orders without duplicates', (tester) async {
      OrderService.instance.client = _createMockClient(
        dineInOrders: [_mockDineInOrder(id: 101, number: 'DIN-001')],
        qsPendingOrders: [_mockQuickSaleOrder(id: 201, number: 'QS-001', status: 'Pending')],
        qsKitchenOrders: [_mockQuickSaleOrder(id: 202, number: 'QS-002', status: 'KitchenIn')],
      );

      await _pumpScreen(tester, const KitchenModeScreen(initialTab: KitchenModeTab.both));

      // Both tab displays DIN-001, QS-001, and QS-002
      expect(find.text('DIN-001'), findsOneWidget);
      expect(find.text('QS-001'), findsOneWidget);
      expect(find.text('QS-002'), findsOneWidget);

      // Verify specific channel chips
      expect(find.text('Dine In'), findsWidgets);
      expect(find.text('Table 1'), findsOneWidget);
      expect(find.text('Quick Sale'), findsWidgets);
    });

    testWidgets('Dine In tab shows only Dine In orders', (tester) async {
      OrderService.instance.client = _createMockClient(
        dineInOrders: [_mockDineInOrder(id: 101, number: 'DIN-001')],
        qsPendingOrders: [_mockQuickSaleOrder(id: 201, number: 'QS-001', status: 'Pending')],
        qsKitchenOrders: [_mockQuickSaleOrder(id: 202, number: 'QS-002', status: 'KitchenIn')],
      );

      await _pumpScreen(tester, const KitchenModeScreen(initialTab: KitchenModeTab.dineIn));

      expect(find.text('DIN-001'), findsOneWidget);
      expect(find.text('QS-001'), findsNothing);
      expect(find.text('QS-002'), findsNothing);
      expect(find.widgetWithText(ElevatedButton, 'Ready'), findsOneWidget);
    });

    testWidgets('Quick Sale tab shows only Quick Sale orders', (tester) async {
      OrderService.instance.client = _createMockClient(
        dineInOrders: [_mockDineInOrder(id: 101, number: 'DIN-001')],
        qsPendingOrders: [_mockQuickSaleOrder(id: 201, number: 'QS-001', status: 'Pending')],
        qsKitchenOrders: [_mockQuickSaleOrder(id: 202, number: 'QS-002', status: 'KitchenIn')],
      );

      await _pumpScreen(tester, const KitchenModeScreen(initialTab: KitchenModeTab.quickSale));

      expect(find.text('DIN-001'), findsNothing);
      expect(find.text('QS-001'), findsOneWidget);
      expect(find.text('QS-002'), findsOneWidget);
      expect(find.text('Walk-in John'), findsWidgets);
      expect(find.widgetWithText(ElevatedButton, 'Ready'), findsWidgets);
    });

    testWidgets('Switching tabs dynamically updates view', (tester) async {
      OrderService.instance.client = _createMockClient(
        dineInOrders: [_mockDineInOrder(id: 101, number: 'DIN-001')],
        qsPendingOrders: [_mockQuickSaleOrder(id: 201, number: 'QS-001', status: 'Pending')],
        qsKitchenOrders: [],
      );

      await _pumpScreen(tester, const KitchenModeScreen(initialTab: KitchenModeTab.dineIn));

      expect(find.text('DIN-001'), findsOneWidget);
      expect(find.text('QS-001'), findsNothing);

      // Switch to Quick Sale tab
      await tester.tap(find.text('Quick Sale').first);
      await tester.pumpAndSettle();

      expect(find.text('DIN-001'), findsNothing);
      expect(find.text('QS-001'), findsOneWidget);

      // Switch to Both tab
      await tester.tap(find.text('Both').first);
      await tester.pumpAndSettle();

      expect(find.text('DIN-001'), findsOneWidget);
      expect(find.text('QS-001'), findsOneWidget);
    });

    testWidgets('Completing a Dine In order sends update and marks ticket Ready', (tester) async {
      OrderService.instance.client = _createMockClient(
        dineInOrders: [_mockDineInOrder(id: 101, number: 'DIN-001')],
        qsPendingOrders: [],
        qsKitchenOrders: [],
      );

      await _pumpScreen(tester, const KitchenModeScreen(initialTab: KitchenModeTab.dineIn));

      expect(find.text('DIN-001'), findsOneWidget);

      await tester.tap(find.widgetWithText(ElevatedButton, 'Ready'));
      await tester.pumpAndSettle();

      expect(_statusWrites, [
        ['101', 'Ready'],
      ]);
      expect(find.widgetWithText(ElevatedButton, 'Close Ticket'), findsOneWidget);
    });

    testWidgets('Closing a Ready Quick Sale ticket updates status and removes card', (tester) async {
      OrderService.instance.client = _createMockClient(
        dineInOrders: [],
        qsPendingOrders: [],
        qsKitchenOrders: [_mockQuickSaleOrder(id: 202, number: 'QS-002', status: 'Ready')],
      );

      await _pumpScreen(tester, const KitchenModeScreen(initialTab: KitchenModeTab.quickSale));

      expect(find.text('QS-002'), findsOneWidget);
      expect(find.widgetWithText(ElevatedButton, 'Close Ticket'), findsOneWidget);

      await tester.tap(find.widgetWithText(ElevatedButton, 'Close Ticket'));
      await tester.pumpAndSettle();

      expect(_statusWrites, [
        ['202', 'Closed'],
      ]);
      expect(find.text('QS-002'), findsNothing);
      expect(find.text('No Quick Sale Tickets'), findsOneWidget);
    });

    testWidgets('Exit Kitchen Mode button exits the screen', (tester) async {
      await _pumpScreen(
        tester,
        Builder(
          builder: (context) => ElevatedButton(
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute(builder: (_) => const KitchenModeScreen()),
            ),
            child: const Text('Open'),
          ),
        ),
      );

      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();

      expect(find.text('Exit Kitchen Mode'), findsOneWidget);

      await tester.tap(find.text('Exit Kitchen Mode'));
      await tester.pumpAndSettle();

      expect(find.text('Open'), findsOneWidget);
      expect(find.text('Exit Kitchen Mode'), findsNothing);
    });
  });

  group('KitchenModeScreen Real-time Socket.IO & Optimization', () {
    testWidgets('Calls /api/kitchen-tickets ONCE on open and handles created/updated/ready/closed with ZERO extra API calls', (tester) async {
      OrderService.instance.client = _createMockClient(
        dineInOrders: [_mockDineInOrder(id: 101, number: 'DIN-001')],
        qsPendingOrders: [],
        qsKitchenOrders: [],
      );

      await _pumpScreen(tester, const KitchenModeScreen(initialTab: KitchenModeTab.both));

      // Exactly 1 initial API call (no separate DineIn + QuickSale fetches)
      expect(_ticketApiCalls.length, 1);
      expect(find.text('DIN-001'), findsOneWidget);

      // 1. Incoming Smart Ordering ticket via Socket.IO
      SocketService.instance.emitTicketCreatedForTest(
        KitchenTicketEvent.fromJson({
          'ticket_id': 301,
          'order_id': 901,
          'order_number': 'DIN-SMART-01',
          'order_type': 'DineIn',
          'table_id': 12,
          'table_name': 'Table 5',
          'terminal_name': 'Smart Ordering',
          'order_source': 'Smart Ordering',
          'kitchen_ticket_status': 'KitchenIn',
          'grand_total': 250.0,
          'created_at': DateTime.now().toUtc().toIso8601String(),
          'items': [
            {'product_id': 10, 'product_name': 'Masala Dosa', 'quantity': 2, 'price': 125.0},
          ],
          'void_items': const [],
        }),
      );
      await tester.pumpAndSettle();

      expect(find.text('DIN-SMART-01'), findsOneWidget);
      expect(find.text('Masala Dosa'), findsOneWidget);
      expect(find.text('Smart Ordering'), findsOneWidget);
      expect(_ticketApiCalls.length, 1);

      // 2. Ticket updated: quantity changed, product added, product removed -> shown under VOIDED with strikethrough
      SocketService.instance.emitTicketUpdatedForTest(
        KitchenTicketEvent.fromJson({
          'ticket_id': 301,
          'order_id': 901,
          'order_number': 'DIN-SMART-01',
          'order_type': 'DineIn',
          'table_id': 12,
          'table_name': 'Table 5',
          'terminal_name': 'Smart Ordering',
          'order_source': 'Smart Ordering',
          'kitchen_ticket_status': 'KitchenIn',
          'grand_total': 425.0,
          'items': [
            {'product_id': 10, 'product_name': 'Masala Dosa', 'quantity': 3, 'price': 125.0},
            {'product_id': 11, 'product_name': 'Filter Coffee', 'quantity': 1, 'price': 50.0},
          ],
          'void_items': [
            {'product_id': 12, 'product_name': 'Idli Vada', 'quantity': 1, 'price': 80.0},
          ],
        }),
      );
      await tester.pumpAndSettle();

      // Still only 1 card for DIN-SMART-01 (no duplicates) and still 1 API call total
      expect(find.text('DIN-SMART-01'), findsOneWidget);
      expect(find.text('Filter Coffee'), findsOneWidget);
      expect(find.text('× 3'), findsOneWidget);
      expect(find.text('VOIDED'), findsOneWidget);
      final voidedText = tester.widget<Text>(find.text('Idli Vada'));
      expect(voidedText.style?.decoration, TextDecoration.lineThrough);
      expect(_ticketApiCalls.length, 1);

      // 3. order.updated / order.created must NOT trigger extra full ticket API reloads
      SocketService.instance.emitOrderChangedForTest(
        OrderEvent.fromJson({
          'order_id': 901,
          'order_number': 'DIN-SMART-01',
          'order_type': 'DineIn',
          'order_status': 'KitchenIn',
          'table_id': 12,
          'table_name': 'Table 5',
          'item_count': 2,
          'grand_total': 425.0,
        }),
      );
      await tester.pumpAndSettle();
      expect(_ticketApiCalls.length, 1);

      // 4. Ticket Ready event updates ticket status in-place with zero API calls
      SocketService.instance.emitTicketReadyForTest(
        KitchenTicketEvent.fromJson({
          'ticket_id': 301,
          'order_id': 901,
          'order_number': 'DIN-SMART-01',
          'order_type': 'DineIn',
          'kitchen_ticket_status': 'Ready',
        }),
      );
      await tester.pumpAndSettle();
      expect(find.widgetWithText(ElevatedButton, 'Close Ticket'), findsOneWidget);
      expect(_ticketApiCalls.length, 1);

      // 5. Ticket Closed event removes ticket with zero API calls
      SocketService.instance.emitTicketClosedForTest(
        KitchenTicketEvent.fromJson({
          'ticket_id': 301,
          'order_id': 901,
          'order_number': 'DIN-SMART-01',
          'order_type': 'DineIn',
          'kitchen_ticket_status': 'Closed',
        }),
      );
      await tester.pumpAndSettle();
      expect(find.text('DIN-SMART-01'), findsNothing);
      expect(find.text('DIN-001'), findsOneWidget);
      expect(_ticketApiCalls.length, 1);
    });
  });
}
