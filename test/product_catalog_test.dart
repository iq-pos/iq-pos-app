import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:flutter_frontend/data/product_cache.dart';
import 'package:flutter_frontend/data/product_repository.dart';
import 'package:flutter_frontend/models/category_model.dart';
import 'package:flutter_frontend/models/product_model.dart';
import 'package:flutter_frontend/services/category_service.dart';
import 'package:flutter_frontend/services/product_service.dart';
import 'package:flutter_frontend/state/product_catalog.dart';

// ══════════════════════════════════════════════════════
//  The behaviour the local-first catalogue exists for:
//
//    • an initial load reads only local cache with ZERO automatic API calls
//    • Refresh downloads the full catalogue and stores what it got
//    • a restart reads the stored catalogue instead of downloading again
//    • Refresh forces a download even though the cache is full
//    • a failed Refresh leaves the previous catalogue on the till
//    • two Refreshes at once are one download
// ══════════════════════════════════════════════════════

/// Products the fake server holds. Reassigned per test to stand for an edit
/// made somewhere else since the till last synced.
late List<Map<String, dynamic>> _serverProducts;

/// Every product request the fake server saw, so a test can assert on the
/// absence of them as easily as on their presence.
late List<Uri> _productRequests;

/// Set to fail the next product request, for the refresh-failure cases.
late bool _productsFail;

/// Whichever business is "signed in". Changed mid-test to stand for a second
/// restaurant taking over the same till.
late String _businessId;

/// The two businesses these tests move between.
const _shop = '100';
const _otherShop = '277';

/// Category id and name travel together, exactly as the API sends them — a
/// product whose id and name disagreed would make the category tests pass or
/// fail for reasons that have nothing to do with the catalogue.
const _categoryIds = {'Starters': 1, 'Mains': 2, 'Desserts': 3};

Map<String, dynamic> _product(
  int id,
  String name, {
  String category = 'Starters',
  String status = 'Active',
  double price = 10,
  String? sku,
}) {
  return {
    'id': id,
    'name': name,
    'sku': sku,
    'price': price,
    'status': status,
    'stock_status': 'InStock',
    'category_id': _categoryIds[category],
    'category_name': category,
    'product_type': 'normal',
  };
}

http.Client _client() {
  return MockClient((request) async {
    final path = request.url.path;

    if (path.startsWith('/api/categories')) {
      return http.Response(
        jsonEncode({
          'success': true,
          'categories': [
            {'id': 1, 'name': 'Starters', 'status': 'Active'},
            {'id': 2, 'name': 'Mains', 'status': 'Active'},
          ],
        }),
        200,
      );
    }

    if (path == '/api/products/sync-ack') {
      return http.Response(jsonEncode({'success': true}), 200);
    }

    if (path == '/api/products/modifiers/sync') {
      return http.Response(
        jsonEncode({'success': true, 'modifiers': [], 'modifier_sets': []}),
        200,
      );
    }

    if (path.startsWith('/api/products')) {
      _productRequests.add(request.url);
      if (_productsFail) {
        return http.Response(
          jsonEncode({'success': false, 'message': 'Server unavailable.'}),
          500,
        );
      }
      return http.Response(
        jsonEncode({
          'success': true,
          'products': _serverProducts,
          'pagination': {
            'total': _serverProducts.length,
            'page': 1,
            'limit': 500,
            'totalPages': 1,
          },
        }),
        200,
      );
    }

    return http.Response('{"success":false}', 404);
  });
}

void main() {
  late InMemoryProductCache cache;

  setUp(() async {
    _serverProducts = [
      _product(1, 'Paneer Tikka', sku: 'PT-1'),
      _product(2, 'Butter Chicken', category: 'Mains', sku: 'BC-2'),
      _product(3, 'Discontinued Dish', status: 'Inactive'),
    ];
    _productRequests = [];
    _productsFail = false;
    _businessId = _shop;

    cache = InMemoryProductCache();
    ProductRepository.instance.cache = cache;
    ProductService.instance.client = _client();
    CategoryService.instance.client = _client();
    // Named directly rather than through a signed-in session: these tests are
    // about what the catalogue does with a business id, not how it finds one.
    ProductCatalog.instance.resolveBusinessId = () async => _businessId;

    await ProductCatalog.instance.resetForTests();
  });

  group('first load & manual refresh', () {
    test('an empty cache loads locally with ZERO API calls until Refresh is clicked',
        () async {
      await ProductCatalog.instance.ensureLoaded();

      expect(_productRequests, isEmpty);
      expect(ProductCatalog.instance.products, isEmpty);
      expect(ProductCatalog.instance.status, ProductCatalogStatus.ready);

      final ok = await ProductCatalog.instance.refresh(forceFull: true);
      expect(ok, isTrue);
      expect(_productRequests, hasLength(1));
      expect(ProductCatalog.instance.products, hasLength(3));

      final stored = await cache.read(_shop);
      expect(stored.products, hasLength(3));
      expect(stored.categories, hasLength(2));
      expect(stored.syncedAt, isNotNull);
    });

    test('the whole catalogue is paged down on Refresh, not just the first page',
        () async {
      await ProductCatalog.instance.refresh(forceFull: true);

      expect(_productRequests.single.queryParameters['limit'], '500');
      expect(_productRequests.single.queryParameters['page'], '1');
    });

    test('Inactive products are cached on Refresh but kept off the menu',
        () async {
      await ProductCatalog.instance.refresh(forceFull: true);

      expect(ProductCatalog.instance.products, hasLength(3));
      expect(ProductCatalog.instance.menuProducts, hasLength(2));
      expect(
        ProductCatalog.instance.menuProducts.map((p) => p.name),
        isNot(contains('Discontinued Dish')),
      );
    });
  });

  group('navigation', () {
    test('repeated screen loads make no request at all', () async {
      await ProductCatalog.instance.refresh(forceFull: true);
      expect(_productRequests, hasLength(1));

      // Quick Sale → Dine-In → Quick Sale: three more mounts, no more requests.
      await ProductCatalog.instance.ensureLoaded();
      await ProductCatalog.instance.ensureLoaded();
      await ProductCatalog.instance.ensureLoaded();

      expect(_productRequests, hasLength(1));
    });

    test('two screens mounting at once trigger zero requests', () async {
      await Future.wait([
        ProductCatalog.instance.ensureLoaded(),
        ProductCatalog.instance.ensureLoaded(),
      ]);

      expect(_productRequests, isEmpty);
    });
  });

  group('restart', () {
    test('a stored catalogue is read back without a request', () async {
      await cache.replaceCatalog(
        businessId: _shop,
        products: [
          ProductModel.fromJson(_product(9, 'Stored Dish')),
        ],
        categories: [CategoryModel(id: 1, name: 'Starters')],
        syncedAt: DateTime(2026, 8, 1),
      );

      // A fresh app run against the same cache.
      await ProductCatalog.instance.ensureLoaded();

      expect(_productRequests, isEmpty);
      expect(ProductCatalog.instance.products.single.name, 'Stored Dish');
      expect(ProductCatalog.instance.lastSyncedAt, DateTime(2026, 8, 1));
    });
  });

  group('refresh', () {
    test('forces a request even though the cache is full', () async {
      await ProductCatalog.instance.refresh(forceFull: true);
      expect(_productRequests, hasLength(1));

      _serverProducts = [
        ..._serverProducts,
        _product(4, 'New Special', category: 'Mains'),
      ];

      final ok = await ProductCatalog.instance.refresh();

      expect(ok, isTrue);
      expect(_productRequests, hasLength(2));
      expect(ProductCatalog.instance.products, hasLength(4));
      expect((await cache.read(_shop)).products, hasLength(4));
    });

    test('a removed product leaves the cache rather than lingering', () async {
      await ProductCatalog.instance.refresh(forceFull: true);

      _serverProducts = [_product(1, 'Paneer Tikka', sku: 'PT-1')];
      await ProductCatalog.instance.refresh();

      expect(ProductCatalog.instance.products, hasLength(1));
      expect((await cache.read(_shop)).products, hasLength(1));
    });

    test('a failure keeps the existing products and reports why', () async {
      await ProductCatalog.instance.refresh(forceFull: true);
      final before = ProductCatalog.instance.products;

      _productsFail = true;
      final ok = await ProductCatalog.instance.refresh();

      expect(ok, isFalse);
      expect(ProductCatalog.instance.products, same(before));
      expect(ProductCatalog.instance.lastError, isNotNull);
      // And the till is still usable, not stuck on a spinner.
      expect(ProductCatalog.instance.isInitialLoading, isFalse);
      expect(ProductCatalog.instance.isRefreshing, isFalse);
      // The stored copy is untouched too — a failed sync must not empty it.
      expect((await cache.read(_shop)).products, hasLength(3));
    });

    test('two presses at once are one download', () async {
      await ProductCatalog.instance.refresh(forceFull: true);
      expect(_productRequests, hasLength(1));

      final results = await Future.wait([
        ProductCatalog.instance.refresh(),
        ProductCatalog.instance.refresh(),
      ]);

      // One did the work; the other was refused rather than queued.
      expect(results, containsAll([true, false]));
      expect(_productRequests, hasLength(2));
    });
  });

  group('search and filtering', () {
    setUp(() async {
      await ProductCatalog.instance.refresh(forceFull: true);
    });

    test('filters by category without a request', () async {
      final mains = ProductCatalog.instance.filter(categoryName: 'Mains');

      expect(mains.map((p) => p.name), ['Butter Chicken']);
      expect(_productRequests, hasLength(1));
    });

    test('searches name and SKU locally', () {
      expect(
        ProductCatalog.instance.filter(query: 'paneer').map((p) => p.name),
        ['Paneer Tikka'],
      );
      expect(
        ProductCatalog.instance.filter(query: 'BC-2').map((p) => p.name),
        ['Butter Chicken'],
      );
      expect(ProductCatalog.instance.filter(query: 'nothing here'), isEmpty);
    });

    test('an Inactive product is never a search result', () {
      expect(ProductCatalog.instance.filter(query: 'Discontinued'), isEmpty);
    });

    test('category counts cover the menu, not the whole catalogue', () {
      final counts = ProductCatalog.instance.categoryCounts;

      expect(counts['All'], 2);
      expect(counts['Starters'], 1);
      expect(counts['Mains'], 1);
    });

    test('repeating a filter returns the same list rather than rebuilding it',
        () {
      final first = ProductCatalog.instance.filter(query: 'a');
      final second = ProductCatalog.instance.filter(query: 'a');

      expect(second, same(first));
    });
  });

  group('sign-out', () {
    test('drops the loaded catalogue but keeps the stored one', () async {
      await ProductCatalog.instance.refresh(forceFull: true);
      expect((await cache.read(_shop)).products, isNotEmpty);

      ProductCatalog.instance.endSession();

      expect(ProductCatalog.instance.products, isEmpty);
      expect(ProductCatalog.instance.status, ProductCatalogStatus.idle);
      // Still on disk: whether it may be used is decided at the next load, by
      // who signs in — not by wiping it on the way out.
      expect((await cache.read(_shop)).products, isNotEmpty);
    });

    test('the same business signing back in reads the cache, not the API',
        () async {
      await ProductCatalog.instance.refresh(forceFull: true);
      expect(_productRequests, hasLength(1));

      ProductCatalog.instance.endSession();
      await ProductCatalog.instance.ensureLoaded();

      // The whole point of keeping the cache: tomorrow's opening shift gets a
      // menu instantly instead of a download.
      expect(_productRequests, hasLength(1));
      expect(ProductCatalog.instance.products, hasLength(3));
    });

    test('a different business clears old business cache on load without auto-downloading, then Refresh fetches its menu',
        () async {
      await ProductCatalog.instance.refresh(forceFull: true);
      expect(ProductCatalog.instance.businessId, _shop);
      expect((await cache.read(_shop)).products, hasLength(3));

      ProductCatalog.instance.endSession();

      // A second restaurant signs in on the same till.
      _businessId = _otherShop;
      _serverProducts = [_product(9, 'Their Special')];

      await ProductCatalog.instance.ensureLoaded();

      expect(ProductCatalog.instance.businessId, _otherShop);
      expect(ProductCatalog.instance.products, isEmpty);
      // Still only the initial Refresh request from above; zero auto API calls on load.
      expect(_productRequests, hasLength(1));

      // First restaurant's menu was cleared cleanly for the different business.
      expect((await cache.read(_shop)).products, isEmpty);

      // Clicking Refresh downloads the new business's menu.
      await ProductCatalog.instance.refresh(forceFull: true);
      expect(
        ProductCatalog.instance.products.map((p) => p.name),
        ['Their Special'],
      );
      expect(_productRequests, hasLength(2));
      expect((await cache.read(_otherShop)).products, hasLength(1));
    });

    test('clear() wipes every business, for when that is what is wanted',
        () async {
      await ProductCatalog.instance.refresh(forceFull: true);

      await ProductCatalog.instance.clear();

      expect(ProductCatalog.instance.products, isEmpty);
      expect((await cache.read(_shop)).products, isEmpty);
    });
  });

  // ── Write-through ─────────────────────────────────────────
  //
  //   Inventory / Category screen → API → SQLite → shared state
  //
  // applied from the row the server returned, so the till ends up showing what
  // was actually stored rather than what was typed.

  group('product write-through', () {
    setUp(() async {
      await ProductCatalog.instance.refresh(forceFull: true);
    });

    test('an edit reaches the state and the cache without a request', () async {
      await ProductCatalog.instance.saveProduct(
        ProductModel.fromJson(_product(1, 'Paneer Tikka', price: 99, sku: 'PT-1')),
      );

      expect(ProductCatalog.instance.productById(1)!.price, 99);
      expect(
        (await cache.read(_shop)).products.firstWhere((p) => p.id == 1).price,
        99,
      );
      // No re-download to learn about one price change.
      expect(_productRequests, hasLength(1));
    });

    test('a new product joins the menu immediately', () async {
      await ProductCatalog.instance.saveProduct(
        ProductModel.fromJson(_product(4, 'New Special', category: 'Mains')),
      );

      expect(ProductCatalog.instance.menuProducts, hasLength(3));
      expect(ProductCatalog.instance.categoryCounts['Mains'], 2);
      expect((await cache.read(_shop)).products, hasLength(4));
    });

    test('a deleted product leaves the state and the cache', () async {
      await ProductCatalog.instance.removeProduct(1);

      expect(ProductCatalog.instance.productById(1), isNull);
      expect(ProductCatalog.instance.filter(query: 'paneer'), isEmpty);
      expect((await cache.read(_shop)).products.map((p) => p.id), [2, 3]);
    });

    test('a product turned Inactive drops off the menu but stays cached',
        () async {
      await ProductCatalog.instance.saveProduct(
        ProductModel.fromJson({
          ..._product(1, 'Paneer Tikka', sku: 'PT-1'),
          'status': 'Inactive',
        }),
      );

      expect(ProductCatalog.instance.menuProducts.map((p) => p.id), [2]);
      expect(ProductCatalog.instance.products, hasLength(3));
    });
  });

  group('category write-through', () {
    setUp(() async {
      await ProductCatalog.instance.refresh(forceFull: true);
    });

    test('a new category appears in the tabs', () async {
      await ProductCatalog.instance.saveCategory(
        CategoryModel(id: 3, name: 'Desserts'),
      );

      expect(
        ProductCatalog.instance.categories.map((c) => c.name),
        ['Starters', 'Mains', 'Desserts'],
      );
      expect(ProductCatalog.instance.categoryCounts['Desserts'], 0);
      expect((await cache.read(_shop)).categories, hasLength(3));
    });

    test('a rename re-files the products under it', () async {
      await ProductCatalog.instance.saveCategory(
        CategoryModel(id: 2, name: 'Main Courses'),
      );

      // The grids group by category *name*, so a product left carrying the old
      // one would vanish from every tab until the next full refresh.
      expect(ProductCatalog.instance.productById(2)!.categoryName, 'Main Courses');
      expect(ProductCatalog.instance.categoryCounts['Main Courses'], 1);
      expect(
        ProductCatalog.instance.filter(categoryName: 'Main Courses').single.id,
        2,
      );

      final stored = await cache.read(_shop);
      expect(stored.categories.map((c) => c.name), contains('Main Courses'));
      expect(
        stored.products.firstWhere((p) => p.id == 2).categoryName,
        'Main Courses',
      );
    });

    test('a deleted category unfiles its products rather than losing them',
        () async {
      await ProductCatalog.instance.removeCategory(2);

      expect(ProductCatalog.instance.categories.map((c) => c.id), [1]);

      // Mirrors the server's ON DELETE SET NULL: the dish is still there and
      // still sellable, it simply has no category.
      final orphan = ProductCatalog.instance.productById(2)!;
      expect(orphan.categoryId, isNull);
      expect(orphan.categoryName, isNull);
      expect(ProductCatalog.instance.menuProducts, hasLength(2));

      final stored = await cache.read(_shop);
      expect(stored.categories, hasLength(1));
      expect(stored.products.firstWhere((p) => p.id == 2).categoryName, isNull);
    });

    test('a local edit does not move the sync watermark', () async {
      final before = ProductCatalog.instance.lastSyncedAt;

      await ProductCatalog.instance.saveCategory(
        CategoryModel(id: 3, name: 'Desserts'),
      );

      // A local write is not a sync. Letting it move the watermark would make a
      // future delta sync skip everything the server changed in between.
      expect(ProductCatalog.instance.lastSyncedAt, before);
    });
  });

  group('inventory edits', () {
    test('ensureLoaded does not auto-resync even when marked stale; only Refresh hits Product API', () async {
      await ProductCatalog.instance.refresh(forceFull: true);
      expect(_productRequests, hasLength(1));

      _serverProducts = [_product(1, 'Paneer Tikka', price: 99, sku: 'PT-1')];
      ProductCatalog.instance.markStale();

      await ProductCatalog.instance.ensureLoaded();
      await Future<void>.delayed(Duration.zero);

      expect(_productRequests, hasLength(1));

      await ProductCatalog.instance.refresh(forceFull: true);
      expect(_productRequests, hasLength(2));
      expect(ProductCatalog.instance.products.single.price, 99);
    });
  });
}
