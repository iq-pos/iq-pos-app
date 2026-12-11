import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:flutter_frontend/models/product_model.dart';
import 'package:flutter_frontend/models/product_modifier_model.dart';
import 'package:flutter_frontend/screens/quick_sale_screen.dart';
import 'package:flutter_frontend/services/category_service.dart';
import 'package:flutter_frontend/services/product_service.dart';
import 'package:flutter_frontend/services/settings_service.dart';
import 'package:flutter_frontend/utils/cart_signature.dart';
import 'package:flutter_frontend/widgets/cart_line_total.dart';

const _combo = 'Family Combo';
const _plain = 'Masala Tea';

http.Response _json(Map<String, dynamic> body) => http.Response(
      jsonEncode(body),
      200,
      headers: {'content-type': 'application/json; charset=utf-8'},
    );

http.Client _client() {
  return MockClient((request) async {
    final path = request.url.path;

    if (path.startsWith('/api/categories')) {
      return _json({
        'success': true,
        'categories': [
          {'id': 1, 'name': 'All Day', 'status': 'Active'},
        ],
      });
    }

    if (path.startsWith('/api/products')) {
      return _json({
        'success': true,
        'products': [
          {
            'id': 1,
            'name': _combo,
            'category_id': 1,
            'category_name': 'All Day',
            'price': 250.0,
            'status': 'Active',
            'stock_status': 'InStock',
            'product_type': 'combo',
            'combo_items': [
              {'id': 11, 'name': 'Burger'},
              {'id': 12, 'name': 'Fries'},
            ],
          },
          {
            'id': 2,
            'name': _plain,
            'category_id': 1,
            'category_name': 'All Day',
            'price': 10.0,
            'status': 'Active',
            'stock_status': 'InStock',
            'product_type': 'normal',
          },
        ],
        'pagination': {'total': 2, 'page': 1, 'limit': 100, 'totalPages': 1},
      });
    }

    if (path.startsWith('/api/settings')) {
      return _json({
        'success': true,
        'settings': {'tax_percentage': '5.0'},
      });
    }

    return _json({'success': false});
  });
}

Future<void> _pump(WidgetTester tester) async {
  tester.view.devicePixelRatio = 1.0;
  tester.view.physicalSize = const Size(1500, 950);
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);

  await tester.pumpWidget(
    const MaterialApp(home: Scaffold(body: QuickSaleScreen())),
  );
  await tester.pumpAndSettle();
}

Future<void> _tapProduct(WidgetTester tester, String name, {int times = 1}) async {
  for (var i = 0; i < times; i++) {
    await tester.tap(find.text(name).first);
    await tester.pumpAndSettle();
  }
}

ProductModel _product({
  required int id,
  required String name,
  required double price,
  String type = 'normal',
}) {
  return ProductModel.fromJson({
    'id': id,
    'name': name,
    'price': price,
    'status': 'Active',
    'product_type': type,
  });
}

ProductModifierModel _mod(String name, double price) =>
    ProductModifierModel.fromJson({'name': name, 'price': price});

void main() {
  setUp(() {
    final client = _client();
    ProductService.instance.client = client;
    CategoryService.instance.client = client;
    SharedPreferences.setMockInitialValues({
      SettingsService.prefGridColumnsKey: 4,
      SettingsService.prefTaxKey: 5.0,
    });
  });

  group('cartSignature', () {
    test('same product and same extras is the same line', () {
      final p = _product(id: 1, name: 'Pizza', price: 100);
      final a = cartSignature(p, [_mod('Cheese', 20)], 120);
      final b = cartSignature(p, [_mod('Cheese', 20)], 120);
      expect(a, b);
    });

    test('extras chosen in a different order still match', () {
      final p = _product(id: 1, name: 'Pizza', price: 100);
      final a = cartSignature(p, [_mod('Cheese', 20), _mod('Olives', 10)], 130);
      final b = cartSignature(p, [_mod('Olives', 10), _mod('Cheese', 20)], 130);
      expect(a, b);
    });

    test('different extras are different lines', () {
      final p = _product(id: 1, name: 'Pizza', price: 100);
      final a = cartSignature(p, [_mod('Cheese', 20)], 120);
      final b = cartSignature(p, [_mod('Olives', 10)], 110);
      expect(a, isNot(b));
    });

    test('a manually overridden price is not merged back', () {
      final p = _product(id: 1, name: 'Pizza', price: 100);
      expect(
        cartSignature(p, const [], 100),
        isNot(cartSignature(p, const [], 80)),
      );
    });

    test('different products never merge', () {
      expect(
        cartSignature(_product(id: 1, name: 'A', price: 10), const [], 10),
        isNot(cartSignature(_product(id: 2, name: 'B', price: 10), const [], 10)),
      );
    });
  });

  group('Quick Sale cart', () {
    testWidgets('a plain product stacks onto one line', (tester) async {
      await _pump(tester);
      await _tapProduct(tester, _plain, times: 3);

      expect(find.byType(CartLineTotal), findsOneWidget);
      expect(find.text('₹30.00'), findsWidgets);
    });

    testWidgets('a combo stacks instead of duplicating', (tester) async {
      await _pump(tester);
      await _tapProduct(tester, _combo, times: 3);

      // The bug this fixes: a combo used to append a new line of quantity 1
      // per tap, so one order reached Sales History as three rows.
      expect(find.byType(CartLineTotal), findsOneWidget);
      expect(find.text('₹750.00'), findsWidgets); // 250 x 3 on one line
    });

    testWidgets('a stacked combo keeps its component lines once',
        (tester) async {
      await _pump(tester);
      await _tapProduct(tester, _combo, times: 2);

      // One cart row, so the combo contents are listed once — not per tap.
      expect(find.text('> Burger'), findsOneWidget);
      expect(find.text('> Fries'), findsOneWidget);
    });

    testWidgets('totals follow the quantity', (tester) async {
      await _pump(tester);
      await _tapProduct(tester, _plain, times: 4);

      // 4 x 10 = 40 subtotal, 5% tax = 2, grand total 42.
      expect(find.text('₹40.00'), findsWidgets);
      expect(find.text('₹2.00'), findsWidgets);
      expect(find.text('₹42.00'), findsWidgets);
    });

    testWidgets('the cart stepper grows the line it belongs to',
        (tester) async {
      await _pump(tester);
      await _tapProduct(tester, _combo);

      expect(find.byType(CartLineTotal), findsOneWidget);

      // "+" on the row must top up that row, not append a second one.
      await tester.tap(find.byIcon(Icons.add).last);
      await tester.pumpAndSettle();

      expect(find.byType(CartLineTotal), findsOneWidget);
      expect(find.text('₹500.00'), findsWidgets);
    });

    testWidgets('two different products keep their own lines', (tester) async {
      await _pump(tester);
      await _tapProduct(tester, _plain, times: 2);
      await _tapProduct(tester, _combo);

      expect(find.byType(CartLineTotal), findsNWidgets(2));
    });
  });
}
