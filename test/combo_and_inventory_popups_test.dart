import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:flutter_frontend/screens/dine_in_screen.dart';
import 'package:flutter_frontend/screens/inventory_screen.dart';
import 'package:flutter_frontend/screens/quick_sale_screen.dart';
import 'package:flutter_frontend/services/category_service.dart';
import 'package:flutter_frontend/services/product_service.dart';

http.Client _mockClient() {
  return MockClient((request) async {
    final path = request.url.path;

    if (path.startsWith('/api/categories')) {
      return http.Response(
        jsonEncode({
          'success': true,
          'categories': [
            {'id': 1, 'name': 'Meals', 'status': 'Active'},
          ],
          'pagination': {'total': 1, 'page': 1, 'limit': 40, 'totalPages': 1},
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
              'name': 'Burger Combo Meal',
              'price': 250.0,
              'status': 'Active',
              'stock_status': 'InStock',
              'category_name': 'Meals',
              'product_type': 'combo',
              'modifiers': [],
              'combo_items': [
                {'id': 10, 'name': 'Cheese Burger', 'price': 120.0},
                {'id': 11, 'name': 'French Fries', 'price': 60.0},
                {'id': 12, 'name': 'Cola Drink', 'price': 40.0},
              ],
            },
            {
              'id': 2,
              'name': 'Customizable Sub',
              'price': 180.0,
              'status': 'Active',
              'stock_status': 'InStock',
              'category_name': 'Meals',
              'product_type': 'modifier',
              'modifiers': [
                {'id': 101, 'name': 'Extra Cheese', 'price': 30.0},
                {'id': 102, 'name': 'Olives', 'price': 20.0},
              ],
              'combo_items': [],
            },
            {
              'id': 3,
              'name': 'Simple Fries',
              'price': 60.0,
              'status': 'Active',
              'stock_status': 'InStock',
              'category_name': 'Meals',
              'product_type': 'normal',
              'modifiers': [],
              'combo_items': [],
            },
          ],
          'stats': {'totalProducts': 3, 'totalCategories': 1, 'activeItems': 3},
          'pagination': {'total': 3, 'page': 1, 'limit': 40, 'totalPages': 1},
        }),
        200,
      );
    }

    if (path.startsWith('/api/tables')) {
      return http.Response(
        jsonEncode({
          'success': true,
          'tables': [
            {'id': 1, 'table_number': 'T1', 'capacity': 4, 'status': 'available', 'floor': 'Main'},
          ],
        }),
        200,
      );
    }

    if (path.startsWith('/api/orders/open')) {
      return http.Response(
        jsonEncode({'success': true, 'orders': []}),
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

  group('1. Combo Product Popup (Quick Sale & Dine In)', () {
    testWidgets('Quick Sale: tapping Combo product opens popup with included items and whole combo stepper', (tester) async {
      tester.view.devicePixelRatio = 1.0;
      tester.view.physicalSize = const Size(1280, 800);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: QuickSaleScreen())),
      );
      await tester.pumpAndSettle();

      // Find Combo product card and tap it
      final comboCard = find.text('Burger Combo Meal');
      expect(comboCard, findsOneWidget);
      await tester.tap(comboCard);
      await tester.pumpAndSettle();

      // Verify Combo Popup Dialog opens
      expect(find.text('Combo Package (3 items included)'), findsOneWidget);
      expect(find.text('INCLUDED PRODUCTS (VIEW ONLY)'), findsOneWidget);

      // Verify bundled items are listed inside dialog
      expect(find.text('Cheese Burger'), findsOneWidget);
      expect(find.text('French Fries'), findsOneWidget);
      expect(find.text('Cola Drink'), findsOneWidget);

      // Verify whole combo quantity stepper starts at 1
      expect(find.text('Add 1 Combo to Cart'), findsOneWidget);

      // Tap whole-combo increase (+) button
      final addBtn = find.byIcon(Icons.add);
      expect(addBtn, findsWidgets);
      await tester.tap(addBtn.last);
      await tester.pumpAndSettle();

      // Verify whole combo quantity increased to 2
      expect(find.text('Add 2 Combo to Cart'), findsOneWidget);

      // Tap Add to Cart
      await tester.tap(find.text('Add 2 Combo to Cart'));
      await tester.pumpAndSettle();

      // Popup should be closed
      expect(find.text('INCLUDED PRODUCTS (VIEW ONLY)'), findsNothing);
    });
  });

  group('2. Product Management – Modifier & Combo View-Only Popups', () {
    testWidgets('Inventory table: tapping Modifier badge opens view-only details popup without navigation', (tester) async {
      tester.view.devicePixelRatio = 1.0;
      tester.view.physicalSize = const Size(1280, 800);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: InventoryScreen())),
      );
      await tester.pumpAndSettle();

      // Find modifier badge and tap it
      final modBadge = find.text('Modifier (2)');
      expect(modBadge, findsOneWidget);
      await tester.tap(modBadge);
      await tester.pumpAndSettle();

      // View-only details popup should be open
      expect(find.text('Modifier Product • 2 options available'), findsOneWidget);
      expect(find.text('MODIFIER OPTIONS (2)'), findsOneWidget);
      expect(find.text('Extra Cheese'), findsOneWidget);
      expect(find.text('Olives'), findsOneWidget);
      expect(find.text('View-only popup. Use the Edit action in the table to modify options.'), findsOneWidget);

      // Tap Close button
      await tester.tap(find.text('Close'));
      await tester.pumpAndSettle();

      // Popup closed, still on Product Management
      expect(find.text('Product Management'), findsOneWidget);
      expect(find.text('MODIFIER OPTIONS (2)'), findsNothing);
    });

    testWidgets('Inventory table: tapping Combo badge opens view-only details popup without navigation', (tester) async {
      tester.view.devicePixelRatio = 1.0;
      tester.view.physicalSize = const Size(1280, 800);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: InventoryScreen())),
      );
      await tester.pumpAndSettle();

      // Find combo badge and tap it
      final comboBadge = find.text('Combo (3)');
      expect(comboBadge, findsOneWidget);
      await tester.tap(comboBadge);
      await tester.pumpAndSettle();

      // View-only details popup should be open
      expect(find.text('Combo Bundle • 3 bundled items'), findsOneWidget);
      expect(find.text('INCLUDED PRODUCTS (3)'), findsOneWidget);
      expect(find.text('Cheese Burger'), findsOneWidget);
      expect(find.text('French Fries'), findsOneWidget);
      expect(find.text('Cola Drink'), findsOneWidget);
      expect(find.text('View-only popup. Use the Edit action in the table to modify combo items.'), findsOneWidget);

      // Tap Close button
      await tester.tap(find.text('Close'));
      await tester.pumpAndSettle();

      // Popup closed, still on Product Management
      expect(find.text('Product Management'), findsOneWidget);
      expect(find.text('INCLUDED PRODUCTS (3)'), findsNothing);
    });
  });
}
