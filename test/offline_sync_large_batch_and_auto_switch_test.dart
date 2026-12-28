import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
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
import 'package:flutter_frontend/models/terminal_model.dart';
import 'package:flutter_frontend/models/user_model.dart';
import 'package:flutter_frontend/screens/settings_screen.dart';
import 'package:flutter_frontend/services/app_mode_controller.dart';
import 'package:flutter_frontend/services/business_module_service.dart';
import 'package:flutter_frontend/services/cash_float_service.dart';
import 'package:flutter_frontend/services/offline_sync_service.dart';
import 'package:flutter_frontend/services/settings_service.dart';
import 'package:flutter_frontend/services/terminal_service.dart';
import 'package:flutter_frontend/state/floor_plan_state.dart';
import 'package:flutter_frontend/state/product_catalog.dart';

const _testUser = UserModel(
  id: 1,
  businessId: '100',
  companyName: 'Sync Test Cafe',
  username: 'cashier',
  email: 'cashier@test.com',
  phone: '9999999999',
  industry: 'Restaurant',
  role: 'Cashier',
);

const _testTerminal = TerminalModel(
  id: 1,
  businessId: '100',
  terminalName: 'Main POS',
  terminalCode: 'POS-01',
  terminalType: 'Primary',
  status: 'Active',
  locationId: 10,
);

Map<String, dynamic> _buildOfflineOrder(int idx, {String note = ''}) {
  return {
    'client_order_uuid': 'uuid-order-$idx',
    'offline_order_number': 'OFF-$idx',
    'business_id': '100',
    'location_id': 10,
    'terminal_id': 1,
    'order_type': 'QuickSale',
    'order_status': 'Completed',
    'requires_kitchen_prep': false,
    'offline_created_at': DateTime.utc(2026, 12, 20, 10, 0).add(Duration(seconds: idx)).toIso8601String(),
    'items': [
      {
        'product_id': 101,
        'product_name': 'Item $idx',
        'quantity': 1,
        'price': 10.0,
        'total': 10.0,
        if (note.isNotEmpty) 'notes': note,
      },
    ],
    'subtotal': 10.0,
    'grand_total': 10.0,
    'payable_amount': 10.0,
    'payment_method': 'Cash',
  };
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;

  setUp(() async {
    ffi.sqfliteFfiInit();
    tempDir = await Directory.systemTemp.createTemp('pos_large_sync_test_');
    OrderSqlite.directoryOverride = tempDir.path;
    await OrderSqlite.instance.clear();
    SettingsService.setMockSqliteDb(null);
    FloorTableRepository.instance.cache = InMemoryFloorTableCache();
    ProductRepository.instance.cache = InMemoryProductCache();
    BusinessModuleService.instance.resetToDefault();

    SharedPreferences.setMockInitialValues({
      AppConstants.prefToken: 'test-token',
      AppConstants.prefUser: _testUser.toJsonString(),
      AppConstants.prefTerminal: _testTerminal.toJsonString(),
      AppConstants.prefLocationId: 10,
    });
    await TerminalService.instance.loadStoredTerminal();
    await AppModeController.instance.init();
    await AppModeController.instance.setOfflineMode();
    OfflineSyncService.instance.stopAutoSwitchMonitorForTest();
  });

  tearDown(() async {
    OfflineSyncService.instance.stopAutoSwitchMonitorForTest();
    OfflineSyncService.instance.client = http.Client();
    SettingsService.instance.client = http.Client();
    CashFloatService.instance.client = http.Client();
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

  test(
    'syncs 1,000 offline orders in byte-bounded chunks without interruption (including retrying >500 failed orders)',
    () async {
      // Seed 1,000 offline orders with large notes (~250 bytes extra each, total > 600KB+)
      // and mark 650 of them as failed to confirm >500 failed reset works.
      final padding = 'X' * 240;
      for (int i = 0; i < 1000; i++) {
        await OrderSqlite.instance.saveOfflineOrder(
          _buildOfflineOrder(i, note: padding),
          syncStatus: i < 650 ? 'failed' : 'pending',
        );
      }

      int syncBatchRequests = 0;
      int maxBytesSeen = 0;
      final uploadedUuids = <String>{};

      OfflineSyncService.instance.client = MockClient((req) async {
        final path = req.url.path;
        if (path == '/api/health') {
          return http.Response(jsonEncode({'success': true, 'status': 'OK'}), 200);
        }
        if (path == '/api/stocks/validate-offline-sync') {
          final body = jsonDecode(req.body) as Map<String, dynamic>;
          final ords = (body['orders'] as List).cast<Map>();
          expect(ords.length, lessThanOrEqualTo(100));
          return http.Response(
            jsonEncode({
              'success': true,
              'results': ords
                  .map((o) => {
                        'client_order_uuid': o['client_order_uuid'],
                        'valid': true,
                        'status': 'valid',
                      })
                  .toList(),
            }),
            200,
          );
        }
        if (path == '/api/orders/sync-batch') {
          syncBatchRequests++;
          final rawBytes = utf8.encode(req.body).length;
          if (rawBytes > maxBytesSeen) maxBytesSeen = rawBytes;
          final body = jsonDecode(req.body) as Map<String, dynamic>;
          final ords = (body['orders'] as List).cast<Map>();
          final results = ords.map((o) {
            final u = o['client_order_uuid'].toString();
            uploadedUuids.add(u);
            return {
              'client_order_uuid': u,
              'status': 'synced',
              'server_order_id': uploadedUuids.length,
              'order_number': 'SRV-${uploadedUuids.length}',
            };
          }).toList();
          return http.Response(
            jsonEncode({'success': true, 'results': results}),
            200,
          );
        }
        if (path == '/api/orders/verify-sync') {
          return http.Response(
            jsonEncode({
              'success': true,
              'verified': true,
              'missing_order_uuids': [],
            }),
            200,
          );
        }
        return http.Response(jsonEncode({'success': true}), 200);
      });

      final report = await OfflineSyncService.instance.synchronizeAndSwitchOnline(
        maxBatchBytes: 64 * 1024, // force tight chunking across many batches
        chunkSize: 50,
      );

      expect(report.ok, isTrue);
      expect(report.switchedToOnline, isTrue);
      expect(report.syncedCount, 1000);
      expect(report.failedCount, 0);
      expect(report.remainingPendingCount, 0);
      expect(uploadedUuids.length, 1000);
      expect(syncBatchRequests, greaterThanOrEqualTo(20));
      expect(maxBytesSeen, lessThanOrEqualTo(64 * 1024));
    },
    timeout: const Timeout(Duration(minutes: 2)),
  );

  test(
    'adaptively splits sync-batch requests when server responds with HTTP 413 PayloadTooLargeError',
    () async {
      for (int i = 0; i < 12; i++) {
        await OrderSqlite.instance.saveOfflineOrder(_buildOfflineOrder(i));
      }

      int payloadTooLargeHits = 0;
      final uploadedUuids = <String>{};

      OfflineSyncService.instance.client = MockClient((req) async {
        final path = req.url.path;
        if (path == '/api/health') {
          return http.Response(jsonEncode({'success': true, 'status': 'OK'}), 200);
        }
        if (path == '/api/stocks/validate-offline-sync') {
          return http.Response(
            jsonEncode({'success': true, 'results': []}),
            200,
          );
        }
        if (path == '/api/orders/sync-batch') {
          final body = jsonDecode(req.body) as Map<String, dynamic>;
          final ords = (body['orders'] as List).cast<Map>();
          if (ords.length > 3) {
            payloadTooLargeHits++;
            return http.Response(
              jsonEncode({
                'success': false,
                'code': 'PAYLOAD_TOO_LARGE',
                'message': 'request entity too large',
              }),
              413,
            );
          }
          final results = ords.map((o) {
            final u = o['client_order_uuid'].toString();
            uploadedUuids.add(u);
            return {
              'client_order_uuid': u,
              'status': 'synced',
              'server_order_id': uploadedUuids.length,
              'order_number': 'SRV-${uploadedUuids.length}',
            };
          }).toList();
          return http.Response(
            jsonEncode({'success': true, 'results': results}),
            200,
          );
        }
        if (path == '/api/orders/verify-sync') {
          return http.Response(
            jsonEncode({
              'success': true,
              'verified': true,
              'missing_order_uuids': [],
            }),
            200,
          );
        }
        return http.Response(jsonEncode({'success': true}), 200);
      });

      final report = await OfflineSyncService.instance.synchronizeAndSwitchOnline(
        chunkSize: 12,
      );

      expect(payloadTooLargeHits, greaterThan(0));
      expect(report.ok, isTrue);
      expect(report.syncedCount, 12);
      expect(report.failedCount, 0);
      expect(uploadedUuids.length, 12);
    },
    timeout: const Timeout(Duration(minutes: 2)),
  );

  test(
    'automatic switch to Online Mode is completely omitted when OFF and triggers sync+switch when ON',
    () async {
      await OrderSqlite.instance.saveOfflineOrder(_buildOfflineOrder(1));
      int healthHits = 0;

      OfflineSyncService.instance.client = MockClient((req) async {
        if (req.url.path == '/api/health') {
          healthHits++;
          return http.Response(jsonEncode({'success': true, 'status': 'OK'}), 200);
        }
        if (req.url.path == '/api/stocks/validate-offline-sync') {
          return http.Response(jsonEncode({'success': true, 'results': []}), 200);
        }
        if (req.url.path == '/api/orders/sync-batch') {
          final body = jsonDecode(req.body) as Map<String, dynamic>;
          final ords = (body['orders'] as List).cast<Map>();
          return http.Response(
            jsonEncode({
              'success': true,
              'results': ords
                  .map((o) => {
                        'client_order_uuid': o['client_order_uuid'],
                        'status': 'synced',
                        'server_order_id': 99,
                        'order_number': 'SRV-99',
                      })
                  .toList(),
            }),
            200,
          );
        }
        if (req.url.path == '/api/orders/verify-sync') {
          return http.Response(
            jsonEncode({
              'success': true,
              'verified': true,
              'missing_order_uuids': [],
            }),
            200,
          );
        }
        return http.Response(jsonEncode({'success': true}), 200);
      });

      // OFF: completely omitted — no timer, zero health hits, stays offline.
      OfflineSyncService.instance.applyAutoSwitchConfig(
        enabled: false,
        intervalSeconds: 15,
      );
      expect(OfflineSyncService.instance.isAutoSwitchMonitorRunning, isFalse);
      await OfflineSyncService.instance.runAutoSwitchTickForTest();
      expect(healthHits, 0);
      expect(AppModeController.instance.isOfflineMode, isTrue);

      // ON: timer starts in Offline Mode; tick checks health, syncs order, switches Online, stops timer.
      OfflineSyncService.instance.applyAutoSwitchConfig(
        enabled: true,
        intervalSeconds: 30,
      );
      expect(OfflineSyncService.instance.isAutoSwitchMonitorRunning, isTrue);
      await OfflineSyncService.instance.runAutoSwitchTickForTest();
      expect(healthHits, greaterThanOrEqualTo(1));
      expect(AppModeController.instance.isOnlineMode, isTrue);
      expect(OfflineSyncService.instance.isAutoSwitchMonitorRunning, isFalse);
      expect(
        OfflineSyncService.instance.autoSwitchReportNotifier.value?.syncedCount,
        1,
      );
    },
    timeout: const Timeout(Duration(minutes: 2)),
  );

  testWidgets(
    'SettingsScreen Offline Mode Settings section persists and toggles Automatic Switch to Online Mode',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(1280, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: SettingsScreen(
              initialCategory: SettingsCategory.offlineModeSettings,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('nav_card_offlineModeSettings')),
        findsOneWidget,
      );
      expect(find.text('Automatic Switch to Online Mode'), findsOneWidget);
      // Hidden while toggle is OFF by default.
      expect(
        find.byKey(const ValueKey('auto_switch_interval_input')),
        findsNothing,
      );

      // Turn ON -> reveals exact predefined options (30 Seconds, 1 Minute, 2 Minutes, 5 Minutes) + Custom.
      await tester.tap(find.byKey(const ValueKey('auto_switch_online_toggle')));
      await tester.pumpAndSettle();

      expect(find.text('30 Seconds'), findsOneWidget);
      expect(find.text('1 Minute'), findsOneWidget);
      expect(find.text('2 Minutes'), findsOneWidget);
      expect(find.text('5 Minutes'), findsOneWidget);
      expect(find.text('Custom'), findsOneWidget);
      // Custom minutes input stays hidden until Custom is selected.
      expect(
        find.byKey(const ValueKey('auto_switch_interval_input')),
        findsNothing,
      );

      // Default preset = 30 Seconds.
      expect(await SettingsService.instance.getAutoSwitchOnlineIntervalSeconds(), 30);

      // Select 1 Minute preset and save -> 60 seconds.
      await tester.tap(find.text('1 Minute'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Save Offline Settings'));
      await tester.pumpAndSettle();

      expect(await SettingsService.instance.getAutoSwitchOnlineEnabled(), isTrue);
      expect(
        await SettingsService.instance.getAutoSwitchOnlineIntervalSeconds(),
        60,
      );
      expect(OfflineSyncService.instance.isAutoSwitchEnabled, isTrue);
      expect(OfflineSyncService.instance.autoSwitchIntervalSeconds, 60);
      expect(OfflineSyncService.instance.isAutoSwitchMonitorRunning, isTrue);

      // Select Custom -> enter 3 minutes -> saves 180 seconds.
      await tester.tap(find.text('Custom'));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('auto_switch_interval_input')),
        findsOneWidget,
      );
      await tester.enterText(
        find.byKey(const ValueKey('auto_switch_interval_input')),
        '3',
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Save Offline Settings'));
      await tester.pumpAndSettle();

      expect(
        await SettingsService.instance.getAutoSwitchOnlineIntervalSeconds(),
        180,
      );
      expect(OfflineSyncService.instance.autoSwitchIntervalSeconds, 180);
      expect(OfflineSyncService.instance.isAutoSwitchMonitorRunning, isTrue);

      // Turn OFF and save -> stops monitor completely.
      await tester.tap(find.byKey(const ValueKey('auto_switch_online_toggle')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Save Offline Settings'));
      await tester.pumpAndSettle();

      expect(
        await SettingsService.instance.getAutoSwitchOnlineEnabled(),
        isFalse,
      );
      expect(OfflineSyncService.instance.isAutoSwitchEnabled, isFalse);
      expect(OfflineSyncService.instance.isAutoSwitchMonitorRunning, isFalse);
    },
    timeout: const Timeout(Duration(minutes: 2)),
  );
}
