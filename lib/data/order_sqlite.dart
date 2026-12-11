import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart' as ffi;

import '../constants/app_constants.dart';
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
  static const int _schemaVersion = 1;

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
          onCreate: (db, version) => _createSchema(db),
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
        payload             TEXT NOT NULL,
        created_at          TEXT,
        updated_at          TEXT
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
  }

  static Future<void> _ensureSchemaMigration(Database db) async {
    try {
      await db.execute(
        'ALTER TABLE orders ADD COLUMN pax INTEGER NOT NULL DEFAULT 1',
      );
    } catch (_) {
      // Column already exists
    }
    try {
      await db.execute(
        'ALTER TABLE orders ADD COLUMN location_id INTEGER NOT NULL DEFAULT 0',
      );
    } catch (_) {
      // Column already exists
    }
    try {
      await db.execute(
        'CREATE INDEX IF NOT EXISTS idx_orders_biz_loc ON orders(business_id, location_id)',
      );
    } catch (_) {}
  }

  static int _effectiveLocationId(int? locationId) {
    if (locationId != null && locationId >= 0) return locationId;
    return LocationService.instance.currentLocationId ?? 0;
  }

  /// Saves or updates an order in the local SQLite database.
  Future<void> saveOrderFromMap(Map<String, dynamic> raw) async {
    final orderId = AppConstants.parseInt(raw['id'] ?? raw['order_id']);
    if (orderId <= 0) return;

    final rawPax = raw['pax'];
    final int pax = rawPax is int
        ? rawPax
        : rawPax is num
            ? rawPax.toInt()
            : int.tryParse(rawPax?.toString() ?? '') ?? 1;

    final normalized = Map<String, dynamic>.from(raw);
    normalized['id'] = orderId;
    normalized['pax'] = pax;

    _memoryOrders[orderId] = normalized;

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
        'payload': jsonEncode(normalized),
        'created_at': raw['created_at']?.toString() ?? DateTime.now().toIso8601String(),
        'updated_at': DateTime.now().toIso8601String(),
      };

      await db.insert('orders', row, conflictAlgorithm: ConflictAlgorithm.replace);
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
    if (orderId <= 0) return;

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
    if (orderId <= 0) return;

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
}
