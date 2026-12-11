import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:flutter_frontend/screens/inventory_screen.dart';
import 'package:flutter_frontend/services/category_service.dart';
import 'package:flutter_frontend/services/product_service.dart';

http.Client _client() {
  return MockClient((request) async {
    final path = request.url.path;

    if (path.startsWith('/api/categories')) {
      return http.Response(
        jsonEncode({
          'success': true,
          'categories': [
            {'id': 1, 'name': 'Burgers', 'status': 'Active'},
            {'id': 2, 'name': 'Combos', 'status': 'Active'},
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
              'name': 'Classic Beef Burger',
              'subtitle': 'Juicy beef patty with fresh lettuce',
              'price': 150.0,
              'status': 'Active',
              'stock_status': 'InStock',
              'category_name': 'Burgers',
              'product_type': 'normal',
              'image_url': null,
              'modifiers': [],
              'combo_items': [],
            },
            {
              'id': 2,
              'name': 'Burger Supreme Combo',
              'subtitle': null,
              'price': 220.0,
              'status': 'Active',
              'stock_status': 'InStock',
              'category_name': 'Combos',
              'product_type': 'combo',
              'image_url': null,
              'modifiers': [],
              'combo_items': [
                {'id': 1, 'name': 'Classic Beef Burger', 'price': 150.0},
                {'id': 3, 'name': 'Crispy Fries', 'price': 50.0},
              ],
            },
            {
              'id': 3,
              'name': 'Customizable Pizza',
              'subtitle': null,
              'price': 180.0,
              'status': 'Active',
              'stock_status': 'InStock',
              'category_name': 'Mains',
              'product_type': 'modifier',
              'image_url': null,
              'modifiers': [
                {'id': 101, 'name': 'Extra Cheese', 'price': 25.0},
                {'id': 102, 'name': 'Jalapenos', 'price': 15.0},
              ],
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
    ProductService.instance.client = _client();
    CategoryService.instance.client = _client();
  });

  Future<void> pumpInventory(WidgetTester tester, Size size) async {
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = size;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      const MaterialApp(home: Scaffold(body: InventoryScreen())),
    );
    await tester.pumpAndSettle();
  }

  group('Product Management Page Requirements', () {
    testWidgets('1. Product Image Placeholder: shows image icon and no burger emoji when product has no image', (tester) async {
      await pumpInventory(tester, const Size(1400, 900));

      // Must find image icon placeholder widgets
      expect(find.byIcon(Icons.image_outlined), findsWidgets);

      // Must NOT find food/burger emojis
      expect(find.text('🍔'), findsNothing);
      expect(find.text('🍟'), findsNothing);
      expect(find.text('🍱'), findsNothing);
    });

    testWidgets('2. Modifiers and Combo Items: displayed together in the same container with clear type badges', (tester) async {
      await pumpInventory(tester, const Size(1400, 900));

      // All 3 items are rendered
      expect(find.text('Classic Beef Burger'), findsOneWidget);
      expect(find.text('Burger Supreme Combo'), findsOneWidget);
      expect(find.text('Customizable Pizza'), findsOneWidget);

      // Clean type badges
      expect(find.text('Normal'), findsOneWidget);
      expect(find.text('Combo (2)'), findsOneWidget);
      expect(find.text('Modifier (2)'), findsOneWidget);

      // Clean subtitle or note for combos and modifiers
      expect(find.text('2 items included'), findsOneWidget);
      expect(find.text('2 options available'), findsOneWidget);
    });

    testWidgets('3. Responsive Layout: handles narrow widths (700px, 480px) without overflow exceptions', (tester) async {
      // Test at 700px width (medium / compressed)
      await pumpInventory(tester, const Size(700, 900));
      expect(tester.takeException(), isNull);
      expect(find.text('Product Management'), findsOneWidget);
      expect(find.text('TOTAL PRODUCTS'), findsOneWidget);

      // Test at 480px width (mobile / small window)
      await pumpInventory(tester, const Size(480, 800));
      expect(tester.takeException(), isNull);
      expect(find.text('Product Management'), findsOneWidget);
      expect(find.text('TOTAL PRODUCTS'), findsOneWidget);
      expect(find.text('All Items'), findsWidgets);
    });
  });
}
