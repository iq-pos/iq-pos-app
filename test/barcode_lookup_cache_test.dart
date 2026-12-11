@TestOn('vm')
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:flutter_frontend/data/product_cache_sqlite.dart';
import 'package:flutter_frontend/data/product_repository.dart';
import 'package:flutter_frontend/models/product_model.dart';
import 'package:flutter_frontend/services/product_lookup_service.dart';

// ══════════════════════════════════════════════════════
//  SCAN → SQLITE FIRST
//
//  That a scan is answered from the catalogue this device already holds, that
//  it is *this business's* catalogue, and that the API is still there for a
//  code the device has never seen.
// ══════════════════════════════════════════════════════

/// The signed-in business.
const _shop = '100';

/// A different restaurant that has also used this device.
const _otherShop = '277';

ProductModel _product(
  int id,
  String name, {
  String? sku,
  String? barcode,
  double price = 10.0,
}) {
  return ProductModel(
    id: id,
    name: name,
    sku: sku,
    barcode: barcode,
    price: price,
    categoryId: 1,
    categoryName: 'Drinks',
  );
}

void main() {
  late Directory directory;

  /// Scan-endpoint requests the API actually received.
  late List<String> apiCalls;

  /// Answers every scan with "no such product", so anything found in a test
  /// can only have come off the disk.
  http.Client emptyApi() {
    return MockClient((request) async {
      apiCalls.add(Uri.decodeComponent(request.url.path.split('/').last));
      return http.Response(jsonEncode({'success': true, 'found': false}), 404);
    });
  }

  /// Seeds this device's catalogue for [businessId].
  Future<void> seed(String businessId, List<ProductModel> products) {
    return ProductRepository.instance.cache.upsertProducts(
      businessId,
      products,
      syncedAt: DateTime.utc(2026, 8, 12),
    );
  }

  setUp(() {
    directory = Directory.systemTemp.createTempSync('pos_scan_lookup_test');
    SqliteProductCache.directoryOverride = directory.path;

    apiCalls = <String>[];

    ProductRepository.instance.cache = SqliteProductCache();
    ProductLookupService.instance
      ..repository = ProductRepository.instance
      ..resolveBusinessId = (() async => _shop)
      ..client = emptyApi()
      ..clearCache();
  });

  tearDown(() async {
    await ProductRepository.instance.cache.clear();
    SqliteProductCache.directoryOverride = null;
    ProductLookupService.instance.clearCache();
    try {
      directory.deleteSync(recursive: true);
    } catch (_) {
      // Windows can hold the database file open a moment longer than the test.
    }
  });

  test('a scanned SKU is answered from SQLite, with no request made', () async {
    await seed(_shop, [_product(1, 'Chicken Burger', sku: 'CHK-BUR-001')]);

    final result =
        await ProductLookupService.instance.findByBarcode('CHK-BUR-001');

    expect(result.isFound, isTrue);
    expect(result.product!.name, 'Chicken Burger');
    // The point of the whole change: the till did not go to the server for a
    // product it already had.
    expect(apiCalls, isEmpty);
  });

  test('the cached product keeps its price and stock, not just its name',
      () async {
    await seed(_shop, [
      ProductModel(
        id: 5,
        name: 'Sold Out Water',
        sku: 'WTR-01',
        price: 1.25,
        stockStatus: 'OutOfStock',
      ),
    ]);

    final result = await ProductLookupService.instance.findByBarcode('WTR-01');

    expect(result.product!.price, 1.25);
    expect(result.product!.isSellable, isFalse);
    expect(apiCalls, isEmpty);
  });

  test('a code this device has never seen still reaches the API', () async {
    await seed(_shop, [_product(1, 'Chicken Burger', sku: 'CHK-BUR-001')]);

    final result = await ProductLookupService.instance.findByBarcode('NOPE-1');

    // Only the server may say a product does not exist — a miss in the cache
    // means "not synced here", which is not the same answer.
    expect(result.isNotFound, isTrue);
    expect(apiCalls, ['NOPE-1']);
  });

  test('a Code 39 label scanned in upper case matches a lower-case SKU',
      () async {
    await seed(_shop, [_product(2, 'Imported Cola', sku: 'cola-12')]);

    final result = await ProductLookupService.instance.findByBarcode('COLA-12');

    expect(result.product?.name, 'Imported Cola');
    expect(apiCalls, isEmpty);
  });

  test('a legacy barcode column is matched after the SKU misses', () async {
    await seed(_shop, [
      _product(3, 'Imported Cola', barcode: '8901234567890'),
      _product(4, 'House Lager', sku: 'LAGER-1'),
    ]);

    final result =
        await ProductLookupService.instance.findByBarcode('8901234567890');

    expect(result.product?.name, 'Imported Cola');
    expect(apiCalls, isEmpty);
  });

  test('the SKU wins when another product carries the same legacy barcode',
      () async {
    await seed(_shop, [
      _product(6, 'Old Stock', barcode: 'SHARED-9'),
      _product(7, 'Current Stock', sku: 'SHARED-9'),
    ]);

    final result = await ProductLookupService.instance.findByBarcode('SHARED-9');

    // Mirrors the server's `ORDER BY (sku = ?) DESC`, so the same scan cannot
    // ring up one product on a synced till and another on a cold one.
    expect(result.product?.name, 'Current Stock');
  });

  test("another business's product is never served to this one", () async {
    await seed(_otherShop, [_product(8, 'Their Special', sku: 'THEIRS-1')]);

    final result = await ProductLookupService.instance.findByBarcode('THEIRS-1');

    // Nothing local answers it, and the API — which scopes by the token — says
    // no such product. What must not happen is the other restaurant's menu
    // leaking into this till.
    expect(result.isFound, isFalse);
    expect(apiCalls, ['THEIRS-1']);
  });

  test('an unreadable cache falls through to the API rather than failing',
      () async {
    ProductLookupService.instance.resolveBusinessId =
        () async => throw StateError('credentials unreadable');

    ProductLookupService.instance.client = MockClient((request) async {
      apiCalls.add(Uri.decodeComponent(request.url.path.split('/').last));
      return http.Response(
        jsonEncode({
          'success': true,
          'found': true,
          'product': {
            'id': 9,
            'name': 'Server Answer',
            'sku': 'SRV-1',
            'price': 4.0,
            'status': 'Active',
            'stock_status': 'InStock',
          },
        }),
        200,
      );
    });

    final result = await ProductLookupService.instance.findByBarcode('SRV-1');

    expect(result.product?.name, 'Server Answer');
    expect(apiCalls, ['SRV-1']);
  });

  test('a repeat scan of the same item costs neither a query nor a request',
      () async {
    await seed(_shop, [_product(1, 'Chicken Burger', sku: 'CHK-BUR-001')]);

    for (var i = 0; i < 6; i++) {
      final result =
          await ProductLookupService.instance.findByBarcode('CHK-BUR-001');
      expect(result.isFound, isTrue);
    }

    expect(apiCalls, isEmpty);
  });
}
