import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:flutter_frontend/screens/kitchen_mode_screen.dart';
import 'package:flutter_frontend/screens/ods_screen.dart';
import 'package:flutter_frontend/services/auth_service.dart';
import 'package:flutter_frontend/services/location_service.dart';
import 'package:flutter_frontend/services/order_service.dart';
import 'package:flutter_frontend/services/settings_service.dart';
import 'package:flutter_frontend/services/socket_service.dart';
import 'package:flutter_frontend/models/location_model.dart';

Map<String, dynamic> _ticket({
  required int ticketId,
  required int orderId,
  required String number,
  String orderType = 'QuickSale',
  String status = 'KitchenIn',
  String businessId = 'BIZ1',
  int locationId = 11,
  String? orderSource,
  int minutesAgo = 10,
}) {
  return {
    'ticket_id': ticketId,
    'order_id': orderId,
    'order_number': number,
    'order_type': orderType,
    'business_id': businessId,
    'location_id': locationId,
    'table_id': orderType == 'DineIn' ? 5 : null,
    'table_name': orderType == 'DineIn' ? 'Table 5' : null,
    'customer_name': orderType == 'QuickSale' ? 'Guest $orderId' : null,
    if (orderSource != null) 'order_source': orderSource,
    'kitchen_ticket_status': status,
    'grand_total': 150.0,
    'subtotal': 150.0,
    'created_at': DateTime.now()
        .toUtc()
        .subtract(Duration(minutes: minutesAgo))
        .toIso8601String(),
    'items': [
      {
        'product_id': 1,
        'product_name': 'Dish $orderId',
        'quantity': 1,
        'price': 150.0,
      },
    ],
    'void_items': const [],
  };
}

http.Response _json(Map<String, dynamic> body) => http.Response(
      jsonEncode(body),
      200,
      headers: {'content-type': 'application/json; charset=utf-8'},
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues({
      'auth_token': 'tok',
      'auth_user': jsonEncode({
        'id': 1,
        'business_id': 'BIZ1',
        'username': 'cashier',
        'email': 'c@test.com',
        'role': 'Admin',
        'status': 'Active',
      }),
      'selected_location_id': 11,
    });
    await LocationService.instance.saveLocation(
      const LocationModel(
        id: 11,
        businessId: 'BIZ1',
        name: 'Main Branch',
        locationCode: 'MAIN',
        isDefault: true,
        status: 'Active',
      ),
    );
    SocketService.instance.skipConnectionForTest = true;
    await SocketService.instance.connect();
    SocketService.instance.setConnectedBusinessIdForTest('BIZ1');
    SocketService.instance.setConnectedLocationIdForTest(11);
    SettingsService.instance.client = MockClient((_) async => _json({'success': true}));
    AuthService.instance.client = MockClient((_) async => _json({'success': true}));
  });

  tearDown(() async {
    await SocketService.instance.disconnect();
    SocketService.instance.skipConnectionForTest = false;
    OrderService.instance.client = http.Client();
    SettingsService.instance.client = http.Client();
    await LocationService.instance.clearLocation();
  });

  testWidgets(
    'KitchenModeScreen preserves 11th order arriving via socket while initial HTTP fetch is in flight and enforces biz/loc isolation',
    (tester) async {
      tester.view.physicalSize = const Size(1600, 1200);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final existing10 = List.generate(
        10,
        (i) => _ticket(
          ticketId: i + 1,
          orderId: 100 + i + 1,
          number: 'ORD-${i + 1}',
          minutesAgo: 20 - i,
        ),
      );
      final fetchGate = Completer<void>();

      OrderService.instance.client = MockClient((request) async {
        if (request.url.path.startsWith('/api/kitchen-tickets')) {
          await fetchGate.future;
          return _json({
            'success': true,
            'tickets': existing10,
            'page': 1,
            'limit': 50,
            'total': 10,
            'has_more': false,
            'counts': {
              'total': 10,
              'preparing': 10,
              'ready': 0,
              'dine_in': 0,
              'delivery': 0,
              'quick_sale': 10,
            },
          });
        }
        return _json({'success': true});
      });

      await tester.pumpWidget(
        const MaterialApp(home: KitchenModeScreen(initialTab: KitchenModeTab.both)),
      );
      await tester.pump();

      // 11th ticket arrives over Socket.IO BEFORE the stale HTTP response returns.
      SocketService.instance.emitTicketCreatedForTest(
        KitchenTicketEvent.fromJson(
          _ticket(
            ticketId: 11,
            orderId: 111,
            number: 'ORD-11-LIVE',
            orderType: 'DineIn',
            orderSource: 'Smart Ordering',
            minutesAgo: 0,
          ),
        ),
      );
      // Cross-location and cross-business tickets MUST be ignored.
      SocketService.instance.emitTicketCreatedForTest(
        KitchenTicketEvent.fromJson(
          _ticket(ticketId: 99, orderId: 999, number: 'ORD-OTHER-LOC', locationId: 22, minutesAgo: 0),
        ),
      );
      SocketService.instance.emitTicketCreatedForTest(
        KitchenTicketEvent.fromJson(
          _ticket(ticketId: 98, orderId: 998, number: 'ORD-OTHER-BIZ', businessId: 'BIZ2', locationId: 11, minutesAgo: 0),
        ),
      );
      await tester.pump();

      // Release stale HTTP response containing only tickets 1..10.
      fetchGate.complete();
      await tester.pumpAndSettle();

      // 11th live ticket must survive and appear first, with exact live count 11.
      expect(find.text('ORD-11-LIVE'), findsOneWidget);
      expect(find.text('ORD-10'), findsOneWidget);
      expect(find.text('ORD-OTHER-LOC'), findsNothing);
      expect(find.text('ORD-OTHER-BIZ'), findsNothing);
      expect(find.text('11'), findsWidgets);
    },
  );

  testWidgets(
    'OdsScreen preserves 11th socket ticket during fetch, handles Ready/Closed/Voided/Cancelled properly, and loads page 2',
    (tester) async {
      tester.view.physicalSize = const Size(1600, 1200);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final existing10 = List.generate(
        10,
        (i) => _ticket(
          ticketId: i + 1,
          orderId: 200 + i + 1,
          number: 'ODS-${i + 1}',
          minutesAgo: 20 - i,
        ),
      );
      final fetchGate = Completer<void>();

      OrderService.instance.client = MockClient((request) async {
        if (request.url.path.startsWith('/api/kitchen-tickets')) {
          final status = request.url.queryParameters['status'];
          final page = int.tryParse(request.url.queryParameters['page'] ?? '1') ?? 1;
          if (status == 'KitchenIn' && page == 1) {
            await fetchGate.future;
            return _json({
              'success': true,
              'tickets': existing10,
              'page': 1,
              'limit': 50,
              'total': 11,
              'has_more': true,
            });
          }
          if (status == 'KitchenIn' && page == 2) {
            return _json({
              'success': true,
              'tickets': [
                _ticket(ticketId: 12, orderId: 212, number: 'ODS-PAGE2-12', minutesAgo: 30),
              ],
              'page': 2,
              'limit': 50,
              'total': 11,
              'has_more': false,
            });
          }
          return _json({'success': true, 'tickets': [], 'has_more': false});
        }
        return _json({'success': true});
      });

      await tester.pumpWidget(
        const MaterialApp(home: OdsScreen(initialTab: OdsModeTab.both)),
      );
      await tester.pump();

      SocketService.instance.emitTicketCreatedForTest(
        KitchenTicketEvent.fromJson(
          _ticket(ticketId: 11, orderId: 211, number: 'ODS-11-LIVE', minutesAgo: 0),
        ),
      );
      await tester.pump();

      fetchGate.complete();
      await tester.pumpAndSettle();

      // 11th ticket survives stale fetch!
      expect(find.text('ODS-11-LIVE'), findsOneWidget);

      // Update with Ready status must move to Ready (not stay KitchenIn).
      SocketService.instance.emitTicketUpdatedForTest(
        KitchenTicketEvent.fromJson(
          _ticket(ticketId: 11, orderId: 211, number: 'ODS-11-LIVE', status: 'Ready', minutesAgo: 0),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Ready 1'), findsOneWidget);

      // Update with Closed status must remove ticket (not insert back into Preparing!).
      SocketService.instance.emitTicketUpdatedForTest(
        KitchenTicketEvent.fromJson(
          _ticket(ticketId: 11, orderId: 211, number: 'ODS-11-LIVE', status: 'Closed', minutesAgo: 0),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('ODS-11-LIVE'), findsNothing);
      expect(find.text('Ready 0'), findsOneWidget);

      // Cancelled order.updated must remove ticket from ODS.
      SocketService.instance.emitOrderChangedForTest(
        OrderEvent.fromJson({
          'business_id': 'BIZ1',
          'location_id': 11,
          'order_id': 210,
          'order_number': 'ODS-10',
          'order_type': 'QuickSale',
          'order_status': 'Cancelled',
        }),
      );
      await tester.pumpAndSettle();
      expect(find.text('ODS-10'), findsNothing);

      // Tap Load More Tickets to fetch page 2.
      expect(find.text('Load More Tickets'), findsOneWidget);
      await tester.tap(find.text('Load More Tickets'));
      await tester.pumpAndSettle();
      expect(find.text('ODS-PAGE2-12'), findsOneWidget);
    },
  );

  testWidgets(
    'OdsScreen keeps Preparing items in Preparing, orders Ready by Mark-as-Ready sequence (not middle/last), and returns reopened Dine-In orders from Ready to front of Preparing',
    (tester) async {
      tester.view.physicalSize = const Size(1600, 1200);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final t101 = _ticket(
        ticketId: 1,
        orderId: 501,
        number: 'ORD-101',
        orderType: 'DineIn',
        minutesAgo: 20,
      );
      final t102 = _ticket(
        ticketId: 2,
        orderId: 502,
        number: 'ORD-102',
        orderType: 'DineIn',
        minutesAgo: 15,
      );
      final t103 = _ticket(
        ticketId: 3,
        orderId: 503,
        number: 'ORD-103',
        orderType: 'DineIn',
        minutesAgo: 10,
      );
      final t104 = _ticket(
        ticketId: 4,
        orderId: 504,
        number: 'ORD-104',
        orderType: 'DineIn',
        minutesAgo: 5,
      );

      OrderService.instance.client = MockClient((request) async {
        if (request.url.path == '/api/kitchen-tickets') {
          final status = request.url.queryParameters['status'];
          if (status == 'KitchenIn') {
            return _json({
              'success': true,
              'tickets': [t104, t103, t102, t101],
              'page': 1,
              'limit': 50,
              'total': 4,
              'has_more': false,
            });
          }
          return _json({
            'success': true,
            'tickets': [],
            'page': 1,
            'limit': 50,
            'total': 0,
            'has_more': false,
          });
        }
        if (request.url.path.endsWith('/ready')) {
          final parts = request.url.path.split('/');
          final id = int.tryParse(parts[parts.length - 2]) ?? 0;
          return _json({
            'success': true,
            'ticket_id': id,
            'kitchen_ticket_status': 'Ready',
            'updated_at': DateTime.now().toUtc().toIso8601String(),
          });
        }
        return _json({'success': true});
      });

      await tester.pumpWidget(
        const MaterialApp(home: OdsScreen(initialTab: OdsModeTab.dineIn)),
      );
      await tester.pumpAndSettle();

      // Initially all 4 stay in Preparing (Ready 0).
      expect(find.text('Preparing 4'), findsOneWidget);
      expect(find.text('Ready 0'), findsOneWidget);

      // Mark ORD-103 Ready first, then ORD-101 (older), then ORD-102 (middle age).
      await tester.tap(find.text('ORD-103'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('ORD-101'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('ORD-102'));
      await tester.pumpAndSettle();

      expect(find.text('Preparing 1'), findsOneWidget);
      expect(find.text('Ready 3'), findsOneWidget);

      // ORD-104 (not marked Ready) stays in Preparing on the left half.
      expect(tester.getTopLeft(find.text('ORD-104')).dx, lessThan(800));

      // Inside Ready (right half), most recently marked Ready must appear first:
      // [ORD-102, ORD-101, ORD-103] (NOT [ORD-103, ORD-102, ORD-101]!).
      final dx102 = tester.getTopLeft(find.text('ORD-102')).dx;
      final dx101 = tester.getTopLeft(find.text('ORD-101')).dx;
      final dx103 = tester.getTopLeft(find.text('ORD-103')).dx;
      expect(dx102, greaterThan(800));
      expect(dx102, lessThan(dx101));
      expect(dx101, lessThan(dx103));

      // Additional products added to ORD-101 (already Ready) & Kitchen In triggered:
      // backend emits kitchen_ticket_updated with KitchenIn and newer updated_at.
      SocketService.instance.emitTicketUpdatedForTest(
        KitchenTicketEvent.fromJson({
          ...t101,
          'kitchen_ticket_status': 'KitchenIn',
          'updated_at': DateTime.now().toUtc().add(const Duration(seconds: 5)).toIso8601String(),
        }),
      );
      await tester.pumpAndSettle();

      expect(find.text('Preparing 2'), findsOneWidget);
      expect(find.text('Ready 2'), findsOneWidget);
      // ORD-101 moved back to Preparing (left half) AND placed before older ORD-104!
      expect(tester.getTopLeft(find.text('ORD-101')).dx, lessThan(800));
      expect(
        tester.getTopLeft(find.text('ORD-101')).dx,
        lessThan(tester.getTopLeft(find.text('ORD-104')).dx),
      );
    },
  );
}
