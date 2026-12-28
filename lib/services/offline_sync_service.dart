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
import 'kitchen_auto_print.dart';
import 'notification_center.dart';
import 'receipt_auto_print.dart';
import 'settings_service.dart';
import 'socket_service.dart';
import 'stock_service.dart';
import 'terminal_service.dart';
import '../models/stock_record_model.dart';

class OfflineSyncProgress {
  final String stage;
  final int totalOrders;
  final int processedOrders;
  final int syncedOrders;
  final int omittedOrders;
  final int outOfStockOrders;
  final int failedOrders;
  final String message;

  const OfflineSyncProgress({
    required this.stage,
    required this.totalOrders,
    required this.processedOrders,
    required this.syncedOrders,
    required this.omittedOrders,
    this.outOfStockOrders = 0,
    required this.failedOrders,
    required this.message,
  });

  double get fraction =>
      totalOrders <= 0 ? 0.0 : (processedOrders / totalOrders).clamp(0.0, 1.0);
}

enum OrderConflictResolution {
  merge,
  acceptSub,
  acceptPrimary,
}

class OfflineOmittedOrderInfo {
  final String clientOrderUuid;
  final String orderNumber;
  final int tableId;
  final String tableName;
  final String occupiedByOrder;
  final String error;
  final bool isOrderClosed;
  final String? conflictType;
  final Map<String, dynamic>? omittedChanges;
  final int? serverOrderId;
  final Map<String, dynamic>? serverOrder;
  final Map<String, dynamic>? primaryOrder;
  final int primaryItemCount;
  final int subItemCount;
  final int mergedItemCount;
  final List<Map<String, dynamic>> primaryAddedItems;
  final List<Map<String, dynamic>> subAddedItems;

  const OfflineOmittedOrderInfo({
    required this.clientOrderUuid,
    required this.orderNumber,
    required this.tableId,
    required this.tableName,
    required this.occupiedByOrder,
    required this.error,
    this.isOrderClosed = false,
    this.conflictType,
    this.omittedChanges,
    this.serverOrderId,
    this.serverOrder,
    this.primaryOrder,
    this.primaryItemCount = 0,
    this.subItemCount = 0,
    this.mergedItemCount = 0,
    this.primaryAddedItems = const [],
    this.subAddedItems = const [],
  });

  /// True only when an actual active server conflict can be resolved using
  /// the 3-option popup (Merge / Accept Sub / Accept Primary).
  bool get canResolveInteractively =>
      !isOrderClosed &&
      serverOrderId != null &&
      serverOrderId! > 0 &&
      serverOrder != null &&
      primaryOrder != null;
}

class OfflineOutOfStockOrderInfo {
  final String clientOrderUuid;
  final String orderNumber;
  final int tableId;
  final String tableName;
  final String orderType;
  final double grandTotal;
  final List<StockValidationInsufficientItem> insufficientItems;

  const OfflineOutOfStockOrderInfo({
    required this.clientOrderUuid,
    required this.orderNumber,
    this.tableId = 0,
    this.tableName = '',
    this.orderType = 'QuickSale',
    this.grandTotal = 0.0,
    this.insufficientItems = const [],
  });
}

class OfflineSyncReport {
  final bool ok;
  final bool reachedServer;
  final bool switchedToOnline;
  final int syncedCount;
  final int omittedCount;
  final int outOfStockCount;
  final int failedCount;
  final int removedLocalCount;
  final int remainingPendingCount;
  final List<OfflineOmittedOrderInfo> omittedOrders;
  final List<OfflineOutOfStockOrderInfo> outOfStockOrders;
  final String message;

  const OfflineSyncReport({
    required this.ok,
    required this.reachedServer,
    required this.switchedToOnline,
    this.syncedCount = 0,
    this.omittedCount = 0,
    this.outOfStockCount = 0,
    this.failedCount = 0,
    this.removedLocalCount = 0,
    this.remainingPendingCount = 0,
    this.omittedOrders = const [],
    this.outOfStockOrders = const [],
    this.message = '',
  });

  int get unsyncedCount =>
      outOfStockCount + omittedCount + failedCount + remainingPendingCount;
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

  /// Target maximum UTF-8 JSON body size for each `/api/orders/sync-batch` request.
  /// Keeps uploads small and reliable even behind strict proxies while supporting 1,000+ orders.
  static const int defaultMaxBatchBytes = 256 * 1024;
  static const int _cashShiftBatchSize = 100;
  static const int _cashTxBatchSize = 200;

  bool _isSyncing = false;
  bool get isSyncing => _isSyncing;

  /// Reactive sync state observed by the header Sync Icon, Dine-In guard,
  /// progress dialog, and MainScreen shell completion listener.
  final ValueNotifier<bool> isSyncingNotifier = ValueNotifier<bool>(false);
  final ValueNotifier<OfflineSyncProgress?> progressNotifier =
      ValueNotifier<OfflineSyncProgress?>(null);
  final ValueNotifier<OfflineSyncReport?> completedReportNotifier =
      ValueNotifier<OfflineSyncReport?>(null);

  /// Fires a background Offline -> Online synchronization without blocking the UI.
  /// Emits [completedReportNotifier] strictly once after the entire sync
  /// (including any follow-up drain for mid-sync Quick Sale orders) completes.
  /// Returns `null` immediately if a sync is already running.
  Future<OfflineSyncReport?> startBackgroundSyncToOnline({
    bool retryFailedOrders = true,
    bool retryOutOfStockOrders = true,
    int chunkSize = 50,
    int maxBatchBytes = defaultMaxBatchBytes,
  }) async {
    if (_isSyncing) return null;
    completedReportNotifier.value = null;
    progressNotifier.value = const OfflineSyncProgress(
      stage: 'health',
      totalOrders: 0,
      processedOrders: 0,
      syncedOrders: 0,
      omittedOrders: 0,
      failedOrders: 0,
      message: 'Starting synchronization...',
    );

    OfflineSyncReport report;
    try {
      report = await synchronizeAndSwitchOnline(
        retryFailedOrders: retryFailedOrders,
        retryOutOfStockOrders: retryOutOfStockOrders,
        switchModeOnSuccess: true,
        chunkSize: chunkSize,
        maxBatchBytes: maxBatchBytes,
      );
    } catch (e) {
      debugPrint('[OfflineSync] background sync unexpected error: $e');
      report = OfflineSyncReport(
        ok: false,
        reachedServer: false,
        switchedToOnline: false,
        message: 'Synchronization failed unexpectedly: $e',
      );
    }
    completedReportNotifier.value = report;
    return report;
  }

  // ── Automatic Offline -> Online Switch Monitor ──────────────────────────
  final ValueNotifier<OfflineSyncReport?> autoSwitchReportNotifier =
      ValueNotifier<OfflineSyncReport?>(null);

  Timer? _autoSwitchTimer;
  bool _autoSwitchListenerAttached = false;
  bool _autoSwitchEnabled = false;
  bool _isAutoSwitchChecking = false;
  int _autoSwitchIntervalSeconds =
      SettingsService.defaultAutoSwitchOnlineIntervalSeconds;

  bool get isAutoSwitchMonitorRunning => _autoSwitchTimer != null;
  bool get isAutoSwitchEnabled => _autoSwitchEnabled;
  int get autoSwitchIntervalSeconds => _autoSwitchIntervalSeconds;

  /// Loads persisted Offline Mode auto-switch settings and starts/stops the
  /// background health-check timer based on current mode and toggle state.
  Future<void> configureAutoSwitchOnline() async {
    final enabled = await SettingsService.instance.getAutoSwitchOnlineEnabled();
    final interval =
        await SettingsService.instance.getAutoSwitchOnlineIntervalSeconds();
    if (!_autoSwitchListenerAttached) {
      _autoSwitchListenerAttached = true;
      AppModeController.instance.modeNotifier
          .addListener(_reconcileAutoSwitchTimer);
    }
    applyAutoSwitchConfig(enabled: enabled, intervalSeconds: interval);
  }

  /// Applies updated Offline Mode auto-switch settings immediately.
  /// When [enabled] is `false`, any running timer is cancelled immediately and
  /// zero automatic health checks or online switches will occur.
  void applyAutoSwitchConfig({
    required bool enabled,
    required int intervalSeconds,
  }) {
    _autoSwitchEnabled = enabled;
    _autoSwitchIntervalSeconds = intervalSeconds.clamp(
      SettingsService.minAutoSwitchOnlineIntervalSeconds,
      SettingsService.maxAutoSwitchOnlineIntervalSeconds,
    );
    if (!_autoSwitchListenerAttached) {
      _autoSwitchListenerAttached = true;
      AppModeController.instance.modeNotifier
          .addListener(_reconcileAutoSwitchTimer);
    }
    _reconcileAutoSwitchTimer();
  }

  void _reconcileAutoSwitchTimer() {
    _autoSwitchTimer?.cancel();
    _autoSwitchTimer = null;

    // Strict Offline Mode isolation when Automatic Switch is disabled:
    // never poll backend APIs or auto-switch in the background.
    if (!_autoSwitchEnabled || !AppModeController.instance.isOfflineMode) {
      return;
    }

    _autoSwitchTimer = Timer.periodic(
      Duration(seconds: _autoSwitchIntervalSeconds),
      (_) => unawaited(_onAutoSwitchTick()),
    );
  }

  Future<void> _onAutoSwitchTick() async {
    if (!_autoSwitchEnabled ||
        !AppModeController.instance.isOfflineMode ||
        _isSyncing ||
        _isAutoSwitchChecking) {
      if (!_autoSwitchEnabled || !AppModeController.instance.isOfflineMode) {
        _reconcileAutoSwitchTimer();
      }
      return;
    }

    _isAutoSwitchChecking = true;
    try {
      final healthy = await checkBackendHealth(allowOfflineProbe: true);
      if (!healthy ||
          !_autoSwitchEnabled ||
          !AppModeController.instance.isOfflineMode ||
          _isSyncing) {
        return;
      }

      // Switches to Online Mode strictly after successful synchronization.
      final report = await synchronizeAndSwitchOnline();
      if (report.switchedToOnline) {
        autoSwitchReportNotifier.value = report;
      }
    } catch (e) {
      debugPrint('[OfflineSync] auto-switch tick warning: $e');
    } finally {
      _isAutoSwitchChecking = false;
    }
  }

  @visibleForTesting
  Future<void> runAutoSwitchTickForTest() => _onAutoSwitchTick();

  @visibleForTesting
  void setSyncingForTest(bool syncing) {
    _isSyncing = syncing;
    isSyncingNotifier.value = syncing;
  }

  @visibleForTesting
  void stopAutoSwitchMonitorForTest() {
    _autoSwitchTimer?.cancel();
    _autoSwitchTimer = null;
    _autoSwitchEnabled = false;
    _isAutoSwitchChecking = false;
    autoSwitchReportNotifier.value = null;
  }

  /// Pings unauthenticated health endpoint to confirm live API reachability.
  /// Blocked in Offline Mode unless explicitly initiated by user sync ([allowOfflineProbe]).
  Future<bool> checkBackendHealth({bool allowOfflineProbe = false}) async {
    if (AppModeController.instance.isOfflineMode && !allowOfflineProbe) {
      return false;
    }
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

  /// Synchronizes offline cash register shifts and float movements first in
  /// controlled batches so synced orders attach cleanly to resolved `cash_shift_id`s.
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
    final shiftIdMap = <String, int>{};
    final syncedTxUuids = <String>[];

    Future<void> postCashBatch({
      required List<Map<String, dynamic>> shiftSlice,
      required List<Map<String, dynamic>> txSlice,
    }) async {
      final headers = await AuthService.instance.getAuthHeaders(isJson: true);
      final res = await client
          .post(
            uri,
            headers: headers,
            body: jsonEncode({
              if (businessId.isNotEmpty) 'business_id': businessId,
              'shifts': shiftSlice,
              'transactions': txSlice,
            }),
          )
          .timeout(const Duration(seconds: 30));

      final body = ApiErrorHelper.fromHttpResponse(res);
      if (res.statusCode == 413 && (shiftSlice.length + txSlice.length) > 1) {
        if (shiftSlice.length > 1) {
          final mid = shiftSlice.length ~/ 2;
          await postCashBatch(
            shiftSlice: shiftSlice.sublist(0, mid),
            txSlice: const [],
          );
          await postCashBatch(
            shiftSlice: shiftSlice.sublist(mid),
            txSlice: const [],
          );
          if (txSlice.isNotEmpty) {
            await postCashBatch(shiftSlice: const [], txSlice: txSlice);
          }
          return;
        }
        if (txSlice.length > 1) {
          final mid = txSlice.length ~/ 2;
          await postCashBatch(
            shiftSlice: shiftSlice,
            txSlice: txSlice.sublist(0, mid),
          );
          await postCashBatch(
            shiftSlice: const [],
            txSlice: txSlice.sublist(mid),
          );
          return;
        }
      }
      if (res.statusCode < 200 ||
          res.statusCode >= 300 ||
          body['success'] != true) {
        throw Exception(
          body['message']?.toString() ?? 'Cash register sync failed.',
        );
      }

      final rawMap = body['shift_id_map'];
      if (rawMap is Map) {
        rawMap.forEach((k, v) {
          final sid = AppConstants.parseInt(v);
          if (k != null && sid > 0) {
            shiftIdMap[k.toString()] = sid;
          }
        });
      }

      if (body['tx_results'] is List) {
        for (final item in (body['tx_results'] as List)) {
          if (item is Map &&
              (item['status'] == 'synced' ||
                  item['status'] == 'already_synced')) {
            final uuid = item['client_tx_uuid']?.toString();
            if (uuid != null && uuid.isNotEmpty) {
              syncedTxUuids.add(uuid);
            }
          }
        }
      }
    }

    if (shifts.length <= _cashShiftBatchSize &&
        txs.length <= _cashTxBatchSize) {
      await postCashBatch(shiftSlice: shifts, txSlice: txs);
    } else {
      for (int i = 0; i < shifts.length; i += _cashShiftBatchSize) {
        final slice = shifts.sublist(
          i,
          (i + _cashShiftBatchSize).clamp(0, shifts.length),
        );
        await postCashBatch(shiftSlice: slice, txSlice: const []);
      }
      for (int i = 0; i < txs.length; i += _cashTxBatchSize) {
        final slice = txs.sublist(
          i,
          (i + _cashTxBatchSize).clamp(0, txs.length),
        );
        await postCashBatch(shiftSlice: const [], txSlice: slice);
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
    bool retryOutOfStockOrders = true,
    bool switchModeOnSuccess = true,
    int chunkSize = 50,
    int maxBatchBytes = defaultMaxBatchBytes,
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
    isSyncingNotifier.value = true;
    final previousMode = AppModeController.instance.mode;
    AppModeController.instance
        .setSyncingMode(fromOffline: previousMode == PosConnectionMode.offline);

    void emitProgress(OfflineSyncProgress p) {
      progressNotifier.value = p;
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

      final healthy = await checkBackendHealth(allowOfflineProbe: true);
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
      final initialOutOfStock = countsBefore['out_of_stock'] ?? 0;

      if (retryFailedOrders && initialFailed > 0) {
        await _resetFailedOrdersToPending(bizId);
      }
      if (retryOutOfStockOrders && initialOutOfStock > 0) {
        await _resetOutOfStockOrdersToPending(bizId);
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

      int totalEligible = (countsBefore['pending'] ?? 0) +
          (retryFailedOrders ? initialFailed : 0) +
          (retryOutOfStockOrders ? initialOutOfStock : 0);
      final safeChunk = chunkSize.clamp(1, 100);

      final confirmedSyncedUuids = <String>[];
      final kdsEligibleUuids = <String>{};
      final omittedInfos = <OfflineOmittedOrderInfo>[];
      final outOfStockInfos = <OfflineOutOfStockOrderInfo>[];
      int processed = 0;
      int syncedCount = 0;
      int omittedCount = 0;
      int outOfStockCount = 0;
      int failedCount = 0;
      bool transportLost = false;
      bool authRejected = false;
      String? abortError;

      // 3A. Pre-sync per-order stock validation against the live `stocks` table
      // before uploading pending batches (excludes already online-kitchened-in items).
      final pendingSnapshot = await OrderSqlite.instance.getPendingOrdersForSync(
        businessId: bizId,
        limit: 5000,
        statuses: const ['pending'],
      );
      // Fix the pass-1 UUID snapshot so Quick Sale orders placed concurrently
      // while syncing stay isolated until the quiet follow-up drain pass.
      final batchUuids = <String>{
        for (final ord in pendingSnapshot)
          if ((ord['client_order_uuid']?.toString() ?? '').isNotEmpty)
            ord['client_order_uuid'].toString(),
      };
      if (pendingSnapshot.isNotEmpty) {
        emitProgress(
          OfflineSyncProgress(
            stage: 'stock_check',
            totalOrders: totalEligible > 0 ? totalEligible : pendingSnapshot.length,
            processedOrders: 0,
            syncedOrders: 0,
            omittedOrders: 0,
            outOfStockOrders: 0,
            failedOrders: 0,
            message:
                'Validating stock availability for ${pendingSnapshot.length} pending order(s)...',
          ),
        );
        const valBatchLimit = 100;
        Future<OfflineSyncBatchStockValidationResult> validateSliceAdaptive(
          List<Map<String, dynamic>> slice,
        ) async {
          final valRes = await StockService.instance.validateOfflineSyncOrders(
            slice,
            httpClient: client,
          );
          if (valRes.statusCode == 413 && slice.length > 1) {
            final mid = slice.length ~/ 2;
            final left = await validateSliceAdaptive(slice.sublist(0, mid));
            if (left.networkError || left.apiSkipped) return left;
            final right = await validateSliceAdaptive(slice.sublist(mid));
            if (right.networkError || right.apiSkipped) return right;
            return OfflineSyncBatchStockValidationResult(
              success: left.success && right.success,
              resultsByUuid: {
                ...left.resultsByUuid,
                ...right.resultsByUuid,
              },
            );
          }
          return valRes;
        }

        for (int i = 0; i < pendingSnapshot.length; i += valBatchLimit) {
          final slice = pendingSnapshot.sublist(
            i,
            (i + valBatchLimit).clamp(0, pendingSnapshot.length),
          );
          final valRes = await validateSliceAdaptive(slice);
          if (valRes.networkError) {
            transportLost = true;
            abortError = valRes.message;
            break;
          }
          if (!valRes.apiSkipped && valRes.resultsByUuid.isNotEmpty) {
            for (final rawOrd in slice) {
              final uuid = rawOrd['client_order_uuid']?.toString() ?? '';
              if (uuid.isEmpty) continue;
              final st = valRes.resultsByUuid[uuid];
              if (st != null && !st.valid) {
                final insListJson = st.insufficientItems
                    .map((it) => {
                          'product_id': it.productId,
                          if (it.variationId != null)
                            'variation_id': it.variationId,
                          'product_name': it.productName,
                          if (it.variationLabel != null)
                            'variation_label': it.variationLabel,
                          if (it.sku != null) 'sku': it.sku,
                          'requested_stock': it.requestedStock,
                          'available_stock': it.availableStock,
                          'reason': it.reason,
                        })
                    .toList();
                await OrderSqlite.instance.updateOrderSyncOutcome(
                  clientOrderUuid: uuid,
                  syncStatus: 'out_of_stock',
                  syncError: 'Out of Stock – Please Update Order',
                  businessId: bizId,
                  payloadPatch: {'insufficient_items': insListJson},
                );
                outOfStockInfos.add(
                  OfflineOutOfStockOrderInfo(
                    clientOrderUuid: uuid,
                    orderNumber: rawOrd['offline_order_number']?.toString() ??
                        rawOrd['order_number']?.toString() ??
                        'ORD-OFF',
                    tableId: AppConstants.parseInt(rawOrd['table_id']),
                    tableName: rawOrd['table_name']?.toString() ?? '',
                    orderType: rawOrd['order_type']?.toString() ?? 'QuickSale',
                    grandTotal: AppConstants.parseDouble(
                      rawOrd['payable_amount'] ?? rawOrd['grand_total'],
                    ),
                    insufficientItems: st.insufficientItems,
                  ),
                );
                outOfStockCount++;
                processed++;
              }
            }
          }
        }
      }

      final safeMaxBytes = maxBatchBytes < 16384 ? 16384 : maxBatchBytes;

      List<Map<String, dynamic>> fitBatchByBytes(
        List<Map<String, dynamic>> candidates,
      ) {
        if (candidates.length <= 1) return candidates;
        final fitted = <Map<String, dynamic>>[];
        int approxBytes = 256; // envelope overhead (business_id, shift_id_map, etc.)
        for (final ord in candidates) {
          final ordBytes = utf8.encode(jsonEncode(ord)).length + 1;
          if (fitted.isNotEmpty && approxBytes + ordBytes > safeMaxBytes) {
            break;
          }
          fitted.add(ord);
          approxBytes += ordBytes;
        }
        return fitted;
      }

      Future<bool> uploadOrderSliceAdaptive(
        List<Map<String, dynamic>> slice,
      ) async {
        final uri = Uri.parse('${AppConstants.baseUrl}/api/orders/sync-batch');
        final headers = await AuthService.instance.getAuthHeaders(isJson: true);
        final payload = jsonEncode({
          if (bizId.isNotEmpty) 'business_id': bizId,
          'shift_id_map': shiftIdMap,
          'reference_now_ms': DateTime.now().millisecondsSinceEpoch,
          'validate_stock': true,
          'orders': slice,
        });

        final res = await client
            .post(
              uri,
              headers: headers,
              body: payload,
            )
            .timeout(const Duration(seconds: 60));

        // Adaptively split and retry if any proxy or backend returns HTTP 413.
        if (res.statusCode == 413 && slice.length > 1) {
          final mid = slice.length ~/ 2;
          final okLeft = await uploadOrderSliceAdaptive(slice.sublist(0, mid));
          if (!okLeft || transportLost) return false;
          return await uploadOrderSliceAdaptive(slice.sublist(mid));
        }

        final body = ApiErrorHelper.fromHttpResponse(res);
        if (res.statusCode < 200 ||
            res.statusCode >= 300 ||
            body['success'] != true ||
            body['results'] is! List) {
          abortError =
              body['message']?.toString() ?? 'Batch upload rejected by server.';
          for (final rawOrd in slice) {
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
          processed += slice.length;
          if (res.statusCode == 401 ||
              res.statusCode == 403 ||
              res.statusCode >= 500) {
            if (res.statusCode == 401 || res.statusCode == 403) {
              authRejected = true;
            } else {
              transportLost = true;
            }
            return false;
          }
          return true;
        }

        final resultsByUuid = <String, Map<String, dynamic>>{};
        for (final r in (body['results'] as List)) {
          if (r is Map && r['client_order_uuid'] != null) {
            resultsByUuid[r['client_order_uuid'].toString()] =
                Map<String, dynamic>.from(r);
          }
        }

        for (final rawOrd in slice) {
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
          } else if (st == 'out_of_stock') {
            final rawIns = outcome?['insufficient_items'] as List? ?? const [];
            final parsedIns = rawIns
                .whereType<Map>()
                .map((e) => StockValidationInsufficientItem.fromJson(
                      Map<String, dynamic>.from(e),
                    ))
                .toList();
            await OrderSqlite.instance.updateOrderSyncOutcome(
              clientOrderUuid: uuid,
              syncStatus: 'out_of_stock',
              syncError: 'Out of Stock – Please Update Order',
              businessId: bizId,
              payloadPatch: {
                'insufficient_items': rawIns,
              },
            );
            outOfStockInfos.add(
              OfflineOutOfStockOrderInfo(
                clientOrderUuid: uuid,
                orderNumber: rawOrd['offline_order_number']?.toString() ??
                    rawOrd['order_number']?.toString() ??
                    'ORD-OFF',
                tableId: AppConstants.parseInt(rawOrd['table_id']),
                tableName: rawOrd['table_name']?.toString() ?? '',
                orderType: rawOrd['order_type']?.toString() ?? 'QuickSale',
                grandTotal: AppConstants.parseDouble(
                  rawOrd['payable_amount'] ?? rawOrd['grand_total'],
                ),
                insufficientItems: parsedIns,
              ),
            );
            outOfStockCount++;
          } else if (st == 'omitted_table_occupied' ||
              st == 'omitted_subterminal_modified' ||
              st == 'omitted_order_closed') {
            final isClosed = st == 'omitted_order_closed' ||
                outcome?['order_closed'] == true;
            final isSubMod = st == 'omitted_subterminal_modified';
            final conflictType = outcome?['conflict_type']?.toString() ??
                (isClosed
                    ? 'order_closed'
                    : (isSubMod ? 'subterminal_modified' : 'table_occupied'));
            final rawOmittedChanges = outcome?['omitted_changes'] is Map
                ? Map<String, dynamic>.from(outcome!['omitted_changes'] as Map)
                : _fallbackOmittedChangesMap(rawOrd);
            final err = outcome?['error']?.toString() ??
                (isClosed
                    ? 'Order is already closed online. Offline changes were omitted.'
                    : (isSubMod
                        ? 'Order was already modified online by another terminal.'
                        : 'Table is currently occupied by another active order.'));
            await OrderSqlite.instance.updateOrderSyncOutcome(
              clientOrderUuid: uuid,
              syncStatus: st,
              serverOrderId: outcome?['server_order_id'] != null
                  ? AppConstants.parseInt(outcome?['server_order_id'])
                  : null,
              syncError: err,
              businessId: bizId,
              payloadPatch: {
                'conflict_type': conflictType,
                'omitted_changes': rawOmittedChanges,
              },
            );
            final resolvedServerOrderId = outcome?['server_order_id'] != null
                ? AppConstants.parseInt(outcome?['server_order_id'])
                : null;
            final serverOrderMap = outcome?['server_order'] is Map
                ? Map<String, dynamic>.from(outcome!['server_order'] as Map)
                : null;
            final primaryAddedList = (outcome?['primary_added_items'] as List? ?? const [])
                .whereType<Map>()
                .map((e) => Map<String, dynamic>.from(e))
                .toList();
            final subAddedList = (outcome?['sub_added_items'] as List? ?? const [])
                .whereType<Map>()
                .map((e) => Map<String, dynamic>.from(e))
                .toList();
            int sumQty(dynamic rawList) {
              if (rawList is! List) return 0;
              return rawList.fold<int>(
                0,
                (s, it) => s + (it is Map ? AppConstants.parseInt(it['quantity'], 1) : 0),
              );
            }
            final primaryCount = outcome?['primary_item_count'] != null
                ? AppConstants.parseInt(outcome!['primary_item_count'])
                : sumQty(rawOrd['items']);
            final subCount = outcome?['sub_item_count'] != null
                ? AppConstants.parseInt(outcome!['sub_item_count'])
                : sumQty(serverOrderMap?['items']);
            final mergedCount = outcome?['merged_item_count'] != null
                ? AppConstants.parseInt(outcome!['merged_item_count'])
                : (primaryCount + subCount);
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
                isOrderClosed: isClosed,
                conflictType: conflictType,
                omittedChanges: rawOmittedChanges,
                serverOrderId: (resolvedServerOrderId != null && resolvedServerOrderId > 0)
                    ? resolvedServerOrderId
                    : null,
                serverOrder: serverOrderMap,
                primaryOrder: Map<String, dynamic>.from(rawOrd),
                primaryItemCount: primaryCount,
                subItemCount: subCount,
                mergedItemCount: mergedCount,
                primaryAddedItems: primaryAddedList,
                subAddedItems: subAddedList,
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

        processed += slice.length;
        return true;
      }

      Future<void> drainPendingSet(Set<String> targetUuids, {bool isFollowUp = false}) async {
        final remaining = Set<String>.from(targetUuids);
        while (!transportLost && !authRejected && remaining.isNotEmpty) {
          final candidates = await OrderSqlite.instance.getPendingOrdersForSync(
            businessId: bizId,
            limit: safeChunk,
            statuses: const ['pending'],
            includeUuids: remaining,
          );
          if (candidates.isEmpty) break;
          final chunk = fitBatchByBytes(candidates);
          for (final ord in chunk) {
            final u = ord['client_order_uuid']?.toString() ?? '';
            if (u.isNotEmpty) remaining.remove(u);
          }

          emitProgress(
            OfflineSyncProgress(
              stage: 'orders',
              totalOrders:
                  totalEligible > processed ? totalEligible : processed + chunk.length,
              processedOrders: processed,
              syncedOrders: syncedCount,
              omittedOrders: omittedCount,
              outOfStockOrders: outOfStockCount,
              failedOrders: failedCount,
              message: isFollowUp
                  ? 'Uploading ${chunk.length} order(s) placed during sync...'
                  : 'Uploading orders (${processed + 1}–${processed + chunk.length})...',
            ),
          );

          try {
            final keepGoing = await uploadOrderSliceAdaptive(chunk);
            if (!keepGoing) break;
          } catch (e) {
            transportLost = true;
            abortError = e.toString();
            debugPrint('[OfflineSync] network error mid-batch: $e');
            break;
          }
        }
      }

      // Pass 1: Upload only the snapshotted batch so progress is monotonic.
      await drainPendingSet(batchUuids);

      // Pass 2+: Quiet follow-up drain for Quick Sale orders queued mid-sync
      // (capped at 2 passes so continuous ordering cannot starve switching Online).
      for (int followUpPass = 0;
          followUpPass < 2 && !transportLost && !authRejected;
          followUpPass++) {
        final midSyncPending = await OrderSqlite.instance.getPendingOrdersForSync(
          businessId: bizId,
          limit: 5000,
          statuses: const ['pending'],
        );
        final followUpUuids = <String>{
          for (final ord in midSyncPending)
            if ((ord['client_order_uuid']?.toString() ?? '').isNotEmpty &&
                !batchUuids.contains(ord['client_order_uuid'].toString()))
              ord['client_order_uuid'].toString(),
        };
        if (followUpUuids.isEmpty) break;
        batchUuids.addAll(followUpUuids);
        totalEligible += followUpUuids.length;
        await drainPendingSet(followUpUuids, isFollowUp: true);
      }

      // 4. Verify stored records & KDS ticket presence before deleting confirmed rows
      int removedLocalCount = 0;
      if (confirmedSyncedUuids.isNotEmpty && !transportLost && !authRejected) {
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

      // Never leave POS half-switched if internet dropped or auth was rejected (401/403)
      final shouldSwitchOnline =
          switchModeOnSuccess && !transportLost && !authRejected;
      if (shouldSwitchOnline) {
        await AppModeController.instance.setOnlineMode();
        if (TerminalService.instance.hasTerminal) {
          KitchenAutoPrint.instance.start();
          ReceiptAutoPrint.instance.start();
          unawaited(NotificationCenter.instance.start());
        }
        emitProgress(
          OfflineSyncProgress(
            stage: 'refresh',
            totalOrders: totalEligible,
            processedOrders: processed,
            syncedOrders: syncedCount,
            omittedOrders: omittedCount,
            outOfStockOrders: outOfStockCount,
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

      final unsyncedTotal =
          outOfStockCount + omittedCount + failedCount + remainingPending;
      final ok = !transportLost &&
          !authRejected &&
          remainingPending == 0 &&
          failedCount == 0 &&
          outOfStockCount == 0;
      String summaryMsg;
      if (authRejected) {
        summaryMsg = abortError ??
            'Authentication failed (HTTP 401/403). Remaining orders were kept safely in Offline Mode.';
      } else if (transportLost) {
        summaryMsg =
            'Connection dropped mid-sync ($syncedCount synced). Remaining orders were kept safely in Offline Mode.';
      } else if (outOfStockCount > 0 || omittedCount > 0 || failedCount > 0) {
        final notes = <String>[
          if (outOfStockCount > 0)
            '$outOfStockCount order(s) skipped (Out of Stock – Please Update Order)',
          if (omittedCount > 0) '$omittedCount omitted conflict(s)',
          if (failedCount > 0) '$failedCount failed',
        ];
        final prompt = outOfStockCount > 0
            ? ' Please update the affected Out of Stock order(s) in Offline Sales History before retrying synchronization.'
            : '';
        summaryMsg =
            'Synced $syncedCount order(s), $unsyncedTotal unsynced (${notes.join(', ')}).$prompt';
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
        outOfStockCount: outOfStockCount,
        failedCount: failedCount,
        removedLocalCount: removedLocalCount,
        remainingPendingCount: remainingPending,
        omittedOrders: omittedInfos,
        outOfStockOrders: outOfStockInfos,
        message: (transportLost || authRejected)
            ? (abortError ?? summaryMsg)
            : summaryMsg,
      );
    } finally {
      _isSyncing = false;
      isSyncingNotifier.value = false;
    }
  }

  /// Calls `POST /api/orders/resolve-sync-conflict` for an explicitly selected
  /// resolution (`merge`, `acceptSub`, or `acceptPrimary`), updates local SQLite
  /// with the authoritative server order, and refreshes floor/queue state.
  Future<Map<String, dynamic>> resolveSyncConflict({
    required OfflineOmittedOrderInfo conflict,
    required OrderConflictResolution resolution,
    Map<String, int> shiftIdMap = const {},
  }) async {
    try {
      final user = await AuthService.instance.getStoredUser();
      final bizId = user?.businessId.trim() ?? '';
      final resKey = switch (resolution) {
        OrderConflictResolution.merge => 'merge',
        OrderConflictResolution.acceptSub => 'accept_sub',
        OrderConflictResolution.acceptPrimary => 'accept_primary',
      };

      final uri =
          Uri.parse('${AppConstants.baseUrl}/api/orders/resolve-sync-conflict');
      final headers = await AuthService.instance.getAuthHeaders(isJson: true);
      final response = await client
          .post(
            uri,
            headers: headers,
            body: jsonEncode({
              if (bizId.isNotEmpty) 'business_id': bizId,
              'resolution': resKey,
              'server_order_id': conflict.serverOrderId,
              'client_order_uuid': conflict.clientOrderUuid,
              'primary_order': conflict.primaryOrder ?? const {},
              'shift_id_map': shiftIdMap,
            }),
          )
          .timeout(const Duration(seconds: 30));

      final body = ApiErrorHelper.fromHttpResponse(response);
      if (response.statusCode < 200 ||
          response.statusCode >= 300 ||
          body['success'] != true) {
        return {
          'success': false,
          'message':
              body['message']?.toString() ?? 'Failed to resolve order conflict.',
        };
      }

      final authoritativeOrder = body['order'] is Map
          ? Map<String, dynamic>.from(body['order'] as Map)
          : null;
      await OrderSqlite.instance.resolveLocalConflictOrder(
        clientOrderUuid: conflict.clientOrderUuid,
        serverOrder: authoritativeOrder,
        businessId: bizId,
      );
      unawaited(FloorPlanState.instance.refresh());
      return {
        'success': true,
        'resolution': resKey,
        'order': authoritativeOrder,
      };
    } catch (e) {
      return ApiErrorHelper.fromException(e);
    }
  }

  static Map<String, dynamic> _fallbackOmittedChangesMap(
    Map<String, dynamic> rawOrd,
  ) {
    final added = StockService.extractItemsRequiringOfflineSyncValidation(rawOrd);
    return {
      'added_items': added
          .map((it) => {
                'product_id': it['product_id'],
                'product_name': it['product_name']?.toString() ?? 'Item',
                'quantity': AppConstants.parseInt(it['quantity'], 1),
                'price': AppConstants.parseDouble(it['price']),
              })
          .toList(),
      'target_order_status': rawOrd['order_status']?.toString() ?? '',
      'offline_discount_type': rawOrd['discount_type']?.toString() ?? 'none',
      'offline_discount_value':
          AppConstants.parseDouble(rawOrd['discount_value']),
      'offline_discount_amount':
          AppConstants.parseDouble(rawOrd['discount_amount']),
      'offline_grand_total': AppConstants.parseDouble(
        rawOrd['payable_amount'] ?? rawOrd['grand_total'],
      ),
    };
  }

  Future<void> _resetOutOfStockOrdersToPending(String businessId) async {
    const batchLimit = 500;
    final seen = <String>{};
    while (true) {
      final rows = await OrderSqlite.instance.getPendingOrdersForSync(
        businessId: businessId,
        limit: batchLimit,
        statuses: const ['out_of_stock'],
      );
      if (rows.isEmpty) break;
      int resetInBatch = 0;
      for (final row in rows) {
        final uuid = row['client_order_uuid']?.toString() ?? '';
        if (uuid.isEmpty || !seen.add(uuid)) continue;
        await OrderSqlite.instance.updateOrderSyncOutcome(
          clientOrderUuid: uuid,
          syncStatus: 'pending',
          syncError: null,
          businessId: businessId,
        );
        resetInBatch++;
      }
      if (resetInBatch == 0 || rows.length < batchLimit) break;
    }
  }

  Future<void> _resetFailedOrdersToPending(String businessId) async {
    const batchLimit = 500;
    final seen = <String>{};
    while (true) {
      final rows = await OrderSqlite.instance.getPendingOrdersForSync(
        businessId: businessId,
        limit: batchLimit,
        statuses: const ['failed'],
      );
      if (rows.isEmpty) break;
      int resetInBatch = 0;
      for (final row in rows) {
        final uuid = row['client_order_uuid']?.toString() ?? '';
        if (uuid.isEmpty || !seen.add(uuid)) continue;
        await OrderSqlite.instance.updateOrderSyncOutcome(
          clientOrderUuid: uuid,
          syncStatus: 'pending',
          syncError: null,
          businessId: businessId,
        );
        resetInBatch++;
      }
      if (resetInBatch == 0 || rows.length < batchLimit) break;
    }
  }
}
