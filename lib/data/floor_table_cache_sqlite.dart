import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart' as ffi;

import '../models/floor_table_model.dart';
import '../services/location_service.dart';
import 'floor_table_cache.dart';

// ══════════════════════════════════════════════════════
//  SQLITE FLOOR / TABLE CACHE
//
//  The floor plan on disk. Sized for the real case — a restaurant with
//  multiple floors and dozens of tables whose POS has to open in under a
//  second — so writes go through one batched transaction, and columns a
//  query needs are indexed.
//
//  Every row carries `business_id`, and every statement is scoped by it.
//  That is what lets one till be shared by two restaurants without either
//  ever seeing the other's tables.
//
//  Each row keeps key columns for indexed queries, plus the full JSON
//  `payload` so a model survives the round trip exactly as the API sent it.
// ══════════════════════════════════════════════════════

/// Selects the cache this platform can actually use.
///
/// Chosen at compile time by the conditional import in
/// `floor_table_repository.dart` — web takes `floor_table_cache_unsupported.dart`
/// instead, so nothing here reaches a browser build.
FloorTableCache createFloorTableCache() => SqliteFloorTableCache();

class SqliteFloorTableCache implements FloorTableCache {
  Database? _db;
  bool _opened = false;

  /// Used until — or instead of — a database.
  final InMemoryFloorTableCache _fallback = InMemoryFloorTableCache();

  static const String _fileName = 'pos_floor_plan.db';

  /// Schema version. Bump + drop-and-resync on structural changes; no migration
  /// needed since rows are server copies and can always be re-fetched.
  static const int _schemaVersion = 4;

  static int _effectiveLocationId(int? locationId) {
    if (locationId != null && locationId >= 0) return locationId;
    return LocationService.instance.currentLocationId ?? 0;
  }

  static const int _batchSize = 200;

  /// Where to put the file, for tests that need a temporary directory.
  @visibleForTesting
  static String? directoryOverride;

  @override
  bool get isPersistent => _db != null;

  @override
  Future<void> open() async {
    if (_opened) return;
    _opened = true;

    try {
      final factory = _databaseFactory();
      if (factory == null) return;

      final directory =
          directoryOverride ?? (await getApplicationSupportDirectory()).path;
      final path = p.join(directory, _fileName);

      _db = await factory.openDatabase(
        path,
        options: OpenDatabaseOptions(
          version: _schemaVersion,
          onCreate: (db, version) => _createSchema(db),
          onUpgrade: (db, oldVersion, newVersion) async {
            await _dropSchema(db);
            await _createSchema(db);
          },
        ),
      );

      try {
        await _db?.execute('ALTER TABLE tables ADD COLUMN pax INTEGER NOT NULL DEFAULT 0');
      } catch (_) {
        // Column already exists or freshly created
      }
    } catch (error) {
      _db = null;
      debugPrint('FloorTableCache unavailable, running without it: $error');
    }
  }

  static ffi.DatabaseFactory? _databaseFactory() {
    if (Platform.isAndroid || Platform.isIOS) return databaseFactory;
    if (Platform.isWindows || Platform.isLinux || Platform.isMacOS) {
      ffi.sqfliteFfiInit();
      return ffi.databaseFactoryFfi;
    }
    return null;
  }

  static Future<void> _createSchema(Database db) async {
    await db.execute('''
      CREATE TABLE floors (
        id           INTEGER NOT NULL,
        business_id  TEXT    NOT NULL,
        location_id  INTEGER NOT NULL DEFAULT 0,
        name         TEXT    NOT NULL,
        table_count  INTEGER NOT NULL DEFAULT 0,
        payload      TEXT    NOT NULL,
        PRIMARY KEY (business_id, location_id, id)
      )
    ''');

    await db.execute('''
      CREATE TABLE tables (
        id                  INTEGER NOT NULL,
        business_id         TEXT    NOT NULL,
        location_id         INTEGER NOT NULL DEFAULT 0,
        floor_id            INTEGER NOT NULL,
        floor_name          TEXT,
        table_name          TEXT    NOT NULL,
        status              TEXT    NOT NULL DEFAULT 'Available',
        pax                 INTEGER NOT NULL DEFAULT 0,
        has_active_order    INTEGER NOT NULL DEFAULT 0,
        active_order_id     INTEGER,
        active_order_number TEXT,
        payload             TEXT    NOT NULL,
        PRIMARY KEY (business_id, location_id, id)
      )
    ''');

    await db.execute(
      'CREATE INDEX idx_tables_floor ON tables(business_id, location_id, floor_id)',
    );
    await db.execute(
      'CREATE INDEX idx_tables_status ON tables(business_id, location_id, status)',
    );

    await db.execute('''
      CREATE TABLE floor_sync_meta (
        key   TEXT PRIMARY KEY,
        value TEXT
      )
    ''');
  }

  static Future<void> _dropSchema(Database db) async {
    await db.execute('DROP TABLE IF EXISTS tables');
    await db.execute('DROP TABLE IF EXISTS floors');
    await db.execute('DROP TABLE IF EXISTS floor_sync_meta');
  }

  // ── Public API ────────────────────────────────────────

  /// Closes the database connection. Called in tests so the file can be deleted.
  Future<void> close() async {
    final db = _db;
    if (db == null) return;
    _db = null;
    _opened = false;
    try {
      await db.close();
    } catch (e) {
      debugPrint('FloorTableCache.close error: $e');
    }
  }

  @override
  Future<CachedFloorPlan> read(String businessId, {int? locationId}) async {
    final locId = _effectiveLocationId(locationId);
    final db = _db;
    if (db == null) return _fallback.read(businessId, locationId: locId);

    try {
      final floorRows = await db.query(
        'floors',
        where: 'business_id = ? AND location_id = ?',
        whereArgs: [businessId, locId],
        orderBy: 'id ASC',
      );
      final tableRows = await db.query(
        'tables',
        where: 'business_id = ? AND location_id = ?',
        whereArgs: [businessId, locId],
        orderBy: 'id ASC',
      );

      if (floorRows.isEmpty && tableRows.isEmpty) {
        return const CachedFloorPlan.empty();
      }

      final floors = floorRows.map((r) {
        final payload = jsonDecode(r['payload'] as String) as Map<String, dynamic>;
        return FloorModel.fromJson(payload);
      }).toList();

      final tables = tableRows.map((r) {
        final payload = jsonDecode(r['payload'] as String) as Map<String, dynamic>;
        final rawShape = payload['shape'] as String? ?? 'Square';
        final double defaultW = rawShape == 'Rectangle' ? 140.0 : 100.0;
        final double defaultH = rawShape == 'Rectangle' ? 90.0 : 100.0;
        final rawPax = r['pax'] ?? payload['pax'];
        final int paxCount = rawPax is int
            ? rawPax
            : rawPax is num
                ? rawPax.toInt()
                : int.tryParse(rawPax?.toString() ?? '') ?? 0;

        // Merge live status columns over the payload (payload may be stale
        // if only updateTableStatus was called after the last full sync).
        return TableModel(
          id: r['id'] as int,
          floorId: r['floor_id'] as int,
          floorName: r['floor_name'] as String?,
          tableName: r['table_name'] as String,
          status: r['status'] as String,
          pax: paxCount,
          shape: rawShape,
          positionX: (payload['position_x'] as num?)?.toDouble() ?? 0.0,
          positionY: (payload['position_y'] as num?)?.toDouble() ?? 0.0,
          width: (payload['width'] as num?)?.toDouble() ?? defaultW,
          height: (payload['height'] as num?)?.toDouble() ?? defaultH,
          hasActiveOrder: (r['has_active_order'] as int) == 1,
          activeOrderId: r['active_order_id'] as int?,
          activeOrderNumber: r['active_order_number'] as String?,
          qrUrl: payload['qr_url'] as String?,
          qrDataUrl: payload['qr_data_url'] as String?,
          createdAt: payload['created_at'] as String?,
        );
      }).toList();

      // Read syncedAt from meta.
      final metaKey = '${businessId}_${locId}_synced_at';
      final metaRows = await db.query(
        'floor_sync_meta',
        where: 'key = ?',
        whereArgs: [metaKey],
        limit: 1,
      );
      final syncedAt = metaRows.isNotEmpty
          ? DateTime.tryParse(metaRows.first['value'] as String? ?? '')
          : null;

      return CachedFloorPlan(
        floors: floors,
        tables: tables,
        syncedAt: syncedAt,
      );
    } catch (e) {
      debugPrint('FloorTableCache.read error: $e');
      return _fallback.read(businessId, locationId: locId);
    }
  }

  @override
  Future<void> retainOnly(String businessId, {int? locationId}) async {
    final locId = _effectiveLocationId(locationId);
    final db = _db;
    if (db == null) {
      await _fallback.retainOnly(businessId, locationId: locId);
      return;
    }
    try {
      await db.delete(
        'floors',
        where: 'business_id != ? OR location_id != ?',
        whereArgs: [businessId, locId],
      );
      await db.delete(
        'tables',
        where: 'business_id != ? OR location_id != ?',
        whereArgs: [businessId, locId],
      );
      await db.delete(
        'floor_sync_meta',
        where: 'key != ?',
        whereArgs: ['${businessId}_${locId}_synced_at'],
      );
      await _fallback.retainOnly(businessId, locationId: locId);
    } catch (e) {
      debugPrint('FloorTableCache.retainOnly error: $e');
    }
  }

  @override
  Future<void> replaceFloorPlan({
    required String businessId,
    int? locationId,
    required List<FloorModel> floors,
    required List<TableModel> tables,
    required DateTime syncedAt,
  }) async {
    final locId = _effectiveLocationId(locationId);
    final db = _db;
    if (db == null) {
      await _fallback.replaceFloorPlan(
        businessId: businessId,
        locationId: locId,
        floors: floors,
        tables: tables,
        syncedAt: syncedAt,
      );
      return;
    }
    try {
      await db.transaction((txn) async {
        await txn.delete(
          'floors',
          where: 'business_id = ? AND location_id = ?',
          whereArgs: [businessId, locId],
        );
        await txn.delete(
          'tables',
          where: 'business_id = ? AND location_id = ?',
          whereArgs: [businessId, locId],
        );

        // Floors in batches.
        for (var i = 0; i < floors.length; i += _batchSize) {
          final batch = txn.batch();
          for (final f in floors.skip(i).take(_batchSize)) {
            batch.insert('floors', {
              'id': f.id,
              'business_id': businessId,
              'location_id': locId,
              'name': f.name,
              'table_count': f.tableCount,
              'payload': jsonEncode(f.toJson()),
            }, conflictAlgorithm: ConflictAlgorithm.replace);
          }
          await batch.commit(noResult: true);
        }

        // Tables in batches.
        for (var i = 0; i < tables.length; i += _batchSize) {
          final batch = txn.batch();
          for (final t in tables.skip(i).take(_batchSize)) {
            batch.insert('tables', _tableRow(businessId, locId, t),
                conflictAlgorithm: ConflictAlgorithm.replace);
          }
          await batch.commit(noResult: true);
        }

        await txn.insert(
          'floor_sync_meta',
          {'key': '${businessId}_${locId}_synced_at', 'value': syncedAt.toIso8601String()},
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
      });

      await _fallback.replaceFloorPlan(
        businessId: businessId,
        locationId: locId,
        floors: floors,
        tables: tables,
        syncedAt: syncedAt,
      );
    } catch (e) {
      debugPrint('FloorTableCache.replaceFloorPlan error: $e');
    }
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
    final locId = _effectiveLocationId(locationId);
    final db = _db;
    if (db == null) {
      await _fallback.updateTableStatus(
        businessId: businessId,
        locationId: locId,
        tableId: tableId,
        status: status,
        hasActiveOrder: hasActiveOrder,
        activeOrderId: activeOrderId,
        activeOrderNumber: activeOrderNumber,
      );
      return;
    }
    try {
      await db.update(
        'tables',
        {
          'status': status,
          'has_active_order': hasActiveOrder ? 1 : 0,
          'active_order_id': hasActiveOrder ? activeOrderId : null,
          'active_order_number': hasActiveOrder ? activeOrderNumber : null,
        },
        where: 'business_id = ? AND location_id = ? AND id = ?',
        whereArgs: [businessId, locId, tableId],
      );
      await _fallback.updateTableStatus(
        businessId: businessId,
        locationId: locId,
        tableId: tableId,
        status: status,
        hasActiveOrder: hasActiveOrder,
        activeOrderId: activeOrderId,
        activeOrderNumber: activeOrderNumber,
      );
    } catch (e) {
      debugPrint('FloorTableCache.updateTableStatus error: $e');
    }
  }

  @override
  Future<void> upsertFloors(
    String businessId,
    List<FloorModel> floors, {
    int? locationId,
  }) async {
    final locId = _effectiveLocationId(locationId);
    final db = _db;
    if (db == null) {
      await _fallback.upsertFloors(businessId, floors, locationId: locId);
      return;
    }
    try {
      final batch = db.batch();
      for (final f in floors) {
        batch.insert('floors', {
          'id': f.id,
          'business_id': businessId,
          'location_id': locId,
          'name': f.name,
          'table_count': f.tableCount,
          'payload': jsonEncode(f.toJson()),
        }, conflictAlgorithm: ConflictAlgorithm.replace);
      }
      await batch.commit(noResult: true);
      await _fallback.upsertFloors(businessId, floors, locationId: locId);
    } catch (e) {
      debugPrint('FloorTableCache.upsertFloors error: $e');
    }
  }

  @override
  Future<void> removeFloor(
    String businessId,
    int floorId, {
    int? locationId,
  }) async {
    final locId = _effectiveLocationId(locationId);
    final db = _db;
    if (db == null) {
      await _fallback.removeFloor(businessId, floorId, locationId: locId);
      return;
    }
    try {
      await db.delete('floors',
          where: 'business_id = ? AND location_id = ? AND id = ?',
          whereArgs: [businessId, locId, floorId]);
      await db.delete('tables',
          where: 'business_id = ? AND location_id = ? AND floor_id = ?',
          whereArgs: [businessId, locId, floorId]);
      await _fallback.removeFloor(businessId, floorId, locationId: locId);
    } catch (e) {
      debugPrint('FloorTableCache.removeFloor error: $e');
    }
  }

  @override
  Future<void> upsertTables(
    String businessId,
    List<TableModel> tables, {
    int? locationId,
  }) async {
    final locId = _effectiveLocationId(locationId);
    final db = _db;
    if (db == null) {
      await _fallback.upsertTables(businessId, tables, locationId: locId);
      return;
    }
    try {
      final batch = db.batch();
      for (final t in tables) {
        batch.insert('tables', _tableRow(businessId, locId, t),
            conflictAlgorithm: ConflictAlgorithm.replace);
      }
      await batch.commit(noResult: true);
      await _fallback.upsertTables(businessId, tables, locationId: locId);
    } catch (e) {
      debugPrint('FloorTableCache.upsertTables error: $e');
    }
  }

  @override
  Future<void> removeTable(
    String businessId,
    int tableId, {
    int? locationId,
  }) async {
    final locId = _effectiveLocationId(locationId);
    final db = _db;
    if (db == null) {
      await _fallback.removeTable(businessId, tableId, locationId: locId);
      return;
    }
    try {
      await db.delete('tables',
          where: 'business_id = ? AND location_id = ? AND id = ?',
          whereArgs: [businessId, locId, tableId]);
      await _fallback.removeTable(businessId, tableId, locationId: locId);
    } catch (e) {
      debugPrint('FloorTableCache.removeTable error: $e');
    }
  }

  @override
  Future<void> clear() async {
    final db = _db;
    if (db == null) {
      await _fallback.clear();
      return;
    }
    try {
      await db.delete('floors');
      await db.delete('tables');
      await db.delete('floor_sync_meta');
      await _fallback.clear();
    } catch (e) {
      debugPrint('FloorTableCache.clear error: $e');
    }
  }

  // ── Helpers ──────────────────────────────────────────

  static Map<String, dynamic> _tableRow(
    String businessId,
    int locationId,
    TableModel t,
  ) => {
        'id': t.id,
        'business_id': businessId,
        'location_id': locationId,
        'floor_id': t.floorId,
        'floor_name': t.floorName,
        'table_name': t.tableName,
        'status': t.status,
        'pax': t.pax,
        'has_active_order': t.hasActiveOrder ? 1 : 0,
        'active_order_id': t.activeOrderId,
        'active_order_number': t.activeOrderNumber,
        'payload': jsonEncode(t.toJson()),
      };
}
