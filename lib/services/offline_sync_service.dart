import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../constants/app_constants.dart';
import '../data/order_sqlite.dart';
import '../state/floor_plan_state.dart';
import '../state/product_catalog.dart';
import '../utils/api_error_helper.dart';
import 'app_mode_controller.dart';
import 'auth_service.dart';
import 'cash_float_service.dart';
import 'settings_service.dart';
import 'socket_service.dart';

class OfflineSyncProgress {
  final String stage;
  final int totalOrders;
  final int processedOrders;
  final int syncedOrders;
  final int omittedOrders;
  final int failedOrders;
  final String message;

  const OfflineSyncProgress({
    required this.stage,
    required this.totalOrders,
    required this.processedOrders,
    required this.syncedOrders,
    required this.omittedOrders,
    required this.failedOrders,
    required this.message,
  });

  double get fraction =>
      totalOrders <= 0 ? 0.0 : (processedOrders / totalOrders).clamp(0.0, 1.0);
}

class OfflineOmittedOrderInfo {
  final String clientOrderUuid;
  final String orderNumber;
  final int tableId;
  final String tableName;
  final String occupiedByOrder;
  final String error;

  const OfflineOmittedOrderInfo({
    required this.clientOrderUuid,
    required this.orderNumber,
    required this.tableId,
    required this.tableName,
    required this.occupiedByOrder,
    required this.error,
  });
}

class OfflineSyncReport {
  final bool ok;
  final bool reachedServer;
  final bool switchedToOnline;
  final int syncedCount;
  final int omittedCount;
  final int failedCount;
  final int removedLocalCount;
  final int remainingPendingCount;
  final List<OfflineOmittedOrderInfo> omittedOrders;
  final String message;

  const OfflineSyncReport({
    required this.ok,
    required this.reachedServer,
    required this.switchedToOnline,
    this.syncedCount = 0,
    this.omittedCount = 0,
    this.failedCount = 0,
    this.removedLocalCount = 0,
    this.remainingPendingCount = 0,
    this.omittedOrders = const [],
    this.message = '',
  });
}

/// Orchestrates manual Offline -> Online synchronization in controlled batches:
/// 1. Server health & session check
/// 2. Cash shifts & cash transactions sync
/// 3. Chronological 50-order chunk upload with live table conflict check
/// 4. Post-upload verification (`verify-sync`)
/// 5. Deletion ONLY of verified synced local records (failed/omitted remain safe)
/// 6. Refresh master catalog, floor/tables, settings & active register state
class OfflineSyncService {
  OfflineSyncService._();
  static final OfflineSyncService instance = OfflineSyncService._();

  @visibleForTesting
  http.Client client = http.Client();

  bool _isSyncing = false;
  bool get isSyncing => _isSyncing;

  /// Pings unauthenticated health endpoint to confirm live API reachability.
  Future<bool> checkBackendHealth() async {
    try {
      final uri = Uri.parse('${AppConstants.baseUrl}/api/health');
      final res = await client.get(uri).timeout(const Duration(seconds: 5));
      if (res.statusCode >= 200 && res.statusCode < 300) {
        final body = jsonDecode(res.body);
        return body is Map &&
            (body['ok'] == true ||
                body['success'] == true ||
                body['status']?.toString().toUpperCase() == 'OK');
      }
      return false;
    } catch (_) {
      return false;
    }
  }

  /// Synchronizes offline cash register shifts and float movements first so
  /// synced orders attach cleanly to resolved `cash_shift_id`s.
  Future<Map<String, int>> syncCashRegisterData(String businessId) async {
    final pendingCash = await OrderSqlite.instance.getPendingCashFloatSyncData(
      businessId: businessId,
    );
    final shifts = pendingCash['shifts'] ?? const <Map<String, dynamic>>[];
    final txs = pendingCash['transactions'] ?? const <Map<String, dynamic>>[];
    if (shifts.isEmpty && txs.isEmpty) {
      return const {};
    }

    final uri = Uri.parse('${AppConstants.baseUrl}/api/cash-float/sync-batch');
    final headers = await AuthService.instance.getAuthHeaders(isJson: true);
    final res = await client
        .post(
          uri,
          headers: headers,
          body: jsonEncode({
            if (businessId.isNotEmpty) 'business_id': businessId,
            'shifts': shifts,
            'transactions': txs,
          }),
        )
        .timeout(const Duration(seconds: 25));

    final body = ApiErrorHelper.fromHttpResponse(res);
    if (res.statusCode < 200 || res.statusCode >= 300 || body['success'] != true) {
      throw Exception(body['message']?.toString() ?? 'Cash register sync failed.');
    }

    final rawMap = body['shift_id_map'];
    final shiftIdMap = <String, int>{};
    if (rawMap is Map) {
      rawMap.forEach((k, v) {
        final sid = AppConstants.parseInt(v);
        if (k != null && sid > 0) {
          shiftIdMap[k.toString()] = sid;
        }
      });
    }

    final syncedTxUuids = <String>[];
    if (body['tx_results'] is List) {
      for (final item in (body['tx_results'] as List)) {
        if (item is Map &&
            (item['status'] == 'synced' || item['status'] == 'already_synced')) {
          final uuid = item['client_tx_uuid']?.toString();
          if (uuid != null && uuid.isNotEmpty) {
            syncedTxUuids.add(uuid);
          }
        }
      }
    }

    await OrderSqlite.instance.markCashFloatItemsSynced(
      shiftIdMap: shiftIdMap,
      syncedTxUuids: syncedTxUuids,
    );
    return shiftIdMap;
  }

  /// Synchronizes all eligible offline shifts and orders before transitioning
  /// to Online Mode (or triggers manual retry sync from Offline Sales History).
  Future<OfflineSyncReport> synchronizeAndSwitchOnline({
    bool retryFailedOrders = true,
    bool switchModeOnSuccess = true,
    int chunkSize = 50,
    void Function(OfflineSyncProgress)? onProgress,
  }) async {
    if (_isSyncing) {
      return const OfflineSyncReport(
        ok: false,
        reachedServer: false,
        switchedToOnline: false,
        message: 'Synchronization is already in progress.',
      );
    }

    _isSyncing = true;
    final previousMode = AppModeController.instance.mode;
    AppModeController.instance.setSyncingMode();

    void emitProgress(OfflineSyncProgress p) {
      if (onProgress != null) onProgress(p);
    }

    try {
      emitProgress(
        const OfflineSyncProgress(
          stage: 'health',
          totalOrders: 0,
          processedOrders: 0,
          syncedOrders: 0,
          omittedOrders: 0,
          failedOrders: 0,
          message: 'Checking internet connection & server availability...',
        ),
      );

      final healthy = await checkBackendHealth();
      if (!healthy) {
        if (previousMode == PosConnectionMode.offline) {
          await AppModeController.instance.setOfflineMode();
        }
        return const OfflineSyncReport(
          ok: false,
          reachedServer: false,
          switchedToOnline: false,
          message:
              'Backend server is unreachable. Please verify internet connectivity and try again.',
        );
      }

      final token = await AuthService.instance.getToken();
      final user = await AuthService.instance.getStoredUser();
      if (token == null || token.isEmpty || user == null) {
        if (previousMode == PosConnectionMode.offline) {
          await AppModeController.instance.setOfflineMode();
        }
        return const OfflineSyncReport(
          ok: false,
          reachedServer: true,
          switchedToOnline: false,
          message: 'Session expired. Please log in online before syncing.',
        );
      }

      final bizId = user.businessId.trim();
      final countsBefore = await OrderSqlite.instance.refreshAppModeQueueCounts(
        businessId: bizId,
      );
      final initialFailed = countsBefore['failed'] ?? 0;

      if (retryFailedOrders && initialFailed > 0) {
        await _resetFailedOrdersToPending(bizId);
      }

      if (!SocketService.instance.isConnected) {
        try {
          await SocketService.instance.connect();
        } catch (e) {
          debugPrint('[OfflineSync] Socket connect warning: $e');
        }
      }

      emitProgress(
        const OfflineSyncProgress(
          stage: 'cash_register',
          totalOrders: 0,
          processedOrders: 0,
          syncedOrders: 0,
          omittedOrders: 0,
          failedOrders: 0,
          message: 'Synchronizing cash register shifts & float movements...',
        ),
      );

      Map<String, int> shiftIdMap = const {};
      try {
        shiftIdMap = await syncCashRegisterData(bizId);
      } catch (e) {
        debugPrint('[OfflineSync] cash register sync error: $e');
        if (previousMode == PosConnectionMode.offline) {
          await AppModeController.instance.setOfflineMode();
        }
        return OfflineSyncReport(
          ok: false,
          reachedServer: true,
          switchedToOnline: false,
          message: 'Cash register synchronization failed: $e',
        );
      }

      final totalEligible =
          (countsBefore['pending'] ?? 0) + (retryFailedOrders ? initialFailed : 0);
      final safeChunk = chunkSize.clamp(1, 100);

      final confirmedSyncedUuids = <String>[];
      final kdsEligibleUuids = <String>{};
      final omittedInfos = <OfflineOmittedOrderInfo>[];
      int processed = 0;
      int syncedCount = 0;
      int omittedCount = 0;
      int failedCount = 0;
      bool transportLost = false;
      String? abortError;

      while (true) {
        final chunk = await OrderSqlite.instance.getPendingOrdersForSync(
          businessId: bizId,
          limit: safeChunk,
          statuses: const ['pending'],
        );
        if (chunk.isEmpty) break;

        emitProgress(
          OfflineSyncProgress(
            stage: 'orders',
            totalOrders: totalEligible > processed ? totalEligible : processed + chunk.length,
            processedOrders: processed,
            syncedOrders: syncedCount,
            omittedOrders: omittedCount,
            failedOrders: failedCount,
            message:
                'Uploading orders (${processed + 1}–${processed + chunk.length})...',
          ),
        );

        try {
          final uri = Uri.parse('${AppConstants.baseUrl}/api/orders/sync-batch');
          final headers = await AuthService.instance.getAuthHeaders(isJson: true);
          final res = await client
              .post(
                uri,
                headers: headers,
                body: jsonEncode({
                  if (bizId.isNotEmpty) 'business_id': bizId,
                  'shift_id_map': shiftIdMap,
                  'reference_now_ms': DateTime.now().millisecondsSinceEpoch,
                  'orders': chunk,
                }),
              )
              .timeout(const Duration(seconds: 45));

          final body = ApiErrorHelper.fromHttpResponse(res);
          if (res.statusCode < 200 ||
              res.statusCode >= 300 ||
              body['success'] != true ||
              body['results'] is! List) {
            abortError =
                body['message']?.toString() ?? 'Batch upload rejected by server.';
            for (final rawOrd in chunk) {
              final uuid = rawOrd['client_order_uuid']?.toString() ?? '';
              if (uuid.isNotEmpty) {
                await OrderSqlite.instance.updateOrderSyncOutcome(
                  clientOrderUuid: uuid,
                  syncStatus: 'failed',
                  syncError: abortError,
                  businessId: bizId,
                );
                failedCount++;
              }
            }
            processed += chunk.length;
            if (res.statusCode == 401 || res.statusCode == 403 || res.statusCode >= 500) {
              transportLost = res.statusCode >= 500;
              break;
            }
            continue;
          }

          final resultsByUuid = <String, Map<String, dynamic>>{};
          for (final r in (body['results'] as List)) {
            if (r is Map && r['client_order_uuid'] != null) {
              resultsByUuid[r['client_order_uuid'].toString()] =
                  Map<String, dynamic>.from(r);
            }
          }

          for (final rawOrd in chunk) {
            final uuid = rawOrd['client_order_uuid']?.toString() ?? '';
            if (uuid.isEmpty) continue;
            final outcome = resultsByUuid[uuid];
            final st = outcome?['status']?.toString() ?? 'failed';

            if (st == 'synced' || st == 'already_synced') {
              final serverId = AppConstants.parseInt(outcome?['server_order_id']);
              final serverNum = outcome?['order_number']?.toString();
              await OrderSqlite.instance.updateOrderSyncOutcome(
                clientOrderUuid: uuid,
                syncStatus: 'synced',
                serverOrderId: serverId > 0 ? serverId : null,
                serverOrderNumber: serverNum,
                businessId: bizId,
              );
              confirmedSyncedUuids.add(uuid);
              if (rawOrd['requires_kitchen_prep'] != false &&
                  rawOrd['order_status']?.toString() != 'Cancelled') {
                kdsEligibleUuids.add(uuid);
              }
              syncedCount++;
            } else if (st == 'omitted_table_occupied' ||
                st == 'omitted_subterminal_modified') {
              final isSubMod = st == 'omitted_subterminal_modified';
              final err = outcome?['error']?.toString() ??
                  (isSubMod
                      ? 'Order was already modified online by another terminal.'
                      : 'Table is currently occupied by another active order.');
              await OrderSqlite.instance.updateOrderSyncOutcome(
                clientOrderUuid: uuid,
                syncStatus: st,
                serverOrderId: outcome?['server_order_id'] != null
                    ? AppConstants.parseInt(outcome?['server_order_id'])
                    : null,
                syncError: err,
                businessId: bizId,
              );
              omittedInfos.add(
                OfflineOmittedOrderInfo(
                  clientOrderUuid: uuid,
                  orderNumber: rawOrd['offline_order_number']?.toString() ??
                      rawOrd['order_number']?.toString() ??
                      'ORD-OFF',
                  tableId: AppConstants.parseInt(
                    outcome?['table_id'] ?? rawOrd['table_id'],
                  ),
                  tableName: outcome?['table_name']?.toString() ??
                      rawOrd['table_name']?.toString() ??
                      'Table',
                  occupiedByOrder:
                      outcome?['occupied_by_order']?.toString() ?? '',
                  error: err,
                ),
              );
              omittedCount++;
            } else {
              final err = outcome?['error']?.toString() ??
                  'Order failed backend synchronization.';
              await OrderSqlite.instance.updateOrderSyncOutcome(
                clientOrderUuid: uuid,
                syncStatus: 'failed',
                syncError: err,
                businessId: bizId,
              );
              failedCount++;
            }
          }

          processed += chunk.length;
        } catch (e) {
          transportLost = true;
          abortError = e.toString();
          debugPrint('[OfflineSync] network error mid-batch: $e');
          break;
        }
      }

      // 4. Verify stored records & KDS ticket presence before deleting confirmed rows
      int removedLocalCount = 0;
      if (confirmedSyncedUuids.isNotEmpty && !transportLost) {
        emitProgress(
          OfflineSyncProgress(
            stage: 'verify',
            totalOrders: totalEligible,
            processedOrders: processed,
            syncedOrders: syncedCount,
            omittedOrders: omittedCount,
            failedOrders: failedCount,
            message:
                'Verifying ${confirmedSyncedUuids.length} synchronized order(s) & KDS tickets...',
          ),
        );

        const verifyChunk = 200;
        for (int i = 0; i < confirmedSyncedUuids.length; i += verifyChunk) {
          final slice = confirmedSyncedUuids.sublist(
            i,
            (i + verifyChunk).clamp(0, confirmedSyncedUuids.length),
          );
          final kdsSlice = slice.where(kdsEligibleUuids.contains).toList();
          try {
            final uri = Uri.parse('${AppConstants.baseUrl}/api/orders/verify-sync');
            final headers = await AuthService.instance.getAuthHeaders(isJson: true);
            final vRes = await client
                .post(
                  uri,
                  headers: headers,
                  body: jsonEncode({
                    if (bizId.isNotEmpty) 'business_id': bizId,
                    'client_order_uuids': slice,
                    'kds_eligible_uuids': kdsSlice,
                  }),
                )
                .timeout(const Duration(seconds: 30));
            final vBody = ApiErrorHelper.fromHttpResponse(vRes);
            if (vRes.statusCode >= 200 &&
                vRes.statusCode < 300 &&
                vBody['success'] == true) {
              final missing = <String>{
                for (final m in (vBody['missing_order_uuids'] as List? ?? const []))
                  m.toString(),
              };
              final confirmedChunk =
                  slice.where((u) => !missing.contains(u)).toList();
              removedLocalCount +=
                  await OrderSqlite.instance.removeConfirmedSyncedOrders(
                confirmedUuids: confirmedChunk,
                businessId: bizId,
              );
              for (final missUuid in missing) {
                await OrderSqlite.instance.updateOrderSyncOutcome(
                  clientOrderUuid: missUuid,
                  syncStatus: 'failed',
                  syncError: 'Order missing during post-sync verification.',
                  businessId: bizId,
                );
                failedCount++;
              }
            }
          } catch (e) {
            debugPrint('[OfflineSync] verify-sync error: $e');
          }
        }
      }

      final afterCounts = await OrderSqlite.instance.refreshAppModeQueueCounts(
        businessId: bizId,
      );
      final remainingPending = afterCounts['pending'] ?? 0;

      // Never leave POS half-switched if internet dropped mid-sync
      final shouldSwitchOnline = switchModeOnSuccess && !transportLost;
      if (shouldSwitchOnline) {
        await AppModeController.instance.setOnlineMode();
        emitProgress(
          OfflineSyncProgress(
            stage: 'refresh',
            totalOrders: totalEligible,
            processedOrders: processed,
            syncedOrders: syncedCount,
            omittedOrders: omittedCount,
            failedOrders: failedCount,
            message: 'Refreshing products, tables, cash register & settings...',
          ),
        );
        try {
          await Future.wait([
            SettingsService.instance.syncSettings(),
            ProductCatalog.instance.refresh(forceFull: true),
            FloorPlanState.instance.refresh(),
            CashFloatService.instance.fetchCurrentShift(),
          ]);
        } catch (e) {
          debugPrint('[OfflineSync] post-sync refresh warning: $e');
        }
      } else if (previousMode == PosConnectionMode.offline) {
        await AppModeController.instance.setOfflineMode();
      }

      final ok = !transportLost && remainingPending == 0 && failedCount == 0;
      String summaryMsg;
      if (transportLost) {
        summaryMsg =
            'Connection dropped mid-sync ($syncedCount synced). Remaining orders were kept safely in Offline Mode.';
      } else if (omittedCount > 0 || failedCount > 0) {
        summaryMsg =
            'Synced $syncedCount order(s). ${omittedCount > 0 ? '$omittedCount table conflict(s) omitted. ' : ''}${failedCount > 0 ? '$failedCount failed.' : ''}';
      } else if (syncedCount == 0 && totalEligible == 0) {
        summaryMsg = 'All local records are already in sync. Online Mode active.';
      } else {
        summaryMsg =
            'Successfully synchronized $syncedCount order(s) to the backend and KDS.';
      }

      return OfflineSyncReport(
        ok: ok,
        reachedServer: true,
        switchedToOnline: shouldSwitchOnline,
        syncedCount: syncedCount,
        omittedCount: omittedCount,
        failedCount: failedCount,
        removedLocalCount: removedLocalCount,
        remainingPendingCount: remainingPending,
        omittedOrders: omittedInfos,
        message: abortError != null && transportLost ? abortError : summaryMsg,
      );
    } finally {
      _isSyncing = false;
    }
  }

  Future<void> _resetFailedOrdersToPending(String businessId) async {
    final failedRows = await OrderSqlite.instance.getPendingOrdersForSync(
      businessId: businessId,
      limit: 500,
      statuses: const ['failed'],
    );
    for (final row in failedRows) {
      final uuid = row['client_order_uuid']?.toString() ?? '';
      if (uuid.isNotEmpty) {
        await OrderSqlite.instance.updateOrderSyncOutcome(
          clientOrderUuid: uuid,
          syncStatus: 'pending',
          syncError: null,
          businessId: businessId,
        );
      }
    }
  }
}
