import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart' as ffi;

import '../models/category_model.dart';
import '../models/modifier_model.dart';
import '../models/product_model.dart';
import '../models/product_variation_model.dart';
import '../services/location_service.dart';
import 'product_cache.dart';

// ══════════════════════════════════════════════════════
//  SQLITE PRODUCT CACHE
//
//  The catalogue on disk. Sized for the real case — a shop with 5,000+ products
//  whose till has to open in under a second — so the writes go through one
//  batched transaction rather than 5,000 separate ones, and the columns a
//  screen filters on are indexed.
//
//  Every row carries `business_id`, and every statement here is scoped by it.
//  That is what lets one till be shared by two restaurants without either one
//  ever seeing the other's menu, and what lets the same restaurant sign back in
//  to a catalogue that is still there.
//
//  Each row keeps two things: the columns queries need, and the product's own
//  JSON in `payload`. The payload is what is read back, so a product survives
//  the round trip exactly as the API sent it — modifiers, combo contents and
//  all — without this file having to grow a table per nested list. The columns
//  exist so the database can answer questions without deserialising every row,
//  which is what a later delta sync and any on-device reporting will want.
// ══════════════════════════════════════════════════════

/// Selects the cache this platform can actually use.
///
/// Chosen at compile time by the conditional import in
/// `product_repository.dart` — web takes `product_cache_unsupported.dart`
/// instead, so nothing here (`dart:io`, `dart:ffi` under sqflite) ever reaches
/// a browser build.
ProductCache createProductCache() {
  if (Platform.environment.containsKey('FLUTTER_TEST')) {
    return InMemoryProductCache();
  }
  return SqliteProductCache();
}

class SqliteProductCache implements ProductCache {
  Database? _db;
  bool _opened = false;

  /// Used until — or instead of — a database. Keeping the same catalogue in
  /// memory means a till whose disk is unavailable still stops re-downloading
  /// the menu every time the cashier changes screen; it just cannot carry it
  /// across a restart.
  final InMemoryProductCache _fallback = InMemoryProductCache();

  /// File name, not a path. The directory is chosen at open time.
  static const String _fileName = 'pos_product_catalog.db';

  /// Bumped to 2 when every row gained a `business_id`. The upgrade drops and
  /// re-syncs rather than backfilling: there is no honest value to backfill
  /// with, since a catalogue stored under v1 has no record of whose it was.
  ///
  /// Bumped to 3 when `local_image_path` was added. Same drop-and-resync
  /// strategy — the next sync refills the column from the freshly downloaded
  /// images, so no migration is needed.
  ///
  /// Bumped to 4 when `stock` and `track_stock` columns were added.
  /// Bumped to 6 when the six serving schedule columns were added.
  /// Bumped to 7 when centralized modifiers & modifier sets tables were added.
  /// Bumped to 8 when `label_printer_enabled` column was added.
  /// Bumped to 9 when every table gained `location_id` for branch partitioning.
  /// Bumped to 10 when Product-Wise Tax columns were added to `products`.
  /// Bumped to 11 when `has_variations`, `product_variation_attributes`, and
  /// `product_variations` tables were added for multi-attribute product variations.
  static const int _schemaVersion = 12;

  static int _effectiveLocationId(int? locationId) {
    if (locationId != null && locationId >= 0) return locationId;
    return LocationService.instance.currentLocationId ?? 0;
  }

  /// Rows per batch commit.
  ///
  /// One transaction for all 5,000 would hold the write lock for the whole
  /// sync and buffer every statement; one per row would fsync 5,000 times.
  static const int _batchSize = 500;

  /// Where to put the file, for tests that want a temporary directory.
  ///
  /// The real path comes from `path_provider`, which needs a running platform
  /// and so cannot answer inside a test. Without this seam the schema, the
  /// batched writes and the JSON round trip — the parts most able to hold a
  /// typo — would have no test at all.
  @visibleForTesting
  static String? directoryOverride;

  @override
  bool get isPersistent => _db != null;

  @override
  Future<void> open() async {
    if (_opened && _db != null) return;

    try {
      final factory = _databaseFactory();
      if (factory == null) return;

      final String directory;
      if (directoryOverride != null) {
        directory = directoryOverride!;
      } else if (Platform.environment.containsKey('FLUTTER_TEST')) {
        directory = Directory.systemTemp.path;
      } else {
        directory = (await getApplicationSupportDirectory()).path;
      }
      final path = p.join(directory, _fileName);

      _db = await factory.openDatabase(
        path,
        options: OpenDatabaseOptions(
          version: _schemaVersion,
          onCreate: (db, version) => _createSchema(db),
          onUpgrade: (db, oldVersion, newVersion) async {
            if (oldVersion >= 5) {
              if (oldVersion < 6) {
                await _migrateToV6(db);
              }
              if (oldVersion < 7) {
                await _migrateToV7(db);
              }
              if (oldVersion < 8) {
                await _migrateToV8(db);
              }
              if (oldVersion < 9 && newVersion >= 9) {
                await _migrateToV9(db);
              }
              if (oldVersion < 10 && newVersion >= 10) {
                await _migrateToV10(db);
              }
              if (oldVersion < 11 && newVersion >= 11) {
                await _migrateToV11(db);
              }
              if (oldVersion < 12 && newVersion >= 12) {
                await _migrateToV12(db);
              }
              return;
            }
            // Pre-v5 schemas have no business_id; drop and re-sync.
            await _dropSchema(db);
            await _createSchema(db);
          },
        ),
      );
      _opened = true;
    } catch (error) {
      // Leave `_opened = false` so a transient open failure retries cleanly on
      // the next read instead of locking the session onto an empty cache.
      _opened = false;
      _db = null;
      debugPrint('Product cache unavailable, running without it: $error');
    }
  }

  /// The sqflite backend for this platform, or null if there is none.
  static ffi.DatabaseFactory? _databaseFactory() {
    if (Platform.isAndroid || Platform.isIOS) return databaseFactory;

    if (Platform.isWindows || Platform.isLinux || Platform.isMacOS) {
      // Desktop has no sqflite plugin; the FFI backend bundles SQLite itself.
      ffi.sqfliteFfiInit();
      return ffi.databaseFactoryFfi;
    }

    return null;
  }

  static Future<void> _createSchema(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS products (
        id            INTEGER NOT NULL,
        business_id   TEXT    NOT NULL,
        location_id   INTEGER NOT NULL DEFAULT 0,
        name          TEXT    NOT NULL,
        subtitle      TEXT,
        category_id   INTEGER,
        category_name TEXT,
        sku           TEXT,
        barcode       TEXT,
        brand         TEXT,
        price         REAL    NOT NULL DEFAULT 0,
        stock         INTEGER NOT NULL DEFAULT 0,
        track_stock   INTEGER NOT NULL DEFAULT 0,
        label_printer_enabled INTEGER NOT NULL DEFAULT 0,
        status        TEXT    NOT NULL DEFAULT 'Active',
        stock_status  TEXT    NOT NULL DEFAULT 'InStock',
        image_url     TEXT,
        local_image_path TEXT,
        product_type  TEXT    NOT NULL DEFAULT 'normal',
        updated_at         TEXT,
        serving_start_date TEXT,
        serving_end_date   TEXT,
        serving_start_time TEXT,
        serving_end_time   TEXT,
        serving_days       TEXT,
        serving_sequence   INTEGER,
        product_tax_enabled INTEGER NOT NULL DEFAULT 0,
        product_tax_type   TEXT,
        product_tax_id     INTEGER,
        product_tax_group_id INTEGER,
        product_tax_name   TEXT,
        product_tax_percentage REAL,
        has_variations     INTEGER NOT NULL DEFAULT 0,
        search_text        TEXT    NOT NULL DEFAULT '',
        payload            TEXT    NOT NULL,
        PRIMARY KEY (business_id, location_id, id)
      )
    ''');

    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_products_category ON products(business_id, location_id, category_name)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_products_status ON products(business_id, location_id, status)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_products_sku ON products(business_id, location_id, sku)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_products_search ON products(business_id, location_id, search_text)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_products_updated ON products(business_id, location_id, updated_at)',
    );

    await db.execute('''
      CREATE TABLE IF NOT EXISTS categories (
        id          INTEGER NOT NULL,
        business_id TEXT    NOT NULL,
        location_id INTEGER NOT NULL DEFAULT 0,
        name        TEXT    NOT NULL,
        description TEXT,
        status      TEXT    NOT NULL DEFAULT 'Active',
        position    INTEGER NOT NULL DEFAULT 0,
        payload     TEXT    NOT NULL,
        PRIMARY KEY (business_id, location_id, id)
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS sync_meta (
        key   TEXT PRIMARY KEY,
        value TEXT
      )
    ''');

    await _createModifierTables(db);
    await _createVariationTables(db);
    await _createStocksTable(db);
  }

  static Future<void> _createStocksTable(DatabaseExecutor db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS stocks (
        business_id   TEXT    NOT NULL,
        location_id   INTEGER NOT NULL DEFAULT 0,
        product_id    INTEGER NOT NULL,
        variation_id  INTEGER NOT NULL DEFAULT 0,
        stock         INTEGER NOT NULL DEFAULT 0,
        updated_at    TEXT,
        PRIMARY KEY (business_id, location_id, product_id, variation_id)
      )
    ''');
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_stocks_biz_loc ON stocks(business_id, location_id)',
    );
  }

  static Future<void> _createVariationTables(DatabaseExecutor db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS product_variation_attributes (
        business_id   TEXT    NOT NULL,
        location_id   INTEGER NOT NULL DEFAULT 0,
        product_id    INTEGER NOT NULL,
        attribute_id  INTEGER NOT NULL,
        name          TEXT    NOT NULL,
        display_order INTEGER NOT NULL DEFAULT 0,
        payload       TEXT    NOT NULL,
        PRIMARY KEY (business_id, location_id, product_id, attribute_id)
      )
    ''');
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_pva_biz_loc_prod ON product_variation_attributes(business_id, location_id, product_id)',
    );

    await db.execute('''
      CREATE TABLE IF NOT EXISTS product_variations (
        id                INTEGER NOT NULL,
        business_id       TEXT    NOT NULL,
        location_id       INTEGER NOT NULL DEFAULT 0,
        product_id        INTEGER NOT NULL,
        variation_key     TEXT    NOT NULL,
        combination_label TEXT    NOT NULL,
        sku               TEXT    NOT NULL,
        barcode           TEXT,
        price             REAL    NOT NULL DEFAULT 0,
        stock             INTEGER NOT NULL DEFAULT 0,
        track_stock       INTEGER NOT NULL DEFAULT 0,
        stock_status      TEXT    NOT NULL DEFAULT 'InStock',
        status            TEXT    NOT NULL DEFAULT 'Active',
        is_default        INTEGER NOT NULL DEFAULT 0,
        payload           TEXT    NOT NULL,
        PRIMARY KEY (business_id, location_id, id)
      )
    ''');
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_pv_biz_loc_prod ON product_variations(business_id, location_id, product_id)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_pv_biz_loc_sku ON product_variations(business_id, location_id, sku)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_pv_biz_loc_barcode ON product_variations(business_id, location_id, barcode)',
    );
  }

  static Future<void> _createModifierTables(DatabaseExecutor db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS modifiers (
        id          INTEGER NOT NULL,
        business_id TEXT    NOT NULL,
        location_id INTEGER NOT NULL DEFAULT 0,
        name        TEXT    NOT NULL,
        price       REAL    NOT NULL DEFAULT 0,
        status      TEXT    NOT NULL DEFAULT 'Active',
        updated_at  TEXT,
        payload     TEXT    NOT NULL,
        PRIMARY KEY (business_id, location_id, id)
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS modifier_sets (
        id            INTEGER NOT NULL,
        business_id   TEXT    NOT NULL,
        location_id   INTEGER NOT NULL DEFAULT 0,
        name          TEXT    NOT NULL,
        min_selection INTEGER NOT NULL DEFAULT 0,
        max_selection INTEGER NOT NULL DEFAULT 1,
        status        TEXT    NOT NULL DEFAULT 'Active',
        updated_at    TEXT,
        payload       TEXT    NOT NULL,
        PRIMARY KEY (business_id, location_id, id)
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS modifier_set_products (
        business_id     TEXT    NOT NULL,
        location_id     INTEGER NOT NULL DEFAULT 0,
        modifier_set_id INTEGER NOT NULL,
        product_id      INTEGER NOT NULL,
        display_order   INTEGER NOT NULL DEFAULT 0,
        PRIMARY KEY (business_id, location_id, modifier_set_id, product_id)
      )
    ''');
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_msp_biz_product ON modifier_set_products(business_id, location_id, product_id)',
    );

    await db.execute('''
      CREATE TABLE IF NOT EXISTS modifier_set_modifiers (
        business_id     TEXT    NOT NULL,
        location_id     INTEGER NOT NULL DEFAULT 0,
        modifier_set_id INTEGER NOT NULL,
        modifier_id     INTEGER NOT NULL,
        display_order   INTEGER NOT NULL DEFAULT 0,
        PRIMARY KEY (business_id, location_id, modifier_set_id, modifier_id)
      )
    ''');
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_msm_biz_set ON modifier_set_modifiers(business_id, location_id, modifier_set_id)',
    );
  }

  static Future<void> _migrateToV6(Database db) async {
    const columns = <String, String>{
      'serving_start_date': 'TEXT',
      'serving_end_date': 'TEXT',
      'serving_start_time': 'TEXT',
      'serving_end_time': 'TEXT',
      'serving_days': 'TEXT',
      'serving_sequence': 'INTEGER',
    };
    final info = await db.rawQuery('PRAGMA table_info(products)');
    final existing = info.map((r) => r['name']?.toString()).whereType<String>().toSet();
    for (final entry in columns.entries) {
      if (!existing.contains(entry.key)) {
        await db.execute('ALTER TABLE products ADD COLUMN ${entry.key} ${entry.value}');
      }
    }
  }

  static Future<void> _migrateToV7(Database db) async {
    await _createModifierTables(db);
  }

  static Future<void> _migrateToV8(Database db) async {
    final info = await db.rawQuery('PRAGMA table_info(products)');
    final existing = info.map((r) => r['name']?.toString()).whereType<String>().toSet();
    if (!existing.contains('label_printer_enabled')) {
      await db.execute(
        'ALTER TABLE products ADD COLUMN label_printer_enabled INTEGER NOT NULL DEFAULT 0',
      );
    }
  }

  static Future<void> _migrateToV10(Database db) async {
    const cols = <String, String>{
      'product_tax_enabled': 'INTEGER NOT NULL DEFAULT 0',
      'product_tax_type': 'TEXT',
      'product_tax_id': 'INTEGER',
      'product_tax_group_id': 'INTEGER',
      'product_tax_name': 'TEXT',
      'product_tax_percentage': 'REAL',
    };
    final info = await db.rawQuery('PRAGMA table_info(products)');
    final existing = info.map((r) => r['name']?.toString()).whereType<String>().toSet();
    for (final entry in cols.entries) {
      if (!existing.contains(entry.key)) {
        await db.execute('ALTER TABLE products ADD COLUMN ${entry.key} ${entry.value}');
      }
    }
  }

  static Future<void> _migrateToV11(Database db) async {
    final info = await db.rawQuery('PRAGMA table_info(products)');
    final existing = info.map((r) => r['name']?.toString()).whereType<String>().toSet();
    if (!existing.contains('has_variations')) {
      await db.execute(
        'ALTER TABLE products ADD COLUMN has_variations INTEGER NOT NULL DEFAULT 0',
      );
    }
    await _createVariationTables(db);
  }

  /// Rebuilds v8 tables into v9 composite `(business_id, location_id, ...)`
  /// schemas non-destructively, assigning legacy rows to `location_id = 0`.
  static Future<void> _migrateToV12(Database db) async {
    await _createStocksTable(db);
    // Seed local SQLite `stocks` from existing cached products & variations
    // for rows that track stock or already had explicit non-zero stock.
    await db.execute('''
      INSERT OR IGNORE INTO stocks (business_id, location_id, product_id, variation_id, stock)
      SELECT business_id, location_id, id, 0, COALESCE(stock, 0)
      FROM products
      WHERE track_stock = 1 OR stock > 0
    ''');
    await db.execute('''
      INSERT OR IGNORE INTO stocks (business_id, location_id, product_id, variation_id, stock)
      SELECT business_id, location_id, product_id, id, COALESCE(stock, 0)
      FROM product_variations
      WHERE id > 0 AND (track_stock = 1 OR stock > 0)
    ''');
  }

  static Future<void> _migrateToV9(Database db) async {
    const tables = <String>[
      'products',
      'categories',
      'modifiers',
      'modifier_sets',
      'modifier_set_products',
      'modifier_set_modifiers',
    ];
    for (final tbl in tables) {
      await db.execute('DROP TABLE IF EXISTS ${tbl}_v8_legacy');
      final exists = await db.rawQuery(
        "SELECT name FROM sqlite_master WHERE type = 'table' AND name = ?",
        [tbl],
      );
      if (exists.isNotEmpty) {
        await db.execute('ALTER TABLE $tbl RENAME TO ${tbl}_v8_legacy');
      }
    }

    const oldIndexes = <String>[
      'idx_products_category',
      'idx_products_status',
      'idx_products_sku',
      'idx_products_search',
      'idx_products_updated',
      'idx_msp_biz_product',
      'idx_msm_biz_set',
    ];
    for (final idx in oldIndexes) {
      await db.execute('DROP INDEX IF EXISTS $idx');
    }

    await _createSchema(db);

    Future<bool> hasLegacy(String name) async {
      final r = await db.rawQuery(
        "SELECT name FROM sqlite_master WHERE type = 'table' AND name = ?",
        ['${name}_v8_legacy'],
      );
      return r.isNotEmpty;
    }

    if (await hasLegacy('products')) {
      await db.execute('''
        INSERT OR REPLACE INTO products (
          id, business_id, location_id, name, subtitle, category_id, category_name,
          sku, barcode, brand, price, stock, track_stock, label_printer_enabled,
          status, stock_status, image_url, local_image_path, product_type, updated_at,
          serving_start_date, serving_end_date, serving_start_time, serving_end_time,
          serving_days, serving_sequence, search_text, payload
        )
        SELECT
          id, business_id, 0, name, subtitle, category_id, category_name,
          sku, barcode, brand, price, stock, track_stock, label_printer_enabled,
          status, stock_status, image_url, local_image_path, product_type, updated_at,
          serving_start_date, serving_end_date, serving_start_time, serving_end_time,
          serving_days, serving_sequence, search_text, payload
        FROM products_v8_legacy
      ''');
    }
    if (await hasLegacy('categories')) {
      await db.execute('''
        INSERT OR REPLACE INTO categories (
          id, business_id, location_id, name, description, status, position, payload
        )
        SELECT id, business_id, 0, name, description, status, position, payload
        FROM categories_v8_legacy
      ''');
    }
    if (await hasLegacy('modifiers')) {
      await db.execute('''
        INSERT OR REPLACE INTO modifiers (
          id, business_id, location_id, name, price, status, updated_at, payload
        )
        SELECT id, business_id, 0, name, price, status, updated_at, payload
        FROM modifiers_v8_legacy
      ''');
    }
    if (await hasLegacy('modifier_sets')) {
      await db.execute('''
        INSERT OR REPLACE INTO modifier_sets (
          id, business_id, location_id, name, min_selection, max_selection, status, updated_at, payload
        )
        SELECT id, business_id, 0, name, min_selection, max_selection, status, updated_at, payload
        FROM modifier_sets_v8_legacy
      ''');
    }
    if (await hasLegacy('modifier_set_products')) {
      await db.execute('''
        INSERT OR REPLACE INTO modifier_set_products (
          business_id, location_id, modifier_set_id, product_id, display_order
        )
        SELECT business_id, 0, modifier_set_id, product_id, display_order
        FROM modifier_set_products_v8_legacy
      ''');
    }
    if (await hasLegacy('modifier_set_modifiers')) {
      await db.execute('''
        INSERT OR REPLACE INTO modifier_set_modifiers (
          business_id, location_id, modifier_set_id, modifier_id, display_order
        )
        SELECT business_id, 0, modifier_set_id, modifier_id, display_order
        FROM modifier_set_modifiers_v8_legacy
      ''');
    }

    // Scope legacy `synced_at:<businessId>` keys to location 0 so offline restore finds them.
    final metaRows = await db.query('sync_meta');
    for (final row in metaRows) {
      final k = row['key']?.toString() ?? '';
      if (k.startsWith('synced_at:') && ':'.allMatches(k).length == 1) {
        final v = row['value'];
        await db.insert(
          'sync_meta',
          {'key': '$k:0', 'value': v},
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
        await db.delete('sync_meta', where: 'key = ?', whereArgs: [k]);
      }
    }

    for (final tbl in tables) {
      await db.execute('DROP TABLE IF EXISTS ${tbl}_v8_legacy');
    }
  }

  static Future<void> _dropSchema(Database db) async {
    await db.execute('DROP TABLE IF EXISTS stocks');
    await db.execute('DROP TABLE IF EXISTS product_variations');
    await db.execute('DROP TABLE IF EXISTS product_variation_attributes');
    await db.execute('DROP TABLE IF EXISTS modifier_set_products');
    await db.execute('DROP TABLE IF EXISTS modifier_set_modifiers');
    await db.execute('DROP TABLE IF EXISTS modifier_sets');
    await db.execute('DROP TABLE IF EXISTS modifiers');
    await db.execute('DROP TABLE IF EXISTS products');
    await db.execute('DROP TABLE IF EXISTS categories');
    await db.execute('DROP TABLE IF EXISTS sync_meta');
  }

  /// `synced_at` is per `(business, location)`.
  static String _syncedAtKey(String businessId, int locationId) =>
      'synced_at:$businessId:$locationId';

  // ── Read ────────────────────────────────────────────────────

  static const List<String> _productSelectCols = [
    'payload',
    'local_image_path',
    'label_printer_enabled',
    'serving_start_date',
    'serving_end_date',
    'serving_start_time',
    'serving_end_time',
    'serving_days',
    'serving_sequence',
    'product_tax_enabled',
    'product_tax_type',
    'product_tax_id',
    'product_tax_group_id',
    'product_tax_name',
    'product_tax_percentage',
    'has_variations',
  ];

  /// Resolves a safe `(businessId, locationId)` fallback ONLY when exact
  /// lookup returns zero rows during Offline Mode. Never mixes two branches.
  Future<({String businessId, int locationId})?> _resolveOfflineScope(
    Database db,
    String requestedBiz,
    int requestedLocId,
  ) async {
    final biz = requestedBiz.trim();
    if (biz.isNotEmpty) {
      if (requestedLocId != 0) {
        final legacyZero = await db.rawQuery(
          'SELECT 1 FROM products WHERE business_id = ? AND location_id = 0 LIMIT 1',
          [biz],
        );
        if (legacyZero.isNotEmpty) {
          return (businessId: biz, locationId: 0);
        }
      }
      final locs = await db.rawQuery(
        'SELECT DISTINCT location_id FROM products WHERE business_id = ? LIMIT 2',
        [biz],
      );
      if (locs.length == 1) {
        final onlyLoc = (locs.first['location_id'] as num?)?.toInt() ?? 0;
        return (businessId: biz, locationId: onlyLoc);
      }
      return null;
    }

    // Empty businessId (cold start before auth settled): only fall back when
    // the local SQLite database holds a single unambiguous (business, location).
    final scopes = await db.rawQuery(
      'SELECT DISTINCT business_id, location_id FROM products LIMIT 2',
    );
    if (scopes.length == 1) {
      final onlyBiz = scopes.first['business_id']?.toString() ?? '';
      final onlyLoc = (scopes.first['location_id'] as num?)?.toInt() ?? 0;
      if (onlyBiz.isNotEmpty) {
        return (businessId: onlyBiz, locationId: onlyLoc);
      }
    }
    return null;
  }

  /// Hydrates `variations` and `variationAttributes` from the normalized SQLite
  /// tables whenever a cached product row has `has_variations == 1` yet its JSON
  /// `payload` omitted inline variation records.
  Future<List<ProductModel>> _hydrateMissingVariations(
    Database db,
    String businessId,
    int locId,
    List<ProductModel> products,
  ) async {
    final needyIds = products
        .where((p) => p.hasVariations && p.variations.isEmpty && p.id > 0)
        .map((p) => p.id)
        .toList(growable: false);
    if (needyIds.isEmpty) return products;

    final varsByProd = <int, List<ProductVariationModel>>{};
    final attrsByProd = <int, List<VariationAttributeModel>>{};

    for (var start = 0; start < needyIds.length; start += _batchSize) {
      final slice =
          needyIds.sublist(start, (start + _batchSize).clamp(0, needyIds.length));
      final ph = List.filled(slice.length, '?').join(',');
      final vRows = await db.query(
        'product_variations',
        columns: const ['product_id', 'payload'],
        where: 'business_id = ? AND location_id = ? AND product_id IN ($ph)',
        whereArgs: [businessId, locId, ...slice],
        orderBy: 'id ASC',
      );
      for (final row in vRows) {
        final pid = (row['product_id'] as num?)?.toInt() ?? 0;
        final raw = row['payload'];
        if (pid <= 0 || raw is! String) continue;
        try {
          final decoded = jsonDecode(raw);
          if (decoded is Map) {
            varsByProd
                .putIfAbsent(pid, () => <ProductVariationModel>[])
                .add(ProductVariationModel.fromJson(Map<String, dynamic>.from(decoded)));
          }
        } catch (_) {}
      }

      final aRows = await db.query(
        'product_variation_attributes',
        columns: const ['product_id', 'payload'],
        where: 'business_id = ? AND location_id = ? AND product_id IN ($ph)',
        whereArgs: [businessId, locId, ...slice],
        orderBy: 'display_order ASC, attribute_id ASC',
      );
      for (final row in aRows) {
        final pid = (row['product_id'] as num?)?.toInt() ?? 0;
        final raw = row['payload'];
        if (pid <= 0 || raw is! String) continue;
        try {
          final decoded = jsonDecode(raw);
          if (decoded is Map) {
            attrsByProd
                .putIfAbsent(pid, () => <VariationAttributeModel>[])
                .add(VariationAttributeModel.fromJson(Map<String, dynamic>.from(decoded)));
          }
        } catch (_) {}
      }
    }

    if (varsByProd.isEmpty && attrsByProd.isEmpty) return products;
    return products.map((p) {
      final hydratedVars = varsByProd[p.id];
      final hydratedAttrs = attrsByProd[p.id];
      if ((hydratedVars == null || hydratedVars.isEmpty) &&
          (hydratedAttrs == null || hydratedAttrs.isEmpty)) {
        return p;
      }
      return p.copyWith(
        variations: hydratedVars != null && hydratedVars.isNotEmpty
            ? List<ProductVariationModel>.unmodifiable(hydratedVars)
            : p.variations,
        variationAttributes: hydratedAttrs != null && hydratedAttrs.isNotEmpty
            ? List<VariationAttributeModel>.unmodifiable(hydratedAttrs)
            : p.variationAttributes,
      );
    }).toList(growable: false);
  }

  @override
  Future<CachedCatalog> read(
    String businessId, {
    int? locationId,
    bool allowOfflineFallback = false,
  }) async {
    var effectiveBizId = businessId;
    var locId = _effectiveLocationId(locationId);
    await open();
    final db = _db;
    if (db == null) {
      return _fallback.read(
        businessId,
        locationId: locId,
        allowOfflineFallback: allowOfflineFallback,
      );
    }

    try {
      var productRows = await db.query(
        'products',
        columns: _productSelectCols,
        where: 'business_id = ? AND location_id = ?',
        whereArgs: [effectiveBizId, locId],
        orderBy: 'id ASC',
      );
      if (productRows.isEmpty && allowOfflineFallback) {
        final fallbackScope =
            await _resolveOfflineScope(db, effectiveBizId, locId);
        if (fallbackScope != null) {
          effectiveBizId = fallbackScope.businessId;
          locId = fallbackScope.locationId;
          productRows = await db.query(
            'products',
            columns: _productSelectCols,
            where: 'business_id = ? AND location_id = ?',
            whereArgs: [effectiveBizId, locId],
            orderBy: 'id ASC',
          );
        }
      }
      final categoryRows = await db.query(
        'categories',
        columns: const ['payload'],
        where: 'business_id = ? AND location_id = ?',
        whereArgs: [effectiveBizId, locId],
        orderBy: 'position ASC, id ASC',
      );
      final modRows = await db.query(
        'modifiers',
        columns: const ['payload'],
        where: 'business_id = ? AND location_id = ?',
        whereArgs: [effectiveBizId, locId],
        orderBy: 'name ASC, id ASC',
      );
      final setRows = await db.query(
        'modifier_sets',
        columns: const ['payload'],
        where: 'business_id = ? AND location_id = ?',
        whereArgs: [effectiveBizId, locId],
        orderBy: 'name ASC, id ASC',
      );
      final mspRows = await db.query(
        'modifier_set_products',
        columns: const ['modifier_set_id', 'product_id'],
        where: 'business_id = ? AND location_id = ?',
        whereArgs: [effectiveBizId, locId],
        orderBy: 'display_order ASC, product_id ASC',
      );
      final msmRows = await db.query(
        'modifier_set_modifiers',
        columns: const ['modifier_set_id', 'modifier_id'],
        where: 'business_id = ? AND location_id = ?',
        whereArgs: [effectiveBizId, locId],
        orderBy: 'display_order ASC, modifier_id ASC',
      );
      final syncedAt = await _readSyncedAt(db, effectiveBizId, locId);

      final prodIdsBySet = <int, List<int>>{};
      for (final row in mspRows) {
        final sid = row['modifier_set_id'] as int?;
        final pid = row['product_id'] as int?;
        if (sid != null && pid != null) {
          prodIdsBySet.putIfAbsent(sid, () => <int>[]).add(pid);
        }
      }

      final modIdsBySet = <int, List<int>>{};
      for (final row in msmRows) {
        final sid = row['modifier_set_id'] as int?;
        final mid = row['modifier_id'] as int?;
        if (sid != null && mid != null) {
          modIdsBySet.putIfAbsent(sid, () => <int>[]).add(mid);
        }
      }

      final modifiers = modRows
          .map((row) => _decodeModifier(row['payload']))
          .whereType<ModifierModel>()
          .toList(growable: false);
      final modsByIdMap = <int, ModifierModel>{
        for (final m in modifiers) m.id: m,
      };

      final modifierSets = setRows
          .map((row) => _decodeModifierSet(row['payload']))
          .whereType<ModifierSetModel>()
          .map((s) {
            final pIds = prodIdsBySet[s.id] ?? const <int>[];
            final mIds = modIdsBySet[s.id] ?? const <int>[];
            final inlineMods = modsByIdMap.isNotEmpty
                ? mIds
                    .map((mid) => modsByIdMap[mid])
                    .whereType<ModifierModel>()
                    .toList(growable: false)
                : s.inlineModifiers
                    .where((m) => mIds.contains(m.id))
                    .toList(growable: false);
            return ModifierSetModel(
              id: s.id,
              businessId: s.businessId,
              name: s.name,
              minSelection: s.minSelection,
              maxSelection: s.maxSelection,
              status: s.status,
              displayOrder: s.displayOrder,
              productIds: List<int>.unmodifiable(pIds),
              modifierIds: List<int>.unmodifiable(mIds),
              inlineModifiers: List<ModifierModel>.unmodifiable(inlineMods),
              updatedAt: s.updatedAt,
            );
          })
          .toList(growable: false);

      final rawProducts = productRows
          .map(_decodeProductRow)
          .whereType<ProductModel>()
          .toList(growable: false);
      final hydratedProducts = await _hydrateMissingVariations(
        db,
        effectiveBizId,
        locId,
        rawProducts,
      );

      return CachedCatalog(
        products: hydratedProducts,
        categories: categoryRows
            .map((row) => _decodeCategory(row['payload']))
            .whereType<CategoryModel>()
            .toList(growable: false),
        modifiers: modifiers,
        modifierSets: modifierSets,
        syncedAt: syncedAt,
      );
    } catch (error) {
      debugPrint('Product cache read failed: $error');
      return const CachedCatalog.empty();
    }
  }

  @override
  Future<ProductModel?> findByScanCode(
    String businessId,
    String code, {
    int? locationId,
    bool allowOfflineFallback = false,
  }) async {
    final match = await findScanMatchByCode(
      businessId,
      code,
      locationId: locationId,
      allowOfflineFallback: allowOfflineFallback,
    );
    return match?.product;
  }

  @override
  Future<ProductScanMatch?> findScanMatchByCode(
    String businessId,
    String code, {
    int? locationId,
    bool allowOfflineFallback = false,
  }) async {
    final wanted = code.trim();
    if (wanted.isEmpty) return null;
    var effectiveBizId = businessId;
    var locId = _effectiveLocationId(locationId);

    await open();
    final db = _db;
    if (db == null) {
      return _fallback.findScanMatchByCode(
        businessId,
        wanted,
        locationId: locId,
        allowOfflineFallback: allowOfflineFallback,
      );
    }

    try {
      Future<ProductScanMatch?> lookupInScope(String biz, int scopeLoc) async {
        // 1. Check variation SKU / Barcode first so variable items resolve directly
        final varRows = await db.rawQuery(
          'SELECT id, product_id, payload FROM product_variations '
          ' WHERE business_id = ? AND location_id = ? '
          '   AND (sku = ? COLLATE NOCASE OR barcode = ? COLLATE NOCASE) '
          ' ORDER BY (sku = ? COLLATE NOCASE) DESC, id ASC '
          ' LIMIT 1',
          [biz, scopeLoc, wanted, wanted, wanted],
        );
        if (varRows.isNotEmpty) {
          final vRow = varRows.first;
          final varId = (vRow['id'] as num?)?.toInt();
          final prodId = (vRow['product_id'] as num?)?.toInt();
          if (prodId != null && prodId > 0) {
            final prodRows = await db.query(
              'products',
              columns: _productSelectCols,
              where: 'business_id = ? AND location_id = ? AND id = ?',
              whereArgs: [biz, scopeLoc, prodId],
              limit: 1,
            );
            if (prodRows.isNotEmpty) {
              final product = _decodeProductRow(prodRows.first);
              if (product != null) {
                var matchedVar = product.findVariationById(varId) ??
                    product.findVariationByScanCode(wanted);
                if (matchedVar == null && vRow['payload'] is String) {
                  try {
                    final m = jsonDecode(vRow['payload'] as String);
                    if (m is Map) {
                      matchedVar = ProductVariationModel.fromJson(
                        Map<String, dynamic>.from(m),
                      );
                    }
                  } catch (_) {}
                }
                return ProductScanMatch(
                  product: product,
                  matchedVariation: matchedVar,
                );
              }
            }
          }
        }

        // 2. Fallback to parent product SKU / Barcode
        final rows = await db.rawQuery(
          'SELECT ${_productSelectCols.join(', ')} FROM products '
          ' WHERE business_id = ? AND location_id = ? '
          '   AND (sku = ? COLLATE NOCASE OR barcode = ? COLLATE NOCASE) '
          ' ORDER BY (sku = ? COLLATE NOCASE) DESC, id ASC '
          ' LIMIT 1',
          [biz, scopeLoc, wanted, wanted, wanted],
        );
        if (rows.isEmpty) return null;
        final product = _decodeProductRow(rows.first);
        return product != null ? ProductScanMatch(product: product) : null;
      }

      final exact = await lookupInScope(effectiveBizId, locId);
      if (exact != null || !allowOfflineFallback) return exact;
      final fallbackScope =
          await _resolveOfflineScope(db, effectiveBizId, locId);
      if (fallbackScope == null ||
          (fallbackScope.businessId == effectiveBizId &&
              fallbackScope.locationId == locId)) {
        return null;
      }
      return lookupInScope(fallbackScope.businessId, fallbackScope.locationId);
    } catch (error) {
      debugPrint('Product cache scan lookup failed: $error');
      return null;
    }
  }

  @override
  Future<List<ProductModel>> searchProducts(
    String businessId,
    String query, {
    int? locationId,
    int limit = 50,
  }) async {
    final wanted = query.trim();
    if (wanted.isEmpty) return const [];
    final locId = _effectiveLocationId(locationId);

    await open();
    final db = _db;
    if (db == null) {
      return _fallback.searchProducts(
        businessId,
        wanted,
        locationId: locId,
        limit: limit,
      );
    }

    try {
      final likePattern = '%$wanted%';
      final hasBizId = businessId.trim().isNotEmpty;
      final whereClause = hasBizId
          ? 'business_id = ? AND location_id = ? AND (name LIKE ? OR sku LIKE ? OR barcode LIKE ? OR search_text LIKE ?)'
          : 'location_id = ? AND (name LIKE ? OR sku LIKE ? OR barcode LIKE ? OR search_text LIKE ?)';
      final whereArgs = hasBizId
          ? [businessId, locId, likePattern, likePattern, likePattern, likePattern, wanted, wanted, wanted, limit]
          : [locId, likePattern, likePattern, likePattern, likePattern, wanted, wanted, wanted, limit];

      final rows = await db.rawQuery(
        'SELECT ${_productSelectCols.join(', ')} FROM products '
        ' WHERE $whereClause '
        ' ORDER BY '
        '   (sku = ? COLLATE NOCASE) DESC, '
        '   (barcode = ? COLLATE NOCASE) DESC, '
        '   (name = ? COLLATE NOCASE) DESC, '
        '   id ASC '
        ' LIMIT ?',
        whereArgs,
      );

      return rows
          .map(_decodeProductRow)
          .whereType<ProductModel>()
          .toList(growable: false);
    } catch (error) {
      debugPrint('Product cache search failed: $error');
      return const [];
    }
  }

  @override
  Future<bool> retainOnly(String businessId, {int? locationId}) async {
    if (businessId.trim().isEmpty) return false;
    final explicitOrActiveLocId = (locationId != null && locationId >= 0)
        ? locationId
        : LocationService.instance.currentLocationId;
    final filterByLoc =
        explicitOrActiveLocId != null && explicitOrActiveLocId > 0;
    await open();
    final db = _db;
    if (db == null) {
      return _fallback.retainOnly(
        businessId,
        locationId: explicitOrActiveLocId,
      );
    }

    try {
      var dropped = false;
      final whereClause = filterByLoc
          ? 'business_id != ? OR location_id != ?'
          : 'business_id != ?';
      final whereArgs = filterByLoc
          ? <Object?>[businessId, explicitOrActiveLocId]
          : <Object?>[businessId];
      await db.transaction((txn) async {
        final removed = await txn.delete(
          'products',
          where: whereClause,
          whereArgs: whereArgs,
        );
        final removedCats = await txn.delete(
          'categories',
          where: whereClause,
          whereArgs: whereArgs,
        );
        await txn.delete(
          'modifiers',
          where: whereClause,
          whereArgs: whereArgs,
        );
        await txn.delete(
          'modifier_sets',
          where: whereClause,
          whereArgs: whereArgs,
        );
        await txn.delete(
          'modifier_set_products',
          where: whereClause,
          whereArgs: whereArgs,
        );
        await txn.delete(
          'modifier_set_modifiers',
          where: whereClause,
          whereArgs: whereArgs,
        );
        await txn.delete(
          'stocks',
          where: whereClause,
          whereArgs: whereArgs,
        );
        await txn.delete(
          'product_variations',
          where: whereClause,
          whereArgs: whereArgs,
        );
        await txn.delete(
          'product_variation_attributes',
          where: whereClause,
          whereArgs: whereArgs,
        );
        if (filterByLoc) {
          await txn.delete(
            'sync_meta',
            where: 'key LIKE ? AND key != ?',
            whereArgs: [
              'synced_at:%',
              _syncedAtKey(businessId, explicitOrActiveLocId),
            ],
          );
        } else {
          await txn.delete(
            'sync_meta',
            where: 'key LIKE ? AND key NOT LIKE ?',
            whereArgs: ['synced_at:%', 'synced_at:${businessId.trim()}:%'],
          );
        }

        dropped = removed > 0 || removedCats > 0;
        if (removed > 0) {
          debugPrint(
            'Product cache: dropped $removed product(s) belonging to another '
            'business or location.',
          );
        }
      });
      await _fallback.retainOnly(
        businessId,
        locationId: explicitOrActiveLocId,
      );
      return dropped;
    } catch (error) {
      debugPrint('Product cache scope-to-location failed: $error');
      return false;
    }
  }

  static ProductModel? _decodeProductRow(Map<String, Object?> row) {
    final payload = row['payload'];
    if (payload is! String) return null;
    try {
      final decoded = jsonDecode(payload);
      if (decoded is! Map) return null;
      final map = Map<String, dynamic>.from(decoded);
      final localImagePath = row['local_image_path'] as String?;
      if (localImagePath != null) {
        map['local_image_path'] = localImagePath;
      }
      if (row.containsKey('label_printer_enabled') &&
          row['label_printer_enabled'] != null) {
        map['label_printer_enabled'] = row['label_printer_enabled'];
      }
      if (row.containsKey('serving_start_date')) {
        map['serving_start_date'] = row['serving_start_date'];
      }
      if (row.containsKey('serving_end_date')) {
        map['serving_end_date'] = row['serving_end_date'];
      }
      if (row.containsKey('serving_start_time')) {
        map['serving_start_time'] = row['serving_start_time'];
      }
      if (row.containsKey('serving_end_time')) {
        map['serving_end_time'] = row['serving_end_time'];
      }
      if (row.containsKey('serving_days')) {
        map['serving_days'] = row['serving_days'];
      }
      if (row.containsKey('serving_sequence')) {
        map['serving_sequence'] = row['serving_sequence'];
      }
      if (row.containsKey('product_tax_enabled') && row['product_tax_enabled'] != null) {
        map['product_tax_enabled'] = row['product_tax_enabled'];
      }
      if (row.containsKey('product_tax_type')) {
        map['product_tax_type'] = row['product_tax_type'];
      }
      if (row.containsKey('product_tax_id')) {
        map['product_tax_id'] = row['product_tax_id'];
      }
      if (row.containsKey('product_tax_group_id')) {
        map['product_tax_group_id'] = row['product_tax_group_id'];
      }
      if (row.containsKey('product_tax_name')) {
        map['product_tax_name'] = row['product_tax_name'];
      }
      if (row.containsKey('product_tax_percentage')) {
        map['product_tax_percentage'] = row['product_tax_percentage'];
      }
      if (row.containsKey('has_variations') && row['has_variations'] != null) {
        map['has_variations'] = row['has_variations'];
      }
      return ProductModel.fromJson(map);
    } catch (_) {
      // One unreadable row is not a reason to lose the other 4,999.
      return null;
    }
  }

  static ModifierModel? _decodeModifier(Object? payload) {
    if (payload is! String) return null;
    try {
      final decoded = jsonDecode(payload);
      if (decoded is! Map) return null;
      return ModifierModel.fromJson(Map<String, dynamic>.from(decoded));
    } catch (_) {
      return null;
    }
  }

  static ModifierSetModel? _decodeModifierSet(Object? payload) {
    if (payload is! String) return null;
    try {
      final decoded = jsonDecode(payload);
      if (decoded is! Map) return null;
      return ModifierSetModel.fromJson(Map<String, dynamic>.from(decoded));
    } catch (_) {
      return null;
    }
  }

  static CategoryModel? _decodeCategory(Object? payload) {
    if (payload is! String) return null;
    try {
      final decoded = jsonDecode(payload);
      if (decoded is! Map) return null;
      return CategoryModel.fromJson(Map<String, dynamic>.from(decoded));
    } catch (_) {
      return null;
    }
  }

  static Future<DateTime?> _readSyncedAt(
    Database db,
    String businessId,
    int locationId,
  ) async {
    final rows = await db.query(
      'sync_meta',
      columns: const ['value'],
      where: 'key = ?',
      whereArgs: [_syncedAtKey(businessId, locationId)],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return DateTime.tryParse(rows.first['value']?.toString() ?? '');
  }

  // ── Write ───────────────────────────────────────────────────

  @override
  Future<void> replaceCatalog({
    required String businessId,
    int? locationId,
    required List<ProductModel> products,
    required List<CategoryModel> categories,
    required DateTime syncedAt,
    List<ModifierModel> modifiers = const [],
    List<ModifierSetModel> modifierSets = const [],
  }) async {
    final locId = _effectiveLocationId(locationId);
    await open();
    final db = _db;
    if (db == null) {
      return _fallback.replaceCatalog(
        businessId: businessId,
        locationId: locId,
        products: products,
        categories: categories,
        syncedAt: syncedAt,
        modifiers: modifiers,
        modifierSets: modifierSets,
      );
    }

    try {
      await db.transaction((txn) async {
        await txn.delete(
          'product_variations',
          where: 'business_id = ? AND location_id = ?',
          whereArgs: [businessId, locId],
        );
        await txn.delete(
          'product_variation_attributes',
          where: 'business_id = ? AND location_id = ?',
          whereArgs: [businessId, locId],
        );
        await txn.delete(
          'products',
          where: 'business_id = ? AND location_id = ?',
          whereArgs: [businessId, locId],
        );
        await txn.delete(
          'categories',
          where: 'business_id = ? AND location_id = ?',
          whereArgs: [businessId, locId],
        );

        for (var start = 0; start < products.length; start += _batchSize) {
          final batch = txn.batch();
          final end = (start + _batchSize).clamp(0, products.length);
          for (final product in products.sublist(start, end)) {
            batch.insert(
              'products',
              _productRow(businessId, locId, product),
              conflictAlgorithm: ConflictAlgorithm.replace,
            );
          }
          await batch.commit(noResult: true);
        }

        await _writeProductVariationsForProducts(
          txn,
          businessId,
          locId,
          products,
          deleteExistingForProducts: false,
        );
        await _seedStocksFromProducts(
          txn,
          businessId,
          locId,
          products,
          replaceScope: true,
        );

        final categoryBatch = txn.batch();
        for (var i = 0; i < categories.length; i++) {
          categoryBatch.insert(
            'categories',
            _categoryRow(businessId, locId, categories[i], i),
            conflictAlgorithm: ConflictAlgorithm.replace,
          );
        }
        await categoryBatch.commit(noResult: true);

        await _writeModifierCatalog(txn, businessId, locId, modifiers, modifierSets);
        await _writeSyncedAt(txn, businessId, locId, syncedAt);
      });
    } catch (error) {
      debugPrint('Product cache write failed: $error');
    }
  }

  @override
  Future<void> replaceModifiers({
    required String businessId,
    int? locationId,
    required List<ModifierModel> modifiers,
    required List<ModifierSetModel> modifierSets,
  }) async {
    final locId = _effectiveLocationId(locationId);
    await open();
    final db = _db;
    if (db == null) {
      return _fallback.replaceModifiers(
        businessId: businessId,
        locationId: locId,
        modifiers: modifiers,
        modifierSets: modifierSets,
      );
    }

    try {
      await db.transaction((txn) async {
        await _writeModifierCatalog(txn, businessId, locId, modifiers, modifierSets);
      });
    } catch (error) {
      debugPrint('Product cache replaceModifiers failed: $error');
    }
  }

  @override
  Future<void> upsertModifiers(
    String businessId,
    List<ModifierModel> modifiers, {
    int? locationId,
  }) async {
    final locId = _effectiveLocationId(locationId);
    await open();
    final db = _db;
    if (db == null) {
      return _fallback.upsertModifiers(businessId, modifiers, locationId: locId);
    }
    if (modifiers.isEmpty) return;

    try {
      await db.transaction((txn) async {
        final batch = txn.batch();
        for (final m in modifiers) {
          batch.insert(
            'modifiers',
            {
              'id': m.id,
              'business_id': businessId,
              'location_id': locId,
              'name': m.name,
              'price': m.price,
              'status': m.status,
              'updated_at': m.updatedAt,
              'payload': jsonEncode(m.toJson()),
            },
            conflictAlgorithm: ConflictAlgorithm.replace,
          );
        }
        await batch.commit(noResult: true);
      });
    } catch (error) {
      debugPrint('Product cache upsertModifiers failed: $error');
    }
  }

  @override
  Future<void> removeModifiers(
    String businessId,
    List<int> ids, {
    int? locationId,
  }) async {
    final locId = _effectiveLocationId(locationId);
    await open();
    final db = _db;
    if (db == null) {
      return _fallback.removeModifiers(businessId, ids, locationId: locId);
    }
    if (ids.isEmpty) return;

    try {
      final ph = List.filled(ids.length, '?').join(',');
      await db.transaction((txn) async {
        await txn.delete(
          'modifier_set_modifiers',
          where: 'business_id = ? AND location_id = ? AND modifier_id IN ($ph)',
          whereArgs: [businessId, locId, ...ids],
        );
        await txn.delete(
          'modifiers',
          where: 'business_id = ? AND location_id = ? AND id IN ($ph)',
          whereArgs: [businessId, locId, ...ids],
        );
      });
    } catch (error) {
      debugPrint('Product cache removeModifiers failed: $error');
    }
  }

  @override
  Future<void> upsertModifierSets(
    String businessId,
    List<ModifierSetModel> modifierSets, {
    int? locationId,
  }) async {
    final locId = _effectiveLocationId(locationId);
    await open();
    final db = _db;
    if (db == null) {
      return _fallback.upsertModifierSets(
        businessId,
        modifierSets,
        locationId: locId,
      );
    }
    if (modifierSets.isEmpty) return;

    try {
      await db.transaction((txn) async {
        for (final ms in modifierSets) {
          await txn.insert(
            'modifier_sets',
            {
              'id': ms.id,
              'business_id': businessId,
              'location_id': locId,
              'name': ms.name,
              'min_selection': ms.minSelection,
              'max_selection': ms.maxSelection,
              'status': ms.status,
              'updated_at': ms.updatedAt,
              'payload': jsonEncode(ms.toJson()),
            },
            conflictAlgorithm: ConflictAlgorithm.replace,
          );
          await _writeModifierSetMappings(txn, businessId, locId, ms);
        }
      });
    } catch (error) {
      debugPrint('Product cache upsertModifierSets failed: $error');
    }
  }

  @override
  Future<void> removeModifierSets(
    String businessId,
    List<int> ids, {
    int? locationId,
  }) async {
    final locId = _effectiveLocationId(locationId);
    await open();
    final db = _db;
    if (db == null) {
      return _fallback.removeModifierSets(businessId, ids, locationId: locId);
    }
    if (ids.isEmpty) return;

    try {
      final ph = List.filled(ids.length, '?').join(',');
      await db.transaction((txn) async {
        await txn.delete(
          'modifier_set_products',
          where: 'business_id = ? AND location_id = ? AND modifier_set_id IN ($ph)',
          whereArgs: [businessId, locId, ...ids],
        );
        await txn.delete(
          'modifier_set_modifiers',
          where: 'business_id = ? AND location_id = ? AND modifier_set_id IN ($ph)',
          whereArgs: [businessId, locId, ...ids],
        );
        await txn.delete(
          'modifier_sets',
          where: 'business_id = ? AND location_id = ? AND id IN ($ph)',
          whereArgs: [businessId, locId, ...ids],
        );
      });
    } catch (error) {
      debugPrint('Product cache removeModifierSets failed: $error');
    }
  }

  static Future<void> _writeModifierCatalog(
    DatabaseExecutor txn,
    String businessId,
    int locationId,
    List<ModifierModel> modifiers,
    List<ModifierSetModel> modifierSets,
  ) async {
    await txn.delete('modifier_set_products',
        where: 'business_id = ? AND location_id = ?',
        whereArgs: [businessId, locationId]);
    await txn.delete('modifier_set_modifiers',
        where: 'business_id = ? AND location_id = ?',
        whereArgs: [businessId, locationId]);
    await txn.delete('modifier_sets',
        where: 'business_id = ? AND location_id = ?',
        whereArgs: [businessId, locationId]);
    await txn.delete('modifiers',
        where: 'business_id = ? AND location_id = ?',
        whereArgs: [businessId, locationId]);

    if (modifiers.isNotEmpty) {
      final modBatch = txn.batch();
      for (final m in modifiers) {
        modBatch.insert(
          'modifiers',
          {
            'id': m.id,
            'business_id': businessId,
            'location_id': locationId,
            'name': m.name,
            'price': m.price,
            'status': m.status,
            'updated_at': m.updatedAt,
            'payload': jsonEncode(m.toJson()),
          },
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
      }
      await modBatch.commit(noResult: true);
    }

    for (final ms in modifierSets) {
      await txn.insert(
        'modifier_sets',
        {
          'id': ms.id,
          'business_id': businessId,
          'location_id': locationId,
          'name': ms.name,
          'min_selection': ms.minSelection,
          'max_selection': ms.maxSelection,
          'status': ms.status,
          'updated_at': ms.updatedAt,
          'payload': jsonEncode(ms.toJson()),
        },
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
      await _writeModifierSetMappings(txn, businessId, locationId, ms);
    }
  }

  static Future<void> _writeModifierSetMappings(
    DatabaseExecutor txn,
    String businessId,
    int locationId,
    ModifierSetModel ms,
  ) async {
    await txn.delete(
      'modifier_set_products',
      where: 'business_id = ? AND location_id = ? AND modifier_set_id = ?',
      whereArgs: [businessId, locationId, ms.id],
    );
    await txn.delete(
      'modifier_set_modifiers',
      where: 'business_id = ? AND location_id = ? AND modifier_set_id = ?',
      whereArgs: [businessId, locationId, ms.id],
    );

    final batch = txn.batch();
    for (var i = 0; i < ms.productIds.length; i++) {
      batch.insert(
        'modifier_set_products',
        {
          'business_id': businessId,
          'location_id': locationId,
          'modifier_set_id': ms.id,
          'product_id': ms.productIds[i],
          'display_order': i,
        },
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
    }
    for (var i = 0; i < ms.modifierIds.length; i++) {
      batch.insert(
        'modifier_set_modifiers',
        {
          'business_id': businessId,
          'location_id': locationId,
          'modifier_set_id': ms.id,
          'modifier_id': ms.modifierIds[i],
          'display_order': i,
        },
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
    }
    if (ms.productIds.isNotEmpty || ms.modifierIds.isNotEmpty) {
      await batch.commit(noResult: true);
    }
  }

  @override
  Future<void> upsertProducts(
    String businessId,
    List<ProductModel> products, {
    int? locationId,
    DateTime? syncedAt,
  }) async {
    final locId = _effectiveLocationId(locationId);
    await open();
    final db = _db;
    if (db == null) {
      return _fallback.upsertProducts(
        businessId,
        products,
        locationId: locId,
        syncedAt: syncedAt,
      );
    }
    if (products.isEmpty) return;

    try {
      await db.transaction((txn) async {
        for (var start = 0; start < products.length; start += _batchSize) {
          final batch = txn.batch();
          final end = (start + _batchSize).clamp(0, products.length);
          for (final product in products.sublist(start, end)) {
            batch.insert(
              'products',
              _productRow(businessId, locId, product),
              conflictAlgorithm: ConflictAlgorithm.replace,
            );
          }
          await batch.commit(noResult: true);
        }
        await _writeProductVariationsForProducts(
          txn,
          businessId,
          locId,
          products,
          deleteExistingForProducts: true,
        );
        await _seedStocksFromProducts(
          txn,
          businessId,
          locId,
          products,
          replaceScope: false,
        );
        if (syncedAt != null) {
          await _writeSyncedAt(txn, businessId, locId, syncedAt);
        }
      });
    } catch (error) {
      debugPrint('Product cache upsert failed: $error');
    }
  }

  static Future<void> _writeProductVariationsForProducts(
    DatabaseExecutor txn,
    String businessId,
    int locId,
    List<ProductModel> products, {
    required bool deleteExistingForProducts,
  }) async {
    if (products.isEmpty) return;

    if (deleteExistingForProducts) {
      final ids = products.map((p) => p.id).where((id) => id > 0).toList();
      for (var i = 0; i < ids.length; i += _batchSize) {
        final slice = ids.sublist(i, (i + _batchSize).clamp(0, ids.length));
        final ph = List.filled(slice.length, '?').join(',');
        await txn.delete(
          'product_variations',
          where: 'business_id = ? AND location_id = ? AND product_id IN ($ph)',
          whereArgs: [businessId, locId, ...slice],
        );
        await txn.delete(
          'product_variation_attributes',
          where: 'business_id = ? AND location_id = ? AND product_id IN ($ph)',
          whereArgs: [businessId, locId, ...slice],
        );
      }
    }

    final attrBatch = txn.batch();
    var hasAttrs = false;
    final varBatch = txn.batch();
    var hasVars = false;

    for (final product in products) {
      if (product.id <= 0) continue;
      for (var i = 0; i < product.variationAttributes.length; i++) {
        final attr = product.variationAttributes[i];
        if (attr.id <= 0) continue;
        hasAttrs = true;
        attrBatch.insert(
          'product_variation_attributes',
          {
            'business_id': businessId,
            'location_id': locId,
            'product_id': product.id,
            'attribute_id': attr.id,
            'name': attr.name,
            'display_order': attr.displayOrder > 0 ? attr.displayOrder : i,
            'payload': jsonEncode(attr.toJson()),
          },
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
      }
      for (var i = 0; i < product.variations.length; i++) {
        final v = product.variations[i];
        final varId = v.id > 0 ? v.id : -(product.id * 1000 + i + 1);
        hasVars = true;
        varBatch.insert(
          'product_variations',
          {
            'id': varId,
            'business_id': businessId,
            'location_id': locId,
            'product_id': product.id,
            'variation_key': v.variationKey,
            'combination_label': v.combinationLabel,
            'sku': v.sku,
            'barcode': v.barcode,
            'price': v.price,
            'stock': v.stock ?? 0,
            'track_stock': v.trackStock ? 1 : 0,
            'stock_status': v.stockStatus,
            'status': v.status,
            'is_default': v.isDefault ? 1 : 0,
            'payload': jsonEncode(v.toJson()),
          },
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
      }
    }

    if (hasAttrs) await attrBatch.commit(noResult: true);
    if (hasVars) await varBatch.commit(noResult: true);
  }

  @override
  Future<void> removeProducts(
    String businessId,
    List<int> ids, {
    int? locationId,
  }) async {
    final locId = _effectiveLocationId(locationId);
    await open();
    final db = _db;
    if (db == null) {
      return _fallback.removeProducts(businessId, ids, locationId: locId);
    }
    if (ids.isEmpty) return;

    try {
      final placeholders = List.filled(ids.length, '?').join(',');
      await db.transaction((txn) async {
        await txn.delete(
          'stocks',
          where: 'business_id = ? AND location_id = ? AND product_id IN ($placeholders)',
          whereArgs: [businessId, locId, ...ids],
        );
        await txn.delete(
          'product_variations',
          where: 'business_id = ? AND location_id = ? AND product_id IN ($placeholders)',
          whereArgs: [businessId, locId, ...ids],
        );
        await txn.delete(
          'product_variation_attributes',
          where: 'business_id = ? AND location_id = ? AND product_id IN ($placeholders)',
          whereArgs: [businessId, locId, ...ids],
        );
        await txn.delete(
          'modifier_set_products',
          where: 'business_id = ? AND location_id = ? AND product_id IN ($placeholders)',
          whereArgs: [businessId, locId, ...ids],
        );
        await txn.delete(
          'products',
          where: 'business_id = ? AND location_id = ? AND id IN ($placeholders)',
          whereArgs: [businessId, locId, ...ids],
        );
      });
    } catch (error) {
      debugPrint('Product cache delete failed: $error');
    }
  }

  static Future<void> _seedStocksFromProducts(
    DatabaseExecutor txn,
    String businessId,
    int locId,
    List<ProductModel> products, {
    required bool replaceScope,
  }) async {
    if (replaceScope) {
      await txn.delete(
        'stocks',
        where: 'business_id = ? AND location_id = ?',
        whereArgs: [businessId, locId],
      );
    }
    if (products.isEmpty) return;

    final batch = txn.batch();
    var hasRows = false;
    final nowIso = DateTime.now().toIso8601String();
    for (final p in products) {
      if (p.id <= 0) continue;
      if (p.stock != null) {
        hasRows = true;
        batch.insert(
          'stocks',
          {
            'business_id': businessId,
            'location_id': locId,
            'product_id': p.id,
            'variation_id': 0,
            'stock': p.stock!,
            'updated_at': nowIso,
          },
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
      }
      for (final v in p.variations) {
        if (v.id > 0 && v.stock != null) {
          hasRows = true;
          batch.insert(
            'stocks',
            {
              'business_id': businessId,
              'location_id': locId,
              'product_id': p.id,
              'variation_id': v.id,
              'stock': v.stock!,
              'updated_at': nowIso,
            },
            conflictAlgorithm: ConflictAlgorithm.replace,
          );
        }
      }
    }
    if (hasRows) {
      await batch.commit(noResult: true);
    }
  }

  @override
  Future<Map<String, int>> readStocks(
    String businessId, {
    int? locationId,
    bool allowOfflineFallback = false,
  }) async {
    var effectiveBizId = businessId;
    var locId = _effectiveLocationId(locationId);
    await open();
    final db = _db;
    if (db == null) {
      return _fallback.readStocks(
        businessId,
        locationId: locId,
        allowOfflineFallback: allowOfflineFallback,
      );
    }
    try {
      var rows = await db.query(
        'stocks',
        columns: ['product_id', 'variation_id', 'stock'],
        where: 'business_id = ? AND location_id = ?',
        whereArgs: [effectiveBizId, locId],
      );
      if (rows.isEmpty && allowOfflineFallback) {
        final fallbackScope =
            await _resolveOfflineScope(db, effectiveBizId, locId);
        if (fallbackScope != null) {
          effectiveBizId = fallbackScope.businessId;
          locId = fallbackScope.locationId;
          rows = await db.query(
            'stocks',
            columns: ['product_id', 'variation_id', 'stock'],
            where: 'business_id = ? AND location_id = ?',
            whereArgs: [effectiveBizId, locId],
          );
        }
      }
      final map = <String, int>{};
      for (final row in rows) {
        final pid = (row['product_id'] as num?)?.toInt() ?? 0;
        if (pid <= 0) continue;
        final vid = (row['variation_id'] as num?)?.toInt() ?? 0;
        final stock = (row['stock'] as num?)?.toInt() ?? 0;
        map['$pid:$vid'] = stock;
      }
      return map;
    } catch (error) {
      debugPrint('Product cache readStocks failed: $error');
      return const {};
    }
  }

  @override
  Future<void> replaceStocks(
    String businessId,
    Map<String, int> qtyByScopeKey, {
    int? locationId,
  }) async {
    final locId = _effectiveLocationId(locationId);
    await _fallback.replaceStocks(businessId, qtyByScopeKey, locationId: locId);
    await open();
    final db = _db;
    if (db == null) return;

    try {
      final nowIso = DateTime.now().toIso8601String();
      await db.transaction((txn) async {
        await txn.delete(
          'stocks',
          where: 'business_id = ? AND location_id = ?',
          whereArgs: [businessId, locId],
        );
        if (qtyByScopeKey.isEmpty) return;
        final batch = txn.batch();
        var hasRows = false;
        for (final entry in qtyByScopeKey.entries) {
          final parts = entry.key.split(':');
          if (parts.isEmpty) continue;
          final pid = int.tryParse(parts[0]) ?? 0;
          if (pid <= 0) continue;
          final vid = parts.length > 1 ? (int.tryParse(parts[1]) ?? 0) : 0;
          hasRows = true;
          batch.insert(
            'stocks',
            {
              'business_id': businessId,
              'location_id': locId,
              'product_id': pid,
              'variation_id': vid > 0 ? vid : 0,
              'stock': entry.value,
              'updated_at': nowIso,
            },
            conflictAlgorithm: ConflictAlgorithm.replace,
          );
        }
        if (hasRows) {
          await batch.commit(noResult: true);
        }
      });
    } catch (error) {
      debugPrint('Product cache replaceStocks failed: $error');
    }
  }

  @override
  Future<void> upsertStocks(
    String businessId,
    List<({int productId, int? variationId, int stock, String? updatedAt})> entries, {
    int? locationId,
  }) async {
    final locId = _effectiveLocationId(locationId);
    await _fallback.upsertStocks(businessId, entries, locationId: locId);
    await open();
    final db = _db;
    if (db == null || entries.isEmpty) return;

    try {
      final nowIso = DateTime.now().toIso8601String();
      await db.transaction((txn) async {
        final batch = txn.batch();
        var hasRows = false;
        for (final e in entries) {
          if (e.productId <= 0) continue;
          hasRows = true;
          final vid = (e.variationId != null && e.variationId! > 0) ? e.variationId! : 0;
          batch.insert(
            'stocks',
            {
              'business_id': businessId,
              'location_id': locId,
              'product_id': e.productId,
              'variation_id': vid,
              'stock': e.stock,
              'updated_at': e.updatedAt ?? nowIso,
            },
            conflictAlgorithm: ConflictAlgorithm.replace,
          );
        }
        if (hasRows) {
          await batch.commit(noResult: true);
        }
      });
    } catch (error) {
      debugPrint('Product cache upsertStocks failed: $error');
    }
  }

  @override
  Future<void> adjustStocksDeltaOnly({
    required String businessId,
    required Map<String, int> deltaByScopeKey,
    int? locationId,
  }) async {
    if (deltaByScopeKey.isEmpty) return;
    final locId = _effectiveLocationId(locationId);
    await _fallback.adjustStocksDeltaOnly(
      businessId: businessId,
      deltaByScopeKey: deltaByScopeKey,
      locationId: locId,
    );
    await open();
    final db = _db;
    if (db == null) return;

    try {
      final nowIso = DateTime.now().toIso8601String();
      await db.transaction((txn) async {
        for (final entry in deltaByScopeKey.entries) {
          if (entry.value == 0) continue;
          final parts = entry.key.split(':');
          final pid = int.tryParse(parts[0]) ?? 0;
          if (pid <= 0) continue;
          final vid = parts.length > 1 ? (int.tryParse(parts[1]) ?? 0) : 0;
          final cleanVid = vid > 0 ? vid : 0;

          final rows = await txn.query(
            'stocks',
            columns: ['stock'],
            where: 'business_id = ? AND location_id = ? AND product_id = ? AND variation_id = ?',
            whereArgs: [businessId, locId, pid, cleanVid],
            limit: 1,
          );
          final curStock = rows.isNotEmpty
              ? ((rows.first['stock'] as num?)?.toInt() ?? 0)
              : 0;
          final nextStock = (curStock - entry.value) < 0 ? 0 : (curStock - entry.value);
          await txn.insert(
            'stocks',
            {
              'business_id': businessId,
              'location_id': locId,
              'product_id': pid,
              'variation_id': cleanVid,
              'stock': nextStock,
              'updated_at': nowIso,
            },
            conflictAlgorithm: ConflictAlgorithm.replace,
          );
        }
      });
    } catch (error) {
      debugPrint('Product cache adjustStocksDeltaOnly failed: $error');
    }
  }

  @override
  Future<void> updateStockDirect(
    String businessId,
    int productId,
    int? stock,
    String stockStatus, {
    int? locationId,
    bool? trackStock,
    int? variationId,
  }) async {
    final locId = _effectiveLocationId(locationId);
    await _fallback.updateStockDirect(
      businessId,
      productId,
      stock,
      stockStatus,
      locationId: locId,
      trackStock: trackStock,
      variationId: variationId,
    );

    await open();
    final db = _db;
    if (db == null) return;

    try {
      if (variationId != null && variationId > 0) {
        await db.transaction((txn) async {
          final vRows = await txn.query(
            'product_variations',
            columns: const ['payload'],
            where: 'business_id = ? AND location_id = ? AND id = ?',
            whereArgs: [businessId, locId, variationId],
            limit: 1,
          );
          String? nextVarPayload;
          if (vRows.isNotEmpty && vRows.first['payload'] is String) {
            try {
              final vMap = Map<String, dynamic>.from(
                jsonDecode(vRows.first['payload'] as String) as Map,
              );
              vMap['stock'] = stock ?? 0;
              vMap['stock_status'] = stockStatus;
              if (trackStock != null) vMap['track_stock'] = trackStock ? 1 : 0;
              nextVarPayload = jsonEncode(vMap);
            } catch (_) {}
          }
          await txn.update(
            'product_variations',
            {
              'stock': stock ?? 0,
              'stock_status': stockStatus,
              if (trackStock != null) 'track_stock': trackStock ? 1 : 0,
              if (nextVarPayload != null) 'payload': nextVarPayload,
            },
            where: 'business_id = ? AND location_id = ? AND id = ?',
            whereArgs: [businessId, locId, variationId],
          );

          final pRows = await txn.query(
            'products',
            columns: const ['payload'],
            where: 'business_id = ? AND location_id = ? AND id = ?',
            whereArgs: [businessId, locId, productId],
            limit: 1,
          );
          if (pRows.isNotEmpty && pRows.first['payload'] is String) {
            try {
              final pMap = Map<String, dynamic>.from(
                jsonDecode(pRows.first['payload'] as String) as Map,
              );
              if (pMap['variations'] is List) {
                final vars = List<dynamic>.from(pMap['variations'] as List);
                for (var i = 0; i < vars.length; i++) {
                  if (vars[i] is Map &&
                      int.tryParse(vars[i]['id']?.toString() ?? '') == variationId) {
                    final vm = Map<String, dynamic>.from(vars[i] as Map);
                    vm['stock'] = stock ?? 0;
                    vm['stock_status'] = stockStatus;
                    if (trackStock != null) vm['track_stock'] = trackStock ? 1 : 0;
                    vars[i] = vm;
                  }
                }
                pMap['variations'] = vars;
                await txn.update(
                  'products',
                  {
                    'payload': jsonEncode(pMap),
                    'updated_at': DateTime.now().toUtc().toIso8601String(),
                  },
                  where: 'business_id = ? AND location_id = ? AND id = ?',
                  whereArgs: [businessId, locId, productId],
                );
              }
            } catch (_) {}
          }
        });
        return;
      }

      final rows = await db.query(
        'products',
        columns: const ['payload'],
        where: 'business_id = ? AND location_id = ? AND id = ?',
        whereArgs: [businessId, locId, productId],
        limit: 1,
      );

      String? updatedPayload;
      if (rows.isNotEmpty && rows.first['payload'] is String) {
        try {
          final map = jsonDecode(rows.first['payload'] as String) as Map<String, dynamic>;
          map['stock'] = stock;
          map['stock_status'] = stockStatus;
          if (trackStock != null) {
            map['track_stock'] = trackStock;
          }
          updatedPayload = jsonEncode(map);
        } catch (_) {}
      }

      final values = <String, Object?>{
        'stock': stock ?? 0,
        'stock_status': stockStatus,
        if (trackStock != null) 'track_stock': trackStock ? 1 : 0,
        'updated_at': DateTime.now().toUtc().toIso8601String(),
      };
      if (updatedPayload != null) {
        values['payload'] = updatedPayload;
      }

      await db.update(
        'products',
        values,
        where: 'business_id = ? AND location_id = ? AND id = ?',
        whereArgs: [businessId, locId, productId],
      );
    } catch (error) {
      debugPrint('Product cache updateStockDirect failed: $error');
    }
  }

  @override
  Future<void> upsertCategories(
    String businessId,
    List<CategoryModel> categories, {
    int? locationId,
  }) async {
    final locId = _effectiveLocationId(locationId);
    await open();
    final db = _db;
    if (db == null) {
      return _fallback.upsertCategories(businessId, categories, locationId: locId);
    }
    if (categories.isEmpty) return;

    try {
      await db.transaction((txn) async {
        final maxRow = await txn.rawQuery(
          'SELECT MAX(position) AS max_position FROM categories WHERE business_id = ? AND location_id = ?',
          [businessId, locId],
        );
        var next =
            (int.tryParse('${maxRow.first['max_position']}') ?? -1) + 1;

        final batch = txn.batch();
        for (final category in categories) {
          final existing = await txn.query(
            'categories',
            columns: const ['position'],
            where: 'business_id = ? AND location_id = ? AND id = ?',
            whereArgs: [businessId, locId, category.id],
            limit: 1,
          );
          final position = existing.isEmpty
              ? next++
              : int.tryParse('${existing.first['position']}') ?? 0;

          batch.insert(
            'categories',
            _categoryRow(businessId, locId, category, position),
            conflictAlgorithm: ConflictAlgorithm.replace,
          );
        }
        await batch.commit(noResult: true);
      });
    } catch (error) {
      debugPrint('Product cache category upsert failed: $error');
    }
  }

  @override
  Future<void> removeCategories(
    String businessId,
    List<int> ids, {
    int? locationId,
  }) async {
    final locId = _effectiveLocationId(locationId);
    await open();
    final db = _db;
    if (db == null) {
      return _fallback.removeCategories(businessId, ids, locationId: locId);
    }
    if (ids.isEmpty) return;

    try {
      final placeholders = List.filled(ids.length, '?').join(',');
      await db.delete(
        'categories',
        where: 'business_id = ? AND location_id = ? AND id IN ($placeholders)',
        whereArgs: [businessId, locId, ...ids],
      );
    } catch (error) {
      debugPrint('Product cache category delete failed: $error');
    }
  }

  @override
  Future<void> clear() async {
    await _fallback.clear();

    await open();
    final db = _db;
    if (db == null) return;

    try {
      await db.transaction((txn) async {
        await txn.delete('stocks');
        await txn.delete('product_variations');
        await txn.delete('product_variation_attributes');
        await txn.delete('modifier_set_products');
        await txn.delete('modifier_set_modifiers');
        await txn.delete('modifier_sets');
        await txn.delete('modifiers');
        await txn.delete('products');
        await txn.delete('categories');
        await txn.delete('sync_meta');
      });
    } catch (error) {
      debugPrint('Product cache clear failed: $error');
    }
  }

  static Future<void> _writeSyncedAt(
    DatabaseExecutor txn,
    String businessId,
    int locationId,
    DateTime syncedAt,
  ) async {
    await txn.insert(
      'sync_meta',
      {
        'key': _syncedAtKey(businessId, locationId),
        'value': syncedAt.toUtc().toIso8601String(),
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  static Map<String, Object?> _productRow(
    String businessId,
    int locationId,
    ProductModel product,
  ) {
    return {
      'id': product.id,
      'business_id': businessId,
      'location_id': locationId,
      'name': product.name,
      'subtitle': product.subtitle,
      'category_id': product.categoryId,
      'category_name': product.categoryName,
      'sku': product.sku,
      'barcode': product.barcode,
      'brand': product.brand,
      'price': product.price,
      'stock': product.stock ?? 0,
      'track_stock': product.trackStock ? 1 : 0,
      'label_printer_enabled': product.labelPrinterEnabled ? 1 : 0,
      'status': product.status,
      'stock_status': product.stockStatus,
      'image_url': product.imageUrl,
      'local_image_path': product.localImagePath,
      'product_type': product.productType,
      'updated_at': product.updatedAt,
      'serving_start_date': product.servingStartDate,
      'serving_end_date': product.servingEndDate,
      'serving_start_time': product.servingStartTime,
      'serving_end_time': product.servingEndTime,
      'serving_days': product.servingDays,
      'serving_sequence': product.servingSequence,
      'product_tax_enabled': product.productTaxEnabled ? 1 : 0,
      'product_tax_type': product.productTaxType,
      'product_tax_id': product.productTaxId,
      'product_tax_group_id': product.productTaxGroupId,
      'product_tax_name': product.productTaxName,
      'product_tax_percentage': product.productTaxPercentage,
      'has_variations': product.hasVariations ? 1 : 0,
      'search_text': productSearchText(product),
      'payload': jsonEncode(product.toJson()),
    };
  }

  static Map<String, Object?> _categoryRow(
    String businessId,
    int locationId,
    CategoryModel category,
    int index,
  ) {
    return {
      'id': category.id,
      'business_id': businessId,
      'location_id': locationId,
      'name': category.name,
      'description': category.description,
      'status': category.status,
      'position': index,
      'payload': jsonEncode(category.toJson()),
    };
  }

  /// Adjusts cached local stock delta (positive [deductQty] subtracts from stock)
  /// for products and product variations sold/modified in Offline Mode.
  @override
  Future<void> adjustLocalStockDelta({
    required String businessId,
    required Map<int, int> qtyDeltaByProductId,
    Map<int, int> qtyDeltaByVariationId = const {},
    int? locationId,
  }) async {
    if (qtyDeltaByProductId.isEmpty && qtyDeltaByVariationId.isEmpty) return;
    final locId = _effectiveLocationId(locationId);
    await _fallback.adjustLocalStockDelta(
      businessId: businessId,
      locationId: locId,
      qtyDeltaByProductId: qtyDeltaByProductId,
      qtyDeltaByVariationId: qtyDeltaByVariationId,
    );
    await open();
    final db = _db;
    if (db == null) return;

    try {
      await db.transaction((txn) async {
        for (final entry in qtyDeltaByProductId.entries) {
          final prodId = entry.key;
          final delta = entry.value;
          if (prodId <= 0 || delta == 0) continue;

          final rows = await txn.query(
            'products',
            columns: ['stock', 'track_stock', 'stock_status', 'payload'],
            where: 'business_id = ? AND location_id = ? AND id = ?',
            whereArgs: [businessId, locId, prodId],
            limit: 1,
          );
          if (rows.isEmpty) continue;
          final row = rows.first;
          final trackStock = (row['track_stock'] as num?)?.toInt() == 1;
          if (!trackStock) continue;

          final curStock = (row['stock'] as num?)?.toInt() ?? 0;
          final nextStock = (curStock - delta) < 0 ? 0 : (curStock - delta);
          final prevStatus = row['stock_status']?.toString() ?? 'InStock';
          final nextStatus = nextStock == 0
              ? 'OutOfStock'
              : (prevStatus == 'OutOfStock' ? 'InStock' : prevStatus);

          String? nextPayload = row['payload'] as String?;
          if (nextPayload != null && nextPayload.isNotEmpty) {
            try {
              final map = Map<String, dynamic>.from(jsonDecode(nextPayload) as Map);
              map['stock'] = nextStock;
              map['stock_status'] = nextStatus;
              nextPayload = jsonEncode(map);
            } catch (_) {}
          }

          await txn.update(
            'products',
            {
              'stock': nextStock,
              'stock_status': nextStatus,
              if (nextPayload != null) 'payload': nextPayload,
            },
            where: 'business_id = ? AND location_id = ? AND id = ?',
            whereArgs: [businessId, locId, prodId],
          );
        }

        // Also deduct variation stock in `product_variations` & parent `products.payload`
        final varUpdatesByProduct = <int, Map<int, Map<String, dynamic>>>{};
        for (final vEntry in qtyDeltaByVariationId.entries) {
          final varId = vEntry.key;
          final delta = vEntry.value;
          if (varId <= 0 || delta == 0) continue;

          final vRows = await txn.query(
            'product_variations',
            columns: ['product_id', 'stock', 'track_stock', 'stock_status', 'payload'],
            where: 'business_id = ? AND location_id = ? AND id = ?',
            whereArgs: [businessId, locId, varId],
            limit: 1,
          );
          if (vRows.isEmpty) continue;
          final vRow = vRows.first;
          final prodId = (vRow['product_id'] as num?)?.toInt() ?? 0;
          final trackStock = (vRow['track_stock'] as num?)?.toInt() == 1;
          if (!trackStock) continue;

          final curStock = (vRow['stock'] as num?)?.toInt() ?? 0;
          final nextStock = (curStock - delta) < 0 ? 0 : (curStock - delta);
          final prevStatus = vRow['stock_status']?.toString() ?? 'InStock';
          final nextStatus = nextStock == 0
              ? 'OutOfStock'
              : (prevStatus == 'OutOfStock' ? 'InStock' : prevStatus);

          String? nextVarPayload = vRow['payload'] as String?;
          if (nextVarPayload != null && nextVarPayload.isNotEmpty) {
            try {
              final vm = Map<String, dynamic>.from(jsonDecode(nextVarPayload) as Map);
              vm['stock'] = nextStock;
              vm['stock_status'] = nextStatus;
              nextVarPayload = jsonEncode(vm);
            } catch (_) {}
          }

          await txn.update(
            'product_variations',
            {
              'stock': nextStock,
              'stock_status': nextStatus,
              if (nextVarPayload != null) 'payload': nextVarPayload,
            },
            where: 'business_id = ? AND location_id = ? AND id = ?',
            whereArgs: [businessId, locId, varId],
          );

          if (prodId > 0) {
            varUpdatesByProduct.putIfAbsent(prodId, () => {})[varId] = {
              'stock': nextStock,
              'stock_status': nextStatus,
            };
          }
        }

        for (final pEntry in varUpdatesByProduct.entries) {
          final pRows = await txn.query(
            'products',
            columns: ['payload'],
            where: 'business_id = ? AND location_id = ? AND id = ?',
            whereArgs: [businessId, locId, pEntry.key],
            limit: 1,
          );
          if (pRows.isEmpty || pRows.first['payload'] is! String) continue;
          try {
            final pMap = Map<String, dynamic>.from(
              jsonDecode(pRows.first['payload'] as String) as Map,
            );
            if (pMap['variations'] is List) {
              final vars = List<dynamic>.from(pMap['variations'] as List);
              for (var i = 0; i < vars.length; i++) {
                if (vars[i] is Map) {
                  final vid = int.tryParse(vars[i]['id']?.toString() ?? '');
                  final patch = vid != null ? pEntry.value[vid] : null;
                  if (patch != null) {
                    final vm = Map<String, dynamic>.from(vars[i] as Map);
                    vm['stock'] = patch['stock'];
                    vm['stock_status'] = patch['stock_status'];
                    vars[i] = vm;
                  }
                }
              }
              pMap['variations'] = vars;
              await txn.update(
                'products',
                {'payload': jsonEncode(pMap)},
                where: 'business_id = ? AND location_id = ? AND id = ?',
                whereArgs: [businessId, locId, pEntry.key],
              );
            }
          } catch (_) {}
        }
      });
    } catch (error) {
      debugPrint('Product cache local stock adjustment failed: $error');
    }
  }
}
