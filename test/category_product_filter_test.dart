import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:flutter_frontend/models/category_model.dart';
import 'package:flutter_frontend/models/product_model.dart';
import 'package:flutter_frontend/screens/inventory_screen.dart';
import 'package:flutter_frontend/services/category_service.dart';
import 'package:flutter_frontend/services/product_service.dart';
import 'package:flutter_frontend/state/product_catalog.dart';

http.Client _mockClient() {
  return MockClient((request) async {
    final path = request.url.path;

    if (path.startsWith('/api/category-products')) {
      final categoryId = request.url.queryParameters['category_id'] ?? 'all';
      final isBurgerCat = categoryId == '1' || categoryId == 'Burgers';

      final allProducts = [
        {
          'id': 1,
          'name': 'Double Cheese Burger',
          'price': 150.0,
          'status': 'Active',
          'stock_status': 'InStock',
          'category_id': 1,
          'category_name': 'Burgers',
          'product_type': 'normal',
          'modifiers': [],
          'combo_items': [],
        },
        {
          'id': 2,
          'name': 'Crispy Chicken Burger',
          'price': 180.0,
          'status': 'Active',
          'stock_status': 'InStock',
          'category_id': 1,
          'category_name': 'Burgers',
          'product_type': 'normal',
          'modifiers': [],
          'combo_items': [],
        },
        {
          'id': 3,
          'name': 'Cold Cola Drink',
          'price': 40.0,
          'status': 'Active',
          'stock_status': 'InStock',
          'category_id': 2,
          'category_name': 'Beverages',
          'product_type': 'normal',
          'modifiers': [],
          'combo_items': [],
        },
      ];

      final filtered = isBurgerCat
          ? allProducts.where((p) => p['category_id'] == 1).toList()
          : allProducts;

      return http.Response(
        jsonEncode({
          'success': true,
          'selected_category': isBurgerCat ? {'id': 1, 'name': 'Burgers'} : null,
          'products': filtered,
          'pagination': {
            'total': filtered.length,
            'page': 1,
            'limit': 40,
            'totalPages': 1,
          },
          'categories': [
            {'id': 1, 'name': 'Burgers', 'product_count': 2},
            {'id': 2, 'name': 'Beverages', 'product_count': 1},
          ],
          'stats': {
            'totalProducts': 3,
            'totalCategories': 2,
            'activeItems': 3,
            'categoryProducts': filtered.length,
          },
        }),
        200,
      );
    }

    if (path.startsWith('/api/categories')) {
      return http.Response(
        jsonEncode({
          'success': true,
          'categories': [
            {'id': 1, 'name': 'Burgers', 'status': 'Active'},
            {'id': 2, 'name': 'Beverages', 'status': 'Active'},
          ],
          'pagination': {'total': 2, 'page': 1, 'limit': 40, 'totalPages': 1},
        }),
        200,
      );
    }

    if (path.startsWith('/api/products')) {
      return http.Response(
        jsonEncode({
          'success': true,
          'products': [
            {
              'id': 1,
              'name': 'Double Cheese Burger',
              'price': 150.0,
              'status': 'Active',
              'stock_status': 'InStock',
              'category_id': 1,
              'category_name': 'Burgers',
              'product_type': 'normal',
              'modifiers': [],
              'combo_items': [],
            },
            {
              'id': 2,
              'name': 'Crispy Chicken Burger',
              'price': 180.0,
              'status': 'Active',
              'stock_status': 'InStock',
              'category_id': 1,
              'category_name': 'Burgers',
              'product_type': 'normal',
              'modifiers': [],
              'combo_items': [],
            },
            {
              'id': 3,
              'name': 'Cold Cola Drink',
              'price': 40.0,
              'status': 'Active',
              'stock_status': 'InStock',
              'category_id': 2,
              'category_name': 'Beverages',
              'product_type': 'normal',
              'modifiers': [],
              'combo_items': [],
            },
          ],
          'stats': {'totalProducts': 3, 'totalCategories': 2, 'activeItems': 3},
          'pagination': {'total': 3, 'page': 1, 'limit': 40, 'totalPages': 1},
        }),
        200,
      );
    }

    return http.Response('{"success":false}', 404);
  });
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    ProductService.instance.client = _mockClient();
    CategoryService.instance.client = _mockClient();
  });

  group('Category-Wise Product Filter API & Frontend Dropdown Integration', () {
    test('ProductService.getCategoryFilteredProducts calls /api/category-products', () async {
      final res = await ProductService.instance.getCategoryFilteredProducts(
        categoryId: '1',
        page: 1,
        limit: 20,
      );

      expect(res['success'], isTrue);
      final products = res['products'] as List<ProductModel>;
      expect(products.length, 2);
      expect(products.every((p) => p.categoryId == 1), isTrue);
      expect(products[0].name, 'Double Cheese Burger');
      expect(products[1].name, 'Crispy Chicken Burger');
    });

    testWidgets('InventoryScreen: Category Dropdown Popup filters products by category with pagination', (tester) async {
      tester.view.devicePixelRatio = 1.0;
      tester.view.physicalSize = const Size(1280, 800);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: InventoryScreen())),
      );
      await tester.pumpAndSettle();

      // Verify all 3 products are visible initially
      expect(find.text('Double Cheese Burger'), findsOneWidget);
      expect(find.text('Crispy Chicken Burger'), findsOneWidget);
      expect(find.text('Cold Cola Drink'), findsOneWidget);

      // Verify Category Dropdown Popup trigger shows "All Categories"
      final categoryDropdownBtn = find.text('All Categories');
      expect(categoryDropdownBtn, findsOneWidget);

      // Tap Category Dropdown Popup
      await tester.tap(categoryDropdownBtn);
      await tester.pumpAndSettle();

      // Popup should be open showing "All Categories", "Burgers", and "Beverages"
      expect(find.text('Burgers'), findsWidgets);
      expect(find.text('Beverages'), findsWidgets);

      // Tap on "Burgers" category in popup
      await tester.tap(find.text('Burgers').last);
      await tester.pumpAndSettle();

      // Dropdown trigger should now show "Burgers"
      expect(find.text('Burgers'), findsWidgets);

      // Product list should only show Burger products
      expect(find.text('Double Cheese Burger'), findsOneWidget);
      expect(find.text('Crispy Chicken Burger'), findsOneWidget);
      expect(find.text('Cold Cola Drink'), findsNothing);

      // Tap Category Dropdown Popup again
      await tester.tap(find.text('Burgers').first);
      await tester.pumpAndSettle();

      // Select "All Categories"
      await tester.tap(find.text('All Categories').last);
      await tester.pumpAndSettle();

      // All 3 products should now be back
      expect(find.text('Double Cheese Burger'), findsOneWidget);
      expect(find.text('Crispy Chicken Burger'), findsOneWidget);
      expect(find.text('Cold Cola Drink'), findsOneWidget);
    });
  });
}
