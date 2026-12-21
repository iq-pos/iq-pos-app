import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:flutter_frontend/data/product_cache.dart';
import 'package:flutter_frontend/data/product_repository.dart';
import 'package:flutter_frontend/models/product_model.dart';
import 'package:flutter_frontend/screens/quick_sale_screen.dart';
import 'package:flutter_frontend/services/category_service.dart';
import 'package:flutter_frontend/services/product_service.dart';
import 'package:flutter_frontend/services/settings_service.dart';
import 'package:flutter_frontend/state/product_catalog.dart';
import 'package:flutter_frontend/state/stock_store.dart';
import 'package:flutter_frontend/widgets/out_of_stock_overlay.dart';

/// One of each case the menu has to handle.
const _catalogue = [
  {
    'id': 1, 'name': 'Paneer Tikka', 'price': 220, 'status': 'Active',
    'stock_status': 'InStock', 'category_name': 'Starters',
    'product_type': 'normal', 'modifiers': [], 'combo_items': [],
  },
  {
    'id': 2, 'name': 'Sold Out Special', 'price': 150, 'status': 'Active',
    'stock_status': 'OutOfStock', 'category_name': 'Starters',
    'product_type': 'normal', 'modifiers': [], 'combo_items': [],
  },
  {
    'id': 3, 'name': 'Discontinued Dish', 'price': 90, 'status': 'Inactive',
    'stock_status': 'InStock', 'category_name': 'Starters',
    'product_type': 'normal', 'modifiers': [], 'combo_items': [],
  },
];

http.Client _catalogueClient() {
  return MockClient((request) async {
    final path = request.url.path;

    if (path.startsWith('/api/categories')) {
      return http.Response(
        jsonEncode({
          'success': true,
          'categories': [
            {'id': 1, 'name': 'Starters', 'status': 'Active'},
          ],
        }),
        200,
      );
    }

    if (path.startsWith('/api/products')) {
      // Mirror the server: a status=Active query never returns Inactive rows.
      final wantsActive = request.url.queryParameters['status'] == 'Active';
      final products = wantsActive
          ? _catalogue.where((p) => p['status'] == 'Active').toList()
          : _catalogue;
      return http.Response(
        jsonEncode({'success': true, 'products': products, 'stats': {}}),
        200,
      );
    }

    return http.Response('{"success":false}', 404);
  });
}

void main() {
  late ProductCache originalCache;

  setUp(() async {
    // Settings are prefs-backed, so they are seeded rather than stubbed over
    // HTTP — the same way the existing screen-layout tests do it.
    SharedPreferences.setMockInitialValues({
      SettingsService.prefGridColumnsKey: 4,
      SettingsService.prefTaxKey: 5.0,
    });
    ProductService.instance.client = _catalogueClient();
    CategoryService.instance.client = _catalogueClient();
    originalCache = ProductRepository.instance.cache;
    ProductRepository.instance.cache = InMemoryProductCache();
    ProductCatalog.instance.resolveBusinessId = () async => '100';
    await ProductCatalog.instance.resetForTests();
    StockStore.instance.resetForTests();
    await ProductCatalog.instance.refresh(forceFull: true);
  });

  tearDown(() async {
    await ProductCatalog.instance.resetForTests();
    StockStore.instance.resetForTests();
    ProductRepository.instance.cache = originalCache;
  });

  group('ProductModel availability', () {
    ProductModel of(Map<String, dynamic> json) => ProductModel.fromJson(json);

    test('reads stock_status from the API', () {
      expect(of(_catalogue[0] as Map<String, dynamic>).isInStock, isTrue);
      expect(of(_catalogue[1] as Map<String, dynamic>).isOutOfStock, isTrue);
    });

    test('a product with no stock_status is treated as sellable', () {
      // Rows predating the column must not vanish from the menu.
      final legacy = of(const {'id': 9, 'name': 'Legacy', 'price': 10});
      expect(legacy.isInStock, isTrue);
      expect(legacy.isSellable, isTrue);
    });

    test('isSellable requires both Active and In Stock', () {
      expect(of(_catalogue[0] as Map<String, dynamic>).isSellable, isTrue);
      // Out of stock but still Active.
      expect(of(_catalogue[1] as Map<String, dynamic>).isSellable, isFalse);
      // Active-check: Inactive but nominally in stock.
      expect(of(_catalogue[2] as Map<String, dynamic>).isSellable, isFalse);
    });

    test('round-trips through toJson', () {
      final product = of(_catalogue[1] as Map<String, dynamic>);
      expect(product.toJson()['stock_status'], 'OutOfStock');
    });
  });

  group('OutOfStockOverlay', () {
    testWidgets('adds nothing when the product is in stock', (tester) async {
      var taps = 0;
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: OutOfStockOverlay(
            isOutOfStock: false,
            child: GestureDetector(
              onTap: () => taps++,
              child: const SizedBox(width: 120, height: 120, child: Text('Card')),
            ),
          ),
        ),
      ));

      expect(find.text('OUT OF STOCK'), findsNothing);
      await tester.tap(find.text('Card'));
      expect(taps, 1);
    });

    testWidgets('stamps a centred badge and swallows the tap', (tester) async {
      var taps = 0;
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: Center(
            child: OutOfStockOverlay(
              isOutOfStock: true,
              child: GestureDetector(
                onTap: () => taps++,
                child: const SizedBox(width: 160, height: 160, child: Text('Card')),
              ),
            ),
          ),
        ),
      ));

      expect(find.text('OUT OF STOCK'), findsOneWidget);

      await tester.tap(find.text('Card'), warnIfMissed: false);
      await tester.pump();
      expect(taps, 0, reason: 'an unavailable card must not be tappable');
    });
  });

  group('Quick Sale menu', () {
    /// 1500x950, matching pos_screens_layout_test — the cart panel's header
    /// row overflows below that, which is unrelated to availability.
    Future<void> pumpMenu(WidgetTester tester) async {
      tester.view.devicePixelRatio = 1.0;
      tester.view.physicalSize = const Size(1500, 950);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(const MaterialApp(home: Scaffold(body: QuickSaleScreen())));
      await tester.pumpAndSettle();
    }

    testWidgets('hides Inactive products entirely', (tester) async {
      await pumpMenu(tester);

      expect(find.text('Paneer Tikka'), findsOneWidget);
      // Discontinued, not merely unavailable — it has no place on the menu.
      expect(find.text('Discontinued Dish'), findsNothing);
    });

    testWidgets('shows out-of-stock products, marked and disabled',
        (tester) async {
      await pumpMenu(tester);

      // Still listed: staff need to see the dish exists to explain it sold out.
      expect(find.text('Sold Out Special'), findsOneWidget);
      expect(find.text('OUT OF STOCK'), findsOneWidget);
    });

    testWidgets('tapping an out-of-stock card does not add it to the cart',
        (tester) async {
      await pumpMenu(tester);

      await tester.tap(find.text('Sold Out Special'), warnIfMissed: false);
      await tester.pumpAndSettle();

      // The cart total stays at zero — nothing was added.
      expect(find.text('Sold Out Special'), findsOneWidget);
      expect(find.byType(OutOfStockOverlay), findsWidgets);
    });

    testWidgets('an in-stock product still adds normally', (tester) async {
      await pumpMenu(tester);

      await tester.tap(find.text('Paneer Tikka'));
      await tester.pumpAndSettle();

      // Added: the name now appears on the card and in the cart panel.
      expect(find.text('Paneer Tikka'), findsNWidgets(2));
    });
  });
}
