import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:flutter_frontend/constants/app_constants.dart';
import 'package:flutter_frontend/data/order_sqlite.dart';
import 'package:flutter_frontend/services/app_mode_controller.dart';
import 'package:flutter_frontend/services/business_module_service.dart';
import 'package:flutter_frontend/services/offline_sync_service.dart';
import 'package:flutter_frontend/services/socket_service.dart';
import 'package:flutter_frontend/widgets/offline_sync_conflict_dialog.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues({
      AppConstants.prefToken: 'test-token',
      AppConstants.prefUser: jsonEncode({
        'id': 1,
        'business_id': '686',
        'username': 'primary',
        'role': 'Admin',
      }),
    });
    await AppModeController.instance.setOfflineMode();
    OfflineSyncService.instance.stopAutoSwitchMonitorForTest();
  });

  tearDown(() async {
    await AppModeController.instance.setOnlineMode();
    OfflineSyncService.instance.client = http.Client();
    BusinessModuleService.instance.client = http.Client();
  });

  test('Offline new table order with negative IDs (-1, -2) reopens with all items', () async {
    await OrderSqlite.instance.saveOfflineOrder({
      'id': -1,
      'order_id': -1,
      'business_id': '686',
      'location_id': 1,
      'table_id': 77,
      'table_name': 'Table 77',
      'order_type': 'DineIn',
      'order_status': 'KitchenIn',
      'items': [
        {'product_id': 1, 'product_name': 'Burger', 'quantity': 2, 'price': 100.0},
      ],
      'grand_total': 200.0,
    });

    await OrderSqlite.instance.saveOfflineOrder({
      'id': -2,
      'order_id': -2,
      'business_id': '686',
      'location_id': 1,
      'table_id': 78,
      'table_name': 'Table 78',
      'order_type': 'DineIn',
      'order_status': 'KitchenIn',
      'items': [
        {'product_id': 2, 'product_name': 'Pizza', 'quantity': 1, 'price': 250.0},
        {'product_id': 3, 'product_name': 'Cola', 'quantity': 2, 'price': 50.0},
      ],
      'grand_total': 350.0,
    });

    final t78 = await OrderSqlite.instance.getActiveOrderForTable(
      78,
      businessId: '686',
    );
    expect(t78, isNotNull);
    expect(t78!['id'], -2);
    final items = t78['items'] as List;
    expect(items.length, 2);
    expect((items[0] as Map)['product_name'], 'Pizza');
  });

  test('Offline Mode blocks health checks, auto-switch timer, socket connect, and module refresh when Automatic Switch is OFF', () async {
    int apiCalls = 0;
    final countingClient = MockClient((req) async {
      apiCalls++;
      return http.Response('{"ok":true,"success":true}', 200);
    });
    OfflineSyncService.instance.client = countingClient;
    BusinessModuleService.instance.client = countingClient;

    final healthy = await OfflineSyncService.instance.checkBackendHealth();
    expect(healthy, isFalse);

    OfflineSyncService.instance.applyAutoSwitchConfig(
      enabled: false,
      intervalSeconds: 30,
    );
    expect(OfflineSyncService.instance.isAutoSwitchMonitorRunning, isFalse);
    await OfflineSyncService.instance.runAutoSwitchTickForTest();

    await BusinessModuleService.instance.refreshFromBackend('686', locationId: 1);
    await SocketService.instance.connect();

    expect(SocketService.instance.isConnected, isFalse);
    expect(apiCalls, 0);
  });

  testWidgets('OfflineSyncConflictDialog shows all 3 resolution options and exact merged count', (tester) async {
    OrderConflictResolution? chosen;
    final conflict = OfflineOmittedOrderInfo(
      clientOrderUuid: 'uuid-conflict-1',
      orderNumber: 'OFF-T1-00001',
      tableId: 5,
      tableName: 'Table 5',
      occupiedByOrder: 'ORD-501',
      error: 'Order was updated by Sub-Terminal.',
      serverOrderId: 501,
      serverOrder: {
        'id': 501,
        'order_number': 'ORD-501',
        'grand_total': 600.0,
        'last_terminal_name': 'Waiter Tab 1',
        'items': const [],
      },
      primaryOrder: {
        'id': -5,
        'grand_total': 800.0,
        'items': const [],
      },
      primaryItemCount: 4,
      subItemCount: 4,
      mergedItemCount: 6,
      primaryAddedItems: const [
        {'product_name': 'Pizza', 'quantity': 1},
        {'product_name': 'Juice', 'quantity': 1},
      ],
      subAddedItems: const [
        {'product_name': 'Soup', 'quantity': 1},
        {'product_name': 'Tea', 'quantity': 1},
      ],
    );

    Future<void> openAndTap(Key key) async {
      await tester.tap(find.text('OpenConflict'));
      await tester.pumpAndSettle();
      expect(find.text('Order Conflict Detected'), findsOneWidget);
      expect(find.text('Merge Orders (6 products)'), findsOneWidget);
      expect(find.text('Accept Sub-Terminal (4)'), findsOneWidget);
      expect(find.text('Accept Primary (4)'), findsOneWidget);
      await tester.tap(find.byKey(key));
      await tester.pumpAndSettle();
    }

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => ElevatedButton(
              onPressed: () async {
                chosen = await OfflineSyncConflictDialog.show(
                  context,
                  conflict: conflict,
                  index: 1,
                  total: 1,
                );
              },
              child: const Text('OpenConflict'),
            ),
          ),
        ),
      ),
    );

    await openAndTap(const Key('conflict_merge_btn'));
    expect(chosen, OrderConflictResolution.merge);

    await openAndTap(const Key('conflict_accept_sub_btn'));
    expect(chosen, OrderConflictResolution.acceptSub);

    await openAndTap(const Key('conflict_accept_primary_btn'));
    expect(chosen, OrderConflictResolution.acceptPrimary);
  });

  test('resolveSyncConflict calls backend endpoint and persists resolved order locally', () async {
    final conflict = OfflineOmittedOrderInfo(
      clientOrderUuid: 'uuid-res-1',
      orderNumber: 'OFF-T1-00009',
      tableId: 9,
      tableName: 'Table 9',
      occupiedByOrder: 'ORD-900',
      error: 'Conflict detected.',
      serverOrderId: 900,
      serverOrder: {'id': 900, 'order_number': 'ORD-900', 'items': const []},
      primaryOrder: {'id': -9, 'items': const []},
    );

    OfflineSyncService.instance.client = MockClient((req) async {
      expect(req.url.path, '/api/orders/resolve-sync-conflict');
      final body = jsonDecode(req.body) as Map<String, dynamic>;
      expect(body['resolution'], 'merge');
      expect(body['server_order_id'], 900);
      return http.Response(
        jsonEncode({
          'success': true,
          'resolution': 'merge',
          'server_order_id': 900,
          'order_number': 'ORD-900',
          'order': {
            'id': 900,
            'order_number': 'ORD-900',
            'business_id': '686',
            'location_id': 1,
            'table_id': 9,
            'order_type': 'DineIn',
            'order_status': 'KitchenIn',
            'items': [
              {'product_id': 1, 'product_name': 'Merged Item', 'quantity': 10, 'price': 100.0},
            ],
          },
        }),
        200,
      );
    });

    final res = await OfflineSyncService.instance.resolveSyncConflict(
      conflict: conflict,
      resolution: OrderConflictResolution.merge,
    );
    expect(res['success'], isTrue);
    final active = await OrderSqlite.instance.getActiveOrderForTable(
      9,
      businessId: '686',
    );
    expect(active?['id'], 900);
    expect((active?['items'] as List).length, 1);
  });

  test('saveOrderFromMap preserves pending offline edits unless forceOverwriteUnsynced is true', () async {
    await OrderSqlite.instance.saveOfflineOrder(
      {
        'id': 777,
        'server_order_id': 777,
        'order_number': 'ORD-777',
        'business_id': '100',
        'table_id': 15,
        'table_name': 'Table 15',
        'order_type': 'DineIn',
        'order_status': 'KitchenIn',
        'grand_total': 600.0,
        'items': [
          {'product_id': 1, 'product_name': 'Base', 'quantity': 4, 'price': 100.0},
          {'product_id': 2, 'product_name': 'Offline Extra', 'quantity': 2, 'price': 100.0},
        ],
      },
      syncStatus: 'pending',
    );

    // Server refresh snapshot must NOT wipe pending offline edits
    await OrderSqlite.instance.saveOrderFromMap({
      'id': 777,
      'order_number': 'ORD-777',
      'business_id': '100',
      'table_id': 15,
      'table_name': 'Table 15',
      'order_type': 'DineIn',
      'order_status': 'KitchenIn',
      'grand_total': 400.0,
      'sync_status': 'synced',
      'items': [
        {'product_id': 1, 'product_name': 'Base', 'quantity': 4, 'price': 100.0},
      ],
    });

    final preserved = await OrderSqlite.instance.getActiveOrderForTable(15, businessId: '100');
    expect(preserved?['sync_status'], 'pending');
    expect((preserved?['items'] as List).length, 2);

    // Explicit resolution overwrite updates cleanly
    await OrderSqlite.instance.saveOrderFromMap(
      {
        'id': 777,
        'order_number': 'ORD-777',
        'business_id': '100',
        'table_id': 15,
        'table_name': 'Table 15',
        'order_type': 'DineIn',
        'order_status': 'KitchenIn',
        'grand_total': 1400.0,
        'sync_status': 'synced',
        'items': [
          {'product_id': 1, 'product_name': 'Base', 'quantity': 8, 'price': 100.0},
          {'product_id': 2, 'product_name': 'Offline Extra', 'quantity': 2, 'price': 100.0},
          {'product_id': 3, 'product_name': 'Sub Extra', 'quantity': 4, 'price': 100.0},
        ],
      },
      forceOverwriteUnsynced: true,
    );
    final updated = await OrderSqlite.instance.getActiveOrderForTable(15, businessId: '100');
    expect(updated?['sync_status'], 'synced');
    expect((updated?['items'] as List).length, 3);
  });
}
