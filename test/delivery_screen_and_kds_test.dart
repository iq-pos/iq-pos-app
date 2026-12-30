import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:flutter_frontend/screens/delivery_screen.dart';
import 'package:flutter_frontend/screens/kitchen_mode_screen.dart';
import 'package:flutter_frontend/screens/ods_screen.dart';
import 'package:flutter_frontend/services/delivery_service.dart';
import 'package:flutter_frontend/services/order_service.dart';
import 'package:flutter_frontend/services/settings_service.dart';
import 'package:flutter_frontend/services/socket_service.dart';

http.Response _json(Map<String, dynamic> body) => http.Response(
      jsonEncode(body),
      200,
      headers: {'content-type': 'application/json; charset=utf-8'},
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues({
      'auth_token': 'test-token',
      'business_id': 'BIZ1',
      'location_id': 11,
    });
    SocketService.instance.skipConnectionForTest = true;
    await SocketService.instance.connect();
    SocketService.instance.setConnectedBusinessIdForTest('BIZ1');
    SocketService.instance.setConnectedLocationIdForTest(11);
    SettingsService.instance.client = MockClient((_) async => _json({'success': true}));
  });

  tearDown(() async {
    await SocketService.instance.disconnect();
    SocketService.instance.skipConnectionForTest = false;
    DeliveryService.instance.client = http.Client();
    OrderService.instance.client = http.Client();
  });

  testWidgets(
    'DeliveryScreen hides items until dropdown expanded, uses black search text, removes left header menu gap, and opens View inline beside sidebar',
    (tester) async {
      tester.view.physicalSize = const Size(1400, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      final sampleOrder = {
        'id': 42,
        'order_number': 'DEL-100042',
        'business_id': 'BIZ1',
        'location_id': 11,
        'customer_id': 5,
        'customer_name': 'Priya Sharma',
        'customer_phone': '9876543210',
        'delivery_partner_id': 7,
        'partner_name': 'Ravi Kumar',
        'partner_phone': '9111222333',
        'delivery_address': '42 Maple Avenue',
        'delivery_status': 'Pending',
        'payment_method': 'Cash',
        'payment_status': 'Pending',
        'subtotal': 350.0,
        'delivery_fee': 40.0,
        'tax_amount': 17.5,
        'round_off_amount': 0.0,
        'grand_total': 407.5,
        'order_items': [
          {
            'product_id': 10,
            'product_name': 'Wood Oven Margherita Pizza',
            'variation_label': 'Large',
            'quantity': 1,
            'price': 350.0,
            'total': 350.0,
            'modifiers': [
              {'modifier_name': 'Extra Mozzarella', 'quantity': 1, 'unit_price': 0.0},
            ],
            'notes': 'Extra crispy crust',
          },
        ],
      };

      DeliveryService.instance.client = MockClient((request) async {
        if (request.url.path == '/api/delivery/orders') {
          return _json({
            'success': true,
            'business_id': 'BIZ1',
            'location_id': 11,
            'orders': [sampleOrder],
          });
        }
        if (request.url.path == '/api/delivery/orders/42') {
          return _json({'success': true, 'order': sampleOrder});
        }
        return _json({'success': true});
      });

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(),
          home: Scaffold(
            body: Row(
              children: [
                const SizedBox(
                  width: 220,
                  child: ColoredBox(
                    color: Colors.white,
                    child: Center(child: Text('SIDEBAR_NAV')),
                  ),
                ),
                Expanded(
                  child: DeliveryScreen(onMenuToggle: () {}),
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Header has title without empty left menu icon button
      expect(find.text('Food Delivery Orders'), findsOneWidget);
      expect(find.byIcon(Icons.menu_rounded), findsNothing);

      // Search input uses crisp black text style even under ThemeData.dark()
      final searchField = tester.widget<TextField>(find.byType(TextField));
      expect(searchField.style?.color, Colors.black);

      // Delivery items are collapsed by default
      expect(find.text('Wood Oven Margherita Pizza'), findsNothing);
      expect(find.text('View Products'), findsOneWidget);

      // Expanding dropdown reveals items
      await tester.tap(find.byKey(const ValueKey('delivery_items_dropdown_42')));
      await tester.pumpAndSettle();
      expect(find.text('Wood Oven Margherita Pizza'), findsOneWidget);
      expect(find.text('Hide Products'), findsOneWidget);

      // Tapping View opens two-column Delivery Details INLINE to the right of SIDEBAR_NAV
      await tester.tap(find.widgetWithText(OutlinedButton, 'View'));
      await tester.pumpAndSettle();
      expect(find.text('SIDEBAR_NAV'), findsOneWidget);
      expect(find.text('Delivery #DEL-100042'), findsOneWidget);
      expect(find.text('Wood Oven Margherita Pizza'), findsOneWidget);

      // Tapping Back returns to Food Delivery Orders list cleanly
      await tester.tap(find.widgetWithText(OutlinedButton, 'Back'));
      await tester.pumpAndSettle();
      expect(find.text('Food Delivery Orders'), findsOneWidget);
      expect(find.text('SIDEBAR_NAV'), findsOneWidget);
    },
  );

  testWidgets(
    'KitchenModeScreen and OdsScreen display Delivery ticket on Both and Delivery tabs and remove immediately when closed',
    (tester) async {
      tester.view.physicalSize = const Size(1400, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      OrderService.instance.client = MockClient((request) async {
        if (request.url.path.startsWith('/api/kitchen-tickets')) {
          return _json({
            'success': true,
            'tickets': [],
            'total': 0,
            'has_more': false,
            'counts': {
              'total': 0,
              'preparing': 0,
              'ready': 0,
              'dine_in': 0,
              'delivery': 0,
              'quick_sale': 0,
            },
          });
        }
        return _json({'success': true});
      });

      await tester.pumpWidget(
        const MaterialApp(
          home: KitchenModeScreen(initialTab: KitchenModeTab.both),
        ),
      );
      await tester.pumpAndSettle();

      // Push live kitchen_ticket_created event for a Delivery order in BIZ1 Loc 11
      SocketService.instance.emitTicketCreatedForTest(
        KitchenTicketEvent.fromJson({
          'ticket_id': 901,
          'order_id': null,
          'delivery_order_id': 55,
          'order_number': 'DEL-900055',
          'order_type': 'Delivery',
          'business_id': 'BIZ1',
          'location_id': 11,
          'customer_name': 'Kiran Rao',
          'customer_phone': '9000011111',
          'delivery_address': '88 Residency Rd',
          'partner_name': 'Arjun',
          'kitchen_ticket_status': 'KitchenIn',
          'grand_total': 420.0,
          'subtotal': 400.0,
          'items': [
            {
              'product_id': 15,
              'product_name': 'Truffle Mushroom Burger',
              'variation_label': 'Double',
              'quantity': 2,
              'price': 200.0,
              'modifiers': [
                {'modifier_name': 'Aged Cheddar', 'quantity': 1, 'unit_price': 0.0},
              ],
              'notes': 'No pickles',
            },
          ],
        }),
      );
      await tester.pumpAndSettle();

      expect(find.text('DEL-900055'), findsOneWidget);
      expect(find.text('Food Delivery'), findsOneWidget);
      expect(find.text('Truffle Mushroom Burger'), findsOneWidget);
      expect(find.text('Double'), findsOneWidget);
      expect(find.text('Note: No pickles'), findsOneWidget);

      // Delivery tab filters cleanly to Delivery tickets
      await tester.tap(find.text('Delivery').first);
      await tester.pumpAndSettle();
      expect(find.text('DEL-900055'), findsOneWidget);

      // Cancelling or OutForDelivery emits kitchen_ticket_closed -> immediately removed
      SocketService.instance.emitTicketClosedForTest(
        KitchenTicketEvent.fromJson({
          'ticket_id': 901,
          'order_id': null,
          'delivery_order_id': 55,
          'order_number': 'DEL-900055',
          'order_type': 'Delivery',
          'business_id': 'BIZ1',
          'location_id': 11,
          'kitchen_ticket_status': 'Closed',
          'is_voided': true,
        }),
      );
      await tester.pumpAndSettle();
      expect(find.text('DEL-900055'), findsNothing);

      // Quick smoke check of OdsScreen with Delivery ticket
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(body: OdsScreen(initialTab: OdsModeTab.both)),
        ),
      );
      await tester.pumpAndSettle();

      SocketService.instance.emitTicketCreatedForTest(
        KitchenTicketEvent.fromJson({
          'ticket_id': 902,
          'order_id': null,
          'delivery_order_id': 56,
          'order_number': 'DEL-900056',
          'order_type': 'Delivery',
          'business_id': 'BIZ1',
          'location_id': 11,
          'customer_name': 'Neha',
          'kitchen_ticket_status': 'KitchenIn',
          'items': [],
        }),
      );
      await tester.pumpAndSettle();
      expect(find.text('DEL-900056'), findsOneWidget);
      expect(find.text('Delivery · Neha'), findsOneWidget);
    },
  );

  testWidgets(
    'DeliveryScreen shows user-friendly message on ClientException/SocketFailed and preserves non-network errors',
    (tester) async {
      tester.view.physicalSize = const Size(1400, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      DeliveryService.instance.client = MockClient(
        (_) async => throw http.ClientException('SocketFailed: Failed host lookup'),
      );

      await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: DeliveryScreen())),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      expect(find.text('Unable to connect to the internet'), findsOneWidget);
      expect(find.textContaining('ClientException'), findsNothing);
      expect(find.textContaining('SocketFailed'), findsNothing);

      // Non-network server message stays intact on retry
      DeliveryService.instance.client = MockClient(
        (_) async => http.Response(
          jsonEncode({'success': false, 'message': 'Delivery service unavailable'}),
          503,
          headers: {'content-type': 'application/json; charset=utf-8'},
        ),
      );
      await tester.tap(find.text('Retry'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      expect(find.text('Delivery service unavailable'), findsOneWidget);
      expect(find.text('Unable to connect to the internet'), findsNothing);
    },
  );
}
