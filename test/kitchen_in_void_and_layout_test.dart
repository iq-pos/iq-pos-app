import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:flutter_frontend/data/order_sqlite.dart';
import 'package:flutter_frontend/screens/kitchen_in_screen.dart';
import 'package:flutter_frontend/screens/kitchen_in_t_screen.dart';
import 'package:flutter_frontend/services/cash_float_service.dart';
import 'package:flutter_frontend/services/floor_table_service.dart';
import 'package:flutter_frontend/services/order_service.dart';
import 'package:flutter_frontend/services/settings_service.dart';
import 'package:flutter_frontend/services/socket_service.dart';
import 'package:flutter_frontend/utils/order_void_helper.dart';

http.Response _jsonResp(Map<String, dynamic> body, [int statusCode = 200]) {
  return http.Response(
    jsonEncode(body),
    statusCode,
    headers: {'content-type': 'application/json; charset=utf-8'},
  );
}

Map<String, dynamic> _dineInKitchenOrder({
  int id = 601,
  String number = 'ORD-600001',
  int minutesAgo = 10,
  List<Map<String, dynamic>> voidItems = const [],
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
    'business_id': '100',
    'created_at': DateTime.now()
        .subtract(Duration(minutes: minutesAgo))
        .toUtc()
        .toIso8601String(),
    'items': [
      {
        'product_id': 101,
        'product_name': 'Special Pizza\n> Extra Cheese',
        'quantity': 2,
        'price': 225.0,
      },
    ],
    if (voidItems.isNotEmpty) 'void_items': voidItems,
  };
}

Map<String, dynamic> _quickSaleOrder({
  int id = 501,
  String number = 'ORD-500001',
  String status = 'Pending',
  int minutesAgo = 10,
  List<Map<String, dynamic>> voidItems = const [],
}) {
  return {
    'id': id,
    'order_number': number,
    'order_type': 'QuickSale',
    'order_status': status,
    'terminal_type': 'Sub',
    'terminal_name': 'Waiter Handheld',
    'customer_name': 'Walk-in Ravi',
    'grand_total': 396.90,
    'business_id': '100',
    'created_at': DateTime.now()
        .subtract(Duration(minutes: minutesAgo))
        .toUtc()
        .toIso8601String(),
    'items': [
      {
        'product_id': 7,
        'product_name': 'Combo A\n> Burger\n• No Onion',
        'quantity': 2,
        'price': 198.45,
      },
    ],
    if (voidItems.isNotEmpty) 'void_items': voidItems,
  };
}

void main() {
  group('OrderVoidHelper.VoidItemSummary parsing', () {
    test('extracts inline combos and modifiers cleanly', () {
      final summary = VoidItemSummary.fromOrderJson({
        'product_name': 'Combo Meal\n> Fries\n• Extra Dip',
        'quantity': 2,
      });
      expect(summary.productName, 'Combo Meal');
      expect(summary.quantity, 2);
      expect(summary.comboItemNames, ['Fries']);
      expect(summary.modifierNames, ['Extra Dip']);
    });
  });

  group('KitchenInScreen Void button & layout', () {
    late List<String> deletedOrderIds;
    late List<String> releasedTables;
    late List<String> fetchedDetailIds;
    late bool orderPresent;

    setUp(() {
      deletedOrderIds = [];
      releasedTables = [];
      fetchedDetailIds = [];
      orderPresent = true;
      OrderSqlite.instance.skipDbOpenForTest = true;
      SocketService.instance.skipConnectionForTest = true;
      SharedPreferences.setMockInitialValues({'business_id': '100'});
      CashFloatService.instance.isOpen.value = true;

      final client = MockClient((request) async {
        final path = request.url.path;

        if (path == '/api/orders' && request.method == 'GET') {
          return _jsonResp({
            'success': true,
            'orders': orderPresent
                ? [
                    _dineInKitchenOrder(
                      voidItems: [
                        {'product_name': 'Garlic Bread', 'quantity': 1},
                      ],
                    ),
                  ]
                : const [],
          });
        }

        if (path == '/api/orders/601' && request.method == 'GET') {
          fetchedDetailIds.add('601');
          return _jsonResp({'success': true, 'order': _dineInKitchenOrder()});
        }

        if (path == '/api/orders/601' && request.method == 'DELETE') {
          deletedOrderIds.add('601');
          orderPresent = false;
          return _jsonResp({'success': true, 'message': 'Deleted'});
        }

        if (path == '/api/tables/12/status' && request.method == 'PUT') {
          releasedTables.add('12');
          return _jsonResp({'success': true});
        }

        return _jsonResp({'success': false}, 404);
      });

      OrderService.instance.client = client;
      SettingsService.instance.client = client;
      FloorTableService.instance.client = client;
    });

    tearDown(() {
      OrderSqlite.instance.skipDbOpenForTest = false;
      SocketService.instance.skipConnectionForTest = false;
      CashFloatService.instance.isOpen.value = false;
      OrderService.instance.client = http.Client();
      SettingsService.instance.client = http.Client();
      FloorTableService.instance.client = http.Client();
    });

    testWidgets(
      'positions Void at bottom-left, Total Amount left of Complete Order, and Void executes Dine-In void flow',
      (tester) async {
        tester.view.devicePixelRatio = 1.0;
        tester.view.physicalSize = const Size(1400, 900);
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await tester.pumpWidget(
          const MaterialApp(home: Scaffold(body: KitchenInScreen())),
        );
        await tester.pumpAndSettle();

        final voidBtn = find.byKey(const ValueKey('kitchen_in_void_btn_601'));
        final completeBtn = find.byKey(const ValueKey('kitchen_in_complete_btn_601'));
        final totalLabel = find.text('Total Amount');

        expect(voidBtn, findsOneWidget);
        expect(completeBtn, findsOneWidget);
        expect(totalLabel, findsOneWidget);

        final voidRect = tester.getRect(voidBtn);
        final totalRect = tester.getRect(totalLabel);
        final completeRect = tester.getRect(completeBtn);

        // Void on bottom-left, Total Amount immediately left of Complete Order,
        // Complete Order at bottom-right.
        expect(voidRect.left, lessThan(100));
        expect(voidRect.left, lessThan(totalRect.left));
        expect(totalRect.right, lessThan(completeRect.left));
        expect(completeRect.right, greaterThan(1340));

        // Tapping Void opens the Dine-In confirmation dialog including voided summary
        await tester.tap(voidBtn);
        await tester.pumpAndSettle();
        expect(find.text('Void Order'), findsNWidgets(2)); // title + confirm CTA
        expect(
          find.text('Are you sure you want to void this order for T-05?'),
          findsOneWidget,
        );
        expect(find.text('Garlic Bread'), findsOneWidget);

        // Cancel leaves order untouched
        await tester.tap(find.text('Cancel'));
        await tester.pumpAndSettle();
        expect(deletedOrderIds, isEmpty);
        expect(find.text('ORD-600001'), findsOneWidget);

        // Confirm Void Order executes Dine-In Void: fetches full order, deletes order, releases table
        await tester.tap(voidBtn);
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(ElevatedButton, 'Void Order'));
        await tester.pumpAndSettle();

        expect(fetchedDetailIds, ['601']);
        expect(deletedOrderIds, ['601']);
        expect(releasedTables, ['12']);
        expect(find.text('ORD-600001'), findsNothing);
        expect(find.text('No Kitchen In Orders'), findsOneWidget);
      },
    );
  });

  group('KitchenInTScreen Void, Ready removal, and right-corner alignment', () {
    late String serverStatus;
    late bool orderExists;
    late List<String> deletedIds;
    late List<String> detailFetches;
    late List<String> statusUpdates;
    late List<String> ticketFetches;

    setUp(() {
      serverStatus = OrderService.statusPending;
      orderExists = true;
      deletedIds = [];
      detailFetches = [];
      statusUpdates = [];
      ticketFetches = [];
      OrderSqlite.instance.skipDbOpenForTest = true;
      SocketService.instance.skipConnectionForTest = true;
      SharedPreferences.setMockInitialValues({'business_id': '100'});
      CashFloatService.instance.isOpen.value = true;

      final client = MockClient((request) async {
        final path = request.url.path;

        if (path == '/api/kitchen-tickets') {
          ticketFetches.add(request.url.query);
          return _jsonResp({'success': true, 'tickets': const []});
        }

        if (path == '/api/orders' && request.method == 'GET') {
          final wanted = request.url.queryParameters['status'] ?? '';
          return _jsonResp({
            'success': true,
            'orders': (orderExists && wanted == serverStatus)
                ? [_quickSaleOrder(status: serverStatus)]
                : const [],
          });
        }

        if (path == '/api/orders/501' && request.method == 'GET') {
          detailFetches.add('501');
          return _jsonResp({
            'success': true,
            'order': _quickSaleOrder(status: serverStatus),
          });
        }

        if (path == '/api/orders/501/status' && request.method == 'PUT') {
          statusUpdates.add(request.body);
          return _jsonResp({'success': true});
        }

        if (path == '/api/orders/501' && request.method == 'DELETE') {
          deletedIds.add('501');
          orderExists = false;
          return _jsonResp({'success': true, 'message': 'Deleted'});
        }

        return _jsonResp({'success': false}, 404);
      });

      OrderService.instance.client = client;
      SettingsService.instance.client = client;
    });

    tearDown(() {
      OrderSqlite.instance.skipDbOpenForTest = false;
      SocketService.instance.skipConnectionForTest = false;
      CashFloatService.instance.isOpen.value = false;
      OrderService.instance.client = http.Client();
      SettingsService.instance.client = http.Client();
    });

    testWidgets(
      'removes Ready button, aligns 10 min ago and dropdown to right corner, and places Void bottom-left / Total left of Complete Order',
      (tester) async {
        serverStatus = OrderService.statusKitchenIn;
        tester.view.devicePixelRatio = 1.0;
        tester.view.physicalSize = const Size(1400, 900);
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await tester.pumpWidget(
          const MaterialApp(home: Scaffold(body: KitchenInTScreen())),
        );
        await tester.pumpAndSettle();

        // Ready button is completely removed & kitchen tickets query is not needed
        expect(find.widgetWithText(ElevatedButton, 'Ready'), findsNothing);
        expect(find.text('Ready'), findsNothing);
        expect(ticketFetches, isEmpty);

        // Right-corner header alignment: '10 min ago' (elapsed) & expand dropdown sit
        // right next to the card's right edge rather than floating mid-row.
        final elapsedFinder = find.textContaining('min ago');
        final expandFinder = find.byKey(const ValueKey('kitchen_in_t_expand_btn_501'));
        expect(elapsedFinder, findsOneWidget);
        expect(expandFinder, findsOneWidget);

        final elapsedRect = tester.getRect(elapsedFinder);
        final expandRect = tester.getRect(expandFinder);
        expect(elapsedRect.right, lessThan(expandRect.left));
        // Card padding = 20px each side + header horizontal padding = 16px => expand right ~ 1400 - 36 = 1364
        expect(expandRect.right, greaterThan(1340));
        expect((elapsedRect.center.dy - expandRect.center.dy).abs(), lessThanOrEqualTo(2.0));

        // Footer alignment: Void at bottom-left, Total Amount left of Complete Order,
        // Complete Order at bottom-right.
        final voidRect = tester.getRect(
          find.byKey(const ValueKey('kitchen_in_t_void_btn_501')),
        );
        final totalRect = tester.getRect(find.text('Total Amount'));
        final completeRect = tester.getRect(
          find.byKey(const ValueKey('kitchen_in_t_complete_btn_501')),
        );

        expect(voidRect.left, lessThan(100));
        expect(voidRect.right, lessThan(totalRect.left));
        expect(totalRect.right, lessThan(completeRect.left));
        expect(completeRect.right, greaterThan(1340));
      },
    );

    testWidgets(
      'Pending ticket: Void directly deletes order/ticket without Dine-In Void dialog or kitchen move',
      (tester) async {
        serverStatus = OrderService.statusPending;
        tester.view.devicePixelRatio = 1.0;
        tester.view.physicalSize = const Size(1400, 900);
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await tester.pumpWidget(
          const MaterialApp(home: Scaffold(body: KitchenInTScreen())),
        );
        await tester.pumpAndSettle();

        final voidBtn = find.byKey(const ValueKey('kitchen_in_t_void_btn_501'));
        expect(voidBtn, findsOneWidget);

        await tester.tap(voidBtn);
        await tester.pumpAndSettle();

        // No confirmation popup (not executing Dine-In Void), no GET detail fetch,
        // no accidental _moveToKitchen trigger — directly deleted!
        expect(find.text('Void Order'), findsNothing);
        expect(detailFetches, isEmpty);
        expect(statusUpdates, isEmpty);
        expect(deletedIds, ['501']);
        expect(find.text('ORD-500001'), findsNothing);
        expect(find.text('No Quick Sale Tickets'), findsOneWidget);
      },
    );

    testWidgets(
      'KitchenIn ticket: Void executes Dine-In table-cart Void flow (confirm dialog + full fetch + delete)',
      (tester) async {
        serverStatus = OrderService.statusKitchenIn;
        tester.view.devicePixelRatio = 1.0;
        tester.view.physicalSize = const Size(1400, 900);
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await tester.pumpWidget(
          const MaterialApp(home: Scaffold(body: KitchenInTScreen())),
        );
        await tester.pumpAndSettle();

        final voidBtn = find.byKey(const ValueKey('kitchen_in_t_void_btn_501'));
        await tester.tap(voidBtn);
        await tester.pumpAndSettle();

        // Opens Dine-In Void confirmation dialog first
        expect(find.text('Void Order'), findsNWidgets(2));
        expect(find.text('Are you sure you want to void this order?'), findsOneWidget);
        expect(deletedIds, isEmpty);

        await tester.tap(find.widgetWithText(ElevatedButton, 'Void Order'));
        await tester.pumpAndSettle();

        expect(detailFetches, ['501']);
        expect(deletedIds, ['501']);
        expect(find.text('ORD-500001'), findsNothing);
        expect(find.text('No Quick Sale Tickets'), findsOneWidget);
      },
    );
  });
}
