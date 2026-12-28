import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart' as ffi;

import 'package:flutter_frontend/constants/app_constants.dart';
import 'package:flutter_frontend/constants/pos_sections.dart';
import 'package:flutter_frontend/data/floor_table_cache.dart';
import 'package:flutter_frontend/data/floor_table_repository.dart';
import 'package:flutter_frontend/data/order_sqlite.dart';
import 'package:flutter_frontend/data/product_cache.dart';
import 'package:flutter_frontend/data/product_repository.dart';
import 'package:flutter_frontend/models/business_module_config.dart';
import 'package:flutter_frontend/models/floor_table_model.dart';
import 'package:flutter_frontend/models/terminal_model.dart';
import 'package:flutter_frontend/models/user_model.dart';
import 'package:flutter_frontend/screens/dine_in_screen.dart';
import 'package:flutter_frontend/services/app_mode_controller.dart';
import 'package:flutter_frontend/services/business_module_service.dart';
import 'package:flutter_frontend/services/cash_float_service.dart';
import 'package:flutter_frontend/services/offline_sync_service.dart';
import 'package:flutter_frontend/services/order_service.dart';
import 'package:flutter_frontend/services/settings_service.dart';
import 'package:flutter_frontend/services/terminal_service.dart';
import 'package:flutter_frontend/state/floor_plan_state.dart';
import 'package:flutter_frontend/state/product_catalog.dart';
import 'package:flutter_frontend/widgets/app_header.dart';
import 'package:flutter_frontend/widgets/offline_mode_dialog.dart';
import 'package:flutter_frontend/widgets/sync_fly_overlay.dart';
import 'package:flutter_frontend/widgets/table_pax_selection_dialog.dart';

const _user = UserModel(
  id: 1,
  businessId: '100',
  companyName: 'Sync UX Cafe',
  username: 'cashier',
  email: 'cashier@test.com',
  phone: '9999999999',
  industry: 'Restaurant',
  role: 'Cashier',
);

const _terminal = TerminalModel(
  id: 1,
  businessId: '100',
  terminalName: 'Front POS',
  terminalCode: 'POS-01',
  terminalType: 'Primary',
  status: 'Active',
  locationId: 10,
);

Map<String, dynamic> _offlineOrder(String uuid, String numStr) => {
      'client_order_uuid': uuid,
      'offline_order_number': numStr,
      'business_id': '100',
      'location_id': 10,
      'terminal_id': 1,
      'order_type': 'QuickSale',
      'order_status': 'Completed',
      'requires_kitchen_prep': false,
      'offline_created_at': DateTime.utc(2026, 12, 28, 12, 0).toIso8601String(),
      'items': [
        {
          'product_id': 101,
          'product_name': 'Espresso',
          'quantity': 1,
          'price': 5.0,
          'total': 5.0,
        },
      ],
      'subtotal': 5.0,
      'grand_total': 5.0,
      'payable_amount': 5.0,
      'payment_method': 'Cash',
    };

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory tempDir;

  setUp(() async {
    ffi.sqfliteFfiInit();
    tempDir = await Directory.systemTemp.createTemp('pos_bg_sync_test_');
    OrderSqlite.directoryOverride = tempDir.path;
    await OrderSqlite.instance.clear();
    SettingsService.setMockSqliteDb(null);
    FloorTableRepository.instance.cache = InMemoryFloorTableCache();
    ProductRepository.instance.cache = InMemoryProductCache();
    BusinessModuleService.instance.setMockConfig(
      BusinessModuleConfig(
        businessId: '100',
        moduleDineIn: true,
        moduleQuickSale: true,
      ),
    );
    SharedPreferences.setMockInitialValues({
      AppConstants.prefToken: 'test-token',
      AppConstants.prefUser: _user.toJsonString(),
      AppConstants.prefTerminal: _terminal.toJsonString(),
      AppConstants.prefLocationId: 10,
    });
    await TerminalService.instance.loadStoredTerminal();
    await AppModeController.instance.init();
    await AppModeController.instance.setOfflineMode();
    AppModeController.instance.updateQueueCounts(
      pending: 0,
      omitted: 0,
      failed: 0,
      outOfStock: 0,
    );
    OfflineSyncService.instance.isSyncingNotifier.value = false;
    OfflineSyncService.instance.progressNotifier.value = null;
    OfflineSyncService.instance.completedReportNotifier.value = null;
    OfflineSyncService.instance.stopAutoSwitchMonitorForTest();
  });

  tearDown(() async {
    OfflineSyncService.instance.isSyncingNotifier.value = false;
    OfflineSyncService.instance.progressNotifier.value = null;
    OfflineSyncService.instance.completedReportNotifier.value = null;
    OfflineSyncService.instance.stopAutoSwitchMonitorForTest();
    OfflineSyncService.instance.client = http.Client();
    OrderService.instance.client = http.Client();
    SettingsService.instance.client = http.Client();
    CashFloatService.instance.client = http.Client();
    BusinessModuleService.instance.resetToDefault();
    FloorPlanState.instance.endSession();
    await ProductCatalog.instance.resetForTests();
    await AppModeController.instance.setOnlineMode();
    await OrderSqlite.instance.clear();
    await OrderSqlite.instance.close();
    if (tempDir.existsSync()) {
      try {
        tempDir.deleteSync(recursive: true);
      } catch (_) {}
    }
  });

  test('401/403 during sync-batch blocks Online switch and keeps offline queue safe',
      () async {
    await OrderSqlite.instance.saveOfflineOrder(
      _offlineOrder('uuid-auth-1', 'OFF-1'),
      syncStatus: 'pending',
    );

    OfflineSyncService.instance.client = MockClient((req) async {
      if (req.url.path.endsWith('/api/health')) {
        return http.Response(jsonEncode({'ok': true}), 200);
      }
      if (req.url.path.endsWith('/api/stocks/validate-offline-sync')) {
        return http.Response(jsonEncode({'success': true, 'results': []}), 200);
      }
      if (req.url.path.endsWith('/api/orders/sync-batch')) {
        return http.Response(
          jsonEncode({'success': false, 'message': 'Token expired (401)'}),
          401,
        );
      }
      return http.Response(jsonEncode({'success': true}), 200);
    });

    final report = await OfflineSyncService.instance.synchronizeAndSwitchOnline();

    expect(report.switchedToOnline, isFalse);
    expect(report.ok, isFalse);
    expect(report.message, contains('401'));
    expect(AppModeController.instance.isOfflineMode, isTrue);

    final failedRows = await OrderSqlite.instance.getPendingOrdersForSync(
      businessId: '100',
      statuses: const ['failed'],
    );
    expect(failedRows.length, 1);
    expect(failedRows.first['client_order_uuid'], 'uuid-auth-1');
  });

  test(
      'Quick Sale placed during active sync queues in SQLite (not live HTTP) and drains cleanly',
      () async {
    await OrderSqlite.instance.saveOfflineOrder(
      _offlineOrder('uuid-pass1', 'OFF-P1'),
      syncStatus: 'pending',
    );

    bool liveOrderHttpCalled = false;
    final uploadedUuids = <String>[];
    final progressTotals = <int>[];
    int batchCalls = 0;

    OrderService.instance.client = MockClient((req) async {
      liveOrderHttpCalled = true;
      return http.Response(jsonEncode({'success': true}), 200);
    });

    OfflineSyncService.instance.client = MockClient((req) async {
      if (req.url.path.endsWith('/api/health')) {
        return http.Response(jsonEncode({'ok': true}), 200);
      }
      if (req.url.path.endsWith('/api/stocks/validate-offline-sync')) {
        return http.Response(jsonEncode({'success': true, 'results': []}), 200);
      }
      if (req.url.path.endsWith('/api/orders/sync-batch')) {
        batchCalls++;
        final body = jsonDecode(req.body) as Map<String, dynamic>;
        final orders = (body['orders'] as List).cast<Map<String, dynamic>>();
        for (final o in orders) {
          uploadedUuids.add(o['client_order_uuid'].toString());
        }

        // During pass 1, simulate a Quick Sale checkout happening while syncing!
        if (batchCalls == 1) {
          expect(AppModeController.instance.isSyncing, isTrue);
          expect(AppModeController.instance.isLocalQueueMode, isTrue);
          final qsRes = await OrderService.instance.placeOrder(
            businessId: '100',
            items: [
              {
                'product_id': 101,
                'product_name': 'Mid-Sync Latte',
                'quantity': 1,
                'price': 6.0,
                'total': 6.0,
              },
            ],
            subtotal: 6.0,
            discountType: 'none',
            discountValue: 0.0,
            discountAmount: 0.0,
            taxPercentage: 0.0,
            taxAmount: 0.0,
            grandTotal: 6.0,
            orderStatus: OrderService.statusCompleted,
            orderType: OrderService.typeQuickSale,
          );
          expect(qsRes['offline'], isTrue);
        }

        return http.Response(
          jsonEncode({
            'success': true,
            'results': [
              for (int i = 0; i < orders.length; i++)
                {
                  'client_order_uuid': orders[i]['client_order_uuid'],
                  'status': 'synced',
                  'server_order_id': 500 + batchCalls * 10 + i,
                  'order_number': 'SRV-$batchCalls-$i',
                },
            ],
          }),
          200,
        );
      }
      if (req.url.path.endsWith('/api/orders/verify-sync')) {
        final body = jsonDecode(req.body) as Map<String, dynamic>;
        return http.Response(
          jsonEncode({
            'success': true,
            'missing_order_uuids': [],
            'verified_count': (body['client_order_uuids'] as List).length,
          }),
          200,
        );
      }
      return http.Response(jsonEncode({'success': true}), 200);
    });
    SettingsService.instance.client = MockClient(
      (_) async => http.Response(jsonEncode({'success': true, 'data': {}}), 200),
    );
    CashFloatService.instance.client = MockClient(
      (_) async => http.Response(jsonEncode({'success': true, 'data': null}), 200),
    );

    final report = await OfflineSyncService.instance.synchronizeAndSwitchOnline(
      onProgress: (p) {
        if (p.stage == 'orders') progressTotals.add(p.totalOrders);
      },
    );

    expect(liveOrderHttpCalled, isFalse);
    expect(report.switchedToOnline, isTrue);
    expect(report.syncedCount, 2);
    expect(report.remainingPendingCount, 0);
    expect(batchCalls, 2); // Pass 1 snapshot + quiet follow-up drain
    expect(uploadedUuids.toSet().length, 2);
    expect(progressTotals.first, 1); // Pass 1 stayed fixed at snapshot count 1
  });

  testWidgets('HeaderSyncButton renders idle, pending badge, spinning, and dismissible reopen modal',
      (tester) async {
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(1400, 800);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    int offlineHistoryOpens = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Column(
            children: [
              AppHeader(
                activeSection: PosSection.quickSale,
                onSectionSelected: (s) {
                  if (s == PosSection.offlineSalesHistory) offlineHistoryOpens++;
                },
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Idle state: always visible, target key mounted, tap opens "All data synced"
    expect(SyncOverlayController.isHeaderTargetMounted, isTrue);
    await tester.tap(find.byKey(const Key('header_sync_button')));
    await tester.pumpAndSettle();
    expect(find.text('All data synced'), findsOneWidget);
    await tester.tapAt(const Offset(20, 700));
    await tester.pumpAndSettle();

    // Pending badge state: shows badge & opens Offline Sales History
    AppModeController.instance.updateQueueCounts(pending: 3, failed: 1);
    await tester.pump();
    expect(find.byKey(const Key('header_sync_badge')), findsOneWidget);
    expect(find.text('4'), findsOneWidget);
    await tester.tap(find.byKey(const Key('header_sync_button')));
    await tester.pumpAndSettle();
    expect(offlineHistoryOpens, 1);

    // Syncing state: opens dismissible modal, tap outside closes WITHOUT stopping sync
    OfflineSyncService.instance.progressNotifier.value =
        const OfflineSyncProgress(
      stage: 'orders',
      totalOrders: 10,
      processedOrders: 4,
      syncedOrders: 4,
      omittedOrders: 0,
      failedOrders: 0,
      message: 'Uploading orders (5–10)...',
    );
    OfflineSyncService.instance.isSyncingNotifier.value = true;
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));

    await tester.tap(find.byKey(const Key('header_sync_button')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Synchronizing Offline POS Data'), findsOneWidget);
    expect(find.text('40%'), findsOneWidget);

    // Tap outside dialog barrier to dismiss
    await tester.tapAt(const Offset(10, 10));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Synchronizing Offline POS Data'), findsNothing);
    expect(OfflineSyncService.instance.isSyncingNotifier.value, isTrue);
  });

  testWidgets('presentOfflineSyncOutcome shows neat success dialog and notices dialog',
      (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (ctx) => Scaffold(
            body: Column(
              children: [
                ElevatedButton(
                  onPressed: () => presentOfflineSyncOutcome(
                    ctx,
                    report: const OfflineSyncReport(
                      ok: true,
                      reachedServer: true,
                      switchedToOnline: true,
                      syncedCount: 3,
                      message:
                          'Successfully synchronized 3 order(s) to the backend and KDS.',
                    ),
                  ),
                  child: const Text('Show Success'),
                ),
                ElevatedButton(
                  onPressed: () => presentOfflineSyncOutcome(
                    ctx,
                    report: const OfflineSyncReport(
                      ok: false,
                      reachedServer: true,
                      switchedToOnline: true,
                      syncedCount: 2,
                      failedCount: 1,
                      message: 'Synced 2 order(s), 1 failed.',
                    ),
                  ),
                  child: const Text('Show Notices'),
                ),
                ElevatedButton(
                  onPressed: () => presentOfflineSyncOutcome(
                    ctx,
                    report: const OfflineSyncReport(
                      ok: false,
                      reachedServer: true,
                      switchedToOnline: false,
                      message: 'Token expired (401)',
                    ),
                  ),
                  child: const Text('Show Error'),
                ),
              ],
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Show Success'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('offline_sync_success_dialog')), findsOneWidget);
    expect(
      find.text(
        'Successfully synchronized 3 order(s) to the backend and KDS.',
      ),
      findsOneWidget,
    );
    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Show Notices'));
    await tester.pumpAndSettle();
    expect(find.text('Online Sync Complete with Notices'), findsOneWidget);
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Show Error'));
    await tester.pumpAndSettle();
    expect(find.text('Token expired (401)'), findsOneWidget);
  });

  testWidgets('Dine-In blocks table tap while syncing with SnackBar notice',
      (tester) async {
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(1280, 800);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final table = TableModel(
      id: 1,
      floorId: 1,
      tableName: 'T-01',
      floorName: 'Ground',
      status: 'Available',
      pax: 4,
    );
    final floor = FloorModel(
      id: 1,
      name: 'Ground',
    );
    await FloorTableRepository.instance.cache.replaceFloorPlan(
      businessId: '100',
      locationId: 10,
      floors: [floor],
      tables: [table],
      syncedAt: DateTime.now(),
    );
    await FloorPlanState.instance.ensureLoaded();

    // Simulate active background sync cleanly without blocking fake-async zone.
    OfflineSyncService.instance.setSyncingForTest(true);
    addTearDown(() => OfflineSyncService.instance.setSyncingForTest(false));

    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(body: DineInScreen()),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));

    final t1Finder = find.text('T-01');
    expect(t1Finder, findsWidgets);
    await tester.tap(t1Finder.first);
    await tester.pump();
    expect(
      find.text('Syncing is in progress. Please try after sync completes.'),
      findsOneWidget,
    );
    expect(find.byType(TablePaxSelectionDialog), findsNothing);
    OfflineSyncService.instance.setSyncingForTest(false);
  });

  testWidgets('2s intro popup auto-minimizes to header icon and fast sync skips fly',
      (tester) async {
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(1400, 800);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    late BuildContext hostCtx;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Column(
            children: [
              AppHeader(
                activeSection: PosSection.quickSale,
                onSectionSelected: (_) {},
              ),
              Expanded(
                child: Builder(
                  builder: (ctx) {
                    hostCtx = ctx;
                    return const SizedBox.shrink();
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Case 1: Still syncing at 2 seconds -> minimizes & plays fly overlay
    OfflineSyncService.instance.progressNotifier.value =
        const OfflineSyncProgress(
      stage: 'orders',
      totalOrders: 10,
      processedOrders: 2,
      syncedOrders: 2,
      omittedOrders: 0,
      failedOrders: 0,
      message: 'Uploading orders (3–10)...',
    );
    OfflineSyncService.instance.isSyncingNotifier.value = true;
    unawaited(showIntroSyncProgressDialogForTest(hostCtx));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('Synchronizing Offline POS Data'), findsOneWidget);

    await tester.pump(const Duration(milliseconds: 1000)); // 1.5s total
    expect(find.text('Synchronizing Offline POS Data'), findsOneWidget);

    await tester.pump(const Duration(milliseconds: 600)); // 2.1s total -> minimized
    expect(find.text('Synchronizing Offline POS Data'), findsNothing);
    // Let 700ms fly animation + 220ms pulse complete cleanly
    await tester.pump(const Duration(milliseconds: 800));
    await tester.pump(const Duration(milliseconds: 300));
    expect(OfflineSyncService.instance.isSyncingNotifier.value, isTrue);

    // Case 2: Fast sync (< 2s) -> closes cleanly without waiting for 2s
    unawaited(showIntroSyncProgressDialogForTest(hostCtx));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Synchronizing Offline POS Data'), findsOneWidget);
    OfflineSyncService.instance.isSyncingNotifier.value = false;
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('Synchronizing Offline POS Data'), findsNothing);
  });

  testWidgets('SyncOverlayController reports unmounted when AppHeader is absent',
      (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(body: Text('Pre-shell screen')),
      ),
    );
    await tester.pump();
    expect(SyncOverlayController.isHeaderTargetMounted, isFalse);
  });
}
