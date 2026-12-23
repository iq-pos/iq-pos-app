import 'dart:async';

import 'package:flutter/foundation.dart';

import '../models/floor_table_model.dart';
import '../services/floor_table_service.dart';
import '../utils/api_error_helper.dart';
import 'floor_table_cache.dart';
import 'floor_table_cache_unsupported.dart'
    if (dart.library.io) 'floor_table_cache_sqlite.dart';
import 'order_sqlite.dart';

// ══════════════════════════════════════════════════════
//  FLOOR / TABLE REPOSITORY
//
//  The only thing in the app that knows the floor plan has two sources.
//
//      ┌──────────────────┐     ┌─────────────────────────┐
//      │  Floor/Table API │     │  Local Floor/Table DB   │
//      └────────┬─────────┘     └───────────┬─────────────┘
//               └──────────────┬────────────┘
//                              ▼
//                  FloorTableRepository
//                              ▼
//                     FloorPlanState
//
//  Screens ask FloorPlanState; FloorPlanState asks this. Nothing above this
//  line decides when to hit the network.
// ══════════════════════════════════════════════════════

/// What a sync attempt produced.
class FloorPlanSyncResult {
  final bool success;
  final bool offline;
  final String? message;
  final List<FloorModel> floors;
  final List<TableModel> tables;
  final DateTime? syncedAt;

  const FloorPlanSyncResult._({
    required this.success,
    this.offline = false,
    this.message,
    this.floors = const [],
    this.tables = const [],
    this.syncedAt,
  });

  const FloorPlanSyncResult.success({
    required List<FloorModel> floors,
    required List<TableModel> tables,
    required DateTime syncedAt,
  }) : this._(
          success: true,
          floors: floors,
          tables: tables,
          syncedAt: syncedAt,
        );

  const FloorPlanSyncResult.failure(String message, {bool offline = false})
      : this._(success: false, offline: offline, message: message);
}

class FloorTableRepository {
  FloorTableRepository._();

  /// Protected constructor for test subclasses.
  @visibleForTesting
  FloorTableRepository.forTesting();

  static final FloorTableRepository instance = FloorTableRepository._();

  /// Overridable so tests can run against a cache that is not a real file.
  @visibleForTesting
  FloorTableCache cache = createFloorTableCache();

  /// How long any one cache operation may take before it is abandoned.
  static const Duration _cacheTimeout = Duration(seconds: 5);

  bool _cacheOpened = false;

  /// Opens the cache once. Safe to call many times.
  Future<void> _ensureCacheOpen() async {
    if (_cacheOpened) return;
    _cacheOpened = true;
    await cache.open();
  }

  // ── Read from local storage ────────────────────────

  /// Returns everything stored for [businessId], or empty if nothing cached.
  ///
  /// Never throws. A cache error returns the empty plan and the caller falls
  /// back to a network sync.
  Future<CachedFloorPlan> loadCached(String businessId) async {
    await _ensureCacheOpen();
    try {
      return await cache
          .read(businessId)
          .timeout(_cacheTimeout, onTimeout: () => const CachedFloorPlan.empty());
    } catch (e) {
      debugPrint('FloorTableRepository.loadCached error: $e');
      return const CachedFloorPlan.empty();
    }
  }

  // ── Full sync from API ─────────────────────────────

  /// Fetches all floors and all tables from the API and writes to the cache.
  ///
  /// Runs the two requests in parallel. On any failure the existing cached
  /// data is left alone — a network blip must not wipe a working floor plan.
  Future<FloorPlanSyncResult> syncAll({required String businessId}) async {
    await _ensureCacheOpen();

    try {
      // Parallel fetch — floors and tables together.
      final results = await Future.wait([
        FloorTableService.instance.getFloors(forceApi: true),
        FloorTableService.instance.getTables(forceApi: true),
      ]);

      final floorsResult = results[0];
      final tablesResult = results[1];

      if (floorsResult['success'] != true) {
        final offline =
            ApiErrorHelper.classifyResult(floorsResult) == ApiErrorKind.offline;
        return FloorPlanSyncResult.failure(
          floorsResult['message'] as String? ??
              (offline
                  ? ApiErrorHelper.internetUnavailableMessage
                  : ApiErrorHelper.somethingWentWrongMessage),
          offline: offline,
        );
      }

      if (tablesResult['success'] != true) {
        final offline =
            ApiErrorHelper.classifyResult(tablesResult) == ApiErrorKind.offline;
        return FloorPlanSyncResult.failure(
          tablesResult['message'] as String? ??
              (offline
                  ? ApiErrorHelper.internetUnavailableMessage
                  : ApiErrorHelper.somethingWentWrongMessage),
          offline: offline,
        );
      }

      final floors = (floorsResult['floors'] as List<dynamic>).cast<FloorModel>();
      final tables = (tablesResult['tables'] as List<dynamic>).cast<TableModel>();

      final syncedAt = DateTime.now();

      // Remove other businesses, write the new plan.
      await _withCacheTimeout(() => cache.retainOnly(businessId));
      await _withCacheTimeout(
        () => cache.replaceFloorPlan(
          businessId: businessId,
          floors: floors,
          tables: tables,
          syncedAt: syncedAt,
        ),
      );

      return FloorPlanSyncResult.success(
        floors: floors,
        tables: tables,
        syncedAt: syncedAt,
      );
    } catch (e) {
      final err = ApiErrorHelper.fromException(e);
      return FloorPlanSyncResult.failure(
        err['message'] as String,
        offline: err['offline'] == true,
      );
    }
  }

  /// Lightweight status sync for app launch / reconnect: fetches floors, tables,
  /// latest table statuses, and optionally hydrated active Dine-In orders from
  /// `GET /api/floors/statuses?include_active_orders=1`, persisting both to SQLite.
  Future<FloorPlanSyncResult> syncStatuses({
    required String businessId,
    bool includeActiveOrders = false,
  }) async {
    await _ensureCacheOpen();

    try {
      final statusResult = await FloorTableService.instance.getFloorTableStatuses(
        includeActiveOrders: includeActiveOrders,
      );
      if (statusResult['success'] != true) {
        final offline =
            ApiErrorHelper.classifyResult(statusResult) == ApiErrorKind.offline;
        return FloorPlanSyncResult.failure(
          statusResult['message'] as String? ??
              (offline
                  ? ApiErrorHelper.internetUnavailableMessage
                  : ApiErrorHelper.somethingWentWrongMessage),
          offline: offline,
        );
      }

      final remoteFloors =
          (statusResult['floors'] as List<dynamic>).cast<FloorModel>();
      final remoteTables =
          (statusResult['tables'] as List<dynamic>).cast<TableModel>();

      final existing = await loadCached(businessId);
      final prevFloorById = {for (final f in existing.floors) f.id: f};
      final prevTableById = {for (final t in existing.tables) t.id: t};

      final mergedFloors = remoteFloors.map((rf) {
        final prev = prevFloorById[rf.id];
        if (prev == null) return rf;
        return FloorModel(
          id: rf.id,
          name: rf.name,
          tableCount: rf.tableCount,
          canvasWidth: prev.canvasWidth,
          canvasHeight: prev.canvasHeight,
          createdAt: prev.createdAt,
        );
      }).toList(growable: false);

      final mergedTables = remoteTables.map((rt) {
        final prev = prevTableById[rt.id];
        if (prev == null) return rt;
        return prev.copyWith(
          floorId: rt.floorId,
          floorName: rt.floorName ?? prev.floorName,
          tableName: rt.tableName,
          status: rt.status,
          pax: rt.pax,
          hasActiveOrder: rt.hasActiveOrder,
          activeOrderId: rt.activeOrderId,
          activeOrderNumber: rt.activeOrderNumber,
          clearActiveOrder: !rt.hasActiveOrder,
        );
      }).toList(growable: false);

      final syncedAt = DateTime.now();
      await _withCacheTimeout(() => cache.retainOnly(businessId));
      await _withCacheTimeout(
        () => cache.replaceFloorPlan(
          businessId: businessId,
          floors: mergedFloors,
          tables: mergedTables,
          syncedAt: syncedAt,
        ),
      );

      if (includeActiveOrders && statusResult['active_orders'] is List) {
        final rawOrders = (statusResult['active_orders'] as List)
            .whereType<Map>()
            .map((m) => Map<String, dynamic>.from(m))
            .toList(growable: false);
        await OrderSqlite.instance.syncActiveDineInOrders(
          rawOrders,
          businessId: businessId,
        );
      }

      return FloorPlanSyncResult.success(
        floors: mergedFloors,
        tables: mergedTables,
        syncedAt: syncedAt,
      );
    } catch (e) {
      final err = ApiErrorHelper.fromException(e);
      return FloorPlanSyncResult.failure(
        err['message'] as String,
        offline: err['offline'] == true,
      );
    }
  }

  // ── Targeted local mutations ───────────────────────

  /// Stores already-synced floors and tables into the local cache without
  /// issuing network requests.
  Future<void> saveFloorPlanLocally({
    required String businessId,
    required List<FloorModel> floors,
    required List<TableModel> tables,
    DateTime? syncedAt,
  }) async {
    await _ensureCacheOpen();
    final effectiveSyncedAt = syncedAt ?? DateTime.now();
    await _withCacheTimeout(() => cache.retainOnly(businessId));
    await _withCacheTimeout(
      () => cache.replaceFloorPlan(
        businessId: businessId,
        floors: floors,
        tables: tables,
        syncedAt: effectiveSyncedAt,
      ),
    );
  }

  /// Updates only the status fields for one table — no network call.
  Future<void> updateTableLocally({
    required String businessId,
    required int tableId,
    required String status,
    required bool hasActiveOrder,
    int? activeOrderId,
    String? activeOrderNumber,
  }) async {
    await _ensureCacheOpen();
    await _withCacheTimeout(
      () => cache.updateTableStatus(
        businessId: businessId,
        tableId: tableId,
        status: status,
        hasActiveOrder: hasActiveOrder,
        activeOrderId: activeOrderId,
        activeOrderNumber: activeOrderNumber,
      ),
    );
  }

  /// Upserts floors into the cache — used after addFloor / updateFloor.
  Future<void> upsertFloorsLocally(
      String businessId, List<FloorModel> floors) async {
    await _ensureCacheOpen();
    await _withCacheTimeout(() => cache.upsertFloors(businessId, floors));
  }

  /// Removes a floor and all its tables from the cache — used after deleteFloor.
  Future<void> removeFloorLocally(String businessId, int floorId) async {
    await _ensureCacheOpen();
    await _withCacheTimeout(() => cache.removeFloor(businessId, floorId));
  }

  /// Upserts tables into the cache — used after addTable / updateTable.
  Future<void> upsertTablesLocally(
      String businessId, List<TableModel> tables) async {
    await _ensureCacheOpen();
    await _withCacheTimeout(() => cache.upsertTables(businessId, tables));
  }

  /// Removes a table from the cache — used after deleteTable.
  Future<void> removeTableLocally(String businessId, int tableId) async {
    await _ensureCacheOpen();
    await _withCacheTimeout(() => cache.removeTable(businessId, tableId));
  }

  /// Clears all cached data — called on business change.
  Future<void> retainLocationContext(
    String businessId, {
    int? locationId,
  }) async {
    await _ensureCacheOpen();
    await _withCacheTimeout(
      () => cache.retainOnly(businessId, locationId: locationId),
    );
  }

  Future<void> clearAll() async {
    await _ensureCacheOpen();
    await _withCacheTimeout(() => cache.clear());
  }

  // ── Internal ──────────────────────────────────────

  Future<void> _withCacheTimeout(Future<void> Function() fn) async {
    try {
      await fn().timeout(_cacheTimeout);
    } catch (e) {
      debugPrint('FloorTableRepository cache op error: $e');
    }
  }
}
