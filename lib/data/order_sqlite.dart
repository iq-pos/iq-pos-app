import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart' as ffi;

import '../constants/app_constants.dart';
import '../services/app_mode_controller.dart';
import '../services/location_service.dart';

/// Local SQLite storage for orders, guaranteeing that table order attributes
/// including `pax` (Pax Count), table_id, and items are stored and retained locally
/// and remain accessible offline.
class OrderSqlite {
  OrderSqlite._();
  static final OrderSqlite instance = OrderSqlite._();

  Database? _db;
  bool _opened = false;

  static const String _fileName = 'pos_orders.db';
  static const int _schemaVersion = 3;

  /// Temporary directory override for tests.
  @visibleForTesting
  static String? directoryOverride;

  /// Skip opening sqflite FFI / path_provider platform channels during FakeAsync
  /// widget tests so in-memory caching runs deterministically without deadlocking.
  @visibleForTesting
  bool skipDbOpenForTest = false;

  /// In-memory cache fallback for environments without SQLite (e.g. web or mocked unit tests).
  final Map<int, Map<String, dynamic>> _memoryOrders = {};

  bool get isPersistent => _db != null;

  /// Opens the SQLite database connection and ensures schema & migrations.
  Future<void> open() async {
    if (skipDbOpenForTest) return;
    if (_opened && _db != null) return;
    _opened = true;

    if (kIsWeb) return;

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
          onConfigure: (db) async {
            try {
              await db.execute('PRAGMA journal_mode=WAL;');
              await db.execute('PRAGMA synchronous=NORMAL;');
            } catch (_) {}
          },
          onCreate: (db, version) => _createSchema(db),
          onUpgrade: (db, oldVersion, newVersion) => _ensureSchemaMigration(db),
          onOpen: (db) => _ensureSchemaMigration(db),
        ),
      );
    } catch (e) {
      _db = null;
      debugPrint('OrderSqlite open warning: $e');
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
      CREATE TABLE IF NOT EXISTS orders (
        id                  INTEGER PRIMARY KEY,
        order_number        TEXT,
        business_id         TEXT,
        location_id         INTEGER NOT NULL DEFAULT 0,
        table_id            INTEGER,
        table_name          TEXT,
        floor_id            INTEGER,
        floor_name          TEXT,
        pax                 INTEGER NOT NULL DEFAULT 1,
        order_status        TEXT NOT NULL DEFAULT 'Pending',
        order_type          TEXT NOT NULL DEFAULT 'DineIn',
        subtotal            REAL,
        tax_amount          REAL,
        grand_total         REAL,
        payment_method      TEXT,
        customer_id         INTEGER,
        customer_name       TEXT,
        customer_phone      TEXT,
        client_order_uuid   TEXT,
        server_order_id     INTEGER,
        offline_order_number TEXT,
        sync_status         TEXT NOT NULL DEFAULT 'synced',
        requires_kitchen_prep INTEGER NOT NULL DEFAULT 1,
        offline_kitchen_status TEXT NOT NULL DEFAULT 'KitchenIn',
        kitchen_sent_snapshot TEXT,
        notes               TEXT,
        offline_created_at  TEXT,
        sync_error          TEXT,
        revision_number     INTEGER NOT NULL DEFAULT 1,
        terminal_id         INTEGER,
        base_items_snapshot TEXT,
        offline_added_items TEXT,
        payload             TEXT NOT NULL,
        created_at          TEXT,
        updated_at          TEXT
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS kitchen_tickets (
        id                    INTEGER PRIMARY KEY,
        order_id              INTEGER NOT NULL,
        server_order_id       INTEGER,
        order_number          TEXT,
        client_order_uuid     TEXT,
        client_ticket_uuid    TEXT,
        business_id           TEXT NOT NULL,
        location_id           INTEGER NOT NULL DEFAULT 0,
        table_id              INTEGER,
        table_name            TEXT,
        customer_name         TEXT,
        order_type            TEXT NOT NULL DEFAULT 'DineIn',
        kitchen_ticket_status TEXT NOT NULL DEFAULT 'KitchenIn',
        items_json            TEXT NOT NULL,
        void_items_json       TEXT,
        notes                 TEXT,
        sync_status           TEXT NOT NULL DEFAULT 'pending',
        offline_created_at    TEXT,
        created_at            TEXT,
        updated_at            TEXT
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS offline_sync_queue (
        seq_id          INTEGER PRIMARY KEY AUTOINCREMENT,
        business_id     TEXT NOT NULL,
        location_id     INTEGER NOT NULL DEFAULT 0,
        terminal_id     INTEGER NOT NULL DEFAULT 0,
        entity_type     TEXT NOT NULL,
        client_uuid     TEXT NOT NULL,
        idempotency_key TEXT NOT NULL UNIQUE,
        payload         TEXT NOT NULL,
        status          TEXT NOT NULL DEFAULT 'pending',
        retry_count     INTEGER NOT NULL DEFAULT 0,
        last_error      TEXT,
        created_at      TEXT NOT NULL
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS local_meta (
        meta_key   TEXT PRIMARY KEY,
        meta_value TEXT NOT NULL
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS cash_shifts_local (
        client_shift_uuid TEXT PRIMARY KEY,
        server_shift_id   INTEGER,
        shift_number      TEXT,
        business_id       TEXT NOT NULL,
        location_id       INTEGER NOT NULL DEFAULT 0,
        terminal_id       INTEGER NOT NULL DEFAULT 0,
        status            TEXT NOT NULL DEFAULT 'Open',
        sync_status       TEXT NOT NULL DEFAULT 'synced',
        payload           TEXT NOT NULL,
        opened_at         TEXT,
        closed_at         TEXT,
        updated_at        TEXT
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS cash_float_tx_local (
        client_tx_uuid    TEXT PRIMARY KEY,
        client_shift_uuid TEXT NOT NULL,
        server_shift_id   INTEGER,
        business_id       TEXT NOT NULL,
        location_id       INTEGER NOT NULL DEFAULT 0,
        terminal_id       INTEGER NOT NULL DEFAULT 0,
        transaction_type  TEXT NOT NULL,
        amount            REAL NOT NULL DEFAULT 0.0,
        reason            TEXT,
        notes             TEXT,
        sync_status       TEXT NOT NULL DEFAULT 'pending',
        payload           TEXT NOT NULL,
        created_at        TEXT NOT NULL
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS coupons_cache (
        id           INTEGER PRIMARY KEY,
        business_id  TEXT NOT NULL,
        location_id  INTEGER NOT NULL DEFAULT 0,
        coupon_code  TEXT NOT NULL,
        payload      TEXT NOT NULL,
        updated_at   TEXT
      )
    ''');

    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_orders_table_status ON orders(table_id, order_status, order_type)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_orders_biz ON orders(business_id)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_orders_biz_loc ON orders(business_id, location_id)',
    );
    await db.execute(
      'CREATE UNIQUE INDEX IF NOT EXISTS idx_orders_client_uuid ON orders(client_order_uuid)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_orders_sync_created ON orders(sync_status, created_at)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_orders_biz_loc_created ON orders(business_id, location_id, created_at DESC)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_sync_queue_status_seq ON offline_sync_queue(status, seq_id)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_coupons_cache_biz_loc ON coupons_cache(business_id, location_id)',
    );
    await db.execute(
      'CREATE UNIQUE INDEX IF NOT EXISTS idx_kt_local_order_id ON kitchen_tickets(order_id)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_kt_local_biz_status ON kitchen_tickets(business_id, sync_status)',
    );
  }

  static Future<void> _ensureSchemaMigration(Database db) async {
    await _createSchema(db);
    final alterations = <String>[
      'ALTER TABLE orders ADD COLUMN pax INTEGER NOT NULL DEFAULT 1',
      'ALTER TABLE orders ADD COLUMN location_id INTEGER NOT NULL DEFAULT 0',
      'ALTER TABLE orders ADD COLUMN client_order_uuid TEXT',
      'ALTER TABLE orders ADD COLUMN server_order_id INTEGER',
      'ALTER TABLE orders ADD COLUMN offline_order_number TEXT',
      "ALTER TABLE orders ADD COLUMN sync_status TEXT NOT NULL DEFAULT 'synced'",
      'ALTER TABLE orders ADD COLUMN requires_kitchen_prep INTEGER NOT NULL DEFAULT 1',
      "ALTER TABLE orders ADD COLUMN offline_kitchen_status TEXT NOT NULL DEFAULT 'KitchenIn'",
      'ALTER TABLE orders ADD COLUMN kitchen_sent_snapshot TEXT',
      'ALTER TABLE orders ADD COLUMN notes TEXT',
      'ALTER TABLE orders ADD COLUMN offline_created_at TEXT',
      'ALTER TABLE orders ADD COLUMN sync_error TEXT',
      'ALTER TABLE orders ADD COLUMN revision_number INTEGER NOT NULL DEFAULT 1',
      'ALTER TABLE orders ADD COLUMN terminal_id INTEGER',
      'ALTER TABLE orders ADD COLUMN base_items_snapshot TEXT',
      'ALTER TABLE orders ADD COLUMN offline_added_items TEXT',
    ];
    for (final sql in alterations) {
      try {
        await db.execute(sql);
      } catch (_) {}
    }
    const indexSqls = <String>[
      'CREATE INDEX IF NOT EXISTS idx_orders_biz_loc ON orders(business_id, location_id)',
      'CREATE UNIQUE INDEX IF NOT EXISTS idx_orders_client_uuid ON orders(client_order_uuid)',
      'CREATE INDEX IF NOT EXISTS idx_orders_sync_created ON orders(sync_status, created_at)',
      'CREATE INDEX IF NOT EXISTS idx_orders_biz_loc_created ON orders(business_id, location_id, created_at DESC)',
      'CREATE INDEX IF NOT EXISTS idx_sync_queue_status_seq ON offline_sync_queue(status, seq_id)',
      'CREATE INDEX IF NOT EXISTS idx_coupons_cache_biz_loc ON coupons_cache(business_id, location_id)',
      'CREATE UNIQUE INDEX IF NOT EXISTS idx_kt_local_order_id ON kitchen_tickets(order_id)',
      'CREATE INDEX IF NOT EXISTS idx_kt_local_biz_status ON kitchen_tickets(business_id, sync_status)',
    ];
    for (final sql in indexSqls) {
      try {
        await db.execute(sql);
      } catch (_) {}
    }
  }

  static int _effectiveLocationId(int? locationId) {
    if (locationId != null && locationId >= 0) return locationId;
    return LocationService.instance.currentLocationId ?? 0;
  }

  void _cacheBoundedInMemory(int orderId, Map<String, dynamic> normalized) {
    final status = normalized['order_status']?.toString() ?? '';
    final syncStatus = normalized['sync_status']?.toString() ?? 'synced';
    final isActive = status == 'Pending' || status == 'KitchenIn' || syncStatus != 'synced';
    if (isActive) {
      _memoryOrders[orderId] = normalized;
      return;
    }
    if (_memoryOrders.length >= 200) {
      final evictKeys = _memoryOrders.entries
          .where((e) {
            final st = e.value['order_status']?.toString() ?? '';
            final ss = e.value['sync_status']?.toString() ?? 'synced';
            return st != 'Pending' && st != 'KitchenIn' && ss == 'synced';
          })
          .map((e) => e.key)
          .take(50)
          .toList();
      for (final k in evictKeys) {
        _memoryOrders.remove(k);
      }
    }
    _memoryOrders[orderId] = normalized;
  }

  /// Saves or updates an order in the local SQLite database.
  Future<void> saveOrderFromMap(Map<String, dynamic> raw) async {
    final orderId = AppConstants.parseInt(raw['id'] ?? raw['order_id']);
    if (orderId == 0) return;

    final rawPax = raw['pax'];
    final int pax = rawPax is int
        ? rawPax
        : rawPax is num
            ? rawPax.toInt()
            : int.tryParse(rawPax?.toString() ?? '') ?? 1;

    final normalized = Map<String, dynamic>.from(raw);
    normalized['id'] = orderId;
    normalized['pax'] = pax;
    final resolvedServerId = raw['server_order_id'] != null
        ? AppConstants.parseInt(raw['server_order_id'])
        : (orderId > 0 ? orderId : null);
    if (resolvedServerId != null && resolvedServerId > 0) {
      normalized['server_order_id'] = resolvedServerId;
    }
    final revNum = raw['revision_number'] != null
        ? AppConstants.parseInt(raw['revision_number'], 1)
        : 1;
    normalized['revision_number'] = revNum > 0 ? revNum : 1;
    if (raw['base_items'] == null && raw['items'] is List) {
      normalized['base_items'] = List<dynamic>.from(raw['items'] as List);
    }

    _cacheBoundedInMemory(orderId, normalized);

    await open();
    final db = _db;
    if (db == null) return;

    try {
      final tableId = raw['table_id'] != null
          ? AppConstants.parseInt(raw['table_id'])
          : null;
      final floorId = raw['floor_id'] != null
          ? AppConstants.parseInt(raw['floor_id'])
          : null;
      final customerId = raw['customer_id'] != null
          ? AppConstants.parseInt(raw['customer_id'])
          : null;

      final rawLocId = raw['location_id'] != null
          ? AppConstants.parseInt(raw['location_id'])
          : 0;
      final locId = rawLocId > 0 ? rawLocId : _effectiveLocationId(null);
      if (locId > 0) {
        normalized['location_id'] = locId;
      }

      final baseItemsJson = normalized['base_items'] != null
          ? jsonEncode(normalized['base_items'])
          : null;
      final row = <String, dynamic>{
        'id': orderId,
        'order_number': raw['order_number']?.toString(),
        'business_id': raw['business_id']?.toString(),
        'location_id': locId,
        'table_id': tableId,
        'table_name': raw['table_name']?.toString(),
        'floor_id': floorId,
        'floor_name': raw['floor_name']?.toString(),
        'pax': pax,
        'order_status': raw['order_status']?.toString() ?? 'Pending',
        'order_type': raw['order_type']?.toString() ?? 'DineIn',
        'subtotal': raw['subtotal'] != null ? AppConstants.parseDouble(raw['subtotal']) : null,
        'tax_amount': raw['tax_amount'] != null ? AppConstants.parseDouble(raw['tax_amount']) : null,
        'grand_total': raw['grand_total'] != null ? AppConstants.parseDouble(raw['grand_total']) : null,
        'payment_method': raw['payment_method']?.toString(),
        'customer_id': customerId,
        'customer_name': raw['customer_name']?.toString(),
        'customer_phone': raw['customer_phone']?.toString(),
        'client_order_uuid': raw['client_order_uuid']?.toString(),
        'server_order_id': resolvedServerId,
        'offline_order_number': raw['offline_order_number']?.toString(),
        'sync_status': raw['sync_status']?.toString() ?? 'synced',
        'requires_kitchen_prep': raw['requires_kitchen_prep'] == false || raw['requires_kitchen_prep'] == 0 ? 0 : 1,
        'offline_kitchen_status': raw['offline_kitchen_status']?.toString() ?? 'KitchenIn',
        'kitchen_sent_snapshot': raw['kitchen_sent_snapshot']?.toString(),
        'notes': raw['notes']?.toString(),
        'offline_created_at': raw['offline_created_at']?.toString(),
        'sync_error': raw['sync_error']?.toString(),
        'revision_number': normalized['revision_number'],
        'terminal_id': raw['terminal_id'] != null ? AppConstants.parseInt(raw['terminal_id']) : null,
        'base_items_snapshot': baseItemsJson,
        'offline_added_items': raw['offline_added_items'] != null ? jsonEncode(raw['offline_added_items']) : null,
        'payload': jsonEncode(normalized),
        'created_at': raw['created_at']?.toString() ?? DateTime.now().toIso8601String(),
        'updated_at': DateTime.now().toIso8601String(),
      };

      await db.insert('orders', row, conflictAlgorithm: ConflictAlgorithm.replace);
      if (orderId > 0) {
        final nowIso = DateTime.now().toUtc().toIso8601String();
        final ticketStatus = raw['kitchen_ticket_status']?.toString() ??
            ((raw['order_status']?.toString() == 'Cancelled') ? 'Closed' : 'KitchenIn');
        await db.insert(
          'kitchen_tickets',
          {
            'id': orderId,
            'order_id': orderId,
            'server_order_id': resolvedServerId,
            'order_number': raw['order_number']?.toString(),
            'client_order_uuid': raw['client_order_uuid']?.toString(),
            'client_ticket_uuid': raw['client_ticket_uuid']?.toString(),
            'business_id': raw['business_id']?.toString() ?? '',
            'location_id': locId,
            'table_id': tableId,
            'table_name': raw['table_name']?.toString(),
            'customer_name': raw['customer_name']?.toString(),
            'order_type': raw['order_type']?.toString() ?? 'DineIn',
            'kitchen_ticket_status': ticketStatus,
            'items_json': jsonEncode(raw['items'] ?? const []),
            'void_items_json': jsonEncode(raw['void_items'] ?? const []),
            'notes': raw['notes']?.toString(),
            'sync_status': raw['sync_status']?.toString() ?? 'synced',
            'offline_created_at': raw['offline_created_at']?.toString(),
            'created_at': raw['created_at']?.toString() ?? nowIso,
            'updated_at': nowIso,
          },
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
      }
    } catch (e) {
      debugPrint('OrderSqlite.saveOrderFromMap error: $e');
    }
  }

  /// Retrieves the active ('KitchenIn' or 'Pending') Dine-In order for [tableId].
  Future<Map<String, dynamic>?> getActiveOrderForTable(
    int tableId, {
    String? businessId,
    int? locationId,
  }) async {
    final normalizedBiz = businessId?.trim() ?? '';
    final locId = _effectiveLocationId(locationId);

    // 1. Try SQLite first if available
    await open();
    final db = _db;
    if (db != null) {
      try {
        final clauses = <String>[
          'table_id = ?',
          "order_type = 'DineIn'",
          "order_status IN ('Pending', 'KitchenIn')",
        ];
        final whereArgs = <Object?>[tableId];
        if (normalizedBiz.isNotEmpty) {
          clauses.add("(business_id = ? OR business_id IS NULL OR business_id = '')");
          whereArgs.add(normalizedBiz);
        }
        if (locId > 0) {
          clauses.add('(location_id = ? OR location_id = 0 OR location_id IS NULL)');
          whereArgs.add(locId);
        }

        final rows = await db.query(
          'orders',
          where: clauses.join(' AND '),
          whereArgs: whereArgs,
          orderBy: 'id DESC',
          limit: 1,
        );

        if (rows.isNotEmpty) {
          final first = rows.first;
          final payloadStr = first['payload'] as String?;
          if (payloadStr != null && payloadStr.isNotEmpty) {
            final parsed = jsonDecode(payloadStr) as Map<String, dynamic>;
            parsed['order_status'] = first['order_status'] ?? parsed['order_status'];
            parsed['pax'] = (first['pax'] as int?) ?? parsed['pax'] ?? 1;
            return parsed;
          }
          final map = Map<String, dynamic>.from(first);
          map['pax'] = (first['pax'] as int?) ?? 1;
          return map;
        }
      } catch (e) {
        debugPrint('OrderSqlite.getActiveOrderForTable error: $e');
      }
    }

    // 2. Fallback to in-memory cache (pick newest matching order by id DESC)
    Map<String, dynamic>? latestMatch;
    int latestId = -1;
    for (final order in _memoryOrders.values) {
      final tId = AppConstants.parseInt(order['table_id']);
      final status = order['order_status']?.toString();
      final type = order['order_type']?.toString();
      final orderBiz = order['business_id']?.toString().trim() ?? '';
      final orderLoc = AppConstants.parseInt(order['location_id']);
      final bizMatches = normalizedBiz.isEmpty ||
          orderBiz.isEmpty ||
          orderBiz == normalizedBiz;
      final locMatches = locId <= 0 || orderLoc <= 0 || orderLoc == locId;

      if (tId == tableId &&
          type == 'DineIn' &&
          bizMatches &&
          locMatches &&
          (status == 'Pending' || status == 'KitchenIn')) {
        final id = AppConstants.parseInt(order['id'] ?? order['order_id']);
        if (id >= latestId) {
          latestId = id;
          latestMatch = order;
        }
      }
    }

    return latestMatch;
  }

  /// Updates `kitchen_sent_items` and/or `void_items` for an already cached order.
  Future<void> updateOrderKitchenState(
    int orderId, {
    List<Map<String, dynamic>>? kitchenSentItems,
    List<Map<String, dynamic>>? voidItems,
  }) async {
    if (orderId == 0) return;

    if (_memoryOrders.containsKey(orderId)) {
      if (kitchenSentItems != null) {
        _memoryOrders[orderId]!['kitchen_sent_items'] = kitchenSentItems;
      }
      if (voidItems != null) {
        _memoryOrders[orderId]!['void_items'] = voidItems;
      }
    }

    await open();
    final db = _db;
    if (db == null) return;

    try {
      final rows = await db.query(
        'orders',
        columns: ['payload'],
        where: 'id = ?',
        whereArgs: [orderId],
        limit: 1,
      );
      if (rows.isEmpty || rows.first['payload'] == null) return;

      final pMap = jsonDecode(rows.first['payload'] as String) as Map<String, dynamic>;
      if (kitchenSentItems != null) {
        pMap['kitchen_sent_items'] = kitchenSentItems;
      }
      if (voidItems != null) {
        pMap['void_items'] = voidItems;
      }

      await db.update(
        'orders',
        {
          'payload': jsonEncode(pMap),
          'updated_at': DateTime.now().toIso8601String(),
        },
        where: 'id = ?',
        whereArgs: [orderId],
      );
    } catch (e) {
      debugPrint('OrderSqlite.updateOrderKitchenState error: $e');
    }
  }

  /// Clears any stale local Pending/KitchenIn orders for [tableId] when the server
  /// confirms the table no longer has an active order.
  Future<void> clearActiveOrdersForTable(
    int tableId, {
    String? businessId,
  }) async {
    if (tableId <= 0) return;
    final normalizedBiz = businessId?.trim() ?? '';

    _memoryOrders.removeWhere((_, order) {
      final tId = AppConstants.parseInt(order['table_id']);
      final status = order['order_status']?.toString();
      final type = order['order_type']?.toString();
      final orderBiz = order['business_id']?.toString().trim() ?? '';
      final bizMatches = normalizedBiz.isEmpty ||
          orderBiz.isEmpty ||
          orderBiz == normalizedBiz;
      return tId == tableId &&
          type == 'DineIn' &&
          bizMatches &&
          (status == 'Pending' || status == 'KitchenIn');
    });

    await open();
    final db = _db;
    if (db == null) return;

    try {
      final whereClause = normalizedBiz.isNotEmpty
          ? "table_id = ? AND order_type = 'DineIn' AND order_status IN ('Pending', 'KitchenIn') AND (business_id = ? OR business_id IS NULL OR business_id = '')"
          : "table_id = ? AND order_type = 'DineIn' AND order_status IN ('Pending', 'KitchenIn')";
      final whereArgs = normalizedBiz.isNotEmpty
          ? <Object?>[tableId, normalizedBiz]
          : <Object?>[tableId];
      await db.delete('orders', where: whereClause, whereArgs: whereArgs);
    } catch (e) {
      debugPrint('OrderSqlite.clearActiveOrdersForTable error: $e');
    }
  }

  /// Retrieves an order by its ID.
  Future<Map<String, dynamic>?> getOrderById(int orderId) async {
    await open();
    final db = _db;
    if (db != null) {
      try {
        final rows = await db.query(
          'orders',
          where: 'id = ?',
          whereArgs: [orderId],
          limit: 1,
        );
        if (rows.isNotEmpty) {
          final first = rows.first;
          final payloadStr = first['payload'] as String?;
          if (payloadStr != null && payloadStr.isNotEmpty) {
            final parsed = jsonDecode(payloadStr) as Map<String, dynamic>;
            parsed['order_status'] = first['order_status'] ?? parsed['order_status'];
            parsed['pax'] = (first['pax'] as int?) ?? parsed['pax'] ?? 1;
            return parsed;
          }
          final map = Map<String, dynamic>.from(first);
          map['pax'] = (first['pax'] as int?) ?? 1;
          return map;
        }
      } catch (e) {
        debugPrint('OrderSqlite.getOrderById error: $e');
      }
    }

    return _memoryOrders[orderId];
  }

  /// Updates an order's status and optionally its Pax Count in SQLite.
  Future<void> updateOrderStatus(int orderId, String newStatus, {int? pax}) async {
    if (orderId == 0) return;

    if (_memoryOrders.containsKey(orderId)) {
      _memoryOrders[orderId]!['order_status'] = newStatus;
      if (pax != null && pax > 0) {
        _memoryOrders[orderId]!['pax'] = pax;
      }
    }

    await open();
    final db = _db;
    if (db == null) return;

    try {
      final rows = await db.query(
        'orders',
        columns: ['payload'],
        where: 'id = ?',
        whereArgs: [orderId],
        limit: 1,
      );
      String? updatedPayload;
      if (rows.isNotEmpty && rows.first['payload'] != null) {
        try {
          final pMap = jsonDecode(rows.first['payload'] as String) as Map<String, dynamic>;
          pMap['order_status'] = newStatus;
          if (pax != null && pax > 0) {
            pMap['pax'] = pax;
          }
          updatedPayload = jsonEncode(pMap);
        } catch (_) {}
      }

      final updates = <String, dynamic>{
        'order_status': newStatus,
        'updated_at': DateTime.now().toIso8601String(),
      };
      if (updatedPayload != null) {
        updates['payload'] = updatedPayload;
      }
      if (pax != null && pax > 0) {
        updates['pax'] = pax;
      }
      await db.update(
        'orders',
        updates,
        where: 'id = ?',
        whereArgs: [orderId],
      );
    } catch (e) {
      debugPrint('OrderSqlite.updateOrderStatus error: $e');
    }
  }

  /// Permanently deletes an individual order from local cache (memory + sqlite).
  Future<void> deleteOrder(int orderId) async {
    _memoryOrders.remove(orderId);
    await open();
    final db = _db;
    if (db != null) {
      try {
        await db.delete('orders', where: 'id = ?', whereArgs: [orderId]);
      } catch (e) {
        debugPrint('OrderSqlite.deleteOrder error: $e');
      }
    }
  }

  /// Drops cached orders belonging to other businesses or locations.
  Future<void> retainOnly(String businessId, {int? locationId}) async {
    final locId = _effectiveLocationId(locationId);
    final normalizedBiz = businessId.trim();
    _memoryOrders.removeWhere((_, order) {
      final orderBiz = order['business_id']?.toString().trim() ?? '';
      final orderLoc = AppConstants.parseInt(order['location_id']);
      if (normalizedBiz.isNotEmpty && orderBiz.isNotEmpty && orderBiz != normalizedBiz) {
        return true;
      }
      if (locId > 0 && orderLoc > 0 && orderLoc != locId) {
        return true;
      }
      return false;
    });
    await open();
    final db = _db;
    if (db != null) {
      try {
        await db.delete(
          'orders',
          where: 'business_id != ? OR location_id != ?',
          whereArgs: [normalizedBiz, locId],
        );
      } catch (e) {
        debugPrint('OrderSqlite.retainOnly error: $e');
      }
    }
  }

  /// Clears local orders storage (used for tests or cache resets).
  Future<void> clear() async {
    _memoryOrders.clear();
    await open();
    final db = _db;
    if (db != null) {
      try {
        await db.delete('orders');
        await db.delete('kitchen_tickets');
      } catch (_) {}
    }
  }

  /// Closes database connection (used for tests to allow file cleanup).
  Future<void> close() async {
    final db = _db;
    if (db == null) return;
    _db = null;
    _opened = false;
    try {
      await db.close();
    } catch (_) {}
  }

  // ══════════════════════════════════════════════════════════════════
  //  OFFLINE POS OUTBOX, HISTORY, CASH REGISTER & COUPONS
  // ══════════════════════════════════════════════════════════════════

  static int _memNegIdSeq = 0;
  static final Map<String, int> _memOrderNumSeq = {};

  /// Allocates a collision-free negative local order ID (-1, -2, ...) so
  /// offline orders never clash with positive MySQL auto-increment IDs.
  Future<int> allocateLocalNegativeOrderId() async {
    await open();
    final db = _db;
    if (db == null) {
      _memNegIdSeq -= 1;
      return _memNegIdSeq;
    }

    return db.transaction((txn) async {
      final rows = await txn.query(
        'local_meta',
        where: 'meta_key = ?',
        whereArgs: ['next_neg_order_id'],
        limit: 1,
      );
      int nextId = -1;
      if (rows.isNotEmpty) {
        final cur = int.tryParse('${rows.first['meta_value']}') ?? -1;
        nextId = cur <= -1 ? cur : -1;
      } else {
        final minRows = await txn.rawQuery('SELECT MIN(id) AS min_id FROM orders');
        final minExisting = (minRows.first['min_id'] as num?)?.toInt() ?? 0;
        if (minExisting < 0) nextId = minExisting - 1;
      }
      await txn.insert(
        'local_meta',
        {'meta_key': 'next_neg_order_id', 'meta_value': '${nextId - 1}'},
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
      return nextId;
    });
  }

  /// Allocates a sequential terminal-scoped offline order number, e.g. `OFF-T4-00001`.
  Future<String> allocateOfflineOrderNumber({
    required String businessId,
    required int terminalId,
  }) async {
    final cleanBiz = businessId.trim();
    final safeTerm = terminalId > 0 ? terminalId : 0;
    final key = 'off_seq_${cleanBiz}_$safeTerm';

    await open();
    final db = _db;
    int seq = 1;
    if (db == null) {
      seq = (_memOrderNumSeq[key] ?? 0) + 1;
      _memOrderNumSeq[key] = seq;
    } else {
      seq = await db.transaction((txn) async {
        final rows = await txn.query(
          'local_meta',
          where: 'meta_key = ?',
          whereArgs: [key],
          limit: 1,
        );
        final next = (rows.isNotEmpty ? (int.tryParse('${rows.first['meta_value']}') ?? 0) : 0) + 1;
        await txn.insert(
          'local_meta',
          {'meta_key': key, 'meta_value': '$next'},
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
        return next;
      });
    }
    return 'OFF-T$safeTerm-${seq.toString().padLeft(5, '0')}';
  }

  /// Saves/updates an offline order atomically into `orders` and `offline_sync_queue`.
  Future<Map<String, dynamic>> saveOfflineOrder(
    Map<String, dynamic> raw, {
    String syncStatus = 'pending',
    Map<String, dynamic>? syncPayload,
  }) async {
    final existingId = AppConstants.parseInt(raw['id'] ?? raw['order_id']);
    final orderId = existingId != 0 ? existingId : await allocateLocalNegativeOrderId();
    final uuid = (raw['client_order_uuid']?.toString().trim().isNotEmpty ?? false)
        ? raw['client_order_uuid'].toString().trim()
        : AppModeController.generateUuidV4();
    final bizId = raw['business_id']?.toString().trim() ?? '';
    final termId = AppConstants.parseInt(raw['terminal_id']);
    final offNum = (raw['offline_order_number']?.toString().trim().isNotEmpty ?? false)
        ? raw['offline_order_number'].toString().trim()
        : (raw['order_number']?.toString().trim().isNotEmpty ?? false)
            ? raw['order_number'].toString().trim()
            : await allocateOfflineOrderNumber(businessId: bizId, terminalId: termId);

    final nowIso = DateTime.now().toUtc().toIso8601String();
    final offCreatedAt = raw['offline_created_at']?.toString() ?? raw['created_at']?.toString() ?? nowIso;
    final serverOrdId = raw['server_order_id'] != null
        ? AppConstants.parseInt(raw['server_order_id'])
        : (existingId > 0 ? existingId : null);
    final baseRev = raw['base_revision_number'] != null
        ? AppConstants.parseInt(raw['base_revision_number'], 1)
        : (raw['revision_number'] != null ? AppConstants.parseInt(raw['revision_number'], 1) : 1);
    final clientTicketUuid = (raw['client_ticket_uuid']?.toString().trim().isNotEmpty ?? false)
        ? raw['client_ticket_uuid'].toString().trim()
        : (raw['kitchen_ticket'] is Map &&
                (raw['kitchen_ticket']['client_ticket_uuid']?.toString().trim().isNotEmpty ?? false)
            ? raw['kitchen_ticket']['client_ticket_uuid'].toString().trim()
            : 'kt-$uuid');

    final normalized = Map<String, dynamic>.from(raw);
    normalized['id'] = orderId;
    normalized['order_id'] = orderId;
    if (serverOrdId != null && serverOrdId > 0) {
      normalized['server_order_id'] = serverOrdId;
    }
    normalized['client_order_uuid'] = uuid;
    normalized['client_ticket_uuid'] = clientTicketUuid;
    normalized['offline_order_number'] = offNum;
    normalized['order_number'] = offNum;
    normalized['offline_created_at'] = offCreatedAt;
    normalized['created_at'] = offCreatedAt;
    normalized['updated_at'] = nowIso;
    normalized['sync_status'] = syncStatus;
    normalized['base_revision_number'] = baseRev;
    normalized['revision_number'] = baseRev;
    normalized['is_offline'] = true;

    final ktSnapshot = <String, dynamic>{
      'client_ticket_uuid': clientTicketUuid,
      'client_order_uuid': uuid,
      'order_id': orderId,
      if (serverOrdId != null && serverOrdId > 0) 'server_order_id': serverOrdId,
      'order_number': offNum,
      'order_type': normalized['order_type']?.toString() ?? 'QuickSale',
      'kitchen_ticket_status': normalized['offline_kitchen_status']?.toString() ?? 'KitchenIn',
      'items': normalized['items'] ?? const [],
      'void_items': normalized['void_items'] ?? const [],
      'notes': normalized['notes']?.toString(),
      'updated_at': nowIso,
    };
    normalized['kitchen_ticket'] = ktSnapshot;

    final queuePayload = Map<String, dynamic>.from(syncPayload ?? normalized);
    queuePayload['client_order_uuid'] = uuid;
    queuePayload['client_ticket_uuid'] = clientTicketUuid;
    queuePayload['offline_order_number'] = offNum;
    queuePayload['offline_created_at'] = offCreatedAt;
    queuePayload['updated_at'] = nowIso;
    queuePayload['sync_status'] = syncStatus;
    queuePayload['base_revision_number'] = baseRev;
    queuePayload['revision_number'] = baseRev;
    if (serverOrdId != null && serverOrdId > 0) {
      queuePayload['server_order_id'] = serverOrdId;
    }
    queuePayload['kitchen_ticket'] = ktSnapshot;

    _cacheBoundedInMemory(orderId, normalized);

    await open();
    final db = _db;
    if (db != null) {
      await db.transaction((txn) async {
        final rawLoc = raw['location_id'] != null ? AppConstants.parseInt(raw['location_id']) : 0;
        final locId = rawLoc > 0 ? rawLoc : _effectiveLocationId(null);
        await txn.insert(
          'orders',
          {
            'id': orderId,
            'order_number': offNum,
            'business_id': bizId,
            'location_id': locId,
            'table_id': raw['table_id'] != null ? AppConstants.parseInt(raw['table_id']) : null,
            'table_name': raw['table_name']?.toString(),
            'floor_id': raw['floor_id'] != null ? AppConstants.parseInt(raw['floor_id']) : null,
            'floor_name': raw['floor_name']?.toString(),
            'pax': raw['pax'] != null ? AppConstants.parseInt(raw['pax'], 1) : 1,
            'order_status': normalized['order_status']?.toString() ?? 'Pending',
            'order_type': normalized['order_type']?.toString() ?? 'QuickSale',
            'subtotal': normalized['subtotal'] != null ? AppConstants.parseDouble(normalized['subtotal']) : null,
            'tax_amount': normalized['tax_amount'] != null ? AppConstants.parseDouble(normalized['tax_amount']) : null,
            'grand_total': normalized['grand_total'] != null ? AppConstants.parseDouble(normalized['grand_total']) : null,
            'payment_method': normalized['payment_method']?.toString(),
            'customer_id': raw['customer_id'] != null ? AppConstants.parseInt(raw['customer_id']) : null,
            'customer_name': raw['customer_name']?.toString(),
            'customer_phone': raw['customer_phone']?.toString(),
            'client_order_uuid': uuid,
            'server_order_id': (serverOrdId != null && serverOrdId > 0) ? serverOrdId : null,
            'offline_order_number': offNum,
            'sync_status': syncStatus,
            'requires_kitchen_prep': normalized['requires_kitchen_prep'] == false || normalized['requires_kitchen_prep'] == 0 ? 0 : 1,
            'offline_kitchen_status': normalized['offline_kitchen_status']?.toString() ?? 'KitchenIn',
            'kitchen_sent_snapshot': normalized['kitchen_sent_snapshot'] is String
                ? normalized['kitchen_sent_snapshot'] as String
                : (normalized['kitchen_sent_items'] != null ? jsonEncode(normalized['kitchen_sent_items']) : null),
            'notes': normalized['notes']?.toString(),
            'offline_created_at': offCreatedAt,
            'sync_error': null,
            'revision_number': baseRev,
            'terminal_id': termId > 0 ? termId : null,
            'base_items_snapshot': normalized['base_items'] != null ? jsonEncode(normalized['base_items']) : null,
            'offline_added_items': normalized['offline_added_items'] != null ? jsonEncode(normalized['offline_added_items']) : null,
            'payload': jsonEncode(normalized),
            'created_at': offCreatedAt,
            'updated_at': nowIso,
          },
          conflictAlgorithm: ConflictAlgorithm.replace,
        );

        await txn.insert(
          'kitchen_tickets',
          {
            'id': orderId,
            'order_id': orderId,
            'server_order_id': (serverOrdId != null && serverOrdId > 0) ? serverOrdId : null,
            'order_number': offNum,
            'client_order_uuid': uuid,
            'client_ticket_uuid': clientTicketUuid,
            'business_id': bizId,
            'location_id': locId,
            'table_id': raw['table_id'] != null ? AppConstants.parseInt(raw['table_id']) : null,
            'table_name': raw['table_name']?.toString(),
            'customer_name': raw['customer_name']?.toString(),
            'order_type': normalized['order_type']?.toString() ?? 'QuickSale',
            'kitchen_ticket_status': normalized['offline_kitchen_status']?.toString() ?? 'KitchenIn',
            'items_json': jsonEncode(normalized['items'] ?? const []),
            'void_items_json': jsonEncode(normalized['void_items'] ?? const []),
            'notes': normalized['notes']?.toString(),
            'sync_status': syncStatus,
            'offline_created_at': offCreatedAt,
            'created_at': offCreatedAt,
            'updated_at': nowIso,
          },
          conflictAlgorithm: ConflictAlgorithm.replace,
        );

        await txn.insert(
          'offline_sync_queue',
          {
            'business_id': bizId,
            'location_id': locId,
            'terminal_id': termId,
            'entity_type': 'order_upsert',
            'client_uuid': uuid,
            'idempotency_key': 'order:$uuid',
            'payload': jsonEncode(queuePayload),
            'status': syncStatus == 'synced' ? 'synced' : 'pending',
            'retry_count': 0,
            'last_error': null,
            'created_at': offCreatedAt,
          },
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
      });
    }

    await refreshAppModeQueueCounts(businessId: bizId);
    return normalized;
  }

  /// Refreshes AppModeController counters from SQLite `orders` / `offline_sync_queue`.
  Future<Map<String, int>> getQueueSummaryCounts({String? businessId}) async {
    await open();
    final db = _db;
    if (db == null) {
      int p = 0, f = 0, o = 0, oos = 0;
      for (final m in _memoryOrders.values) {
        if (businessId != null && businessId.isNotEmpty && (m['business_id']?.toString() ?? '') != businessId) continue;
        final st = m['sync_status']?.toString() ?? 'synced';
        if (st == 'pending' || st == 'syncing') p++;
        if (st == 'failed') f++;
        if (st == 'out_of_stock') oos++;
        if (st == 'omitted_table_occupied' ||
            st == 'omitted_subterminal_modified' ||
            st == 'omitted_order_closed') {
          o++;
        }
      }
      return {
        'pending': p,
        'failed': f,
        'out_of_stock': oos,
        'omitted': o,
        'total': p + f + oos,
      };
    }

    final hasBiz = businessId != null && businessId.trim().isNotEmpty;
    final whereSql = hasBiz ? 'WHERE business_id = ?' : '';
    final args = hasBiz ? [businessId.trim()] : const <Object?>[];
    final rows = await db.rawQuery('''
      SELECT
        SUM(CASE WHEN sync_status IN ('pending', 'syncing') THEN 1 ELSE 0 END) AS pending_cnt,
        SUM(CASE WHEN sync_status = 'failed' THEN 1 ELSE 0 END) AS failed_cnt,
        SUM(CASE WHEN sync_status = 'out_of_stock' THEN 1 ELSE 0 END) AS out_of_stock_cnt,
        SUM(CASE WHEN sync_status IN ('omitted_table_occupied', 'omitted_subterminal_modified', 'omitted_order_closed') THEN 1 ELSE 0 END) AS omitted_cnt
      FROM orders
      $whereSql
    ''', args);
    final pending = (rows.first['pending_cnt'] as num?)?.toInt() ?? 0;
    final failed = (rows.first['failed_cnt'] as num?)?.toInt() ?? 0;
    final outOfStock = (rows.first['out_of_stock_cnt'] as num?)?.toInt() ?? 0;
    final omitted = (rows.first['omitted_cnt'] as num?)?.toInt() ?? 0;
    return {
      'pending': pending,
      'failed': failed,
      'out_of_stock': outOfStock,
      'omitted': omitted,
      'total': pending + failed + outOfStock,
    };
  }

  Future<Map<String, int>> refreshAppModeQueueCounts({String? businessId}) async {
    final counts = await getQueueSummaryCounts(businessId: businessId);
    AppModeController.instance.updateQueueCounts(
      pending: counts['pending'] ?? 0,
      omitted: counts['omitted'] ?? 0,
      failed: counts['failed'] ?? 0,
      outOfStock: counts['out_of_stock'] ?? 0,
    );
    return counts;
  }

  /// Fetches chronological batches of unsynced orders for `POST /api/orders/sync-batch`.
  Future<List<Map<String, dynamic>>> getPendingOrdersForSync({
    String? businessId,
    int limit = 50,
    List<String> statuses = const ['pending', 'failed'],
  }) async {
    await open();
    final db = _db;
    if (db == null) {
      return _memoryOrders.values
          .where((o) {
            final ss = o['sync_status']?.toString() ?? 'synced';
            if (!statuses.contains(ss)) return false;
            if (businessId != null && businessId.isNotEmpty && (o['business_id']?.toString() ?? '') != businessId) {
              return false;
            }
            return true;
          })
          .take(limit)
          .toList();
    }

    final statusPh = List.filled(statuses.length, '?').join(', ');
    final clauses = <String>['q.status IN ($statusPh)'];
    final args = <Object?>[...statuses];
    if (businessId != null && businessId.trim().isNotEmpty) {
      clauses.add('q.business_id = ?');
      args.add(businessId.trim());
    }

    final rows = await db.rawQuery('''
      SELECT q.seq_id, q.client_uuid, q.payload, q.status AS queue_status,
             o.offline_kitchen_status, o.requires_kitchen_prep, o.notes AS order_notes,
             o.order_status, o.table_id, o.floor_id, o.kitchen_sent_snapshot
        FROM offline_sync_queue q
        LEFT JOIN orders o ON o.client_order_uuid = q.client_uuid
       WHERE ${clauses.join(' AND ')}
         AND q.entity_type = 'order_upsert'
       ORDER BY q.created_at ASC, q.seq_id ASC
       LIMIT ?
    ''', [...args, limit]);

    final out = <Map<String, dynamic>>[];
    for (final r in rows) {
      final rawPayload = r['payload'] as String?;
      if (rawPayload == null || rawPayload.isEmpty) continue;
      try {
        final decoded = Map<String, dynamic>.from(jsonDecode(rawPayload) as Map);
        decoded['client_order_uuid'] ??= r['client_uuid'];
        if (r['order_status'] != null) decoded['order_status'] = r['order_status'];
        if (r['offline_kitchen_status'] != null) {
          decoded['offline_kitchen_status'] = r['offline_kitchen_status'];
        }
        if (r['requires_kitchen_prep'] != null) {
          decoded['requires_kitchen_prep'] = r['requires_kitchen_prep'] == 1;
        }
        if (r['order_notes'] != null && decoded['notes'] == null) {
          decoded['notes'] = r['order_notes'];
        }
        out.add(decoded);
      } catch (_) {}
    }
    return out;
  }

  /// Marks specific orders as syncing / failed / out_of_stock / omitted without deleting them.
  Future<void> updateOrderSyncOutcome({
    required String clientOrderUuid,
    required String syncStatus,
    int? serverOrderId,
    String? serverOrderNumber,
    String? syncError,
    String? businessId,
    Map<String, dynamic>? payloadPatch,
  }) async {
    await open();
    final nowIso = DateTime.now().toUtc().toIso8601String();
    for (final entry in _memoryOrders.entries) {
      if (entry.value['client_order_uuid']?.toString() == clientOrderUuid) {
        entry.value['sync_status'] = syncStatus;
        if (serverOrderId != null) entry.value['server_order_id'] = serverOrderId;
        if (syncError != null) entry.value['sync_error'] = syncError;
        if (payloadPatch != null) {
          payloadPatch.forEach((k, v) {
            if (v == null) {
              entry.value.remove(k);
            } else {
              entry.value[k] = v;
            }
          });
        }
      }
    }

    final db = _db;
    if (db != null) {
      await db.transaction((txn) async {
        String? updatedOrderPayload;
        if (payloadPatch != null) {
          final existingRows = await txn.query(
            'orders',
            columns: ['payload'],
            where: 'client_order_uuid = ?',
            whereArgs: [clientOrderUuid],
            limit: 1,
          );
          if (existingRows.isNotEmpty && existingRows.first['payload'] != null) {
            try {
              final pMap = Map<String, dynamic>.from(
                jsonDecode(existingRows.first['payload'] as String) as Map,
              );
              pMap['sync_status'] = syncStatus;
              if (syncError != null) pMap['sync_error'] = syncError;
              payloadPatch.forEach((k, v) {
                if (v == null) {
                  pMap.remove(k);
                } else {
                  pMap[k] = v;
                }
              });
              updatedOrderPayload = jsonEncode(pMap);
            } catch (_) {}
          }
        }
        await txn.update(
          'orders',
          {
            'sync_status': syncStatus,
            if (serverOrderId != null) 'server_order_id': serverOrderId,
            if (serverOrderNumber != null) 'order_number': serverOrderNumber,
            'sync_error': syncError,
            if (updatedOrderPayload != null) 'payload': updatedOrderPayload,
            'updated_at': nowIso,
          },
          where: 'client_order_uuid = ?',
          whereArgs: [clientOrderUuid],
        );
        await txn.update(
          'offline_sync_queue',
          {
            'status': syncStatus,
            'last_error': syncError,
            if (syncStatus == 'failed') 'retry_count': 1,
          },
          where: 'client_uuid = ?',
          whereArgs: [clientOrderUuid],
        );
        await txn.update(
          'kitchen_tickets',
          {
            'sync_status': syncStatus,
            if (serverOrderId != null) 'server_order_id': serverOrderId,
            if (serverOrderNumber != null) 'order_number': serverOrderNumber,
            'updated_at': nowIso,
          },
          where: 'client_order_uuid = ?',
          whereArgs: [clientOrderUuid],
        );
      });
    }
    await refreshAppModeQueueCounts(businessId: businessId);
  }

  /// Persists an updated Out-of-Stock order after the user removes unavailable items and
  /// recalculates totals, resetting it to `pending` for retry synchronization.
  Future<void> updateOfflineOrderAfterItemRemoval({
    required String clientOrderUuid,
    required Map<String, dynamic> updatedOrder,
    String? businessId,
  }) async {
    await open();
    final nowIso = DateTime.now().toUtc().toIso8601String();
    final cleanOrder = Map<String, dynamic>.from(updatedOrder);
    cleanOrder['client_order_uuid'] = clientOrderUuid;
    cleanOrder['sync_status'] = 'pending';
    cleanOrder.remove('sync_error');
    cleanOrder.remove('insufficient_items');
    cleanOrder['updated_at'] = nowIso;

    for (final entry in _memoryOrders.entries) {
      if (entry.value['client_order_uuid']?.toString() == clientOrderUuid) {
        _memoryOrders[entry.key] = Map<String, dynamic>.from(cleanOrder);
      }
    }

    final db = _db;
    if (db != null) {
      await db.transaction((txn) async {
        final existingQueueRows = await txn.query(
          'offline_sync_queue',
          columns: ['payload'],
          where: 'client_uuid = ?',
          whereArgs: [clientOrderUuid],
          limit: 1,
        );
        final queueMap = existingQueueRows.isNotEmpty &&
                existingQueueRows.first['payload'] != null
            ? Map<String, dynamic>.from(
                jsonDecode(existingQueueRows.first['payload'] as String) as Map,
              )
            : Map<String, dynamic>.from(cleanOrder);
        for (final k in const [
          'items',
          'offline_added_items',
          'subtotal',
          'discount_type',
          'discount_value',
          'discount_amount',
          'coupons',
          'applied_coupons',
          'applied_coupon_id',
          'applied_coupon_code',
          'coupon_discount_amount',
          'coupon_before_gst_amount',
          'coupon_after_gst_amount',
          'coupon_deduction_mode',
          'remove_coupon',
          'tax_percentage',
          'tax_amount',
          'tax_group_id',
          'tax_group_name',
          'tax_breakdown',
          'product_based_tax_enabled',
          'round_off_enabled',
          'round_off_type',
          'round_off_value',
          'original_amount',
          'round_off_amount',
          'payable_amount',
          'grand_total',
          'total_amount',
          'payments',
          'split_payments',
        ]) {
          if (cleanOrder.containsKey(k)) {
            queueMap[k] = cleanOrder[k];
          } else {
            queueMap.remove(k);
          }
        }
        queueMap['sync_status'] = 'pending';
        queueMap.remove('sync_error');
        queueMap.remove('insufficient_items');
        queueMap['updated_at'] = nowIso;

        final encodedOrder = jsonEncode(cleanOrder);
        final encodedQueue = jsonEncode(queueMap);

        await txn.update(
          'orders',
          {
            'subtotal': AppConstants.parseDouble(cleanOrder['subtotal']),
            'tax_amount': cleanOrder['tax_amount'] != null
                ? AppConstants.parseDouble(cleanOrder['tax_amount'])
                : null,
            'grand_total': AppConstants.parseDouble(cleanOrder['grand_total']),
            'offline_added_items': cleanOrder['offline_added_items'] != null
                ? jsonEncode(cleanOrder['offline_added_items'])
                : null,
            'sync_status': 'pending',
            'sync_error': null,
            'payload': encodedOrder,
            'updated_at': nowIso,
          },
          where: 'client_order_uuid = ?',
          whereArgs: [clientOrderUuid],
        );

        await txn.update(
          'offline_sync_queue',
          {
            'status': 'pending',
            'last_error': null,
            'payload': encodedQueue,
          },
          where: 'client_uuid = ?',
          whereArgs: [clientOrderUuid],
        );

        await txn.update(
          'kitchen_tickets',
          {
            'items_json': jsonEncode(cleanOrder['items'] ?? const []),
            'sync_status': 'pending',
            'updated_at': nowIso,
          },
          where: 'client_order_uuid = ?',
          whereArgs: [clientOrderUuid],
        );
      });
    }
    await refreshAppModeQueueCounts(businessId: businessId);
  }

  /// Updates an omitted table order (e.g. reassigning table or queueing for retry).
  Future<void> reassignAndRetryOmittedOrder({
    required String clientOrderUuid,
    int? newTableId,
    String? newTableName,
    int? newFloorId,
    String? newFloorName,
    String? businessId,
  }) async {
    await open();
    final db = _db;
    final nowIso = DateTime.now().toUtc().toIso8601String();
    if (db != null) {
      await db.transaction((txn) async {
        final rows = await txn.query(
          'orders',
          where: 'client_order_uuid = ?',
          whereArgs: [clientOrderUuid],
          limit: 1,
        );
        if (rows.isEmpty) return;
        final rawPayload = rows.first['payload'] as String?;
        final decoded = rawPayload != null
            ? Map<String, dynamic>.from(jsonDecode(rawPayload) as Map)
            : <String, dynamic>{};
        if (newTableId != null) decoded['table_id'] = newTableId;
        if (newTableName != null) decoded['table_name'] = newTableName;
        if (newFloorId != null) decoded['floor_id'] = newFloorId;
        if (newFloorName != null) decoded['floor_name'] = newFloorName;
        decoded['sync_status'] = 'pending';
        decoded.remove('sync_error');

        await txn.update(
          'orders',
          {
            if (newTableId != null) 'table_id': newTableId,
            if (newTableName != null) 'table_name': newTableName,
            if (newFloorId != null) 'floor_id': newFloorId,
            if (newFloorName != null) 'floor_name': newFloorName,
            'sync_status': 'pending',
            'sync_error': null,
            'payload': jsonEncode(decoded),
            'updated_at': nowIso,
          },
          where: 'client_order_uuid = ?',
          whereArgs: [clientOrderUuid],
        );
        await txn.update(
          'offline_sync_queue',
          {
            'status': 'pending',
            'last_error': null,
            'payload': jsonEncode(decoded),
          },
          where: 'client_uuid = ?',
          whereArgs: [clientOrderUuid],
        );
      });
    }
    await refreshAppModeQueueCounts(businessId: businessId);
  }

  /// Removes ONLY confirmed backend-verified orders & queue rows, preserving any
  /// failed, pending, or omitted_table_occupied rows and all master caches.
  Future<int> removeConfirmedSyncedOrders({
    required List<String> confirmedUuids,
    String? businessId,
  }) async {
    if (confirmedUuids.isEmpty) return 0;
    await open();
    final uuidSet = confirmedUuids.map((e) => e.trim()).where((e) => e.isNotEmpty).toSet();
    _memoryOrders.removeWhere((_, o) => uuidSet.contains(o['client_order_uuid']?.toString() ?? ''));

    int removed = 0;
    final db = _db;
    if (db != null) {
      final list = uuidSet.toList();
      const chunk = 400;
      await db.transaction((txn) async {
        for (int i = 0; i < list.length; i += chunk) {
          final slice = list.sublist(i, (i + chunk).clamp(0, list.length));
          final ph = List.filled(slice.length, '?').join(', ');
          await txn.delete('offline_sync_queue', where: 'client_uuid IN ($ph)', whereArgs: slice);
          await txn.delete('kitchen_tickets', where: 'client_order_uuid IN ($ph)', whereArgs: slice);
          removed += await txn.delete('orders', where: 'client_order_uuid IN ($ph)', whereArgs: slice);
        }
      });
    }
    await refreshAppModeQueueCounts(businessId: businessId);
    return removed;
  }

  /// Deletes a single local offline order (e.g. after resolving an omitted conflict).
  Future<void> clearOfflineOrderByUuid(String clientOrderUuid, {String? businessId}) async {
    await removeConfirmedSyncedOrders(confirmedUuids: [clientOrderUuid], businessId: businessId);
  }

  /// Queries locally stored offline orders for Offline Sales History (paginated).
  Future<Map<String, dynamic>> getOfflineOrdersHistory({
    String? businessId,
    int? locationId,
    String? syncStatus,
    String? orderType,
    String? search,
    int page = 1,
    int limit = 50,
  }) async {
    await open();
    final safePage = page < 1 ? 1 : page;
    final safeLimit = limit.clamp(1, 100);
    final offset = (safePage - 1) * safeLimit;
    final db = _db;

    if (db == null) {
      var list = _memoryOrders.values
          .where((o) => o['client_order_uuid'] != null || (o['sync_status']?.toString() ?? 'synced') != 'synced')
          .toList();
      if (businessId != null && businessId.isNotEmpty) {
        list = list.where((o) => (o['business_id']?.toString() ?? '') == businessId).toList();
      }
      if (syncStatus != null && syncStatus.isNotEmpty) {
        list = list.where((o) => (o['sync_status']?.toString() ?? 'synced') == syncStatus).toList();
      }
      list.sort((a, b) => (b['created_at']?.toString() ?? '').compareTo(a['created_at']?.toString() ?? ''));
      final total = list.length;
      final paged = list.skip(offset).take(safeLimit).toList();
      return {'orders': paged, 'total': total, 'page': safePage, 'has_more': offset + paged.length < total};
    }

    final where = <String>[
      "(sync_status <> 'synced' OR client_order_uuid IS NOT NULL)",
    ];
    final args = <Object?>[];
    if (businessId != null && businessId.trim().isNotEmpty) {
      where.add('business_id = ?');
      args.add(businessId.trim());
    }
    if (locationId != null && locationId > 0) {
      where.add('(location_id = ? OR location_id = 0)');
      args.add(locationId);
    }
    if (syncStatus != null && syncStatus.trim().isNotEmpty && syncStatus != 'All') {
      where.add('sync_status = ?');
      args.add(syncStatus.trim());
    }
    if (orderType != null && orderType.trim().isNotEmpty && orderType != 'All') {
      where.add('order_type = ?');
      args.add(orderType.trim());
    }
    if (search != null && search.trim().isNotEmpty) {
      final q = '%${search.trim()}%';
      where.add('(order_number LIKE ? OR offline_order_number LIKE ? OR table_name LIKE ? OR customer_name LIKE ?)');
      args.addAll([q, q, q, q]);
    }
    final whereSql = where.join(' AND ');

    final cntRows = await db.rawQuery('SELECT COUNT(*) AS cnt FROM orders WHERE $whereSql', args);
    final total = (cntRows.first['cnt'] as num?)?.toInt() ?? 0;

    final rows = await db.query(
      'orders',
      where: whereSql,
      whereArgs: args,
      orderBy: 'COALESCE(offline_created_at, created_at) DESC, id DESC',
      limit: safeLimit,
      offset: offset,
    );

    final orders = <Map<String, dynamic>>[];
    for (final r in rows) {
      final pStr = r['payload'] as String?;
      Map<String, dynamic> map;
      if (pStr != null && pStr.isNotEmpty) {
        try {
          map = Map<String, dynamic>.from(jsonDecode(pStr) as Map);
        } catch (_) {
          map = Map<String, dynamic>.from(r);
        }
      } else {
        map = Map<String, dynamic>.from(r);
      }
      map['sync_status'] = r['sync_status'] ?? 'pending';
      map['sync_error'] = r['sync_error'];
      map['server_order_id'] = r['server_order_id'];
      map['client_order_uuid'] = r['client_order_uuid'];
      map['offline_order_number'] = r['offline_order_number'] ?? r['order_number'];
      map['offline_kitchen_status'] = r['offline_kitchen_status'];
      orders.add(map);
    }

    return {
      'orders': orders,
      'total': total,
      'page': safePage,
      'has_more': offset + orders.length < total,
    };
  }

  /// Queries locally stored completed/active orders in Offline Mode for Sales History fallback.
  Future<Map<String, dynamic>> queryLocalOrders({
    String? businessId,
    int? locationId,
    String? orderStatus,
    String? orderType,
    String? search,
    int page = 1,
    int limit = 20,
  }) async {
    await open();
    final safePage = page < 1 ? 1 : page;
    final safeLimit = limit.clamp(1, 100);
    final offset = (safePage - 1) * safeLimit;
    final db = _db;
    if (db == null) {
      return {'orders': <Map<String, dynamic>>[], 'total': 0};
    }

    final where = <String>['1=1'];
    final args = <Object?>[];
    if (businessId != null && businessId.trim().isNotEmpty) {
      where.add('business_id = ?');
      args.add(businessId.trim());
    }
    if (locationId != null && locationId > 0) {
      where.add('(location_id = ? OR location_id = 0)');
      args.add(locationId);
    }
    if (orderStatus != null && orderStatus.trim().isNotEmpty) {
      where.add('order_status = ?');
      args.add(orderStatus.trim());
    }
    if (orderType != null && orderType.trim().isNotEmpty) {
      where.add('order_type = ?');
      args.add(orderType.trim());
    }
    if (search != null && search.trim().isNotEmpty) {
      final q = '%${search.trim()}%';
      where.add('(order_number LIKE ? OR table_name LIKE ? OR customer_name LIKE ? OR customer_phone LIKE ?)');
      args.addAll([q, q, q, q]);
    }

    final whereSql = where.join(' AND ');
    final cntRows = await db.rawQuery('SELECT COUNT(*) AS cnt FROM orders WHERE $whereSql', args);
    final total = (cntRows.first['cnt'] as num?)?.toInt() ?? 0;

    final rows = await db.query(
      'orders',
      where: whereSql,
      whereArgs: args,
      orderBy: 'COALESCE(offline_created_at, created_at) DESC, id DESC',
      limit: safeLimit,
      offset: offset,
    );

    final out = <Map<String, dynamic>>[];
    for (final r in rows) {
      final pStr = r['payload'] as String?;
      if (pStr != null && pStr.isNotEmpty) {
        try {
          out.add(Map<String, dynamic>.from(jsonDecode(pStr) as Map));
          continue;
        } catch (_) {}
      }
      out.add(Map<String, dynamic>.from(r));
    }
    return {'orders': out, 'total': total};
  }

  // ── Local Cash Shift & Coupons Caches ─────────────────────────────

  Future<void> saveLocalCashShift(Map<String, dynamic> shift) async {
    await open();
    final db = _db;
    if (db == null) return;
    final uuid = (shift['client_shift_uuid']?.toString().trim().isNotEmpty ?? false)
        ? shift['client_shift_uuid'].toString().trim()
        : 'server_${shift['id'] ?? shift['shift_id'] ?? AppModeController.generateUuidV4()}';
    final nowIso = DateTime.now().toUtc().toIso8601String();
    final copy = Map<String, dynamic>.from(shift);
    copy['client_shift_uuid'] = uuid;

    await db.insert(
      'cash_shifts_local',
      {
        'client_shift_uuid': uuid,
        'server_shift_id': shift['id'] != null ? AppConstants.parseInt(shift['id']) : null,
        'shift_number': shift['shift_number']?.toString(),
        'business_id': shift['business_id']?.toString() ?? '',
        'location_id': AppConstants.parseInt(shift['location_id']),
        'terminal_id': AppConstants.parseInt(shift['terminal_id']),
        'status': shift['status']?.toString() ?? 'Open',
        'sync_status': shift['sync_status']?.toString() ?? 'synced',
        'payload': jsonEncode(copy),
        'opened_at': shift['opened_at']?.toString() ?? nowIso,
        'closed_at': shift['closed_at']?.toString(),
        'updated_at': nowIso,
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<Map<String, dynamic>?> getActiveLocalCashShift({
    String? businessId,
    int? locationId,
  }) async {
    await open();
    final db = _db;
    if (db == null) return null;
    final clauses = <String>["LOWER(status) = 'open'"];
    final args = <Object?>[];
    if (businessId != null && businessId.trim().isNotEmpty) {
      clauses.add('business_id = ?');
      args.add(businessId.trim());
    }
    if (locationId != null && locationId > 0) {
      clauses.add('(location_id = ? OR location_id = 0)');
      args.add(locationId);
    }
    final rows = await db.query(
      'cash_shifts_local',
      where: clauses.join(' AND '),
      whereArgs: args,
      orderBy: 'opened_at DESC',
      limit: 1,
    );
    if (rows.isEmpty) return null;
    try {
      final decoded = Map<String, dynamic>.from(jsonDecode(rows.first['payload'] as String) as Map);
      decoded['client_shift_uuid'] = rows.first['client_shift_uuid'];
      decoded['sync_status'] = rows.first['sync_status'];
      return decoded;
    } catch (_) {
      return null;
    }
  }

  /// Returns the most recently updated local cash shift row (Open or Closed)
  /// for `(businessId, locationId)`, or `null` when no shift row exists locally.
  Future<Map<String, dynamic>?> getLatestLocalCashShift({
    String? businessId,
    int? locationId,
  }) async {
    await open();
    final db = _db;
    if (db == null) return null;
    final clauses = <String>[];
    final args = <Object?>[];
    if (businessId != null && businessId.trim().isNotEmpty) {
      clauses.add('business_id = ?');
      args.add(businessId.trim());
    }
    if (locationId != null && locationId > 0) {
      clauses.add('(location_id = ? OR location_id = 0)');
      args.add(locationId);
    }
    final rows = await db.query(
      'cash_shifts_local',
      where: clauses.isEmpty ? null : clauses.join(' AND '),
      whereArgs: clauses.isEmpty ? null : args,
      orderBy: 'COALESCE(updated_at, opened_at) DESC, rowid DESC',
      limit: 1,
    );
    if (rows.isEmpty) return null;
    try {
      final decoded = Map<String, dynamic>.from(
        jsonDecode(rows.first['payload'] as String) as Map,
      );
      decoded['status'] = rows.first['status'];
      decoded['client_shift_uuid'] = rows.first['client_shift_uuid'];
      decoded['sync_status'] = rows.first['sync_status'];
      return decoded;
    } catch (_) {
      return {'status': rows.first['status']?.toString() ?? 'Closed'};
    }
  }

  /// Marks matching locally cached cash shift(s) as Closed so a shift closed
  /// in Online Mode is not falsely reused as Open later in Offline Mode.
  Future<void> closeLocalCashShift({
    int? serverShiftId,
    String? businessId,
    int? locationId,
  }) async {
    await open();
    final db = _db;
    if (db == null) return;
    final clauses = <String>["LOWER(status) = 'open'"];
    final args = <Object?>[];
    if (serverShiftId != null && serverShiftId > 0) {
      clauses.add('server_shift_id = ?');
      args.add(serverShiftId);
    } else {
      if (businessId != null && businessId.trim().isNotEmpty) {
        clauses.add('business_id = ?');
        args.add(businessId.trim());
      }
      if (locationId != null && locationId > 0) {
        clauses.add('(location_id = ? OR location_id = 0)');
        args.add(locationId);
      }
    }
    final nowIso = DateTime.now().toUtc().toIso8601String();
    final rows = await db.query(
      'cash_shifts_local',
      where: clauses.join(' AND '),
      whereArgs: args,
    );
    for (final row in rows) {
      Map<String, dynamic>? decoded;
      try {
        decoded = Map<String, dynamic>.from(
          jsonDecode(row['payload'] as String) as Map,
        );
        decoded['status'] = 'Closed';
        decoded['closed_at'] = nowIso;
      } catch (_) {}
      await db.update(
        'cash_shifts_local',
        {
          'status': 'Closed',
          'closed_at': nowIso,
          'updated_at': nowIso,
          if (decoded != null) 'payload': jsonEncode(decoded),
        },
        where: 'client_shift_uuid = ?',
        whereArgs: [row['client_shift_uuid']],
      );
    }
  }

  Future<void> addLocalCashFloatTx(Map<String, dynamic> tx) async {
    await open();
    final db = _db;
    if (db == null) return;
    final uuid = (tx['client_tx_uuid']?.toString().trim().isNotEmpty ?? false)
        ? tx['client_tx_uuid'].toString().trim()
        : AppModeController.generateUuidV4();
    final nowIso = DateTime.now().toUtc().toIso8601String();
    final copy = Map<String, dynamic>.from(tx);
    copy['client_tx_uuid'] = uuid;
    copy['created_at'] ??= nowIso;

    await db.insert(
      'cash_float_tx_local',
      {
        'client_tx_uuid': uuid,
        'client_shift_uuid': tx['client_shift_uuid']?.toString() ?? '',
        'server_shift_id': tx['shift_id'] != null ? AppConstants.parseInt(tx['shift_id']) : null,
        'business_id': tx['business_id']?.toString() ?? '',
        'location_id': AppConstants.parseInt(tx['location_id']),
        'terminal_id': AppConstants.parseInt(tx['terminal_id']),
        'transaction_type': tx['transaction_type']?.toString() ?? 'Cash In',
        'amount': AppConstants.parseDouble(tx['amount']),
        'reason': tx['reason']?.toString(),
        'notes': tx['notes']?.toString(),
        'sync_status': tx['sync_status']?.toString() ?? 'pending',
        'payload': jsonEncode(copy),
        'created_at': copy['created_at'].toString(),
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<Map<String, List<Map<String, dynamic>>>> getPendingCashFloatSyncData({String? businessId}) async {
    await open();
    final db = _db;
    if (db == null) return {'shifts': [], 'transactions': []};

    final bizClause = (businessId != null && businessId.isNotEmpty) ? ' AND business_id = ?' : '';
    final args = (businessId != null && businessId.isNotEmpty) ? [businessId] : const <Object?>[];

    final shiftRows = await db.query(
      'cash_shifts_local',
      where: "sync_status <> 'synced'$bizClause",
      whereArgs: args,
      orderBy: 'opened_at ASC',
    );
    final txRows = await db.query(
      'cash_float_tx_local',
      where: "sync_status <> 'synced'$bizClause",
      whereArgs: args,
      orderBy: 'created_at ASC',
    );

    List<Map<String, dynamic>> decodeAll(List<Map<String, Object?>> rows) => rows.map((r) {
          try {
            return Map<String, dynamic>.from(jsonDecode(r['payload'] as String) as Map);
          } catch (_) {
            return Map<String, dynamic>.from(r);
          }
        }).toList();

    return {
      'shifts': decodeAll(shiftRows),
      'transactions': decodeAll(txRows),
    };
  }

  Future<void> markCashFloatItemsSynced({
    Map<String, int>? shiftIdMap,
    List<String> syncedTxUuids = const [],
  }) async {
    await open();
    final db = _db;
    if (db == null) return;
    await db.transaction((txn) async {
      if (shiftIdMap != null) {
        for (final entry in shiftIdMap.entries) {
          await txn.update(
            'cash_shifts_local',
            {'sync_status': 'synced', 'server_shift_id': entry.value},
            where: 'client_shift_uuid = ?',
            whereArgs: [entry.key],
          );
        }
      }
      if (syncedTxUuids.isNotEmpty) {
        final ph = List.filled(syncedTxUuids.length, '?').join(', ');
        await txn.update(
          'cash_float_tx_local',
          {'sync_status': 'synced'},
          where: 'client_tx_uuid IN ($ph)',
          whereArgs: syncedTxUuids,
        );
      }
    });
  }

  Future<void> saveCouponsCache({
    required String businessId,
    required int locationId,
    required List<Map<String, dynamic>> coupons,
  }) async {
    await open();
    final db = _db;
    if (db == null) return;
    final nowIso = DateTime.now().toUtc().toIso8601String();
    await db.transaction((txn) async {
      await txn.delete(
        'coupons_cache',
        where: 'business_id = ? AND location_id = ?',
        whereArgs: [businessId, locationId],
      );
      for (final c in coupons) {
        final id = AppConstants.parseInt(c['id']);
        if (id <= 0) continue;
        await txn.insert(
          'coupons_cache',
          {
            'id': id,
            'business_id': businessId,
            'location_id': locationId,
            'coupon_code': c['coupon_code']?.toString() ?? '',
            'payload': jsonEncode(c),
            'updated_at': nowIso,
          },
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
      }
    });
  }

  Future<List<Map<String, dynamic>>> getCachedCoupons({
    required String businessId,
    required int locationId,
  }) async {
    await open();
    final db = _db;
    if (db == null) return const [];
    final rows = await db.query(
      'coupons_cache',
      where: 'business_id = ? AND (location_id = ? OR location_id = 0)',
      whereArgs: [businessId, locationId],
      orderBy: 'id ASC',
    );
    final out = <Map<String, dynamic>>[];
    for (final r in rows) {
      try {
        out.add(Map<String, dynamic>.from(jsonDecode(r['payload'] as String) as Map));
      } catch (_) {}
    }
    return out;
  }
}
