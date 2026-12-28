import 'dart:async';

import 'package:flutter/foundation.dart';

import '../data/floor_table_cache.dart';
import '../data/floor_table_repository.dart';
import '../data/order_sqlite.dart';
import '../models/floor_table_model.dart';
import '../services/app_mode_controller.dart';
import '../services/auth_service.dart';
import '../services/settings_service.dart';
import '../services/socket_service.dart';
import '../utils/api_error_helper.dart';

// ══════════════════════════════════════════════════════
//  FLOOR PLAN STATE  —  the shared floor/table state
//
//                    Dine-In ──────────▶ FloorPlanState ──▶ FloorTableRepository
//              Settings Screen ─────────────┘                       │
//                                     notifyListeners         Local Floor DB
//                                                              (SQLite + Memory)
//
//  One state singleton for the whole POS, loaded once per login. Dine-In
//  and Settings both read from it and neither calls the Table/Floor API
//  on routine navigation — walking Dine-In → Settings → Dine-In costs
//  nothing: the data is already here.
//
//  The split with the repository underneath is deliberate. The repository
//  is where the floor plan *lives* (SQLite, survives restarts). This is
//  what the app is *using* — the floors/tables currently on screen and
//  the notification that they changed. Neither can do the other's job.
// ══════════════════════════════════════════════════════

enum FloorPlanStatus {
  /// Nothing has asked for it yet.
  idle,

  /// A first load is in flight.
  loading,

  /// Data is ready to show. Not the same as "fresh from the server".
  ready,
}

class FloorPlanState extends ChangeNotifier {
  FloorPlanState._();
  static final FloorPlanState instance = FloorPlanState._();

  // ── Injectable dependencies ──────────────────────────

  @visibleForTesting
  FloorTableRepository repository = FloorTableRepository.instance;

  /// How the state learns which restaurant it belongs to.
  @visibleForTesting
  Future<String> Function() resolveBusinessId = () async {
    try {
      final user = await AuthService.instance.getStoredUser();
      return user?.businessId.trim() ?? '';
    } catch (_) {
      return '';
    }
  };

  // ── In-memory state ──────────────────────────────────

  String _businessId = '';

  List<FloorModel> _floors = const [];
  List<TableModel> _tables = const [];

  /// Tables keyed by floor id for fast filtered lookup.
  Map<int, List<TableModel>> _tablesByFloor = const {};

  /// Tables keyed by id for O(1) lookup.
  Map<int, TableModel> _tableById = const {};

  FloorPlanStatus _status = FloorPlanStatus.idle;
  bool _isRefreshing = false;
  bool _isReconnectSyncing = false;
  bool _hasTriggeredLaunchStatusSync = false;
  Future<bool>? _launchStatusSyncFuture;
  String? _lastError;
  bool _lastErrorOffline = false;
  DateTime? _lastSyncedAt;
  final Map<int, Future<void>> _tableActionQueues = <int, Future<void>>{};

  // ── Public getters ───────────────────────────────────

  List<FloorModel> get floors => _floors;
  List<TableModel> get tables => _tables;
  FloorPlanStatus get status => _status;
  bool get isLoading => _status == FloorPlanStatus.loading;
  bool get isInitialLoading =>
      _status == FloorPlanStatus.loading && _floors.isEmpty;
  bool get isRefreshing => _isRefreshing;
  bool get hasTriggeredLaunchStatusSync => _hasTriggeredLaunchStatusSync;
  bool get isReady => _status == FloorPlanStatus.ready;
  String? get lastError => _lastError;
  bool get lastErrorOffline => _lastErrorOffline;
  Map<String, dynamic> get lastErrorResult => {
        'success': false,
        'offline': _lastErrorOffline,
        'errorType': _lastErrorOffline ? 'offline' : 'api_error',
        'message': _lastError ?? ApiErrorHelper.somethingWentWrongMessage,
      };
  DateTime? get lastSyncedAt => _lastSyncedAt;
  String get currentBusinessId => _businessId;

  /// Tables for one floor, from the in-memory index (free — no search).
  List<TableModel> tablesForFloor(int floorId) =>
      _tablesByFloor[floorId] ?? const [];

  /// One table by id, or null.
  TableModel? tableById(int id) => _tableById[id];

  // ── Loading ──────────────────────────────────────────

  /// Ensures the floor plan is loaded exactly once per session.
  ///
  /// 1. If in-memory state is populated for the current business → nothing.
  /// 2. If SQLite has rows → load them immediately (0ms, notifies listeners).
  /// 3. Otherwise → download from API and store in SQLite + memory.
  ///
  /// A second concurrent call while already loading/ready is a no-op.
  Future<void> ensureLoaded() async {
    if (_status == FloorPlanStatus.loading || _status == FloorPlanStatus.ready) {
      return;
    }

    final businessId = await resolveBusinessId();

    // If already populated for this business, nothing more to do.
    if (_businessId == businessId && _floors.isNotEmpty) return;

    _status = FloorPlanStatus.loading;
    _businessId = businessId;
    _lastError = null;
    notifyListeners();

    // Step 1: read from cache (SQLite or in-memory fallback).
    // This is near-instant and gives the UI something to show immediately.
    final cached = await repository.loadCached(businessId);
    if (cached.isNotEmpty) {
      _apply(cached);
      _status = FloorPlanStatus.ready;
      notifyListeners();
      return;
    }

    // Step 2: check SharedPreferences populated by Sync Settings API.
    try {
      final settings = SettingsService.instance;
      if (await settings.hasSyncedFloors() && await settings.hasSyncedTables()) {
        final syncedFloors = await settings.getLocalFloors();
        final syncedTables = await settings.getLocalTables();
        final syncedAt = await settings.getLastSyncedSettingsAt();
        _floors = List.unmodifiable(syncedFloors);
        _tables = List.unmodifiable(syncedTables);
        _lastSyncedAt = syncedAt ?? DateTime.now();
        _rebuildIndexes();
        _status = FloorPlanStatus.ready;
        _lastError = null;
        notifyListeners();
        return;
      }
    } catch (e) {
      debugPrint('FloorPlanState.ensureLoaded SharedPreferences fallback warning: $e');
    }

    // Step 3: cache and SharedPreferences are empty — skip network in Offline Mode.
    if (AppModeController.instance.isOfflineMode) {
      _floors = const [];
      _tables = const [];
      _rebuildIndexes();
      _status = FloorPlanStatus.ready;
      _lastError = null;
      _lastErrorOffline = false;
      notifyListeners();
      return;
    }

    // Cache and SharedPreferences are empty — must go to the network in Online Mode.
    final result = await repository.syncAll(businessId: businessId);

    if (result.success) {
      _applyFromSync(result);
      _status = FloorPlanStatus.ready;
      _lastError = null;
      try {
        final settings = SettingsService.instance;
        await settings.saveLocalFloors(result.floors);
        await settings.saveLocalTables(result.tables);
      } catch (_) {}
    } else {
      _lastError = result.message;
      _status = FloorPlanStatus.ready; // show whatever we have (still empty)
    }
    notifyListeners();
  }

  /// Hydrates in-memory state and local repository cache directly from an
  /// already-fetched Sync Settings payload without issuing extra HTTP calls.
  Future<void> applySyncedFloorPlan({
    required List<FloorModel> floors,
    required List<TableModel> tables,
    DateTime? syncedAt,
  }) async {
    final effectiveSyncedAt = syncedAt ?? DateTime.now();
    final businessId = await resolveBusinessId();
    _businessId = businessId;
    _floors = List.unmodifiable(floors);
    _tables = List.unmodifiable(tables);
    _lastSyncedAt = effectiveSyncedAt;
    _lastError = null;
    _status = FloorPlanStatus.ready;
    _rebuildIndexes();
    notifyListeners();

    if (businessId.isNotEmpty) {
      await persistSyncedFloorPlan(
        businessId: businessId,
        floors: floors,
        tables: tables,
        syncedAt: effectiveSyncedAt,
      );
    }

    try {
      final settings = SettingsService.instance;
      await settings.saveLocalFloors(floors);
      await settings.saveLocalTables(tables);
    } catch (_) {}
  }

  /// Stores already-synced floors and tables into the local repository cache
  /// without mutating an uninitialized in-memory session state or hitting the network.
  Future<void> persistSyncedFloorPlan({
    String? businessId,
    required List<FloorModel> floors,
    required List<TableModel> tables,
    DateTime? syncedAt,
  }) async {
    final resolvedBusinessId =
        (businessId != null && businessId.trim().isNotEmpty)
            ? businessId.trim()
            : await resolveBusinessId();
    if (resolvedBusinessId.isEmpty) return;

    try {
      await repository.saveFloorPlanLocally(
        businessId: resolvedBusinessId,
        floors: floors,
        tables: tables,
        syncedAt: syncedAt ?? DateTime.now(),
      );
    } catch (e) {
      debugPrint('FloorPlanState.persistSyncedFloorPlan cache save warning: $e');
    }
  }

  /// Forces a full sync from the API regardless of cache state.
  ///
  /// Returns true on success. Leaves whatever is on screen untouched until
  /// the new data arrives, so a Refresh never empties the floor plan mid-use.
  Future<bool> refresh() async {
    if (AppModeController.instance.isOfflineMode) {
      _lastError = 'Floor plan server sync is unavailable in Offline Mode.';
      _lastErrorOffline = false;
      notifyListeners();
      return false;
    }
    if (_isRefreshing) return false;

    _isRefreshing = true;
    _lastError = null;
    _lastErrorOffline = false;
    notifyListeners();

    final businessId = await resolveBusinessId();
    final result = await repository.syncAll(businessId: businessId);

    _isRefreshing = false;

    if (result.success) {
      await _commitSyncResult(businessId, result);
      return true;
    } else {
      _lastError = result.message;
      _lastErrorOffline = result.offline;
      notifyListeners();
      return false;
    }
  }

  /// App-launch lightweight synchronization: reads cached data first for
  /// instant display via [ensureLoaded], then calls the lightweight floor/table
  /// status endpoint ONCE per app launch to update statuses immediately.
  ///
  /// Repeated calls (e.g. during normal screen navigation) are no-ops.
  Future<bool> syncTableStatusesOnLaunch() async {
    if (AppModeController.instance.isOfflineMode) {
      await ensureLoaded();
      return true;
    }
    if (_hasTriggeredLaunchStatusSync) {
      return await (_launchStatusSyncFuture ?? Future<bool>.value(false));
    }
    _hasTriggeredLaunchStatusSync = true;
    final future = _runLaunchStatusSync();
    _launchStatusSyncFuture = future;
    return await future;
  }

  Future<bool> _runLaunchStatusSync() async {
    await ensureLoaded();

    final businessId =
        _businessId.isNotEmpty ? _businessId : await resolveBusinessId();
    final result = await repository.syncStatuses(
      businessId: businessId,
      includeActiveOrders: true,
    );

    if (result.success) {
      await _commitSyncResult(businessId, result);
      return true;
    }

    return false;
  }

  /// Refreshes table statuses cleanly after a Socket.IO reconnection so any
  /// table transitions missed during a network dropout are recovered.
  Future<bool> syncTableStatusesAfterReconnect() async {
    if (AppModeController.instance.isOfflineMode) return false;
    if (_isRefreshing || _isReconnectSyncing) return false;
    _isReconnectSyncing = true;
    try {
      await ensureLoaded();
      final businessId =
          _businessId.isNotEmpty ? _businessId : await resolveBusinessId();
      if (businessId.isEmpty) return false;
      final result = await repository.syncStatuses(
      businessId: businessId,
      includeActiveOrders: true,
    );
      if (result.success) {
        await _commitSyncResult(businessId, result);
        return true;
      }
      return false;
    } catch (e) {
      debugPrint('FloorPlanState.syncTableStatusesAfterReconnect warning: $e');
      return false;
    } finally {
      _isReconnectSyncing = false;
    }
  }

  Future<void> _commitSyncResult(
    String businessId,
    FloorPlanSyncResult result,
  ) async {
    _businessId = businessId;
    _applyFromSync(result);
    _lastError = null;
    _lastErrorOffline = false;
    notifyListeners();
    try {
      final settings = SettingsService.instance;
      await settings.saveLocalFloors(result.floors);
      await settings.saveLocalTables(result.tables);
    } catch (_) {}
  }

  // ── Immediate local mutations ─────────────────────────────────────────────
  //
  // All of these update BOTH the in-memory state and the SQLite cache in one
  // call, then fire notifyListeners() for instant UI repaint.
  // None of them call the API — they are used AFTER a successful API call.

  /// Executes table state & storage mutations strictly sequentially per [tableId]
  /// so concurrent orders affecting different tables run independently while
  /// multiple updates for the same table preserve exact arrival order.
  ///
  /// When the queue for [tableId] is idle, [action] begins immediately in the
  /// current microtask so synchronous in-memory visibility is preserved.
  Future<void> _enqueueForTable(
    int tableId,
    Future<void> Function() action,
  ) {
    final prev = _tableActionQueues[tableId];
    final Future<void> currentRun = prev == null
        ? action()
        : prev.catchError((_) {}).then((_) => action());

    late final Future<void> tracked;
    tracked = currentRun.whenComplete(() {
      if (identical(_tableActionQueues[tableId], tracked)) {
        _tableActionQueues.remove(tableId);
      }
    });
    _tableActionQueues[tableId] = tracked;
    return tracked;
  }

  /// Called after a Dine-In order is successfully placed (Kitchen In).
  ///
  /// Marks the table as Reserved with the new active order, locally and in
  /// SQLite. No call to GET /api/tables.
  Future<void> onTableOrderPlaced({
    required int tableId,
    required int orderId,
    required String orderNumber,
  }) =>
      _enqueueForTable(tableId, () async {
        await _mutateTable(tableId, (t) => t.copyWith(
              status: 'Reserved',
              hasActiveOrder: true,
              activeOrderId: orderId,
              activeOrderNumber: orderNumber,
            ));

        await _persistTableStatus(
          tableId: tableId,
          status: 'Reserved',
          hasActiveOrder: true,
          activeOrderId: orderId,
          activeOrderNumber: orderNumber,
        );
      });

  /// Called after a Dine-In order is completed / paid.
  ///
  /// Marks the table as Completed (displayed as Red "Paid") locally and in
  /// SQLite until staff explicitly click Close Table. No API call.
  Future<void> onTablePaymentCompleted({required int tableId}) =>
      _enqueueForTable(tableId, () async {
        await _mutateTable(tableId, (t) => t.copyWith(
              status: 'Completed',
              hasActiveOrder: false,
              clearActiveOrder: true,
            ));

        await _persistTableStatus(
          tableId: tableId,
          status: 'Completed',
          hasActiveOrder: false,
        );

        await OrderSqlite.instance.clearActiveOrdersForTable(
          tableId,
          businessId: _businessId,
        );
      });

  /// Called after a Dine-In order is cancelled or staff clicks Close Table.
  ///
  /// Marks the table as Available locally and in SQLite. No API call.
  Future<void> onTableReleased({required int tableId}) =>
      _enqueueForTable(tableId, () async {
        await _mutateTable(tableId, (t) => t.copyWith(
              status: 'Available',
              hasActiveOrder: false,
              clearActiveOrder: true,
            ));

        await _persistTableStatus(
          tableId: tableId,
          status: 'Available',
          hasActiveOrder: false,
        );

        await OrderSqlite.instance.clearActiveOrdersForTable(
          tableId,
          businessId: _businessId,
        );
      });

  /// Called after a manual reserve/unreserve toggle (Available ↔ Reserved).
  ///
  /// Updates locally and in SQLite. The backend already confirmed the change
  /// before this is called, so no API call is needed here.
  Future<void> onTableStatusChanged({
    required int tableId,
    required String status,
  }) =>
      _enqueueForTable(tableId, () async {
        await _mutateTable(tableId, (t) => t.copyWith(
              status: status,
            ));

        final existing = _tableById[tableId];
        await _persistTableStatus(
          tableId: tableId,
          status: status,
          hasActiveOrder: existing?.hasActiveOrder ?? false,
          activeOrderId: existing?.activeOrderId,
          activeOrderNumber: existing?.activeOrderNumber,
        );
      });

  // ── Real-time event handlers (Socket.IO) ──────────────────────────────────

  /// Handles an incoming `table.updated` Socket.IO event from another terminal.
  ///
  /// The event payload is the minimal update the backend sends — at minimum
  /// `table_id` and `status`. We merge it into local state immediately.
  Future<void> handleLiveTableUpdate(Map<String, dynamic> data) async {
    if (AppModeController.instance.isOfflineMode) return;
    final tableId = data['table_id'] is int
        ? data['table_id'] as int
        : int.tryParse(data['table_id']?.toString() ?? '');
    if (tableId == null) return;

    await _enqueueForTable(tableId, () async {
      final status = data['status'] as String?;
      final hasActiveOrder = data['has_active_order'] == true ||
          data['has_active_order'] == 1 ||
          data['has_active_order'] == '1';
      final activeOrderId = data['active_order_id'] is int
          ? data['active_order_id'] as int?
          : int.tryParse(data['active_order_id']?.toString() ?? '');
      final activeOrderNumber = data['active_order_number'] as String?;

      if (status != null) {
        await _mutateTable(tableId, (t) => t.copyWith(
              status: status,
              hasActiveOrder: hasActiveOrder,
              activeOrderId: hasActiveOrder ? (activeOrderId ?? t.activeOrderId) : null,
              activeOrderNumber:
                  hasActiveOrder ? (activeOrderNumber ?? t.activeOrderNumber) : null,
              clearActiveOrder: !hasActiveOrder,
            ));

        await _persistTableStatus(
          tableId: tableId,
          status: status,
          hasActiveOrder: hasActiveOrder,
          activeOrderId: hasActiveOrder ? activeOrderId : null,
          activeOrderNumber: hasActiveOrder ? activeOrderNumber : null,
        );

        if (status == 'Available' ||
            status == 'Completed' ||
            (data.containsKey('has_active_order') && !hasActiveOrder)) {
          await OrderSqlite.instance.clearActiveOrdersForTable(
            tableId,
            businessId: _businessId,
          );
        }
      }
    });
  }

  /// Handles an incoming `order.created` / `order.updated` Socket.IO event.
  ///
  /// For Dine-In orders we reflect the table becoming Reserved immediately,
  /// so the floor plan on all terminals stays accurate without an API refetch.
  Future<void> handleLiveOrderEvent(OrderEvent event) async {
    if (AppModeController.instance.isOfflineMode) return;
    if (!event.isDineIn) return;
    final tableId = event.tableId;
    if (tableId == null) return;

    await _enqueueForTable(tableId, () async {
      final isClosed = event.isCompleted || event.orderStatus == 'Cancelled';
      final targetStatus = event.orderStatus == 'Cancelled'
          ? 'Available'
          : (event.isCompleted ? 'Completed' : 'Reserved');
      final hasActive = !isClosed;
      final activeId = isClosed ? null : event.orderId;
      final activeNum = isClosed ? null : event.orderNumber;

      await _mutateTable(tableId, (t) => t.copyWith(
            status: targetStatus,
            hasActiveOrder: hasActive,
            activeOrderId: activeId,
            activeOrderNumber: activeNum,
            clearActiveOrder: isClosed,
          ));

      await _persistTableStatus(
        tableId: tableId,
        status: targetStatus,
        hasActiveOrder: hasActive,
        activeOrderId: activeId,
        activeOrderNumber: activeNum,
      );

      if (isClosed) {
        if (event.orderStatus == 'Cancelled') {
          await OrderSqlite.instance.deleteOrder(event.orderId);
        } else {
          await OrderSqlite.instance.updateOrderStatus(event.orderId, event.orderStatus);
        }
        await OrderSqlite.instance.clearActiveOrdersForTable(
          tableId,
          businessId: _businessId,
        );
      }
    });
  }

  // ── Session lifecycle ─────────────────────────────────────────────────────

  /// Resets the in-memory state on sign-out.
  ///
  /// The cached SQLite rows are left on disk — the next sign-in for the
  /// same business reads them instantly. A different business has its rows
  /// dropped on the first load via retainOnly().
  void endSession() {
    _floors = const [];
    _tables = const [];
    _tablesByFloor = const {};
    _tableById = const {};
    _tableActionQueues.clear();
    _businessId = '';
    _status = FloorPlanStatus.idle;
    _isRefreshing = false;
    _isReconnectSyncing = false;
    _hasTriggeredLaunchStatusSync = false;
    _launchStatusSyncFuture = null;
    _lastError = null;
    _lastErrorOffline = false;
    _lastSyncedAt = null;
    notifyListeners();
  }

  /// For tests — resets everything including status so ensureLoaded() runs fresh.
  @visibleForTesting
  Future<void> resetForTests() async {
    endSession();
  }

  // ── Private helpers ───────────────────────────────────────────────────────

  /// Applies a [CachedFloorPlan] (from SQLite) into in-memory state.
  void _apply(CachedFloorPlan plan) {
    _floors = List.unmodifiable(plan.floors);
    _tables = List.unmodifiable(plan.tables);
    _lastSyncedAt = plan.syncedAt;
    _rebuildIndexes();
  }

  /// Applies a [FloorPlanSyncResult] (from API) into in-memory state.
  void _applyFromSync(FloorPlanSyncResult result) {
    _floors = List.unmodifiable(result.floors);
    _tables = List.unmodifiable(result.tables);
    _lastSyncedAt = result.syncedAt;
    _rebuildIndexes();
  }

  void _rebuildIndexes() {
    final byFloor = <int, List<TableModel>>{};
    for (final t in _tables) {
      byFloor.putIfAbsent(t.floorId, () => <TableModel>[]).add(t);
    }
    _tablesByFloor = Map<int, List<TableModel>>.unmodifiable(
      byFloor.map((k, v) => MapEntry(k, List<TableModel>.unmodifiable(v))),
    );
    _tableById = Map<int, TableModel>.unmodifiable({for (final t in _tables) t.id: t});
  }

  /// Applies a function to one table in the in-memory list.
  ///
  /// If the table is not found (e.g. a socket event for a table not yet
  /// cached), the state is left alone. The next full sync will pick it up.
  Future<void> _mutateTable(
      int tableId, TableModel Function(TableModel) transform) async {
    final index = _tables.indexWhere((t) => t.id == tableId);
    if (index == -1) return;

    final updated = List<TableModel>.from(_tables);
    updated[index] = transform(updated[index]);
    _tables = List.unmodifiable(updated);
    _rebuildIndexes();
    notifyListeners();
  }

  Future<void> _persistTableStatus({
    required int tableId,
    required String status,
    required bool hasActiveOrder,
    int? activeOrderId,
    String? activeOrderNumber,
  }) async {
    try {
      await SettingsService.instance.updateLocalTableStatus(
        tableId: tableId,
        status: status,
        hasActiveOrder: hasActiveOrder,
        activeOrderId: activeOrderId,
        activeOrderNumber: activeOrderNumber,
      );
    } catch (_) {}

    if (_businessId.isEmpty) return;
    await repository.updateTableLocally(
      businessId: _businessId,
      tableId: tableId,
      status: status,
      hasActiveOrder: hasActiveOrder,
      activeOrderId: activeOrderId,
      activeOrderNumber: activeOrderNumber,
    );
  }
}
