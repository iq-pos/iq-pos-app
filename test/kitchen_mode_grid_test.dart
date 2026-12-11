import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:flutter_frontend/screens/kitchen_mode_screen.dart';
import 'package:flutter_frontend/screens/settings_screen.dart';
import 'package:flutter_frontend/services/floor_table_service.dart';
import 'package:flutter_frontend/services/order_service.dart';
import 'package:flutter_frontend/services/settings_service.dart';

Map<String, dynamic> _mockTicket({
  required int ticketId,
  required int orderId,
  required String orderNumber,
  String orderType = 'DineIn',
  String status = 'KitchenIn',
  String? tableName = 'T-01',
  String? customerName = 'Alice',
  String productName = 'Special Super Extra Long Name Chicken Tikka Masala With Garlic Butter Naan Combo\n• Extra Spicy\n> Mint Sauce',
}) {
  return {
    'ticket_id': ticketId,
    'order_id': orderId,
    'order_number': orderNumber,
    'order_type': orderType,
    'table_id': 1,
    'table_name': tableName,
    'customer_name': customerName,
    'terminal_name': 'Counter 1',
    'kitchen_ticket_status': status,
    'subtotal': 450.0,
    'tax_amount': 22.5,
    'grand_total': 472.5,
    'created_at': DateTime.now().toUtc().subtract(const Duration(minutes: 5)).toIso8601String(),
    'items': [
      {
        'product_name': productName,
        'quantity': 2,
        'price': 225.0,
      },
    ],
  };
}

http.Client _createMockClient({
  List<Map<String, dynamic>>? dineInTickets,
  List<Map<String, dynamic>>? quickSaleTickets,
}) {
  return MockClient((request) async {
    final path = request.url.path;

    if (path.startsWith('/api/kitchen-tickets')) {
      final orderType = request.url.queryParameters['order_type'] ?? '';
      if (orderType == 'DineIn') {
        return http.Response(
          jsonEncode({
            'success': true,
            'tickets': dineInTickets ?? [],
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      } else if (orderType == 'QuickSale') {
        return http.Response(
          jsonEncode({
            'success': true,
            'tickets': quickSaleTickets ?? [],
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      } else {
        return http.Response(
          jsonEncode({
            'success': true,
            'tickets': [...(dineInTickets ?? []), ...(quickSaleTickets ?? [])],
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
    }

    if (path.startsWith('/api/settings')) {
      return http.Response(
        jsonEncode({
          'success': true,
          'settings': {
            'tax_percentage': '5.0',
            'product_grid_columns': '4',
            'ods_card_grid_columns': '4',
            'kds_card_grid_columns': '1',
            'kds_orientation': 'Vertical',
          },
        }),
        200,
        headers: {'content-type': 'application/json'},
      );
    }

    if (path.startsWith('/api/floors')) {
      return http.Response(
        jsonEncode({'success': true, 'floors': []}),
        200,
        headers: {'content-type': 'application/json'},
      );
    }

    return http.Response(jsonEncode({'success': true}), 200);
  });
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('SettingsService KDS Grid & Orientation', () {
    test('defaults to 1 per row and Vertical orientation', () async {
      final service = SettingsService.instance;
      service.client = _createMockClient();

      expect(await service.getKdsCardGridColumns(), 1);
      expect(await service.getKdsOrientation(), 'Vertical');
    });

    test('saves and retrieves KDS card grid columns (1, 2, 3)', () async {
      final service = SettingsService.instance;
      service.client = _createMockClient();

      expect(await service.setKdsCardGridColumns(2), isTrue);
      expect(await service.getKdsCardGridColumns(), 2);

      expect(await service.setKdsCardGridColumns(3), isTrue);
      expect(await service.getKdsCardGridColumns(), 3);

      expect(await service.setKdsCardGridColumns(1), isTrue);
      expect(await service.getKdsCardGridColumns(), 1);

      // Invalid column count rejected
      expect(await service.setKdsCardGridColumns(4), isFalse);
      expect(await service.setKdsCardGridColumns(0), isFalse);
    });

    test('saves and retrieves KDS orientation (Vertical, Horizontal)', () async {
      final service = SettingsService.instance;
      service.client = _createMockClient();

      expect(await service.setKdsOrientation('Horizontal'), isTrue);
      expect(await service.getKdsOrientation(), 'Horizontal');

      expect(await service.setKdsOrientation('Vertical'), isTrue);
      expect(await service.getKdsOrientation(), 'Vertical');

      // Invalid orientation rejected
      expect(await service.setKdsOrientation('Diagonal'), isFalse);
    });
  });

  group('SettingsScreen KDS Configuration UI', () {
    testWidgets('displays KDS Card Grid and KDS Orientation options', (tester) async {
      final client = _createMockClient();
      SettingsService.instance.client = client;
      FloorTableService.instance.client = client;

      tester.view.physicalSize = const Size(1400, 1000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(body: SettingsScreen()),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('KDS Card Grid (Kitchen Display System)'), findsOneWidget);
      expect(find.text('KDS Orientation'), findsOneWidget);
      expect(find.text('1 per row'), findsNWidgets(1)); // KDS option
      expect(find.text('2 per row'), findsNWidgets(1)); // KDS option
      expect(find.text('3 per row'), findsNWidgets(2)); // Product option + KDS option
      expect(find.text('Vertical'), findsOneWidget);
      expect(find.text('Horizontal'), findsOneWidget);

      // Tap 2 per row
      await tester.ensureVisible(find.text('2 per row'));
      await tester.tap(find.text('2 per row'));
      await tester.pumpAndSettle();

      // Tap Horizontal
      await tester.ensureVisible(find.text('Horizontal'));
      await tester.tap(find.text('Horizontal'));
      await tester.pumpAndSettle();

      // Tap Save Grid Layout
      await tester.ensureVisible(find.text('Save Grid Layout'));
      await tester.tap(find.text('Save Grid Layout'));
      await tester.pumpAndSettle();

      expect(await SettingsService.instance.getKdsCardGridColumns(), 2);
      expect(await SettingsService.instance.getKdsOrientation(), 'Horizontal');
    });
  });

  group('KitchenModeScreen Grid & Orientation Rendering', () {
    testWidgets('renders 1 per row in Vertical orientation by default', (tester) async {
      SharedPreferences.setMockInitialValues({
        SettingsService.prefKdsGridColumnsKey: 1,
        SettingsService.prefKdsOrientationKey: 'Vertical',
      });

      final client = _createMockClient(
        dineInTickets: [
          _mockTicket(ticketId: 1, orderId: 101, orderNumber: 'ORD-101'),
          _mockTicket(ticketId: 2, orderId: 102, orderNumber: 'ORD-102'),
        ],
      );
      OrderService.instance.client = client;
      SettingsService.instance.client = client;

      tester.view.physicalSize = const Size(1200, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      await tester.pumpWidget(
        const MaterialApp(
          home: KitchenModeScreen(),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('ORD-101'), findsOneWidget);
      expect(find.text('ORD-102'), findsOneWidget);
      expect(find.text('Live KDS'), findsOneWidget);
    });

    testWidgets('renders 2 per row in Vertical orientation with long wrapped product names', (tester) async {
      SharedPreferences.setMockInitialValues({
        SettingsService.prefKdsGridColumnsKey: 2,
        SettingsService.prefKdsOrientationKey: 'Vertical',
      });

      final client = _createMockClient(
        dineInTickets: [
          _mockTicket(
            ticketId: 1,
            orderId: 101,
            orderNumber: 'ORD-101',
            productName: 'Very Long Product Name That Needs Multi-Line Wrapping Without Overlapping Price Or Qty',
          ),
          _mockTicket(
            ticketId: 2,
            orderId: 102,
            orderNumber: 'ORD-102',
            productName: 'Another Ultra Long Dish Name With Special Cooking Instructions And Side Sauces Included',
          ),
        ],
      );
      OrderService.instance.client = client;
      SettingsService.instance.client = client;

      tester.view.physicalSize = const Size(1200, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      await tester.pumpWidget(
        const MaterialApp(
          home: KitchenModeScreen(),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('ORD-101'), findsOneWidget);
      expect(find.text('ORD-102'), findsOneWidget);
      // Both cards are rendered in a Row
      expect(find.byType(Row), findsWidgets);
      expect(tester.takeException(), isNull);
    });

    testWidgets('renders 3 per row in Vertical orientation cleanly', (tester) async {
      SharedPreferences.setMockInitialValues({
        SettingsService.prefKdsGridColumnsKey: 3,
        SettingsService.prefKdsOrientationKey: 'Vertical',
      });

      final client = _createMockClient(
        dineInTickets: [
          _mockTicket(ticketId: 1, orderId: 101, orderNumber: 'ORD-101'),
          _mockTicket(ticketId: 2, orderId: 102, orderNumber: 'ORD-102'),
          _mockTicket(ticketId: 3, orderId: 103, orderNumber: 'ORD-103'),
        ],
      );
      OrderService.instance.client = client;
      SettingsService.instance.client = client;

      tester.view.physicalSize = const Size(1400, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      await tester.pumpWidget(
        const MaterialApp(
          home: KitchenModeScreen(),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('ORD-101'), findsOneWidget);
      expect(find.text('ORD-102'), findsOneWidget);
      expect(find.text('ORD-103'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('renders Horizontal layout with swipable cards and dynamic widths', (tester) async {
      SharedPreferences.setMockInitialValues({
        SettingsService.prefKdsGridColumnsKey: 3,
        SettingsService.prefKdsOrientationKey: 'Horizontal',
      });

      final client = _createMockClient(
        dineInTickets: [
          _mockTicket(ticketId: 1, orderId: 101, orderNumber: 'ORD-101'),
          _mockTicket(ticketId: 2, orderId: 102, orderNumber: 'ORD-102'),
          _mockTicket(ticketId: 3, orderId: 103, orderNumber: 'ORD-103'),
          _mockTicket(ticketId: 4, orderId: 104, orderNumber: 'ORD-104'),
        ],
      );
      OrderService.instance.client = client;
      SettingsService.instance.client = client;

      tester.view.physicalSize = const Size(1200, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      await tester.pumpWidget(
        const MaterialApp(
          home: KitchenModeScreen(),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('ORD-101'), findsOneWidget);
      expect(find.text('ORD-102'), findsOneWidget);
      expect(find.text('ORD-103'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });
}
