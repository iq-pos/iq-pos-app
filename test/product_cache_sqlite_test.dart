@TestOn('vm')
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart' as ffi;

import 'package:flutter_frontend/data/product_cache_sqlite.dart';
import 'package:flutter_frontend/models/category_model.dart';
import 'package:flutter_frontend/models/product_model.dart';
import 'package:flutter_frontend/models/product_modifier_model.dart';

// ══════════════════════════════════════════════════════
//  The catalogue on disk: that it survives a restart, that a product comes
//  back exactly as it went in, and that a shop-sized catalogue is a workable
//  amount of work rather than a stall at the start of every shift.
// ══════════════════════════════════════════════════════

ProductModel _product(int id, String name, {String category = 'Starters'}) {
  return ProductModel(
    id: id,
    name: name,
    sku: 'SKU-$id',
    price: 12.5 + id,
    categoryId: 1,
    categoryName: category,
    updatedAt: '2026-08-01T10:00:00Z',
  );
}

/// The signed-in business every row in these tests belongs to.
const _shop = '100';

/// A different restaurant sharing the same device.
const _otherShop = '277';

void main() {
  late Directory directory;

  setUp(() {
    directory = Directory.systemTemp.createTempSync('pos_catalog_test');
    SqliteProductCache.directoryOverride = directory.path;
  });

  tearDown(() {
    SqliteProductCache.directoryOverride = null;
    try {
      directory.deleteSync(recursive: true);
    } catch (_) {
      // Windows can hold the file open a moment longer than the test lives.
    }
  });

  test('an unwritten cache reads back empty', () async {
    final cache = SqliteProductCache();
    await cache.open();

    expect(cache.isPersistent, isTrue);
    final read = await cache.read(_shop);
    expect(read.isEmpty, isTrue);
    expect(read.syncedAt, isNull);
  });

  test('a catalogue written by one run is read by the next', () async {
    final syncedAt = DateTime.utc(2026, 8, 1, 9, 30);

    final first = SqliteProductCache();
    await first.replaceCatalog(
      businessId: _shop,
      products: [_product(1, 'Paneer Tikka'), _product(2, 'Butter Chicken')],
      categories: [
        CategoryModel(id: 1, name: 'Starters'),
        CategoryModel(id: 2, name: 'Mains'),
      ],
      syncedAt: syncedAt,
    );

    // A separate instance against the same file — the restart case.
    final second = SqliteProductCache();
    final read = await second.read(_shop);

    expect(read.products.map((p) => p.name), ['Paneer Tikka', 'Butter Chicken']);
    expect(read.categories.map((c) => c.name), ['Starters', 'Mains']);
    expect(read.syncedAt, syncedAt);
  });

  test('a product survives the round trip whole, modifiers and all', () async {
    final original = ProductModel(
      id: 7,
      name: 'Build-Your-Own Pizza',
      subtitle: 'Twelve inch',
      categoryId: 3,
      categoryName: 'Pizza',
      sku: 'PZ-7',
      brand: 'House',
      price: 18.0,
      status: 'Active',
      stockStatus: 'OutOfStock',
      imageUrl: 'https://example.test/pizza.png',
      productType: 'modifier',
      modifiers: [
        ProductModifierModel(id: 1, productId: 7, name: 'Extra cheese', price: 2.5),
        ProductModifierModel(id: 2, productId: 7, name: 'Olives', price: 1.0),
      ],
      updatedAt: '2026-08-02T12:00:00Z',
    );

    final cache = SqliteProductCache();
    await cache.replaceCatalog(
      businessId: _shop,
      products: [original],
      categories: const [],
      syncedAt: DateTime.utc(2026, 8, 2),
    );

    final restored = (await cache.read(_shop)).products.single;

    expect(restored.id, original.id);
    expect(restored.name, original.name);
    expect(restored.subtitle, original.subtitle);
    expect(restored.sku, original.sku);
    expect(restored.brand, original.brand);
    expect(restored.price, original.price);
    expect(restored.imageUrl, original.imageUrl);
    expect(restored.productType, 'modifier');
    // Availability has to come back, or a dish that sold out yesterday would be
    // back on the menu after a restart.
    expect(restored.isOutOfStock, isTrue);
    expect(restored.modifiers.map((m) => m.name), ['Extra cheese', 'Olives']);
    expect(restored.modifiers.map((m) => m.price), [2.5, 1.0]);
  });

  test('a replace really replaces — deleted products do not linger', () async {
    final cache = SqliteProductCache();
    await cache.replaceCatalog(
      businessId: _shop,
      products: [_product(1, 'Kept'), _product(2, 'Deleted')],
      categories: const [],
      syncedAt: DateTime.utc(2026, 8, 1),
    );

    await cache.replaceCatalog(
      businessId: _shop,
      products: [_product(1, 'Kept')],
      categories: const [],
      syncedAt: DateTime.utc(2026, 8, 2),
    );

    expect((await cache.read(_shop)).products.map((p) => p.name), ['Kept']);
  });

  test('an upsert changes only the products it names', () async {
    final cache = SqliteProductCache();
    await cache.replaceCatalog(
      businessId: _shop,
      products: [_product(1, 'Paneer Tikka'), _product(2, 'Butter Chicken')],
      categories: [CategoryModel(id: 1, name: 'Starters')],
      syncedAt: DateTime.utc(2026, 8, 1),
    );

    await cache.upsertProducts(_shop, 
      [_product(2, 'Butter Chicken (new recipe)'), _product(3, 'Naan')],
      syncedAt: DateTime.utc(2026, 8, 3),
    );

    final read = await cache.read(_shop);
    expect(read.products.map((p) => p.name), [
      'Paneer Tikka',
      'Butter Chicken (new recipe)',
      'Naan',
    ]);
    // The categories a delta never mentioned are still there.
    expect(read.categories, hasLength(1));
    expect(read.syncedAt, DateTime.utc(2026, 8, 3));
  });

  test('removing products drops exactly those rows', () async {
    final cache = SqliteProductCache();
    await cache.replaceCatalog(
      businessId: _shop,
      products: [_product(1, 'A'), _product(2, 'B'), _product(3, 'C')],
      categories: const [],
      syncedAt: DateTime.utc(2026, 8, 1),
    );

    await cache.removeProducts(_shop, [1, 3]);

    expect((await cache.read(_shop)).products.map((p) => p.name), ['B']);
  });

  test('clear empties everything, including when it was last synced', () async {
    final cache = SqliteProductCache();
    await cache.replaceCatalog(
      businessId: _shop,
      products: [_product(1, 'A')],
      categories: [CategoryModel(id: 1, name: 'Starters')],
      syncedAt: DateTime.utc(2026, 8, 1),
    );

    await cache.clear();

    final read = await cache.read(_shop);
    expect(read.products, isEmpty);
    expect(read.categories, isEmpty);
    expect(read.syncedAt, isNull);
  });

  test('a 5,000 product catalogue writes and reads back in full', () async {
    final products = [
      for (var i = 1; i <= 5000; i++)
        _product(i, 'Product $i', category: 'Category ${i % 20}'),
    ];

    final cache = SqliteProductCache();
    final started = DateTime.now();
    await cache.replaceCatalog(
      businessId: _shop,
      products: products,
      categories: [
        for (var i = 0; i < 20; i++) CategoryModel(id: i + 1, name: 'Category $i'),
      ],
      syncedAt: DateTime.utc(2026, 8, 1),
    );
    final read = await cache.read(_shop);
    final elapsed = DateTime.now().difference(started);

    expect(read.products, hasLength(5000));
    expect(read.products.last.name, 'Product 5000');
    // Not a benchmark, a ceiling: this is the work between launching the POS
    // and having a menu, and it has to be over long before a cashier notices.
    expect(elapsed.inSeconds, lessThan(10));
  });

  test('a cache that cannot be opened degrades instead of throwing', () async {
    // A path no database can be created at: a *file* standing where the
    // directory should be. (A merely missing directory is not enough — the
    // backend creates those.)
    final blocker = File('${directory.path}/blocked')..writeAsStringSync('x');
    SqliteProductCache.directoryOverride = blocker.path;

    final cache = SqliteProductCache();
    await cache.open();

    expect(cache.isPersistent, isFalse);

    // And it still behaves like a cache for this session, so the POS keeps its
    // shared catalogue and only loses persistence.
    await cache.replaceCatalog(
      businessId: _shop,
      products: [_product(1, 'A')],
      categories: const [],
      syncedAt: DateTime.utc(2026, 8, 1),
    );
    expect((await cache.read(_shop)).products, hasLength(1));
  });

  // ── Business scoping ──────────────────────────────────────
  //
  // One till, two restaurants. A menu is the last thing that may cross between
  // them, and the same restaurant coming back must not pay for a re-download.

  group('business scoping', () {
    Future<void> seed(SqliteProductCache cache, String business, String dish) {
      return cache.replaceCatalog(
        businessId: business,
        products: [_product(1, dish)],
        categories: [CategoryModel(id: 1, name: '$dish category')],
        syncedAt: DateTime.utc(2026, 8, 1),
      );
    }

    test('a read only ever sees its own business', () async {
      final cache = SqliteProductCache();
      await seed(cache, _shop, 'Ours');
      await seed(cache, _otherShop, 'Theirs');

      expect((await cache.read(_shop)).products.single.name, 'Ours');
      expect((await cache.read(_otherShop)).products.single.name, 'Theirs');
    });

    test('replacing one business leaves the other untouched', () async {
      final cache = SqliteProductCache();
      await seed(cache, _shop, 'Ours');
      await seed(cache, _otherShop, 'Theirs');

      await seed(cache, _shop, 'Ours, refreshed');

      expect((await cache.read(_shop)).products.single.name, 'Ours, refreshed');
      expect((await cache.read(_otherShop)).products.single.name, 'Theirs');
    });

    test('retainOnly drops every other business', () async {
      final cache = SqliteProductCache();
      await seed(cache, _shop, 'Ours');
      await seed(cache, _otherShop, 'Theirs');

      await cache.retainOnly(_otherShop);

      // Signing in as the second restaurant does not merely hide the first
      // one's menu — the till no longer holds it.
      expect((await cache.read(_shop)).isEmpty, isTrue);
      expect((await cache.read(_otherShop)).products.single.name, 'Theirs');
    });

    test('retaining the business already stored keeps its catalogue', () async {
      final cache = SqliteProductCache();
      await seed(cache, _shop, 'Ours');

      // The same restaurant signing back in: the point of the whole scheme is
      // that this costs nothing and the menu is simply still here.
      await cache.retainOnly(_shop);

      final read = await cache.read(_shop);
      expect(read.products.single.name, 'Ours');
      expect(read.categories, hasLength(1));
      expect(read.syncedAt, DateTime.utc(2026, 8, 1));
    });

    test('sync times are kept per business', () async {
      final cache = SqliteProductCache();
      await cache.replaceCatalog(
        businessId: _shop,
        products: [_product(1, 'Ours')],
        categories: const [],
        syncedAt: DateTime.utc(2026, 8, 1),
      );
      await cache.replaceCatalog(
        businessId: _otherShop,
        products: [_product(1, 'Theirs')],
        categories: const [],
        syncedAt: DateTime.utc(2026, 8, 9),
      );

      expect((await cache.read(_shop)).syncedAt, DateTime.utc(2026, 8, 1));
      expect((await cache.read(_otherShop)).syncedAt, DateTime.utc(2026, 8, 9));
    });

    test('the same product id in two businesses is two rows', () async {
      final cache = SqliteProductCache();
      await seed(cache, _shop, 'Ours');
      await seed(cache, _otherShop, 'Theirs');

      // Both seeded product id 1. Ids are only unique within a business, so the
      // primary key has to be the pair — one row overwriting the other would be
      // one restaurant's menu quietly replacing the other's.
      await cache.removeProducts(_shop, [1]);

      expect((await cache.read(_shop)).products, isEmpty);
      expect((await cache.read(_otherShop)).products.single.name, 'Theirs');
    });
  });

  // ── Category writes ───────────────────────────────────────

  group('categories', () {
    test('an upsert adds a new category and edits an existing one', () async {
      final cache = SqliteProductCache();
      await cache.replaceCatalog(
        businessId: _shop,
        products: const [],
        categories: [
          CategoryModel(id: 1, name: 'Starters'),
          CategoryModel(id: 2, name: 'Mains'),
        ],
        syncedAt: DateTime.utc(2026, 8, 1),
      );

      await cache.upsertCategories(_shop, [
        CategoryModel(id: 2, name: 'Main Courses'),
        CategoryModel(id: 3, name: 'Desserts'),
      ]);

      // Renamed in place, new one appended — the tab strip must not reshuffle
      // under a cashier because one category was added.
      expect((await cache.read(_shop)).categories.map((c) => c.name), [
        'Starters',
        'Main Courses',
        'Desserts',
      ]);
    });

    test('removing a category leaves the products alone', () async {
      final cache = SqliteProductCache();
      await cache.replaceCatalog(
        businessId: _shop,
        products: [_product(1, 'Paneer Tikka')],
        categories: [CategoryModel(id: 1, name: 'Starters')],
        syncedAt: DateTime.utc(2026, 8, 1),
      );

      await cache.removeCategories(_shop, [1]);

      // The dish still exists and is still sellable; re-filing it is the
      // catalogue's job, not the cache's.
      final read = await cache.read(_shop);
      expect(read.categories, isEmpty);
      expect(read.products, hasLength(1));
    });
  });

  group('searchProducts', () {
    test('searches by name, SKU, and barcode with exact matches sorted first', () async {
      final cache = SqliteProductCache();
      await cache.replaceCatalog(
        businessId: _shop,
        products: [
          ProductModel(
            id: 1,
            name: 'Chicken Burger',
            sku: 'CHK-BUR-001',
            barcode: '890123456001',
            price: 5.5,
            categoryId: 1,
            categoryName: 'Burgers',
          ),
          ProductModel(
            id: 2,
            name: 'Cheese Burger',
            sku: 'CHS-BUR-002',
            barcode: '890123456002',
            price: 6.0,
            categoryId: 1,
            categoryName: 'Burgers',
          ),
          ProductModel(
            id: 3,
            name: 'Special Item',
            sku: 'BUR-SPECIAL',
            barcode: 'CHK-BUR-001', // Barcode matches sku of item 1
            price: 8.0,
            categoryId: 1,
            categoryName: 'Burgers',
          ),
        ],
        categories: [CategoryModel(id: 1, name: 'Burgers')],
        syncedAt: DateTime.utc(2026, 8, 1),
      );

      // Search by partial name
      final nameResults = await cache.searchProducts(_shop, 'Burger');
      expect(nameResults, hasLength(2));
      expect(nameResults.map((p) => p.id), containsAll([1, 2]));

      // Search by exact SKU
      final skuResults = await cache.searchProducts(_shop, 'CHK-BUR-001');
      expect(skuResults.first.id, 1); // Item 1 matches SKU exactly, so it is sorted first

      // Search scoped by businessId
      final otherShopResults = await cache.searchProducts(_otherShop, 'Burger');
      expect(otherShopResults, isEmpty);
    });
  });

  group('label_printer_enabled v8 schema & migration', () {
    test('defaults label_printer_enabled to 0 and persists 1/0 across read, scan, and search', () async {
      final cache = SqliteProductCache();
      await cache.replaceCatalog(
        businessId: _shop,
        products: [
          ProductModel(
            id: 10,
            name: 'Default Label Off',
            sku: 'LBL-OFF',
            price: 50,
          ),
          ProductModel(
            id: 11,
            name: 'Label Sticker Drink',
            sku: 'LBL-ON',
            price: 80,
            labelPrinterEnabled: true,
          ),
        ],
        categories: const [],
        syncedAt: DateTime.utc(2026, 12, 5),
      );

      final rawPath = p.join(directory.path, 'pos_product_catalog.db');
      ffi.sqfliteFfiInit();
      final rawDb = await ffi.databaseFactoryFfi.openDatabase(rawPath);
      final rows = await rawDb.rawQuery(
        'SELECT id, label_printer_enabled FROM products WHERE business_id = ? ORDER BY id ASC',
        [_shop],
      );
      expect(rows.map((r) => (r['id'], r['label_printer_enabled'])).toList(), [
        (10, 0),
        (11, 1),
      ]);
      await rawDb.close();

      final fresh = SqliteProductCache();
      final read = await fresh.read(_shop);
      expect(read.products.firstWhere((p) => p.id == 10).labelPrinterEnabled, isFalse);
      expect(read.products.firstWhere((p) => p.id == 11).labelPrinterEnabled, isTrue);

      final scanned = await fresh.findByScanCode(_shop, 'LBL-ON');
      expect(scanned?.labelPrinterEnabled, isTrue);

      final searched = await fresh.searchProducts(_shop, 'Label Sticker');
      expect(searched.single.labelPrinterEnabled, isTrue);
    });

    test('migrates existing v7 SQLite DB to v8 without dropping cached products', () async {
      ffi.sqfliteFfiInit();
      final dbPath = p.join(directory.path, 'pos_product_catalog.db');
      final legacyDb = await ffi.databaseFactoryFfi.openDatabase(
        dbPath,
        options: ffi.OpenDatabaseOptions(
          version: 7,
          onCreate: (db, version) async {
            await db.execute('''
              CREATE TABLE products (
                id INTEGER NOT NULL,
                business_id TEXT NOT NULL,
                name TEXT NOT NULL,
                subtitle TEXT,
                category_id INTEGER,
                category_name TEXT,
                sku TEXT,
                barcode TEXT,
                brand TEXT,
                price REAL NOT NULL DEFAULT 0,
                stock INTEGER NOT NULL DEFAULT 0,
                track_stock INTEGER NOT NULL DEFAULT 0,
                status TEXT NOT NULL DEFAULT 'Active',
                stock_status TEXT NOT NULL DEFAULT 'InStock',
                image_url TEXT,
                local_image_path TEXT,
                product_type TEXT NOT NULL DEFAULT 'normal',
                updated_at TEXT,
                serving_start_date TEXT,
                serving_end_date TEXT,
                serving_start_time TEXT,
                serving_end_time TEXT,
                serving_days TEXT,
                serving_sequence INTEGER,
                search_text TEXT NOT NULL DEFAULT '',
                payload TEXT NOT NULL,
                PRIMARY KEY (business_id, id)
              )
            ''');
            await db.execute('''
              CREATE TABLE categories (
                id INTEGER NOT NULL,
                business_id TEXT NOT NULL,
                name TEXT NOT NULL,
                description TEXT,
                status TEXT NOT NULL DEFAULT 'Active',
                position INTEGER NOT NULL DEFAULT 0,
                payload TEXT NOT NULL,
                PRIMARY KEY (business_id, id)
              )
            ''');
            await db.execute('CREATE TABLE sync_meta (key TEXT PRIMARY KEY, value TEXT)');
            await db.execute('CREATE TABLE modifiers (id INTEGER NOT NULL, business_id TEXT NOT NULL, name TEXT NOT NULL, price REAL NOT NULL DEFAULT 0, status TEXT NOT NULL DEFAULT \'Active\', updated_at TEXT, payload TEXT NOT NULL, PRIMARY KEY (business_id, id))');
            await db.execute('CREATE TABLE modifier_sets (id INTEGER NOT NULL, business_id TEXT NOT NULL, name TEXT NOT NULL, min_selection INTEGER NOT NULL DEFAULT 0, max_selection INTEGER NOT NULL DEFAULT 1, status TEXT NOT NULL DEFAULT \'Active\', updated_at TEXT, payload TEXT NOT NULL, PRIMARY KEY (business_id, id))');
            await db.execute('CREATE TABLE modifier_set_products (business_id TEXT NOT NULL, modifier_set_id INTEGER NOT NULL, product_id INTEGER NOT NULL, display_order INTEGER NOT NULL DEFAULT 0, PRIMARY KEY (business_id, modifier_set_id, product_id))');
            await db.execute('CREATE TABLE modifier_set_modifiers (business_id TEXT NOT NULL, modifier_set_id INTEGER NOT NULL, modifier_id INTEGER NOT NULL, display_order INTEGER NOT NULL DEFAULT 0, PRIMARY KEY (business_id, modifier_set_id, modifier_id))');
            await db.insert('products', {
              'id': 42,
              'business_id': _shop,
              'name': 'Legacy Coffee',
              'price': 90.0,
              'payload': '{"id":42,"name":"Legacy Coffee","price":90.0}',
            });
          },
        ),
      );
      await legacyDb.close();

      final upgraded = SqliteProductCache();
      final catalog = await upgraded.read(_shop);
      expect(catalog.products, hasLength(1));
      expect(catalog.products.single.name, 'Legacy Coffee');
      expect(catalog.products.single.labelPrinterEnabled, isFalse);

      await upgraded.upsertProducts(_shop, [
        ProductModel(id: 42, name: 'Legacy Coffee', price: 90.0, labelPrinterEnabled: true),
      ]);
      final reread = await upgraded.read(_shop);
      expect(reread.products.single.labelPrinterEnabled, isTrue);
    });
  });
}
