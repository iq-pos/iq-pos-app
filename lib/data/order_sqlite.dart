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
  static const int _schemaVersion = 5;

  /// Temporary directory override for tests.
  @visibleForTesting
  static String? directoryOverride;

  /// Skip opening sqflite FFI / path_provider platform channels during FakeAsync
  /// widget tests so in-memory caching runs deterministically without deadlocking.
  @visibleForTesting
  bool skipDbOpenForTest = false;

  /// In-memory cache fallback for environments without SQLite (e.g. web or mocked unit tests).
  final Map<int, Map<String, dynamic>> _memoryOrders = {};
  final Map<int, Map<String, dynamic>> _memoryPrintJobs = {};
  int _nextMemoryPrintJobId = 1;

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
        user_id             INTEGER,
        username            TEXT,
        waiter_name         TEXT,
        discount_amount     REAL DEFAULT 0.0,
        service_charge_amount REAL DEFAULT 0.0,
        other_charge_amount REAL DEFAULT 0.0,
        round_off_amount    REAL DEFAULT 0.0,
        payable_amount      REAL,
        kitchen_status      TEXT,
        last_terminal_id    INTEGER,
        last_terminal_name  TEXT,
        base_items_snapshot TEXT,
        offline_added_items TEXT,
        payload             TEXT NOT NULL,
        created_at          TEXT,
        updated_at          TEXT
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS order_items (
        id                      INTEGER PRIMARY KEY AUTOINCREMENT,
        server_item_id          INTEGER,
        order_id                INTEGER NOT NULL,
        product_id              INTEGER,
        variation_id            INTEGER,
        variation_label         TEXT,
        variation_sku           TEXT,
        product_name            TEXT NOT NULL,
        product_type            TEXT NOT NULL DEFAULT 'normal',
        quantity                INTEGER NOT NULL DEFAULT 1,
        unit_price              REAL NOT NULL DEFAULT 0.0,
        base_price              REAL NOT NULL DEFAULT 0.0,
        modifiers_total         REAL NOT NULL DEFAULT 0.0,
        line_subtotal           REAL NOT NULL DEFAULT 0.0,
        product_tax_enabled     INTEGER NOT NULL DEFAULT 0,
        product_tax_type        TEXT,
        product_tax_id          INTEGER,
        product_tax_group_id    INTEGER,
        product_tax_name        TEXT,
        product_tax_percentage  REAL,
        product_tax_amount      REAL NOT NULL DEFAULT 0.0,
        item_notes              TEXT,
        kitchen_status          TEXT,
        is_sent_to_kitchen      INTEGER NOT NULL DEFAULT 0,
        line_payload            TEXT
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS order_item_modifiers (
        id                INTEGER PRIMARY KEY AUTOINCREMENT,
        order_item_id     INTEGER NOT NULL,
        order_id          INTEGER NOT NULL,
        modifier_set_id   INTEGER,
        modifier_set_name TEXT,
        modifier_id       INTEGER,
        modifier_name     TEXT NOT NULL,
        quantity          INTEGER NOT NULL DEFAULT 1,
        unit_price        REAL NOT NULL DEFAULT 0.0,
        total_price       REAL NOT NULL DEFAULT 0.0
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS order_taxes (
        id             INTEGER PRIMARY KEY AUTOINCREMENT,
        order_id       INTEGER NOT NULL,
        order_item_id  INTEGER,
        tax_scope      TEXT NOT NULL DEFAULT 'order',
        tax_id         INTEGER,
        tax_group_id   INTEGER,
        tax_name       TEXT,
        tax_percentage REAL NOT NULL DEFAULT 0.0,
        taxable_amount REAL NOT NULL DEFAULT 0.0,
        tax_amount     REAL NOT NULL DEFAULT 0.0
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS order_charges (
        id          INTEGER PRIMARY KEY AUTOINCREMENT,
        order_id    INTEGER NOT NULL,
        charge_type TEXT NOT NULL DEFAULT 'other',
        charge_name TEXT,
        rate_type   TEXT,
        rate_value  REAL,
        amount      REAL NOT NULL DEFAULT 0.0
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS order_discounts (
        id              INTEGER PRIMARY KEY AUTOINCREMENT,
        order_id        INTEGER NOT NULL,
        discount_source TEXT NOT NULL DEFAULT 'manual',
        coupon_id       INTEGER,
        coupon_code     TEXT,
        discount_type   TEXT,
        discount_value  REAL,
        deduction_mode  TEXT,
        amount          REAL NOT NULL DEFAULT 0.0
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS customers (
        id          INTEGER PRIMARY KEY,
        business_id TEXT,
        location_id INTEGER NOT NULL DEFAULT 0,
        name        TEXT,
        phone       TEXT,
        email       TEXT,
        credits     REAL,
        points      INTEGER,
        updated_at  TEXT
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
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_order_items_order_id ON order_items(order_id)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_order_item_mods_order_id ON order_item_modifiers(order_id)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_order_item_mods_item_id ON order_item_modifiers(order_item_id)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_order_taxes_order_id ON order_taxes(order_id)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_order_charges_order_id ON order_charges(order_id)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_order_discounts_order_id ON order_discounts(order_id)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_orders_biz_loc_user ON orders(business_id, location_id, user_id)',
    );

    await db.execute('''
      CREATE TABLE IF NOT EXISTS print_jobs (
        id               INTEGER PRIMARY KEY AUTOINCREMENT,
        job_key          TEXT    NOT NULL UNIQUE,
        order_id         INTEGER NOT NULL,
        order_number     TEXT    NOT NULL,
        order_type       TEXT    NOT NULL,
        job_type         TEXT    NOT NULL,
        business_id      TEXT    NOT NULL,
        location_id      INTEGER NOT NULL DEFAULT 0,
        terminal_id      INTEGER NOT NULL DEFAULT 0,
        payload_json     TEXT    NOT NULL,
        business_name    TEXT,
        batch_id         INTEGER,
        status           TEXT    NOT NULL DEFAULT 'pending',
        retry_count      INTEGER NOT NULL DEFAULT 0,
        max_retries      INTEGER NOT NULL DEFAULT 3,
        last_error       TEXT,
        next_retry_at    TEXT,
        is_offline_order INTEGER NOT NULL DEFAULT 0,
        created_at       TEXT    NOT NULL,
        updated_at       TEXT    NOT NULL
      )
    ''');
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_print_jobs_scope_status ON print_jobs(business_id, location_id, terminal_id, status, created_at)',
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
      'ALTER TABLE orders ADD COLUMN user_id INTEGER',
      'ALTER TABLE orders ADD COLUMN username TEXT',
      'ALTER TABLE orders ADD COLUMN waiter_name TEXT',
      'ALTER TABLE orders ADD COLUMN discount_amount REAL DEFAULT 0.0',
      'ALTER TABLE orders ADD COLUMN service_charge_amount REAL DEFAULT 0.0',
      'ALTER TABLE orders ADD COLUMN other_charge_amount REAL DEFAULT 0.0',
      'ALTER TABLE orders ADD COLUMN round_off_amount REAL DEFAULT 0.0',
      'ALTER TABLE orders ADD COLUMN payable_amount REAL',
      'ALTER TABLE orders ADD COLUMN kitchen_status TEXT',
      'ALTER TABLE orders ADD COLUMN last_terminal_id INTEGER',
      'ALTER TABLE orders ADD COLUMN last_terminal_name TEXT',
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
      'CREATE INDEX IF NOT EXISTS idx_order_items_order_id ON order_items(order_id)',
      'CREATE INDEX IF NOT EXISTS idx_order_item_mods_order_id ON order_item_modifiers(order_id)',
      'CREATE INDEX IF NOT EXISTS idx_order_item_mods_item_id ON order_item_modifiers(order_item_id)',
      'CREATE INDEX IF NOT EXISTS idx_order_taxes_order_id ON order_taxes(order_id)',
      'CREATE INDEX IF NOT EXISTS idx_order_charges_order_id ON order_charges(order_id)',
      'CREATE INDEX IF NOT EXISTS idx_order_discounts_order_id ON order_discounts(order_id)',
      'CREATE INDEX IF NOT EXISTS idx_orders_biz_loc_user ON orders(business_id, location_id, user_id)',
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
  Future<void> saveOrderFromMap(
    Map<String, dynamic> raw, {
    bool forceOverwriteUnsynced = false,
  }) async {
    final orderId = AppConstants.parseInt(raw['id'] ?? raw['order_id']);
    if (orderId == 0) return;

    final incomingSyncStatus = raw['sync_status']?.toString() ?? 'synced';
    // Never silently clobber unsynced local offline edits with a stale server
    // snapshot fetched while switching terminals or refreshing floor tables.
    if (!forceOverwriteUnsynced && incomingSyncStatus == 'synced') {
      final memExisting = _memoryOrders[orderId];
      if (memExisting != null &&
          (memExisting['sync_status']?.toString() ?? 'synced') != 'synced') {
        return;
      }
    }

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
        'user_id': raw['user_id'] != null ? AppConstants.parseInt(raw['user_id']) : null,
        'username': raw['username']?.toString(),
        'waiter_name': (raw['waiter_name'] ?? raw['username'])?.toString(),
        'discount_amount': AppConstants.parseDouble(raw['discount_amount']),
        'service_charge_amount': AppConstants.parseDouble(raw['service_charge_amount']),
        'other_charge_amount': AppConstants.parseDouble(raw['other_charge_amount']),
        'round_off_amount': AppConstants.parseDouble(raw['round_off_amount']),
        'payable_amount': raw['payable_amount'] != null ? AppConstants.parseDouble(raw['payable_amount']) : null,
        'kitchen_status': (raw['kitchen_ticket_status'] ?? raw['offline_kitchen_status'] ?? raw['order_status'])?.toString(),
        'last_terminal_id': raw['last_terminal_id'] != null ? AppConstants.parseInt(raw['last_terminal_id']) : null,
        'last_terminal_name': raw['last_terminal_name']?.toString(),
        'base_items_snapshot': baseItemsJson,
        'offline_added_items': raw['offline_added_items'] != null ? jsonEncode(raw['offline_added_items']) : null,
        'payload': jsonEncode(normalized),
        'created_at': raw['created_at']?.toString() ?? DateTime.now().toIso8601String(),
        'updated_at': DateTime.now().toIso8601String(),
      };

      await db.transaction((txn) async {
        if (!forceOverwriteUnsynced && incomingSyncStatus == 'synced') {
          final existingRows = await txn.query(
            'orders',
            columns: const ['sync_status'],
            where: 'id = ?',
            whereArgs: [orderId],
            limit: 1,
          );
          if (existingRows.isNotEmpty &&
              (existingRows.first['sync_status']?.toString() ?? 'synced') !=
                  'synced') {
            return;
          }
        }
        await txn.insert('orders', row, conflictAlgorithm: ConflictAlgorithm.replace);
        await _saveNormalizedOrderGraph(txn, orderId, locId, normalized);
        if (orderId > 0) {
          final nowIso = DateTime.now().toUtc().toIso8601String();
          final ticketStatus = raw['kitchen_ticket_status']?.toString() ??
              ((raw['order_status']?.toString() == 'Cancelled') ? 'Closed' : 'KitchenIn');
          await txn.insert(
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
      });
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
          orderBy:
              "CASE WHEN sync_status != 'synced' THEN 0 ELSE 1 END ASC, COALESCE(updated_at, created_at) DESC, CASE WHEN id < 0 THEN -id ELSE id END DESC",
          limit: 1,
        );

        if (rows.isNotEmpty) {
          final first = rows.first;
          final oid = AppConstants.parseInt(first['id']);
          if (oid != 0) {
            final graph = await reconstructOrderGraph(oid, dbOverride: db);
            if (graph != null) return graph;
          }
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

    // 2. Fallback to in-memory cache (prioritize unsynced offline orders and newest timestamp;
    //    handles negative local IDs like -1, -2, -3 correctly)
    Map<String, dynamic>? latestMatch;
    int latestOfflineRank = 2;
    String latestTs = '';
    int latestMag = -1;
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
        final ss = order['sync_status']?.toString() ?? 'synced';
        final rank = ss != 'synced' ? 0 : 1;
        final ts = (order['updated_at'] ?? order['created_at'] ?? '').toString();
        final id = AppConstants.parseInt(order['id'] ?? order['order_id']);
        final mag = id < 0 ? -id : id;
        final isBetter = latestMatch == null ||
            rank < latestOfflineRank ||
            (rank == latestOfflineRank && ts.compareTo(latestTs) > 0) ||
            (rank == latestOfflineRank && ts == latestTs && mag >= latestMag);
        if (isBetter) {
          latestOfflineRank = rank;
          latestTs = ts;
          latestMag = mag;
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
      await db.transaction((txn) async {
        final rows = await txn.query(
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

        await txn.update(
          'orders',
          {
            'payload': jsonEncode(pMap),
            'updated_at': DateTime.now().toIso8601String(),
          },
          where: 'id = ?',
          whereArgs: [orderId],
        );
      });
    } catch (e) {
      debugPrint('OrderSqlite.updateOrderKitchenState error: $e');
    }
  }

  /// Atomically sets `kitchen_already_printed = true` inside `orders.payload`
  /// without overwriting concurrent columns such as `order_status` or `sync_status`.
  Future<void> markKitchenAlreadyPrinted(int orderId) async {
    if (orderId == 0) return;

    if (_memoryOrders.containsKey(orderId)) {
      _memoryOrders[orderId]!['kitchen_already_printed'] = true;
    }

    await open();
    final db = _db;
    if (db == null) return;

    try {
      await db.transaction((txn) async {
        final rows = await txn.query(
          'orders',
          columns: ['payload'],
          where: 'id = ?',
          whereArgs: [orderId],
          limit: 1,
        );
        if (rows.isEmpty || rows.first['payload'] == null) return;

        final pMap = Map<String, dynamic>.from(
          jsonDecode(rows.first['payload'] as String) as Map,
        );
        pMap['kitchen_already_printed'] = true;

        await txn.update(
          'orders',
          {
            'payload': jsonEncode(pMap),
            'updated_at': DateTime.now().toIso8601String(),
          },
          where: 'id = ?',
          whereArgs: [orderId],
        );
      });
    } catch (e) {
      debugPrint('OrderSqlite.markKitchenAlreadyPrinted error: $e');
    }
  }

  /// Clears any stale SYNCED local Pending/KitchenIn orders for [tableId] when the server
  /// confirms the table no longer has an active order. Unsynced offline rows are preserved.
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
      final syncStatus = order['sync_status']?.toString() ?? 'synced';
      final orderBiz = order['business_id']?.toString().trim() ?? '';
      final bizMatches = normalizedBiz.isEmpty ||
          orderBiz.isEmpty ||
          orderBiz == normalizedBiz;
      return tId == tableId &&
          type == 'DineIn' &&
          syncStatus == 'synced' &&
          bizMatches &&
          (status == 'Pending' || status == 'KitchenIn');
    });

    await open();
    final db = _db;
    if (db == null) return;

    try {
      final whereClause = normalizedBiz.isNotEmpty
          ? "table_id = ? AND order_type = 'DineIn' AND sync_status = 'synced' AND order_status IN ('Pending', 'KitchenIn') AND (business_id = ? OR business_id IS NULL OR business_id = '')"
          : "table_id = ? AND order_type = 'DineIn' AND sync_status = 'synced' AND order_status IN ('Pending', 'KitchenIn')";
      final whereArgs = normalizedBiz.isNotEmpty
          ? <Object?>[tableId, normalizedBiz]
          : <Object?>[tableId];
      final staleRows = await db.query(
        'orders',
        columns: const ['id'],
        where: whereClause,
        whereArgs: whereArgs,
      );
      if (staleRows.isEmpty) return;
      await db.transaction((txn) async {
        for (final r in staleRows) {
          final oid = AppConstants.parseInt(r['id']);
          if (oid != 0) await _deleteNormalizedOrderChildren(txn, oid);
        }
        await txn.delete('orders', where: whereClause, whereArgs: whereArgs);
      });
    } catch (e) {
      debugPrint('OrderSqlite.clearActiveOrdersForTable error: $e');
    }
  }

  /// Persists the normalized child tables (`order_items`, `order_item_modifiers`,
  /// `order_taxes`, `order_charges`, `order_discounts`, and `customers`) inside [txn].
  Future<void> _saveNormalizedOrderGraph(
    DatabaseExecutor txn,
    int orderId,
    int locId,
    Map<String, dynamic> normalized,
  ) async {
    await _deleteNormalizedOrderChildren(txn, orderId);

    final nowIso = DateTime.now().toUtc().toIso8601String();
    final bizId = normalized['business_id']?.toString();

    // 1. Upsert customer snapshot when present
    final custId = normalized['customer_id'] != null
        ? AppConstants.parseInt(normalized['customer_id'])
        : 0;
    if (custId > 0) {
      await txn.insert(
        'customers',
        {
          'id': custId,
          'business_id': bizId,
          'location_id': locId,
          'name': normalized['customer_name']?.toString(),
          'phone': normalized['customer_phone']?.toString(),
          'email': normalized['customer_email']?.toString(),
          'credits': normalized['customer_credits'] != null
              ? AppConstants.parseDouble(normalized['customer_credits'])
              : null,
          'points': normalized['customer_points'] != null
              ? AppConstants.parseInt(normalized['customer_points'])
              : null,
          'updated_at': nowIso,
        },
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
    }

    // 2. Insert items, modifiers, and product-wise taxes
    final rawItems = normalized['items'];
    if (rawItems is List) {
      final sentMap = <String, int>{};
      final rawSent = normalized['kitchen_sent_items'];
      if (rawSent is List) {
        for (final s in rawSent) {
          if (s is! Map) continue;
          final key = '${AppConstants.parseInt(s['product_id'])}:${s['product_name'] ?? ''}';
          sentMap[key] = (sentMap[key] ?? 0) + AppConstants.parseInt(s['quantity']);
        }
      }

      for (final rawItem in rawItems) {
        if (rawItem is! Map) continue;
        final item = Map<String, dynamic>.from(rawItem);
        final prodId = item['product_id'] != null ? AppConstants.parseInt(item['product_id']) : null;
        final varId = item['variation_id'] != null ? AppConstants.parseInt(item['variation_id']) : null;
        final qty = AppConstants.parseInt(item['quantity'], 1);
        final unitPrice = AppConstants.parseDouble(item['price'] ?? item['unit_price']);
        final basePrice = AppConstants.parseDouble(item['base_price'] ?? unitPrice);
        final modsTotal = AppConstants.parseDouble(item['modifiers_total']);
        final lineSub = item['total'] != null
            ? AppConstants.parseDouble(item['total'])
            : (unitPrice * qty);

        final taxSnapRaw = item['tax_breakdown'];
        Map<String, dynamic>? taxSnap;
        if (taxSnapRaw is Map) {
          taxSnap = Map<String, dynamic>.from(taxSnapRaw);
        } else if (taxSnapRaw is String && taxSnapRaw.trim().startsWith('{')) {
          try {
            taxSnap = Map<String, dynamic>.from(jsonDecode(taxSnapRaw) as Map);
          } catch (_) {}
        }
        final prodTaxEnabled = item['product_tax_enabled'] == true ||
            item['product_tax_enabled'] == 1 ||
            taxSnap?['tax_scope'] == 'product';
        final prodTaxAmt = AppConstants.parseDouble(
          item['product_tax_amount'] ?? taxSnap?['tax_amount'],
        );
        final prodTaxPct = item['product_tax_percentage'] != null
            ? AppConstants.parseDouble(item['product_tax_percentage'])
            : (taxSnap?['tax_percentage'] != null
                ? AppConstants.parseDouble(taxSnap?['tax_percentage'])
                : null);

        final sentKey = '${prodId ?? 0}:${item['product_name'] ?? ''}';
        final isSent = item['is_sent_to_kitchen'] == true ||
            item['is_sent_to_kitchen'] == 1 ||
            (sentMap[sentKey] ?? 0) > 0;

        final insertedItemId = await txn.insert('order_items', {
          'server_item_id': item['id'] != null ? AppConstants.parseInt(item['id']) : null,
          'order_id': orderId,
          'product_id': prodId,
          'variation_id': (varId != null && varId > 0) ? varId : null,
          'variation_label': item['variation_label']?.toString(),
          'variation_sku': item['variation_sku']?.toString(),
          'product_name': item['product_name']?.toString() ?? 'Item',
          'product_type': item['product_type']?.toString() ?? 'normal',
          'quantity': qty,
          'unit_price': unitPrice,
          'base_price': basePrice,
          'modifiers_total': modsTotal,
          'line_subtotal': lineSub,
          'product_tax_enabled': prodTaxEnabled ? 1 : 0,
          'product_tax_type': (item['product_tax_type'] ?? taxSnap?['tax_type'])?.toString(),
          'product_tax_id': item['product_tax_id'] != null
              ? AppConstants.parseInt(item['product_tax_id'])
              : (taxSnap?['tax_id'] != null ? AppConstants.parseInt(taxSnap?['tax_id']) : null),
          'product_tax_group_id': item['product_tax_group_id'] != null
              ? AppConstants.parseInt(item['product_tax_group_id'])
              : (taxSnap?['tax_group_id'] != null ? AppConstants.parseInt(taxSnap?['tax_group_id']) : null),
          'product_tax_name': (item['product_tax_name'] ?? taxSnap?['tax_name'])?.toString(),
          'product_tax_percentage': prodTaxPct,
          'product_tax_amount': prodTaxAmt,
          'item_notes': item['notes']?.toString(),
          'kitchen_status': item['kitchen_status']?.toString() ??
              (normalized['offline_kitchen_status'] ?? normalized['order_status'])?.toString(),
          'is_sent_to_kitchen': isSent ? 1 : 0,
          'line_payload': jsonEncode(item),
        });

        final mods = item['modifiers'];
        if (mods is List) {
          for (final rawMod in mods) {
            if (rawMod is! Map) continue;
            final mod = Map<String, dynamic>.from(rawMod);
            final mQty = AppConstants.parseInt(mod['quantity'] ?? mod['total_quantity'], 1);
            final mPrice = AppConstants.parseDouble(mod['unit_price'] ?? mod['price']);
            final mTotal = mod['total_price'] != null
                ? AppConstants.parseDouble(mod['total_price'])
                : (mPrice * mQty);
            await txn.insert('order_item_modifiers', {
              'order_item_id': insertedItemId,
              'order_id': orderId,
              'modifier_set_id': mod['modifier_set_id'] != null
                  ? AppConstants.parseInt(mod['modifier_set_id'])
                  : null,
              'modifier_set_name': mod['modifier_set_name']?.toString(),
              'modifier_id': mod['modifier_id'] != null
                  ? AppConstants.parseInt(mod['modifier_id'])
                  : null,
              'modifier_name': (mod['modifier_name'] ?? mod['name'] ?? 'Modifier').toString(),
              'quantity': mQty,
              'unit_price': mPrice,
              'total_price': mTotal,
            });
          }
        }

        if (taxSnap != null && (prodTaxAmt > 0 || (prodTaxPct ?? 0) > 0)) {
          await txn.insert('order_taxes', {
            'order_id': orderId,
            'order_item_id': insertedItemId,
            'tax_scope': 'product',
            'tax_id': taxSnap['tax_id'] != null ? AppConstants.parseInt(taxSnap['tax_id']) : null,
            'tax_group_id': taxSnap['tax_group_id'] != null ? AppConstants.parseInt(taxSnap['tax_group_id']) : null,
            'tax_name': taxSnap['tax_name']?.toString() ?? item['product_tax_name']?.toString(),
            'tax_percentage': prodTaxPct ?? 0.0,
            'taxable_amount': AppConstants.parseDouble(taxSnap['taxable_amount'] ?? lineSub),
            'tax_amount': prodTaxAmt,
          });
        }
      }
    }

    // 3. Order-level taxes
    final rawTaxBk = normalized['tax_breakdown'];
    List<dynamic>? taxBkList;
    if (rawTaxBk is List) {
      taxBkList = rawTaxBk;
    } else if (rawTaxBk is String && rawTaxBk.trim().startsWith('[')) {
      try {
        taxBkList = jsonDecode(rawTaxBk) as List<dynamic>;
      } catch (_) {}
    }
    if (taxBkList != null && taxBkList.isNotEmpty) {
      for (final rawT in taxBkList) {
        if (rawT is! Map) continue;
        final t = Map<String, dynamic>.from(rawT);
        await txn.insert('order_taxes', {
          'order_id': orderId,
          'order_item_id': null,
          'tax_scope': (t['scope'] ?? 'order').toString(),
          'tax_id': t['tax_id'] != null ? AppConstants.parseInt(t['tax_id']) : null,
          'tax_group_id': normalized['tax_group_id'] != null ? AppConstants.parseInt(normalized['tax_group_id']) : null,
          'tax_name': (t['tax_name'] ?? t['name'] ?? normalized['tax_group_name'])?.toString(),
          'tax_percentage': AppConstants.parseDouble(t['tax_percentage'] ?? t['percentage']),
          'taxable_amount': AppConstants.parseDouble(t['taxable_amount']),
          'tax_amount': AppConstants.parseDouble(t['tax_amount'] ?? t['amount']),
        });
      }
    } else if (AppConstants.parseDouble(normalized['tax_amount']) > 0) {
      await txn.insert('order_taxes', {
        'order_id': orderId,
        'order_item_id': null,
        'tax_scope': normalized['tax_group_id'] != null ? 'group' : 'order',
        'tax_id': null,
        'tax_group_id': normalized['tax_group_id'] != null ? AppConstants.parseInt(normalized['tax_group_id']) : null,
        'tax_name': (normalized['tax_group_name'] ?? 'Tax').toString(),
        'tax_percentage': AppConstants.parseDouble(normalized['tax_percentage']),
        'taxable_amount': AppConstants.parseDouble(normalized['subtotal']),
        'tax_amount': AppConstants.parseDouble(normalized['tax_amount']),
      });
    }

    // 4. Service & other charges
    final serviceCharge = AppConstants.parseDouble(normalized['service_charge_amount']);
    if (serviceCharge > 0) {
      await txn.insert('order_charges', {
        'order_id': orderId,
        'charge_type': 'service',
        'charge_name': 'Service Charge',
        'rate_type': normalized['service_charge_type']?.toString(),
        'rate_value': normalized['service_charge_value'] != null
            ? AppConstants.parseDouble(normalized['service_charge_value'])
            : null,
        'amount': serviceCharge,
      });
    }
    final otherCharge = AppConstants.parseDouble(normalized['other_charge_amount']);
    if (otherCharge > 0) {
      await txn.insert('order_charges', {
        'order_id': orderId,
        'charge_type': 'other',
        'charge_name': 'Other Charge',
        'rate_type': null,
        'rate_value': null,
        'amount': otherCharge,
      });
    }
    final rawCharges = normalized['charges'];
    if (rawCharges is List) {
      for (final rawC in rawCharges) {
        if (rawC is! Map) continue;
        final c = Map<String, dynamic>.from(rawC);
        await txn.insert('order_charges', {
          'order_id': orderId,
          'charge_type': (c['charge_type'] ?? 'other').toString(),
          'charge_name': c['charge_name']?.toString() ?? c['name']?.toString(),
          'rate_type': c['rate_type']?.toString(),
          'rate_value': c['rate_value'] != null ? AppConstants.parseDouble(c['rate_value']) : null,
          'amount': AppConstants.parseDouble(c['amount']),
        });
      }
    }

    // 5. Discounts & coupons
    final manualDisc = AppConstants.parseDouble(normalized['discount_amount']);
    if (manualDisc > 0) {
      await txn.insert('order_discounts', {
        'order_id': orderId,
        'discount_source': 'manual',
        'coupon_id': null,
        'coupon_code': null,
        'discount_type': normalized['discount_type']?.toString(),
        'discount_value': normalized['discount_value'] != null
            ? AppConstants.parseDouble(normalized['discount_value'])
            : null,
        'deduction_mode': null,
        'amount': manualDisc,
      });
    }
    final rawCoupons = normalized['applied_coupons'] ?? normalized['coupon_details_list'];
    if (rawCoupons is List) {
      for (final rawCp in rawCoupons) {
        if (rawCp is! Map) continue;
        final cp = Map<String, dynamic>.from(rawCp);
        await txn.insert('order_discounts', {
          'order_id': orderId,
          'discount_source': cp['coupon_type']?.toString() == 'Voucher' ? 'voucher' : 'coupon',
          'coupon_id': cp['coupon_id'] != null ? AppConstants.parseInt(cp['coupon_id']) : null,
          'coupon_code': cp['coupon_code']?.toString(),
          'discount_type': cp['discount_type']?.toString(),
          'discount_value': cp['coupon_value'] != null ? AppConstants.parseDouble(cp['coupon_value']) : null,
          'deduction_mode': cp['deduction_mode']?.toString(),
          'amount': AppConstants.parseDouble(cp['actual_discount_amount'] ?? cp['discount_amount']),
        });
      }
    }
  }

  Future<void> _deleteNormalizedOrderChildren(DatabaseExecutor txn, int orderId) async {
    await txn.delete('order_item_modifiers', where: 'order_id = ?', whereArgs: [orderId]);
    await txn.delete('order_items', where: 'order_id = ?', whereArgs: [orderId]);
    await txn.delete('order_taxes', where: 'order_id = ?', whereArgs: [orderId]);
    await txn.delete('order_charges', where: 'order_id = ?', whereArgs: [orderId]);
    await txn.delete('order_discounts', where: 'order_id = ?', whereArgs: [orderId]);
  }

  /// Reconstructs a full order map from `orders` + normalized child tables
  /// (`order_items`, `order_item_modifiers`, `order_taxes`, `order_charges`,
  /// `order_discounts`, `customers`), preserving any extra fields from `orders.payload`.
  Future<Map<String, dynamic>?> reconstructOrderGraph(
    int orderId, {
    Database? dbOverride,
  }) async {
    final db = dbOverride ?? _db;
    if (db == null) return _memoryOrders[orderId];

    final orderRows = await db.query(
      'orders',
      where: 'id = ?',
      whereArgs: [orderId],
      limit: 1,
    );
    if (orderRows.isEmpty) return null;
    final row = orderRows.first;
    final Map<String, dynamic> out = {};
    final payloadStr = row['payload'] as String?;
    if (payloadStr != null && payloadStr.isNotEmpty) {
      try {
        out.addAll(Map<String, dynamic>.from(jsonDecode(payloadStr) as Map));
      } catch (_) {}
    }

    out['id'] = orderId;
    out['order_status'] = row['order_status'] ?? out['order_status'];
    out['pax'] = (row['pax'] as int?) ?? out['pax'] ?? 1;
    out['revision_number'] = (row['revision_number'] as int?) ?? out['revision_number'] ?? 1;
    out['sync_status'] = row['sync_status'] ?? out['sync_status'] ?? 'synced';
    if (row['server_order_id'] != null) {
      out['server_order_id'] = row['server_order_id'];
    }
    if (row['base_items_snapshot'] is String &&
        (row['base_items_snapshot'] as String).isNotEmpty &&
        out['base_items'] == null) {
      try {
        out['base_items'] = jsonDecode(row['base_items_snapshot'] as String);
      } catch (_) {}
    }
    if (row['offline_added_items'] is String &&
        (row['offline_added_items'] as String).isNotEmpty &&
        out['offline_added_items'] == null) {
      try {
        out['offline_added_items'] =
            jsonDecode(row['offline_added_items'] as String);
      } catch (_) {}
    }
    if (row['user_id'] != null) out['user_id'] = row['user_id'];
    if (row['username'] != null) out['username'] = row['username'];
    if (row['waiter_name'] != null) out['waiter_name'] = row['waiter_name'];
    if (row['last_terminal_id'] != null) out['last_terminal_id'] = row['last_terminal_id'];
    if (row['last_terminal_name'] != null) out['last_terminal_name'] = row['last_terminal_name'];
    if (row['kitchen_status'] != null) out['kitchen_status'] = row['kitchen_status'];

    final itemRows = await db.query(
      'order_items',
      where: 'order_id = ?',
      whereArgs: [orderId],
      orderBy: 'id ASC',
    );
    if (itemRows.isNotEmpty) {
      final modRows = await db.query(
        'order_item_modifiers',
        where: 'order_id = ?',
        whereArgs: [orderId],
        orderBy: 'id ASC',
      );
      final modsByItem = <int, List<Map<String, dynamic>>>{};
      for (final m in modRows) {
        final iid = AppConstants.parseInt(m['order_item_id']);
        modsByItem.putIfAbsent(iid, () => []).add({
          'modifier_set_id': m['modifier_set_id'],
          'modifier_set_name': m['modifier_set_name'],
          'modifier_id': m['modifier_id'],
          'modifier_name': m['modifier_name'],
          'quantity': m['quantity'],
          'unit_price': m['unit_price'],
          'total_price': m['total_price'],
        });
      }

      final items = <Map<String, dynamic>>[];
      for (final ir in itemRows) {
        final Map<String, dynamic> line = {};
        final lp = ir['line_payload'] as String?;
        if (lp != null && lp.isNotEmpty) {
          try {
            line.addAll(Map<String, dynamic>.from(jsonDecode(lp) as Map));
          } catch (_) {}
        }
        final iid = AppConstants.parseInt(ir['id']);
        line['id'] = ir['server_item_id'] ?? line['id'] ?? iid;
        line['product_id'] = ir['product_id'] ?? line['product_id'];
        line['variation_id'] = ir['variation_id'];
        line['variation_label'] = ir['variation_label'];
        line['variation_sku'] = ir['variation_sku'];
        line['product_name'] = ir['product_name'];
        line['product_type'] = ir['product_type'];
        line['quantity'] = ir['quantity'];
        line['price'] = ir['unit_price'];
        line['base_price'] = ir['base_price'];
        line['modifiers_total'] = ir['modifiers_total'];
        line['total'] = ir['line_subtotal'];
        final unitPriceVal = AppConstants.parseDouble(ir['unit_price']);
        final basePriceVal = AppConstants.parseDouble(ir['base_price']);
        final modsTotalVal = AppConstants.parseDouble(ir['modifiers_total']);
        final hasExplicitOverride = line['is_price_overridden'] == true ||
            line['is_price_overridden'] == 1;
        if (hasExplicitOverride ||
            (unitPriceVal - (basePriceVal + modsTotalVal)).abs() >= 0.005) {
          line['is_price_overridden'] = true;
        }
        line['notes'] = ir['item_notes'];
        line['kitchen_status'] = ir['kitchen_status'];
        if (modsByItem.containsKey(iid)) {
          final dbMods = modsByItem[iid]!;
          final existingPayloadMods = line['modifiers'];
          if (existingPayloadMods is List &&
              existingPayloadMods.length == dbMods.length) {
            final mergedMods = <Map<String, dynamic>>[];
            for (var mIdx = 0; mIdx < dbMods.length; mIdx++) {
              final rawExisting = existingPayloadMods[mIdx];
              final merged = rawExisting is Map
                  ? Map<String, dynamic>.from(rawExisting)
                  : <String, dynamic>{};
              merged.addAll(dbMods[mIdx]);
              mergedMods.add(merged);
            }
            line['modifiers'] = mergedMods;
          } else {
            line['modifiers'] = dbMods;
          }
        }
        items.add(line);
      }
      out['items'] = items;
    }

    final chargeRows = await db.query(
      'order_charges',
      where: 'order_id = ?',
      whereArgs: [orderId],
      orderBy: 'id ASC',
    );
    if (chargeRows.isNotEmpty) {
      out['charges'] = chargeRows.map((c) => Map<String, dynamic>.from(c)).toList();
    }

    final taxRows = await db.query(
      'order_taxes',
      where: 'order_id = ?',
      whereArgs: [orderId],
      orderBy: 'id ASC',
    );
    if (taxRows.isNotEmpty) {
      out['order_taxes'] = taxRows.map((t) => Map<String, dynamic>.from(t)).toList();
    }

    final discRows = await db.query(
      'order_discounts',
      where: 'order_id = ?',
      whereArgs: [orderId],
      orderBy: 'id ASC',
    );
    if (discRows.isNotEmpty) {
      out['order_discounts'] = discRows.map((d) => Map<String, dynamic>.from(d)).toList();
    }

    final custId = row['customer_id'] != null ? AppConstants.parseInt(row['customer_id']) : 0;
    if (custId > 0) {
      final custRows = await db.query(
        'customers',
        where: 'id = ?',
        whereArgs: [custId],
        limit: 1,
      );
      if (custRows.isNotEmpty) {
        final c = custRows.first;
        out['customer_name'] ??= c['name'];
        out['customer_phone'] ??= c['phone'];
        out['customer_credits'] ??= c['credits'];
        out['customer_points'] ??= c['points'];
      }
    }

    return out;
  }

  /// Atomically upserts all active Dine-In orders fetched on launch/reconnect and
  /// removes only stale `sync_status = 'synced'` orders no longer active on server
  /// (strictly preserving `pending` / `failed` / `conflict` offline orders).
  Future<void> syncActiveDineInOrders(
    List<Map<String, dynamic>> serverOrders, {
    required String businessId,
    int? locationId,
  }) async {
    final biz = businessId.trim();
    final locId = _effectiveLocationId(locationId);
    final activeIds = <int>{};

    for (final raw in serverOrders) {
      final oid = AppConstants.parseInt(raw['id'] ?? raw['order_id']);
      if (oid <= 0) continue;
      activeIds.add(oid);
      final enriched = Map<String, dynamic>.from(raw);
      if (biz.isNotEmpty &&
          (enriched['business_id'] == null ||
              enriched['business_id'].toString().trim().isEmpty)) {
        enriched['business_id'] = biz;
      }
      if (locId > 0 && AppConstants.parseInt(enriched['location_id']) <= 0) {
        enriched['location_id'] = locId;
      }
      enriched['sync_status'] = 'synced';
      await saveOrderFromMap(enriched);
    }

    _memoryOrders.removeWhere((id, order) {
      if (id < 0) return false;
      final type = order['order_type']?.toString();
      final status = order['order_status']?.toString();
      final syncStatus = order['sync_status']?.toString() ?? 'synced';
      final orderBiz = order['business_id']?.toString().trim() ?? '';
      final bizMatch = biz.isEmpty || orderBiz.isEmpty || orderBiz == biz;
      final orderLoc = AppConstants.parseInt(order['location_id']);
      final locMatch = locId <= 0 || orderLoc <= 0 || orderLoc == locId;
      return bizMatch &&
          locMatch &&
          type == 'DineIn' &&
          syncStatus == 'synced' &&
          (status == 'Pending' || status == 'KitchenIn') &&
          !activeIds.contains(id);
    });

    await open();
    final db = _db;
    if (db == null) return;

    try {
      final clauses = <String>[
        "order_type = 'DineIn'",
        "sync_status = 'synced'",
        "order_status IN ('Pending', 'KitchenIn')",
        'id > 0',
      ];
      final args = <Object?>[];
      if (biz.isNotEmpty) {
        clauses.add("(business_id = ? OR business_id IS NULL OR business_id = '')");
        args.add(biz);
      }
      if (locId > 0) {
        clauses.add('(location_id = ? OR location_id = 0 OR location_id IS NULL)');
        args.add(locId);
      }
      if (activeIds.isNotEmpty) {
        final ph = List.filled(activeIds.length, '?').join(',');
        clauses.add('id NOT IN ($ph)');
        args.addAll(activeIds);
      }
      final stale = await db.query(
        'orders',
        columns: const ['id'],
        where: clauses.join(' AND '),
        whereArgs: args,
      );
      if (stale.isEmpty) return;
      await db.transaction((txn) async {
        for (final r in stale) {
          final oid = AppConstants.parseInt(r['id']);
          if (oid != 0) await _deleteNormalizedOrderChildren(txn, oid);
        }
        await txn.delete('orders', where: clauses.join(' AND '), whereArgs: args);
      });
    } catch (e) {
      debugPrint('OrderSqlite.syncActiveDineInOrders prune error: $e');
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
          final oid = AppConstants.parseInt(first['id']);
          if (oid != 0) {
            final graph = await reconstructOrderGraph(oid, dbOverride: db);
            if (graph != null) return graph;
          }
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
            'user_id': normalized['user_id'] != null ? AppConstants.parseInt(normalized['user_id']) : null,
            'username': normalized['username']?.toString(),
            'waiter_name': (normalized['waiter_name'] ?? normalized['username'])?.toString(),
            'discount_amount': AppConstants.parseDouble(normalized['discount_amount']),
            'service_charge_amount': AppConstants.parseDouble(normalized['service_charge_amount']),
            'other_charge_amount': AppConstants.parseDouble(normalized['other_charge_amount']),
            'round_off_amount': AppConstants.parseDouble(normalized['round_off_amount']),
            'payable_amount': normalized['payable_amount'] != null ? AppConstants.parseDouble(normalized['payable_amount']) : null,
            'kitchen_status': (normalized['offline_kitchen_status'] ?? normalized['order_status'])?.toString(),
            'last_terminal_id': termId > 0 ? termId : null,
            'last_terminal_name': normalized['terminal_name']?.toString(),
            'base_items_snapshot': normalized['base_items'] != null ? jsonEncode(normalized['base_items']) : null,
            'offline_added_items': normalized['offline_added_items'] != null ? jsonEncode(normalized['offline_added_items']) : null,
            'payload': jsonEncode(normalized),
            'created_at': offCreatedAt,
            'updated_at': nowIso,
          },
          conflictAlgorithm: ConflictAlgorithm.replace,
        );

        await _saveNormalizedOrderGraph(txn, orderId, locId, normalized);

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

  /// Clears any resolved local offline conflict record and persists the
  /// authoritative [serverOrder] snapshot into SQLite (`sync_status = 'synced'`).
  Future<void> resolveLocalConflictOrder({
    required String clientOrderUuid,
    Map<String, dynamic>? serverOrder,
    String? businessId,
  }) async {
    final cleanUuid = clientOrderUuid.trim();
    if (cleanUuid.isNotEmpty) {
      _memoryOrders.removeWhere(
        (_, o) => o['client_order_uuid']?.toString() == cleanUuid,
      );
    }

    await open();
    final db = _db;
    if (db != null && cleanUuid.isNotEmpty) {
      try {
        final conflictRows = await db.query(
          'orders',
          columns: const ['id'],
          where: 'client_order_uuid = ?',
          whereArgs: [cleanUuid],
        );
        await db.transaction((txn) async {
          for (final r in conflictRows) {
            final oid = AppConstants.parseInt(r['id']);
            if (oid != 0) await _deleteNormalizedOrderChildren(txn, oid);
          }
          await txn.delete(
            'orders',
            where: 'client_order_uuid = ?',
            whereArgs: [cleanUuid],
          );
          await txn.delete(
            'kitchen_tickets',
            where: 'client_order_uuid = ?',
            whereArgs: [cleanUuid],
          );
          await txn.delete(
            'offline_sync_queue',
            where: 'client_uuid = ?',
            whereArgs: [cleanUuid],
          );
        });
      } catch (e) {
        debugPrint('OrderSqlite.resolveLocalConflictOrder error: $e');
      }
    }

    if (serverOrder != null) {
      final enriched = Map<String, dynamic>.from(serverOrder);
      enriched['sync_status'] = 'synced';
      if (businessId != null &&
          businessId.trim().isNotEmpty &&
          (enriched['business_id']?.toString().trim().isEmpty ?? true)) {
        enriched['business_id'] = businessId.trim();
      }
      await saveOrderFromMap(enriched, forceOverwriteUnsynced: true);
    }

    await refreshAppModeQueueCounts(businessId: businessId);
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
  /// When [includeUuids] is supplied, only matching `client_order_uuid` rows are returned
  /// so active sync passes never swallow orders created concurrently mid-sync.
  Future<List<Map<String, dynamic>>> getPendingOrdersForSync({
    String? businessId,
    int limit = 50,
    List<String> statuses = const ['pending', 'failed'],
    Set<String>? includeUuids,
  }) async {
    if (includeUuids != null && includeUuids.isEmpty) {
      return const [];
    }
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
            if (includeUuids != null &&
                !includeUuids.contains(o['client_order_uuid']?.toString() ?? '')) {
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
    final useSqlUuidFilter =
        includeUuids != null && includeUuids.length <= 400;
    if (useSqlUuidFilter) {
      final uuidList = includeUuids.toList(growable: false);
      final uuidPh = List.filled(uuidList.length, '?').join(', ');
      clauses.add('q.client_uuid IN ($uuidPh)');
      args.addAll(uuidList);
    }

    final limitClause = (includeUuids != null && !useSqlUuidFilter)
        ? ''
        : 'LIMIT ?';
    final queryArgs = (includeUuids != null && !useSqlUuidFilter)
        ? args
        : [...args, limit];

    final rows = await db.rawQuery('''
      SELECT q.seq_id, q.client_uuid, q.payload, q.status AS queue_status,
             o.offline_kitchen_status, o.requires_kitchen_prep, o.notes AS order_notes,
             o.order_status, o.table_id, o.floor_id, o.kitchen_sent_snapshot
        FROM offline_sync_queue q
        LEFT JOIN orders o ON o.client_order_uuid = q.client_uuid
       WHERE ${clauses.join(' AND ')}
         AND q.entity_type = 'order_upsert'
       ORDER BY q.created_at ASC, q.seq_id ASC
       $limitClause
    ''', queryArgs);

    final out = <Map<String, dynamic>>[];
    for (final r in rows) {
      if (includeUuids != null &&
          !useSqlUuidFilter &&
          !includeUuids.contains(r['client_uuid']?.toString() ?? '')) {
        continue;
      }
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
        if (out.length >= limit) break;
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

  // ══════════════════════════════════════════════════════════════════════════
  //  DURABLE PRINT JOBS QUEUE (`print_jobs`)
  // ══════════════════════════════════════════════════════════════════════════

  /// Inserts a durable post-payment print job with status `'pending'` (or
  /// returns the existing job id when `job_key` already exists).
  Future<int> enqueuePrintJob({
    required String jobKey,
    required int orderId,
    required String orderNumber,
    required String orderType,
    required String jobType,
    required String businessId,
    required int locationId,
    required int terminalId,
    required Map<String, dynamic> payload,
    String? businessName,
    bool isOfflineOrder = false,
    int maxRetries = 3,
  }) async {
    final nowIso = DateTime.now().toIso8601String();
    final payloadJson = jsonEncode(payload);

    await open();
    final db = _db;
    if (db == null) {
      for (final existing in _memoryPrintJobs.values) {
        if (existing['job_key'] == jobKey) {
          return AppConstants.parseInt(existing['id']);
        }
      }
      final id = _nextMemoryPrintJobId++;
      _memoryPrintJobs[id] = {
        'id': id,
        'job_key': jobKey,
        'order_id': orderId,
        'order_number': orderNumber,
        'order_type': orderType,
        'job_type': jobType,
        'business_id': businessId,
        'location_id': locationId,
        'terminal_id': terminalId,
        'payload_json': payloadJson,
        'business_name': businessName,
        'batch_id': null,
        'status': 'pending',
        'retry_count': 0,
        'max_retries': maxRetries,
        'last_error': null,
        'next_retry_at': null,
        'is_offline_order': isOfflineOrder ? 1 : 0,
        'created_at': nowIso,
        'updated_at': nowIso,
      };
      return id;
    }

    try {
      await db.insert(
        'print_jobs',
        {
          'job_key': jobKey,
          'order_id': orderId,
          'order_number': orderNumber,
          'order_type': orderType,
          'job_type': jobType,
          'business_id': businessId,
          'location_id': locationId,
          'terminal_id': terminalId,
          'payload_json': payloadJson,
          'business_name': businessName,
          'batch_id': null,
          'status': 'pending',
          'retry_count': 0,
          'max_retries': maxRetries,
          'last_error': null,
          'next_retry_at': null,
          'is_offline_order': isOfflineOrder ? 1 : 0,
          'created_at': nowIso,
          'updated_at': nowIso,
        },
        conflictAlgorithm: ConflictAlgorithm.ignore,
      );
      final rows = await db.query(
        'print_jobs',
        columns: ['id'],
        where: 'job_key = ?',
        whereArgs: [jobKey],
        limit: 1,
      );
      if (rows.isNotEmpty) return AppConstants.parseInt(rows.first['id']);
    } catch (e) {
      debugPrint('OrderSqlite.enqueuePrintJob error: $e');
    }
    return 0;
  }

  Future<void> markPrintJobInProgress(int id) async {
    if (id <= 0) return;
    final nowIso = DateTime.now().toIso8601String();
    if (_memoryPrintJobs.containsKey(id)) {
      _memoryPrintJobs[id]!['status'] = 'in_progress';
      _memoryPrintJobs[id]!['updated_at'] = nowIso;
    }
    await open();
    final db = _db;
    if (db == null) return;
    try {
      await db.update(
        'print_jobs',
        {'status': 'in_progress', 'updated_at': nowIso},
        where: 'id = ?',
        whereArgs: [id],
      );
    } catch (e) {
      debugPrint('OrderSqlite.markPrintJobInProgress error: $e');
    }
  }

  Future<void> updatePrintJobBatchId(int id, int? batchId) async {
    if (id <= 0) return;
    final nowIso = DateTime.now().toIso8601String();
    if (_memoryPrintJobs.containsKey(id)) {
      _memoryPrintJobs[id]!['batch_id'] = batchId;
      _memoryPrintJobs[id]!['updated_at'] = nowIso;
    }
    await open();
    final db = _db;
    if (db == null) return;
    try {
      await db.update(
        'print_jobs',
        {'batch_id': batchId, 'updated_at': nowIso},
        where: 'id = ?',
        whereArgs: [id],
      );
    } catch (e) {
      debugPrint('OrderSqlite.updatePrintJobBatchId error: $e');
    }
  }

  Future<void> markPrintJobCompleted(int id) async {
    if (id <= 0) return;
    final nowIso = DateTime.now().toIso8601String();
    if (_memoryPrintJobs.containsKey(id)) {
      _memoryPrintJobs[id]!['status'] = 'completed';
      _memoryPrintJobs[id]!['last_error'] = null;
      _memoryPrintJobs[id]!['next_retry_at'] = null;
      _memoryPrintJobs[id]!['updated_at'] = nowIso;
    }
    await open();
    final db = _db;
    if (db == null) return;
    try {
      await db.update(
        'print_jobs',
        {
          'status': 'completed',
          'last_error': null,
          'next_retry_at': null,
          'updated_at': nowIso,
        },
        where: 'id = ?',
        whereArgs: [id],
      );
    } catch (e) {
      debugPrint('OrderSqlite.markPrintJobCompleted error: $e');
    }
  }

  Future<void> markPrintJobDismissed(int id) async {
    if (id <= 0) return;
    final nowIso = DateTime.now().toIso8601String();
    if (_memoryPrintJobs.containsKey(id)) {
      _memoryPrintJobs[id]!['status'] = 'dismissed';
      _memoryPrintJobs[id]!['updated_at'] = nowIso;
    }
    await open();
    final db = _db;
    if (db == null) return;
    try {
      await db.update(
        'print_jobs',
        {'status': 'dismissed', 'updated_at': nowIso},
        where: 'id = ?',
        whereArgs: [id],
      );
    } catch (e) {
      debugPrint('OrderSqlite.markPrintJobDismissed error: $e');
    }
  }

  Future<({int retryCount, int maxRetries, DateTime? nextRetryAt})>
      markPrintJobFailed(
    int id,
    String error, {
    bool retryable = true,
  }) async {
    if (id <= 0) {
      return (retryCount: 0, maxRetries: 0, nextRetryAt: null);
    }
    final now = DateTime.now();
    final nowIso = now.toIso8601String();

    Duration backoffFor(int count) {
      if (count <= 1) return const Duration(seconds: 5);
      if (count == 2) return const Duration(seconds: 15);
      return const Duration(seconds: 45);
    }

    await open();
    final db = _db;
    if (db == null) {
      final row = _memoryPrintJobs[id];
      if (row == null) {
        return (retryCount: 0, maxRetries: 0, nextRetryAt: null);
      }
      final nextCount = AppConstants.parseInt(row['retry_count']) + 1;
      final maxRetries = AppConstants.parseInt(row['max_retries'], 3);
      final nextRetryAt = (retryable && nextCount < maxRetries)
          ? now.add(backoffFor(nextCount))
          : null;
      row['retry_count'] = nextCount;
      row['last_error'] = error;
      row['status'] = 'failed';
      row['next_retry_at'] = nextRetryAt?.toIso8601String();
      row['updated_at'] = nowIso;
      return (
        retryCount: nextCount,
        maxRetries: maxRetries,
        nextRetryAt: nextRetryAt,
      );
    }

    try {
      return await db.transaction((txn) async {
        final rows = await txn.query(
          'print_jobs',
          columns: ['retry_count', 'max_retries'],
          where: 'id = ?',
          whereArgs: [id],
          limit: 1,
        );
        if (rows.isEmpty) {
          return (retryCount: 0, maxRetries: 0, nextRetryAt: null);
        }
        final nextCount = AppConstants.parseInt(rows.first['retry_count']) + 1;
        final maxRetries = AppConstants.parseInt(rows.first['max_retries'], 3);
        final nextRetryAt = (retryable && nextCount < maxRetries)
            ? now.add(backoffFor(nextCount))
            : null;
        await txn.update(
          'print_jobs',
          {
            'retry_count': nextCount,
            'last_error': error,
            'status': 'failed',
            'next_retry_at': nextRetryAt?.toIso8601String(),
            'updated_at': nowIso,
          },
          where: 'id = ?',
          whereArgs: [id],
        );
        return (
          retryCount: nextCount,
          maxRetries: maxRetries,
          nextRetryAt: nextRetryAt,
        );
      });
    } catch (e) {
      debugPrint('OrderSqlite.markPrintJobFailed error: $e');
      return (retryCount: 0, maxRetries: 0, nextRetryAt: null);
    }
  }

  Future<List<Map<String, dynamic>>> getUnfinishedPrintJobs({
    required String businessId,
    required int locationId,
    required int terminalId,
  }) async {
    await open();
    final db = _db;
    if (db == null) {
      final out = _memoryPrintJobs.values
          .where((r) =>
              r['business_id'] == businessId &&
              AppConstants.parseInt(r['location_id']) == locationId &&
              AppConstants.parseInt(r['terminal_id']) == terminalId &&
              (r['status'] == 'pending' ||
                  r['status'] == 'in_progress' ||
                  r['status'] == 'failed'))
          .map((r) => Map<String, dynamic>.from(r))
          .toList();
      out.sort((a, b) => (a['created_at'] as String)
          .compareTo(b['created_at'] as String));
      return out;
    }
    try {
      final rows = await db.query(
        'print_jobs',
        where:
            "business_id = ? AND location_id = ? AND terminal_id = ? AND status IN ('pending', 'in_progress', 'failed')",
        whereArgs: [businessId, locationId, terminalId],
        orderBy: 'created_at ASC, id ASC',
      );
      return rows.map((r) => Map<String, dynamic>.from(r)).toList();
    } catch (e) {
      debugPrint('OrderSqlite.getUnfinishedPrintJobs error: $e');
      return const [];
    }
  }

  Future<void> purgeOldPrintJobs({int olderThanDays = 7}) async {
    final cutoff =
        DateTime.now().subtract(Duration(days: olderThanDays)).toIso8601String();
    _memoryPrintJobs.removeWhere((_, r) {
      final s = r['status']?.toString();
      final updated = r['updated_at']?.toString() ?? '';
      return (s == 'completed' || s == 'dismissed') &&
          updated.compareTo(cutoff) < 0;
    });
    await open();
    final db = _db;
    if (db == null) return;
    try {
      await db.delete(
        'print_jobs',
        where: "status IN ('completed', 'dismissed') AND updated_at < ?",
        whereArgs: [cutoff],
      );
    } catch (e) {
      debugPrint('OrderSqlite.purgeOldPrintJobs error: $e');
    }
  }

  @visibleForTesting
  void clearMemoryPrintJobsForTest() {
    _memoryPrintJobs.clear();
    _nextMemoryPrintJobId = 1;
  }

  @visibleForTesting
  Future<void> insertRawPrintJobForTest(Map<String, dynamic> row) async {
    await open();
    final db = _db;
    if (db == null) {
      final id = AppConstants.parseInt(row['id'], _nextMemoryPrintJobId++);
      _memoryPrintJobs[id] = {
        ...row,
        'id': id,
      };
      return;
    }
    await db.insert(
      'print_jobs',
      row,
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }
}
