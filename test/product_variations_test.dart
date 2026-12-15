import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:flutter_frontend/data/product_cache.dart';
import 'package:flutter_frontend/data/product_cache_sqlite.dart';
import 'package:flutter_frontend/data/product_repository.dart';
import 'package:flutter_frontend/models/category_model.dart';
import 'package:flutter_frontend/models/modifier_model.dart';
import 'package:flutter_frontend/models/product_model.dart';
import 'package:flutter_frontend/models/product_variation_model.dart';
import 'package:flutter_frontend/services/product_lookup_service.dart';
import 'package:flutter_frontend/utils/cart_signature.dart';
import 'package:flutter_frontend/widgets/variation_selection_dialog.dart';

ProductModel _buildShirtProduct() {
  return ProductModel.fromJson({
    'id': 501,
    'name': 'Classic Polo T-Shirt',
    'price': 20.0,
    'sku': 'POLO-BASE',
    'category_id': 1,
    'category_name': 'Apparel',
    'product_type': 'normal',
    'track_stock': 0,
    'status': 'Active',
    'stock_status': 'InStock',
    'has_variations': 1,
    'variation_attributes': [
      {
        'id': 10,
        'name': 'Size',
        'display_order': 0,
        'options': [
          {'attribute_id': 10, 'option_id': 101, 'option_name': 'Small'},
          {'attribute_id': 10, 'option_id': 102, 'option_name': 'Medium'},
          {'attribute_id': 10, 'option_id': 103, 'option_name': 'Large'},
        ],
      },
      {
        'id': 20,
        'name': 'Colour',
        'display_order': 1,
        'options': [
          {
            'attribute_id': 20,
            'option_id': 201,
            'option_name': 'Black',
            'color_hex': '#111827',
          },
          {
            'attribute_id': 20,
            'option_id': 202,
            'option_name': 'Blue',
            'color_hex': '#2563EB',
          },
          {
            'attribute_id': 20,
            'option_id': 203,
            'option_name': 'Red',
            'color_hex': '#DC2626',
          },
        ],
      },
    ],
    'variations': [
      {
        'id': 1001,
        'product_id': 501,
        'variation_key': '10:101|20:201',
        'combination_label': 'Small - Black',
        'sku': 'POLO-S-BLK',
        'barcode': 'PV05010001',
        'price': 18.0,
        'track_stock': 1,
        'stock': 10,
        'stock_status': 'InStock',
        'status': 'Active',
        'is_default': 1,
        'options': [
          {
            'attribute_id': 10,
            'attribute_name': 'Size',
            'option_id': 101,
            'option_name': 'Small',
          },
          {
            'attribute_id': 20,
            'attribute_name': 'Colour',
            'option_id': 201,
            'option_name': 'Black',
            'color_hex': '#111827',
          },
        ],
      },
      {
        'id': 1002,
        'product_id': 501,
        'variation_key': '10:102|20:202',
        'combination_label': 'Medium - Blue',
        'sku': 'POLO-M-BLU',
        'barcode': 'PV05010002',
        'price': 20.0,
        'track_stock': 1,
        'stock': 5,
        'stock_status': 'InStock',
        'status': 'Active',
        'is_default': 0,
        'options': [
          {
            'attribute_id': 10,
            'attribute_name': 'Size',
            'option_id': 102,
            'option_name': 'Medium',
          },
          {
            'attribute_id': 20,
            'attribute_name': 'Colour',
            'option_id': 202,
            'option_name': 'Blue',
            'color_hex': '#2563EB',
          },
        ],
      },
      {
        'id': 1003,
        'product_id': 501,
        'variation_key': '10:103|20:203',
        'combination_label': 'Large - Red',
        'sku': 'POLO-L-RED',
        'barcode': 'PV05010003',
        'price': 22.0,
        'track_stock': 1,
        'stock': 0,
        'stock_status': 'OutOfStock',
        'status': 'Active',
        'is_default': 0,
        'options': [
          {
            'attribute_id': 10,
            'attribute_name': 'Size',
            'option_id': 103,
            'option_name': 'Large',
          },
          {
            'attribute_id': 20,
            'attribute_name': 'Colour',
            'option_id': 203,
            'option_name': 'Red',
            'color_hex': '#DC2626',
          },
        ],
      },
    ],
  });
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Product Variations Models & Cart Signature', () {
    test('ProductModel parses variation_attributes & variations cleanly', () {
      final prod = _buildShirtProduct();
      expect(prod.hasVariationOptions, isTrue);
      expect(prod.variations.length, 3);
      expect(prod.minVariationPrice, 18.0);
      expect(prod.maxVariationPrice, 22.0);
      expect(prod.defaultVariation?.id, 1001);
      expect(prod.findVariationByScanCode('PV05010002')?.id, 1002);
      expect(prod.findVariationByScanCode('polo-m-blu')?.id, 1002);

      // JSON roundtrip preserves variation details
      final rt = ProductModel.fromJson(prod.toJson());
      expect(rt.hasVariations, isTrue);
      expect(rt.variations.length, 3);
      expect(rt.variations[1].combinationLabel, 'Medium - Blue');
      expect(rt.variations[1].options.length, 2);
    });

    test('cartSignatureV2 keeps different variations distinct even at same price', () {
      final prod = _buildShirtProduct();
      final s1 = cartSignatureV2(
        product: prod,
        unitPrice: 20.0,
        variationId: 1001,
      );
      final s2 = cartSignatureV2(
        product: prod,
        unitPrice: 20.0,
        variationId: 1002,
      );
      final sBase = cartSignatureV2(product: prod, unitPrice: 20.0);

      expect(s1, isNot(s2));
      expect(s1, isNot(sBase));
      expect(s2, isNot(sBase));
    });

    test('reconcileCartItemWithCatalog updates variation price and preserves selection', () {
      final prod = _buildShirtProduct();
      final selectedVar = prod.variations[1]; // Medium - Blue @ 20.0
      final updatedVar = selectedVar.copyWith(price: 25.0);
      final updatedProd = prod.copyWith(
        variations: [prod.variations[0], updatedVar, prod.variations[2]],
      );

      final res = reconcileCartItemWithCatalog(
        product: prod,
        selectedVariation: selectedVar,
        modifierEntries: const [],
        comboSelections: const [],
        legacyModifiers: const [],
        currentCustomPrice: 20.0,
        allModifiers: const <ModifierModel>[],
        allModifierSets: const <ModifierSetModel>[],
        productLookup: (id) => id == prod.id ? updatedProd : null,
      );

      expect(res.changed, isTrue);
      expect(res.selectedVariation?.id, 1002);
      expect(res.customPrice, 25.0);
    });
  });

  group('InMemory & SQLite v11 Variation Scan & Stock', () {
    test('InMemoryProductCache resolves variation barcode/SKU before parent', () async {
      final cache = InMemoryProductCache();
      final prod = _buildShirtProduct();
      await cache.replaceCatalog(
        businessId: 'BIZ1',
        locationId: 1,
        products: [prod],
        categories: [CategoryModel(id: 1, name: 'Apparel')],
        syncedAt: DateTime.now(),
      );

      final mVar = await cache.findScanMatchByCode('BIZ1', 'PV05010002', locationId: 1);
      expect(mVar, isNotNull);
      expect(mVar!.product.id, 501);
      expect(mVar.matchedVariation?.id, 1002);
      expect(mVar.matchedVariation?.combinationLabel, 'Medium - Blue');

      final mParent = await cache.findScanMatchByCode('BIZ1', 'POLO-BASE', locationId: 1);
      expect(mParent, isNotNull);
      expect(mParent!.product.id, 501);
      expect(mParent.matchedVariation, isNull);

      // Deduct stock ONLY for variation 1001
      await cache.adjustLocalStockDelta(
        businessId: 'BIZ1',
        locationId: 1,
        qtyDeltaByProductId: const {},
        qtyDeltaByVariationId: const {1001: 3},
      );
      final after = await cache.read('BIZ1', locationId: 1);
      final updatedProd = after.products.first;
      expect(updatedProd.findVariationById(1001)?.stock, 7);
      expect(updatedProd.findVariationById(1002)?.stock, 5);
    });

    test('SqliteProductCache v11 persists product_variations and resolves scan lookup', () async {
      final tmpDir = Directory.systemTemp.createTempSync('pos_var_sqlite_');
      final origDirOverride = SqliteProductCache.directoryOverride;
      SqliteProductCache.directoryOverride = tmpDir.path;

      final sqlite = SqliteProductCache();
      final repo = ProductRepository.instance;
      final origCache = repo.cache;
      final lookup = ProductLookupService.instance;
      final origLookupBiz = lookup.resolveBusinessId;
      final origClient = lookup.client;

      try {
        repo.cache = sqlite;
        lookup.resolveBusinessId = () async => 'BIZ_VAR';
        lookup.clearCache();

        final prod = _buildShirtProduct();
        await sqlite.replaceCatalog(
          businessId: 'BIZ_VAR',
          locationId: 1,
          products: [prod],
          categories: [CategoryModel(id: 1, name: 'Apparel')],
          syncedAt: DateTime.now(),
        );

        // Local SQLite v11 hit -> zero network calls required
        lookup.client = MockClient((req) async {
          return http.Response('unexpected network call', 500);
        });
        final directMatch = await sqlite.findScanMatchByCode(
          'BIZ_VAR',
          'PV05010002',
          locationId: 1,
        );
        expect(directMatch, isNotNull);
        expect(directMatch!.product.id, 501);
        expect(directMatch.matchedVariation?.id, 1002);
        expect(directMatch.matchedVariation?.combinationLabel, 'Medium - Blue');

        // Also test ProductLookupService offline & variation stock deduction in SQLite
        final sqlLocal = await sqlite.findScanMatchByCode(
          'BIZ_VAR',
          'POLO-S-BLK',
          locationId: 1,
        );
        expect(sqlLocal?.matchedVariation?.id, 1001);

        await sqlite.adjustLocalStockDelta(
          businessId: 'BIZ_VAR',
          locationId: 1,
          qtyDeltaByProductId: const {},
          qtyDeltaByVariationId: const {1001: 4},
        );
        final afterCatalog = await sqlite.read('BIZ_VAR', locationId: 1);
        final afterProd = afterCatalog.products.first;
        expect(afterProd.findVariationById(1001)?.stock, 6);
        expect(afterProd.findVariationById(1002)?.stock, 5);

        // Server hit fallback for newly added variation code
        lookup.clearCache();
        lookup.client = MockClient((req) async {
          expect(req.url.path, contains('/api/products/barcode/PV-REMOTE-99'));
          return http.Response(
            jsonEncode({
              'success': true,
              'found': true,
              'match_type': 'variation',
              'matched_variation': prod.variations[1].toJson(),
              'product': prod.toJson(),
            }),
            200,
          );
        });

        final remoteRes = await lookup.findByBarcode('PV-REMOTE-99');
        expect(remoteRes.isFound, isTrue);
        expect(remoteRes.matchedVariation?.id, 1002);
        expect(remoteRes.product?.id, 501);
      } finally {
        lookup.client = origClient;
        lookup.resolveBusinessId = origLookupBiz;
        lookup.clearCache();
        repo.cache = origCache;
        SqliteProductCache.directoryOverride = origDirOverride;
        try {
          tmpDir.deleteSync(recursive: true);
        } catch (_) {}
      }
    });
  });

  group('VariationSelectionDialog Widget', () {
    testWidgets('allows choosing Size & Colour combination and returns matched variation', (tester) async {
      final prod = _buildShirtProduct();
      ProductVariationModel? result;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => ElevatedButton(
                onPressed: () async {
                  result = await VariationSelectionDialog.show(
                    context,
                    product: prod,
                    formatCurrency: (v) => '\$${v.toStringAsFixed(2)}',
                  );
                },
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();

      // Default Small - Black is active -> switch to Medium + Blue
      await tester.tap(find.text('Medium'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Blue'));
      await tester.pumpAndSettle();

      expect(find.text('Medium - Blue'), findsOneWidget);
      expect(find.text('\$20.00'), findsOneWidget);
      await tester.tap(find.text('Add to Cart'));
      await tester.pumpAndSettle();

      expect(result, isNotNull);
      expect(result!.id, 1002);
      expect(result!.sku, 'POLO-M-BLU');
    });
  });
}
