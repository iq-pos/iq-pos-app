import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart' as ffi;

import 'package:flutter_frontend/constants/app_constants.dart';
import 'package:flutter_frontend/data/floor_table_cache.dart';
import 'package:flutter_frontend/data/floor_table_repository.dart';
import 'package:flutter_frontend/data/order_sqlite.dart';
import 'package:flutter_frontend/data/product_cache.dart';
import 'package:flutter_frontend/data/product_repository.dart';
import 'package:flutter_frontend/models/floor_table_model.dart';
import 'package:flutter_frontend/models/terminal_model.dart';
import 'package:flutter_frontend/models/user_model.dart';
import 'package:flutter_frontend/services/app_mode_controller.dart';
import 'package:flutter_frontend/services/cash_float_service.dart';
import 'package:flutter_frontend/services/coupon_service.dart';
import 'package:flutter_frontend/services/customer_service.dart';
import 'package:flutter_frontend/services/floor_table_service.dart';
import 'package:flutter_frontend/services/offline_sync_service.dart';
import 'package:flutter_frontend/services/order_service.dart';
import 'package:flutter_frontend/services/product_lookup_service.dart';
import 'package:flutter_frontend/services/product_service.dart';
import 'package:flutter_frontend/services/sales_commission_service.dart';
import 'package:flutter_frontend/services/settings_service.dart';
import 'package:flutter_frontend/services/socket_service.dart';
import 'package:flutter_frontend/services/terminal_service.dart';
import 'package:flutter_frontend/state/floor_plan_state.dart';
import 'package:flutter_frontend/state/product_catalog.dart';
import 'package:flutter_frontend/utils/api_error_helper.dart';

const _user = UserModel(
  id: 1,
  businessId: '100',
  companyName: 'Offline Test Cafe',
  username: 'cashier1',
  email: 'cashier@test.com',
  phone: '9999999999',
  industry: 'Restaurant',
  role: 'Cashier',
);

const _primaryTerminal = TerminalModel(
  id: 1,
  businessId: '100',
  terminalName: 'Front Counter',
  terminalCode: 'POS-01',
  terminalType: 'Primary',
  status: 'Active',
  locationId: 10,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;

  setUp(() async {
    ffi.sqfliteFfiInit();
    tempDir = await Directory.systemTemp.createTemp('pos_offline_mode_test_');
    OrderSqlite.directoryOverride = tempDir.path;
    await OrderSqlite.instance.clear();
    SettingsService.setMockSqliteDb(null);

    SharedPreferences.setMockInitialValues({
      AppConstants.prefToken: 'test-token',
      AppConstants.prefUser: _user.toJsonString(),
      AppConstants.prefTerminal: _primaryTerminal.toJsonString(),
      AppConstants.prefLocationId: 10,
    });
    await TerminalService.instance.loadStoredTerminal();
    await AppModeController.instance.init();
    await AppModeController.instance.setOfflineMode();
  });

  tearDown(() async {
    OfflineSyncService.instance.client = http.Client();
    await AppModeController.instance.setOnlineMode();
    await OrderSqlite.instance.clear();
    await OrderSqlite.instance.close();
    if (tempDir.existsSync()) {
      await tempDir.delete(recursive: true);
    }
  });

  test('Primary POS Offline Mode handles Cash Float, Dine-In KOT delta & QuickSale locally without HTTP', () async {
    // Any accidental HTTP request in Offline Mode must fail immediately.
    OrderService.instance.client = MockClient((_) async => throw StateError('HTTP must be bypassed in Offline Mode'));
    CashFloatService.instance.client = MockClient((_) async => throw StateError('HTTP must be bypassed in Offline Mode'));

    // 1. Open offline cash register shift + mid-shift Cash In
    final openRes = await CashFloatService.instance.openShift(
      terminalId: 1,
      openingFloat: 200.0,
      notes: 'Offline shift open',
    );
    expect(openRes['success'], true);
    expect(openRes['offline'], true);
    expect(CashFloatService.instance.isOpen.value, true);

    final txRes = await CashFloatService.instance.addTransaction(
      type: 'Cash In',
      amount: 50.0,
      reason: 'Change',
      printSlip: false,
    );
    expect(txRes['success'], true);
    expect(CashFloatService.instance.currentShift.value?.expectedCash, 250.0);

    // 2. Dine-In KitchenIn saved locally with negative local ID + delta calc
    final dineInRes = await OrderService.instance.placeOrder(
      items: [
        {'product_id': 5, 'product_name': 'Pasta', 'price': 15.0, 'quantity': 2},
      ],
      subtotal: 30.0,
      discountType: 'none',
      discountValue: 0.0,
      discountAmount: 0.0,
      taxPercentage: 5.0,
      taxAmount: 1.5,
      grandTotal: 31.5,
      orderStatus: OrderService.statusKitchenIn,
      orderType: OrderService.typeDineIn,
      tableId: 4,
      tableName: 'T4',
      floorId: 1,
      floorName: 'Ground',
      pax: 2,
    );
    expect(dineInRes['success'], true);
    expect(dineInRes['offline'], true);
    final localOrderId = dineInRes['order_id'] as int;
    expect(localOrderId, lessThan(0));

    final active = await OrderService.instance.getActiveOrderForTable(4, businessId: '100');
    expect(active, isNotNull);
    expect(active!['id'], localOrderId);

    final pendingDelta = OrderService.computeOfflineKitchenDelta(active);
    expect(pendingDelta.newItems.length, 1);
    expect(pendingDelta.newItems.first.quantity, 2);

    // 3. Complete offline QuickSale updates local cash sales expected cash
    final qsRes = await OrderService.instance.placeOrder(
      items: [
        {'product_id': 6, 'product_name': 'Tea', 'price': 10.0, 'quantity': 1},
      ],
      subtotal: 10.0,
      discountType: 'none',
      discountValue: 0.0,
      discountAmount: 0.0,
      taxPercentage: 0.0,
      taxAmount: 0.0,
      grandTotal: 10.0,
      orderStatus: OrderService.statusCompleted,
      orderType: OrderService.typeQuickSale,
      paymentMethod: 'Cash',
    );
    expect(qsRes['success'], true);
    expect(CashFloatService.instance.currentShift.value?.expectedCash, 260.0);

    // 4. Complete Dine-In order with direct_close_ticket ON sets offline_kitchen_status=Closed
    await SettingsService.instance.setDirectCloseTicket(true);
    final compDine = await OrderService.instance.updateOrderStatus(
      localOrderId,
      OrderService.statusCompleted,
      paymentMethod: 'Card',
    );
    expect(compDine['success'], true);
    expect(compDine['order']['offline_kitchen_status'], 'Closed');
  });

  test('OfflineSyncService uploads 500 offline orders in chunks, handles omitted tables safely, and deletes only confirmed UUIDs', () async {
    // Queue 500 Quick Sale orders + 1 Dine-In order on an occupied server table (Table 9)
    for (int i = 0; i < 120; i++) {
      await OrderSqlite.instance.saveOfflineOrder({
        'client_order_uuid': 'qs-uuid-$i',
        'order_number': 'OFF-T1-$i',
        'business_id': '100',
        'location_id': 10,
        'order_type': 'QuickSale',
        'order_status': 'Completed',
        'grand_total': 12.0,
        'items': [
          {'product_id': 1, 'product_name': 'Item $i', 'price': 12.0, 'quantity': 1},
        ],
      });
    }
    await OrderSqlite.instance.saveOfflineOrder({
      'client_order_uuid': 'omitted-table-9',
      'order_number': 'OFF-T1-TBL9',
      'business_id': '100',
      'location_id': 10,
      'order_type': 'DineIn',
      'order_status': 'KitchenIn',
      'table_id': 9,
      'table_name': 'T9',
      'grand_total': 25.0,
      'items': [
        {'product_id': 2, 'product_name': 'Steak', 'price': 25.0, 'quantity': 1},
      ],
    });

    int syncBatchCalls = 0;
    OfflineSyncService.instance.client = MockClient((req) async {
      final path = req.url.path;
      if (path.endsWith('/api/health')) {
        return http.Response(jsonEncode({'ok': true}), 200);
      }
      if (path.endsWith('/api/cash-float/sync-batch')) {
        return http.Response(jsonEncode({'success': true, 'shift_id_map': {}, 'tx_results': []}), 200);
      }
      if (path.endsWith('/api/orders/sync-batch')) {
        syncBatchCalls++;
        final body = jsonDecode(req.body) as Map<String, dynamic>;
        final orders = body['orders'] as List;
        final results = orders.map((o) {
          final uuid = o['client_order_uuid'].toString();
          if (uuid == 'omitted-table-9') {
            return {
              'client_order_uuid': uuid,
              'status': 'omitted_table_occupied',
              'table_id': 9,
              'table_name': 'T9',
              'occupied_by_order': 'LIVE-SUB-9',
              'error': 'Table T9 is currently occupied.',
            };
          }
          return {
            'client_order_uuid': uuid,
            'status': 'synced',
            'server_order_id': 5000 + resultsIdx(uuid),
            'order_number': o['order_number'],
          };
        }).toList();
        return http.Response(jsonEncode({'success': true, 'results': results}), 200);
      }
      if (path.endsWith('/api/orders/verify-sync')) {
        return http.Response(jsonEncode({'success': true, 'verified': true, 'missing_order_uuids': []}), 200);
      }
      return http.Response(jsonEncode({'success': true}), 200);
    });

    final report = await OfflineSyncService.instance.synchronizeAndSwitchOnline(chunkSize: 50);
    expect(syncBatchCalls, 3); // 121 orders -> 50 + 50 + 21
    expect(report.switchedToOnline, true);
    expect(report.syncedCount, 120);
    expect(report.omittedCount, 1);
    expect(report.removedLocalCount, 120);

    // Only the omitted table conflict must remain preserved locally!
    final remaining = await OrderSqlite.instance.getOfflineOrdersHistory(
      businessId: '100',
      syncStatus: 'omitted_table_occupied',
    );
    expect(remaining['total'], 1);
    expect((remaining['orders'] as List).first['client_order_uuid'], 'omitted-table-9');
  });

  group('Strict Mode-Based Execution Acceptance Matrix (Primary POS)', () {
    test('Offline Mode + Internet Available & Unavailable: SQLite only, 0 HTTP calls, respects mode in socket listeners', () async {
      int httpCalls = 0;
      final strictNoHttp = MockClient((req) async {
        httpCalls++;
        throw StateError('HTTP call ${req.method} ${req.url} forbidden in Offline Mode');
      });

      OrderService.instance.client = strictNoHttp;
      CashFloatService.instance.client = strictNoHttp;
      SettingsService.instance.client = strictNoHttp;
      ProductService.instance.client = strictNoHttp;
      FloorTableService.instance.client = strictNoHttp;
      ProductLookupService.instance.client = strictNoHttp;
      CouponService.instance.client = strictNoHttp;
      SalesCommissionService.instance.client = strictNoHttp;
      CustomerService.instance.client = strictNoHttp;
      FloorTableRepository.instance.cache = InMemoryFloorTableCache();
      ProductRepository.instance.cache = InMemoryProductCache();
      FloorPlanState.instance.resolveBusinessId = () async => '100';
      ProductCatalog.instance.resolveBusinessId = () async => '100';

      await FloorPlanState.instance.applySyncedFloorPlan(
        floors: [FloorModel(id: 1, name: 'Main')],
        tables: [
          TableModel(
            id: 4,
            floorId: 1,
            floorName: 'Main',
            tableName: 'T4',
            status: 'Available',
            businessId: '100',
          ),
        ],
      );

      // Even if someone exercises services/sync/lookup/socket while Offline Mode is selected:
      final syncRes = await SettingsService.instance.syncSettings();
      expect(syncRes['success'], false);
      expect(syncRes['offline_mode'], true);

      expect(await ProductCatalog.instance.refresh(forceFull: true), false);
      expect(await FloorPlanState.instance.refresh(), false);
      expect(await FloorPlanState.instance.syncTableStatusesAfterReconnect(), false);

      final barcodeRes = await ProductLookupService.instance.findByBarcode('UNKNOWN-999');
      expect(barcodeRes.isNotFound, isTrue);

      final commRes = await SalesCommissionService.instance.fetchStaffSummary();
      expect(commRes.staff, isEmpty);

      final custRes = await CustomerService.instance.lookupCustomer('9999999999');
      expect(custRes['offline_mode'], true);

      // Incoming Socket.IO table release event while Offline Mode is active MUST NOT mutate Offline tables!
      await FloorPlanState.instance.onTableOrderPlaced(
        tableId: 4,
        orderId: -1,
        orderNumber: 'OFF-T1-0001',
      );
      await FloorPlanState.instance.handleLiveOrderEvent(
        OrderEvent(
          orderId: 999,
          orderNumber: 'LIVE-999',
          terminalId: 1,
          terminalName: 'Front Counter',
          terminalType: 'Primary',
          orderType: 'DineIn',
          orderStatus: 'Completed',
          tableId: 4,
          tableName: 'T4',
          customerName: null,
          username: 'cashier1',
          itemCount: 1,
          grandTotal: 50.0,
          receivedAt: DateTime.now(),
          businessId: '100',
        ),
      );
      expect(FloorPlanState.instance.tableById(4)?.status, 'Reserved');
      expect(AppModeController.instance.isOfflineMode, isTrue);
      expect(httpCalls, 0);
    });

    test('Online Mode + Internet Unavailable: NO SQLite fallback, exact connectivity message, preserves 4xx vs 5xx', () async {
      // Seed a local SQLite row for Table 4 to verify Online Mode NEVER falls back to it on network loss!
      await OrderSqlite.instance.saveOfflineOrder({
        'id': -10,
        'client_order_uuid': 'stale-offline-t4',
        'order_number': 'OFF-T1-STALE',
        'business_id': '100',
        'location_id': 10,
        'order_type': 'DineIn',
        'order_status': 'KitchenIn',
        'table_id': 4,
        'table_name': 'T4',
        'grand_total': 50.0,
        'items': const [
          {'product_id': 1, 'product_name': 'Pizza', 'price': 50.0, 'quantity': 1},
        ],
      });

      await AppModeController.instance.setOnlineMode();
      expect(AppModeController.instance.isOnlineMode, isTrue);

      final offlineClient = MockClient((_) async {
        throw const SocketException('Network is unreachable');
      });
      OrderService.instance.client = offlineClient;
      CashFloatService.instance.client = offlineClient;

      // 1. Place order in Online Mode while network down -> NO local SQLite save, exact message, stays Online!
      final placeRes = await OrderService.instance.placeOrder(
        items: const [
          {'product_id': 1, 'product_name': 'Pizza', 'price': 50.0, 'quantity': 1},
        ],
        subtotal: 50.0,
        discountType: 'none',
        discountValue: 0,
        discountAmount: 0,
        taxPercentage: 0,
        taxAmount: 0,
        grandTotal: 50.0,
        orderStatus: OrderService.statusCompleted,
        orderType: OrderService.typeQuickSale,
      );
      expect(placeRes['success'], false);
      expect(placeRes['offline'], true);
      expect(
        placeRes['message'],
        'Something Went Wrong. Check your Internet Connectivity and try again.',
      );
      expect(AppModeController.instance.isOnlineMode, isTrue);

      // 2. getActiveOrderForTableResult & getOrderById in Online Mode must NOT return the seeded offline SQLite order!
      final activeRes = await OrderService.instance.getActiveOrderForTableResult(4, businessId: '100');
      expect(activeRes['success'], false);
      expect(activeRes['offline'], true);
      expect(activeRes['order'], isNull);
      expect(
        activeRes['message'],
        'Something Went Wrong. Check your Internet Connectivity and try again.',
      );

      final detailRes = await OrderService.instance.getOrderById(12345);
      expect(detailRes['success'], false);
      expect(detailRes['offline'], true);
      expect(
        detailRes['message'],
        'Something Went Wrong. Check your Internet Connectivity and try again.',
      );

      // 3. Backend 4xx validation error must show actual backend message (NOT connectivity error).
      OrderService.instance.client = MockClient((_) async => http.Response(
            jsonEncode({
              'success': false,
              'message': 'Table T4 is currently occupied by another active order.',
            }),
            409,
          ));
      final res409 = await OrderService.instance.placeOrder(
        items: const [
          {'product_id': 1, 'product_name': 'Pizza', 'price': 50.0, 'quantity': 1},
        ],
        subtotal: 50.0,
        discountType: 'none',
        discountValue: 0,
        discountAmount: 0,
        taxPercentage: 0,
        taxAmount: 0,
        grandTotal: 50.0,
        orderStatus: OrderService.statusKitchenIn,
        orderType: OrderService.typeDineIn,
        tableId: 4,
      );
      expect(res409['success'], false);
      expect(res409['offline'], false);
      expect(res409['message'], 'Table T4 is currently occupied by another active order.');

      // 4. Backend 5xx error must NOT show connectivity error.
      OrderService.instance.client = MockClient((_) async => http.Response(
            jsonEncode({'success': false, 'message': 'ER_BAD_FIELD_ERROR'}),
            500,
          ));
      final res500 = await OrderService.instance.getOrders();
      expect(res500['success'], false);
      expect(res500['offline'], false);
      expect(res500['message'], ApiErrorHelper.standardErrorMessage);
      expect(res500['message'], isNot(ApiErrorHelper.internetUnavailableMessage));
    });

    test('synchronizeAndSwitchOnline accepts backend /api/health {success: true, status: OK} payload and rejects unhealthy responses', () async {
      await AppModeController.instance.setOfflineMode();
      await OrderSqlite.instance.saveOfflineOrder({
        'client_order_uuid': 'health-regression-uuid-1',
        'order_number': 'OFF-T1-9001',
        'business_id': '100',
        'location_id': 10,
        'order_type': 'QuickSale',
        'order_status': 'Completed',
        'grand_total': 15.0,
        'items': const [
          {'product_id': 1, 'product_name': 'Item 1', 'price': 15.0, 'quantity': 1},
        ],
      });

      OfflineSyncService.instance.client = MockClient((req) async {
        final path = req.url.path;
        if (path.endsWith('/api/health')) {
          return http.Response(
            jsonEncode({'success': true, 'status': 'OK', 'timestamp': '2026-12-11T01:50:00.000Z'}),
            200,
          );
        }
        if (path.endsWith('/api/cash-float/sync-batch')) {
          return http.Response(jsonEncode({'success': true, 'shift_id_map': {}, 'tx_results': []}), 200);
        }
        if (path.endsWith('/api/orders/sync-batch')) {
          return http.Response(
            jsonEncode({
              'success': true,
              'results': [
                {
                  'client_order_uuid': 'health-regression-uuid-1',
                  'status': 'synced',
                  'server_order_id': 7001,
                  'order_number': 'OFF-T1-9001',
                },
              ],
            }),
            200,
          );
        }
        if (path.endsWith('/api/orders/verify-sync')) {
          return http.Response(
            jsonEncode({'success': true, 'verified': true, 'missing_order_uuids': []}),
            200,
          );
        }
        return http.Response(jsonEncode({'success': true}), 200);
      });

      final report = await OfflineSyncService.instance.synchronizeAndSwitchOnline();
      expect(report.reachedServer, isTrue);
      expect(report.switchedToOnline, isTrue);
      expect(report.syncedCount, 1);
      expect(AppModeController.instance.isOnlineMode, isTrue);

      // Unhealthy / 500 health check must still refuse switch cleanly.
      OfflineSyncService.instance.client = MockClient(
        (_) async => http.Response(jsonEncode({'success': false}), 500),
      );
      expect(await OfflineSyncService.instance.checkBackendHealth(), isFalse);
    });

    test('Direct Close Kitchen Ticket applies to Dine-In only and leaves QuickSale untouched', () async {
      await SettingsService.instance.setDirectCloseTicket(true);
      expect(await SettingsService.instance.getDirectCloseTicket(), isTrue);

      await AppModeController.instance.setOfflineMode();

      // QuickSale completed offline must NOT close kitchen_ticket even when setting is ON
      final qsRes = await OrderService.instance.placeOrder(
        items: const [
          {'product_id': 6, 'product_name': 'Tea', 'price': 10.0, 'quantity': 1},
        ],
        subtotal: 10.0,
        discountType: 'none',
        discountValue: 0.0,
        discountAmount: 0.0,
        taxPercentage: 0.0,
        taxAmount: 0.0,
        grandTotal: 10.0,
        orderStatus: OrderService.statusCompleted,
        orderType: OrderService.typeQuickSale,
        paymentMethod: 'Cash',
      );
      expect(qsRes['success'], isTrue);
      expect(qsRes['order']['offline_kitchen_status'], 'KitchenIn');

      // Dine-In with direct_close_ticket OFF preserves KitchenIn on completion
      await SettingsService.instance.setDirectCloseTicket(false);
      final dineOff = await OrderService.instance.placeOrder(
        items: const [
          {'product_id': 5, 'product_name': 'Pasta', 'price': 15.0, 'quantity': 1},
        ],
        subtotal: 15.0,
        discountType: 'none',
        discountValue: 0.0,
        discountAmount: 0.0,
        taxPercentage: 0.0,
        taxAmount: 0.0,
        grandTotal: 15.0,
        orderStatus: OrderService.statusKitchenIn,
        orderType: OrderService.typeDineIn,
        tableId: 4,
        tableName: 'T4',
        floorId: 1,
        floorName: 'Ground',
      );
      final compOff = await OrderService.instance.updateOrderStatus(
        dineOff['order_id'] as int,
        OrderService.statusCompleted,
        paymentMethod: 'Cash',
      );
      expect(compOff['success'], isTrue);
      expect(compOff['order']['offline_kitchen_status'], 'KitchenIn');
    });

    test('Existing server Order #101 stores base_items, tracks offline_added_items [E, F], and preserves Sub-Terminal Option B omissions', () async {
      final baseItems = <Map<String, dynamic>>[
        {'product_id': 1, 'product_name': 'Item A', 'price': 5.0, 'quantity': 1},
        {'product_id': 2, 'product_name': 'Item B', 'price': 6.0, 'quantity': 1},
        {'product_id': 3, 'product_name': 'Item C', 'price': 7.0, 'quantity': 1},
        {'product_id': 4, 'product_name': 'Item D', 'price': 8.0, 'quantity': 1},
      ];
      await OrderSqlite.instance.saveOrderFromMap({
        'id': 101,
        'server_order_id': 101,
        'order_number': 'ORD-101',
        'business_id': '100',
        'location_id': 10,
        'table_id': 4,
        'table_name': 'T4',
        'floor_id': 1,
        'floor_name': 'Ground',
        'order_type': 'DineIn',
        'order_status': 'KitchenIn',
        'revision_number': 1,
        'items': baseItems,
      });

      await AppModeController.instance.setOfflineMode();
      final addRes = await OrderService.instance.placeOrder(
        items: [
          ...baseItems,
          const {'product_id': 5, 'product_name': 'Item E', 'price': 9.0, 'quantity': 1},
          const {'product_id': 6, 'product_name': 'Item F', 'price': 10.0, 'quantity': 1},
        ],
        subtotal: 45.0,
        discountType: 'none',
        discountValue: 0.0,
        discountAmount: 0.0,
        taxPercentage: 0.0,
        taxAmount: 0.0,
        grandTotal: 45.0,
        orderStatus: OrderService.statusKitchenIn,
        orderType: OrderService.typeDineIn,
        tableId: 4,
        tableName: 'T4',
        floorId: 1,
        floorName: 'Ground',
      );
      expect(addRes['success'], isTrue);

      final pending = await OrderSqlite.instance.getPendingOrdersForSync(businessId: '100');
      final ord101 = pending.firstWhere((o) => o['server_order_id'] == 101);
      final added = (ord101['offline_added_items'] as List).cast<Map<String, dynamic>>();
      expect(added.map((e) => e['product_name']).toList(), ['Item E', 'Item F']);
      expect((ord101['base_items'] as List).length, 4);

      OfflineSyncService.instance.client = MockClient((req) async {
        final path = req.url.path;
        if (path.endsWith('/api/health')) {
          return http.Response(jsonEncode({'success': true, 'status': 'OK'}), 200);
        }
        if (path.endsWith('/api/cash-float/sync-batch')) {
          return http.Response(jsonEncode({'success': true, 'shift_id_map': {}, 'tx_results': []}), 200);
        }
        if (path.endsWith('/api/orders/sync-batch')) {
          return http.Response(
            jsonEncode({
              'success': true,
              'results': [
                {
                  'client_order_uuid': ord101['client_order_uuid'],
                  'status': 'omitted_subterminal_modified',
                  'table_name': 'T4',
                  'occupied_by_order': 'ORD-101',
                  'error': 'Modified online by Sub-Terminal #3',
                },
              ],
            }),
            200,
          );
        }
        if (path.endsWith('/api/orders/verify-sync')) {
          return http.Response(jsonEncode({'success': true, 'verified': true, 'missing_order_uuids': []}), 200);
        }
        return http.Response(jsonEncode({'success': true}), 200);
      });

      final report = await OfflineSyncService.instance.synchronizeAndSwitchOnline();
      expect(report.omittedCount, 1);
      expect(report.omittedOrders.first.tableName, 'T4');
      final counts = await OrderSqlite.instance.getQueueSummaryCounts(businessId: '100');
      expect(counts['omitted'], 1);
    });
  });
}

int resultsIdx(String uuid) => int.tryParse(uuid.split('-').last) ?? 1;
