import '../models/floor_table_model.dart';
import '../services/location_service.dart';

// ══════════════════════════════════════════════════════
//  FLOOR / TABLE CACHE
//
//  The local half of the floor plan: what this device already knows about
//  floors and tables, held so that opening Dine-In costs nothing after the
//  first load.
//
//      Floor/Table API ──▶ FloorTableRepository ──▶ FloorTableCache (SQLite)
//                                                          │
//                                                          ▼
//                                                  FloorPlanState (in-memory)
//                                                          │
//                                                    Dine-In Screen
//
//  Everything here is keyed by business_id. One till can be used by two
//  different restaurants, and a floor plan must never leak between them —
//  so every row carries the business it belongs to, every read is filtered
//  by it, and signing in as a different business drops the previous one's
//  rows before syncing the new one.
//
//  An interface rather than a class because the storage underneath is not
//  the same everywhere: Windows/Linux/macOS use sqflite_common_ffi, mobile
//  uses sqflite, and web uses the in-memory fallback below. Everything above
//  this line is written once against the interface.
// ══════════════════════════════════════════════════════

/// A floor plan read back out of local storage, for one business.
class CachedFloorPlan {
  final List<FloorModel> floors;
  final List<TableModel> tables;

  /// When the server was last successfully read, or null if it never has been.
  final DateTime? syncedAt;

  const CachedFloorPlan({
    this.floors = const [],
    this.tables = const [],
    this.syncedAt,
  });

  const CachedFloorPlan.empty() : this();

  /// Whether there is anything here worth showing.
  bool get isEmpty => floors.isEmpty && tables.isEmpty;
  bool get isNotEmpty => !isEmpty;

  /// Tables filtered to a particular floor.
  List<TableModel> tablesForFloor(int floorId) =>
      tables.where((t) => t.floorId == floorId).toList();

  /// A quick lookup map from table id → table.
  Map<int, TableModel> get tableById =>
      {for (final t in tables) t.id: t};
}

abstract class FloorTableCache {
  /// Prepares the store. Safe to call repeatedly; only the first does work.
  ///
  /// Never throws. A cache that cannot be opened leaves [isPersistent] false
  /// and the Dine-In screen running against the server alone.
  Future<void> open();

  /// Whether what is written here will still be here after a restart.
  bool get isPersistent;

  /// Everything stored for one business & active location, in one read.
  Future<CachedFloorPlan> read(String businessId, {int? locationId});

  /// Drops every business/location's rows except this active one.
  Future<void> retainOnly(String businessId, {int? locationId});

  /// Replaces one business/location's stored floor plan wholesale.
  Future<void> replaceFloorPlan({
    required String businessId,
    int? locationId,
    required List<FloorModel> floors,
    required List<TableModel> tables,
    required DateTime syncedAt,
  });

  /// Updates only the status fields of a single table.
  Future<void> updateTableStatus({
    required String businessId,
    int? locationId,
    required int tableId,
    required String status,
    required bool hasActiveOrder,
    int? activeOrderId,
    String? activeOrderNumber,
  });

  /// Writes the given floors (upsert), leaving tables and other floors alone.
  Future<void> upsertFloors(
    String businessId,
    List<FloorModel> floors, {
    int? locationId,
  });

  /// Drops a floor by id.
  Future<void> removeFloor(
    String businessId,
    int floorId, {
    int? locationId,
  });

  /// Writes the given tables (upsert), leaving other tables alone.
  Future<void> upsertTables(
    String businessId,
    List<TableModel> tables, {
    int? locationId,
  });

  /// Drops a table by id.
  Future<void> removeTable(
    String businessId,
    int tableId, {
    int? locationId,
  });

  /// Empties the store, for every business and location.
  Future<void> clear();
}

// ══════════════════════════════════════════════════════
//  IN-MEMORY FALLBACK
//
//  Used on web (no SQLite) and as the fallback after a failed open().
//  Keeps the floor plan alive for the session; cannot survive a restart.
// ══════════════════════════════════════════════════════

class InMemoryFloorTableCache implements FloorTableCache {
  final Map<String, CachedFloorPlan> _byScope = {};

  static int _effectiveLocationId(int? locationId) {
    if (locationId != null && locationId >= 0) return locationId;
    return LocationService.instance.currentLocationId ?? 0;
  }

  static String _scopeKey(String businessId, [int? locationId]) =>
      '${businessId.trim()}:${_effectiveLocationId(locationId)}';

  @override
  bool get isPersistent => false;

  @override
  Future<void> open() async {}

  @override
  Future<CachedFloorPlan> read(String businessId, {int? locationId}) async =>
      _byScope[_scopeKey(businessId, locationId)] ?? const CachedFloorPlan.empty();

  @override
  Future<void> retainOnly(String businessId, {int? locationId}) async {
    final key = _scopeKey(businessId, locationId);
    _byScope.removeWhere((k, _) => k != key);
  }

  @override
  Future<void> replaceFloorPlan({
    required String businessId,
    int? locationId,
    required List<FloorModel> floors,
    required List<TableModel> tables,
    required DateTime syncedAt,
  }) async {
    _byScope[_scopeKey(businessId, locationId)] = CachedFloorPlan(
      floors: List.unmodifiable(floors),
      tables: List.unmodifiable(tables),
      syncedAt: syncedAt,
    );
  }

  @override
  Future<void> updateTableStatus({
    required String businessId,
    int? locationId,
    required int tableId,
    required String status,
    required bool hasActiveOrder,
    int? activeOrderId,
    String? activeOrderNumber,
  }) async {
    final key = _scopeKey(businessId, locationId);
    final current = await read(businessId, locationId: locationId);
    final updated = current.tables.map((t) {
      if (t.id != tableId) return t;
      return t.copyWith(
        status: status,
        hasActiveOrder: hasActiveOrder,
        activeOrderId: hasActiveOrder ? (activeOrderId ?? t.activeOrderId) : null,
        activeOrderNumber: hasActiveOrder ? (activeOrderNumber ?? t.activeOrderNumber) : null,
        clearActiveOrder: !hasActiveOrder,
      );
    }).toList();
    _byScope[key] = CachedFloorPlan(
      floors: current.floors,
      tables: List.unmodifiable(updated),
      syncedAt: current.syncedAt,
    );
  }

  @override
  Future<void> upsertFloors(
    String businessId,
    List<FloorModel> floors, {
    int? locationId,
  }) async {
    final key = _scopeKey(businessId, locationId);
    final current = await read(businessId, locationId: locationId);
    final byId = {for (final f in current.floors) f.id: f};
    for (final f in floors) {
      byId[f.id] = f;
    }
    _byScope[key] = CachedFloorPlan(
      floors: List.unmodifiable(byId.values),
      tables: current.tables,
      syncedAt: current.syncedAt,
    );
  }

  @override
  Future<void> removeFloor(
    String businessId,
    int floorId, {
    int? locationId,
  }) async {
    final key = _scopeKey(businessId, locationId);
    final current = await read(businessId, locationId: locationId);
    _byScope[key] = CachedFloorPlan(
      floors: List.unmodifiable(current.floors.where((f) => f.id != floorId)),
      tables: List.unmodifiable(current.tables.where((t) => t.floorId != floorId)),
      syncedAt: current.syncedAt,
    );
  }

  @override
  Future<void> upsertTables(
    String businessId,
    List<TableModel> tables, {
    int? locationId,
  }) async {
    final key = _scopeKey(businessId, locationId);
    final current = await read(businessId, locationId: locationId);
    final byId = {for (final t in current.tables) t.id: t};
    for (final t in tables) {
      byId[t.id] = t;
    }
    _byScope[key] = CachedFloorPlan(
      floors: current.floors,
      tables: List.unmodifiable(byId.values),
      syncedAt: current.syncedAt,
    );
  }

  @override
  Future<void> removeTable(
    String businessId,
    int tableId, {
    int? locationId,
  }) async {
    final key = _scopeKey(businessId, locationId);
    final current = await read(businessId, locationId: locationId);
    _byScope[key] = CachedFloorPlan(
      floors: current.floors,
      tables: List.unmodifiable(current.tables.where((t) => t.id != tableId)),
      syncedAt: current.syncedAt,
    );
  }

  @override
  Future<void> clear() async => _byScope.clear();
}
