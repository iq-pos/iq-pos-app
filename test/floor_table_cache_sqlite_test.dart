import 'dart:io';
import 'package:flutter_test/flutter_test.dart';

import 'package:flutter_frontend/data/floor_table_cache.dart';
import 'package:flutter_frontend/data/floor_table_cache_sqlite.dart';
import 'package:flutter_frontend/models/floor_table_model.dart';

void main() {
  late SqliteFloorTableCache cache;
  late Directory tempDir;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('floor_table_cache_test_');
    SqliteFloorTableCache.directoryOverride = tempDir.path;
    cache = SqliteFloorTableCache();
    await cache.open();
  });

  tearDown(() async {
    await cache.clear();
    await cache.close(); // Release file handle before deletion (important on Windows).
    SqliteFloorTableCache.directoryOverride = null;
    try {
      tempDir.deleteSync(recursive: true);
    } catch (_) {
      // Best-effort cleanup — Windows may keep a brief hold on the file.
    }
  });

  final floors = [
    FloorModel(id: 1, name: 'Ground Floor', tableCount: 3),
    FloorModel(id: 2, name: 'First Floor', tableCount: 2),
  ];

  final tables = [
    TableModel(
      id: 1,
      floorId: 1,
      floorName: 'Ground Floor',
      tableName: 'Table 1',
      pax: 4,
      status: 'Available',
      hasActiveOrder: false,
    ),
    TableModel(
      id: 2,
      floorId: 1,
      floorName: 'Ground Floor',
      tableName: 'Table 2',
      pax: 2,
      status: 'Available',
      hasActiveOrder: false,
    ),
    TableModel(
      id: 3,
      floorId: 2,
      floorName: 'First Floor',
      tableName: 'Table 3',
      pax: 6,
      status: 'Reserved',
      hasActiveOrder: true,
      activeOrderId: 101,
      activeOrderNumber: 'ORD-001',
    ),
  ];

  const businessId = 'biz-001';
  const otherBusinessId = 'biz-002';
  final syncedAt = DateTime.now();

  group('SqliteFloorTableCache — basic read/write', () {
    test('empty read returns CachedFloorPlan.empty', () async {
      final plan = await cache.read(businessId);
      expect(plan.isEmpty, isTrue);
    });

    test('replaceFloorPlan stores and reads back correctly', () async {
      await cache.replaceFloorPlan(
        businessId: businessId,
        floors: floors,
        tables: tables,
        syncedAt: syncedAt,
      );

      final plan = await cache.read(businessId);
      expect(plan.floors.length, 2);
      expect(plan.tables.length, 3);
      expect(plan.syncedAt, isNotNull);
      expect(plan.tableById[1]!.pax, 4);
      expect(plan.tableById[2]!.pax, 2);
      expect(plan.tableById[3]!.pax, 6);
    });

    test('floors are keyed by business_id', () async {
      await cache.replaceFloorPlan(
        businessId: businessId,
        floors: floors,
        tables: tables,
        syncedAt: syncedAt,
      );
      await cache.replaceFloorPlan(
        businessId: otherBusinessId,
        floors: [FloorModel(id: 10, name: 'Other Floor')],
        tables: [],
        syncedAt: syncedAt,
      );

      final plan1 = await cache.read(businessId);
      final plan2 = await cache.read(otherBusinessId);

      expect(plan1.floors.length, 2);
      expect(plan2.floors.length, 1);
      expect(plan2.floors.first.name, 'Other Floor');
    });
  });

  group('SqliteFloorTableCache — updateTableStatus', () {
    setUp(() async {
      await cache.replaceFloorPlan(
        businessId: businessId,
        floors: floors,
        tables: tables,
        syncedAt: syncedAt,
      );
    });

    test('updates status columns but leaves other tables alone', () async {
      await cache.updateTableStatus(
        businessId: businessId,
        tableId: 1,
        status: 'Reserved',
        hasActiveOrder: true,
        activeOrderId: 200,
        activeOrderNumber: 'ORD-100',
      );

      final plan = await cache.read(businessId);
      final t1 = plan.tableById[1]!;
      final t2 = plan.tableById[2]!;

      expect(t1.status, 'Reserved');
      expect(t1.hasActiveOrder, isTrue);
      expect(t1.activeOrderId, 200);
      expect(t1.activeOrderNumber, 'ORD-100');

      // Table 2 must be untouched.
      expect(t2.status, 'Available');
      expect(t2.hasActiveOrder, isFalse);
    });

    test('clearing active order sets has_active_order to false', () async {
      await cache.updateTableStatus(
        businessId: businessId,
        tableId: 3,
        status: 'Available',
        hasActiveOrder: false,
      );

      final plan = await cache.read(businessId);
      final t3 = plan.tableById[3]!;
      expect(t3.status, 'Available');
      expect(t3.hasActiveOrder, isFalse);
      expect(t3.activeOrderId, isNull);
    });
  });

  group('SqliteFloorTableCache — retainOnly', () {
    test('drops other business rows, keeps this one', () async {
      await cache.replaceFloorPlan(
        businessId: businessId,
        floors: floors,
        tables: tables,
        syncedAt: syncedAt,
      );
      await cache.replaceFloorPlan(
        businessId: otherBusinessId,
        floors: [FloorModel(id: 10, name: 'Other')],
        tables: [],
        syncedAt: syncedAt,
      );

      await cache.retainOnly(businessId);

      final kept = await cache.read(businessId);
      final dropped = await cache.read(otherBusinessId);

      expect(kept.isNotEmpty, isTrue);
      expect(dropped.isEmpty, isTrue);
    });
  });

  group('SqliteFloorTableCache — upsert / remove', () {
    setUp(() async {
      await cache.replaceFloorPlan(
        businessId: businessId,
        floors: floors,
        tables: tables,
        syncedAt: syncedAt,
      );
    });

    test('upsertFloors updates existing floor name', () async {
      await cache.upsertFloors(businessId, [
        FloorModel(id: 1, name: 'Ground Floor (Renamed)', tableCount: 3),
      ]);
      final plan = await cache.read(businessId);
      final f1 = plan.floors.firstWhere((f) => f.id == 1);
      expect(f1.name, 'Ground Floor (Renamed)');
    });

    test('removeFloor deletes floor and its tables', () async {
      await cache.removeFloor(businessId, 1);
      final plan = await cache.read(businessId);
      expect(plan.floors.any((f) => f.id == 1), isFalse);
      // Tables on floor 1 (table 1 and 2) must also be gone.
      expect(plan.tables.any((t) => t.floorId == 1), isFalse);
      // Table 3 on floor 2 must survive.
      expect(plan.tables.any((t) => t.id == 3), isTrue);
    });

    test('removeTable drops only that table', () async {
      await cache.removeTable(businessId, 2);
      final plan = await cache.read(businessId);
      expect(plan.tables.any((t) => t.id == 2), isFalse);
      expect(plan.tables.length, 2);
    });
  });

  group('SqliteFloorTableCache — persistence', () {
    test('data survives close and reopen', () async {
      await cache.replaceFloorPlan(
        businessId: businessId,
        floors: floors,
        tables: tables,
        syncedAt: syncedAt,
      );

      // Simulate restart by creating a new cache instance pointing at the same file.
      SqliteFloorTableCache.directoryOverride = tempDir.path;
      final cache2 = SqliteFloorTableCache();
      await cache2.open();

      final plan = await cache2.read(businessId);
      expect(plan.floors.length, 2);
      expect(plan.tables.length, 3);
    });
  });

  group('InMemoryFloorTableCache — same contract, no disk', () {
    final memCache = InMemoryFloorTableCache();

    test('read/write/updateStatus behave identically to SQLite version', () async {
      await memCache.replaceFloorPlan(
        businessId: businessId,
        floors: floors,
        tables: tables,
        syncedAt: syncedAt,
      );

      await memCache.updateTableStatus(
        businessId: businessId,
        tableId: 1,
        status: 'Reserved',
        hasActiveOrder: true,
        activeOrderId: 200,
        activeOrderNumber: 'ORD-200',
      );

      final plan = await memCache.read(businessId);
      expect(plan.tableById[1]!.status, 'Reserved');
      expect(plan.tableById[1]!.activeOrderId, 200);
    });

    test('tablesForFloor returns only that floor', () {
      // Already populated from previous test — use a fresh state.
      final plan = CachedFloorPlan(floors: floors, tables: tables);
      expect(plan.tablesForFloor(1).length, 2);
      expect(plan.tablesForFloor(2).length, 1);
    });
  });

  group('TableModel & SQLite Pax Count support', () {
    test('TableModel serialization and deserialization with pax', () {
      final json = {
        'id': 10,
        'floor_id': 1,
        'table_name': 'Table 10',
        'status': 'Available',
        'pax': 8,
        'shape': 'Rectangle',
      };
      final table = TableModel.fromJson(json);
      expect(table.pax, 8);

      final serialized = table.toJson();
      expect(serialized['pax'], 8);

      final copied = table.copyWith(pax: 12);
      expect(copied.pax, 12);
      expect(copied.tableName, 'Table 10');
    });

    test('TableModel handles string or null pax gracefully', () {
      final t1 = TableModel.fromJson({
        'id': 11,
        'floor_id': 1,
        'table_name': 'Table 11',
        'pax': '6',
      });
      expect(t1.pax, 6);

      final t2 = TableModel.fromJson({
        'id': 12,
        'floor_id': 1,
        'table_name': 'Table 12',
      });
      expect(t2.pax, 0);
    });

    test('SQLite cache persists pax across cache reload (offline simulation)', () async {
      await cache.replaceFloorPlan(
        businessId: businessId,
        floors: floors,
        tables: [
          TableModel(id: 50, floorId: 1, tableName: 'VIP 1', pax: 10),
          TableModel(id: 51, floorId: 1, tableName: 'Booth 2', pax: 4),
        ],
        syncedAt: syncedAt,
      );

      // Re-read from cache
      final plan = await cache.read(businessId);
      final vip = plan.tableById[50];
      final booth = plan.tableById[51];

      expect(vip, isNotNull);
      expect(vip!.pax, 10);
      expect(booth, isNotNull);
      expect(booth!.pax, 4);
    });
  });
}
