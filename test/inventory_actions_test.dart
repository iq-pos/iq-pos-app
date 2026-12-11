import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:flutter_frontend/screens/inventory_screen.dart';
import 'package:flutter_frontend/services/category_service.dart';
import 'package:flutter_frontend/services/product_service.dart';

/// A deliberately long name — the case that used to widen the row and shove
/// the Delete button out of the Actions column.
const _longName =
    'Deluxe Double Smash Burger with Aged Cheddar and Truffle Aioli';

http.Client _client() {
  return MockClient((request) async {
    final path = request.url.path;

    if (path.startsWith('/api/categories')) {
      return http.Response(
        jsonEncode({
          'success': true,
          'categories': [
            {'id': 1, 'name': 'Mains', 'status': 'Active'},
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
              'id': 1, 'name': _longName, 'subtitle': 'Chef special',
              'price': 1250, 'status': 'Active', 'stock_status': 'OutOfStock',
              'category_name': 'Mains', 'product_type': 'normal',
              'modifiers': [], 'combo_items': [],
            },
            {
              'id': 2, 'name': 'Tea', 'price': 20, 'status': 'Active',
              'stock_status': 'InStock', 'category_name': 'Mains',
              'product_type': 'normal', 'modifiers': [], 'combo_items': [],
            },
          ],
          'stats': {'totalProducts': 2, 'totalCategories': 1, 'activeItems': 2},
          'pagination': {'total': 2, 'page': 1, 'limit': 40, 'totalPages': 1},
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

  group('Inventory Actions column', () {
    testWidgets('a very long product name does not clip the row',
        (tester) async {
      // No overflow exception means the name wrapped instead of widening
      // the row past the Actions column.
      await pumpInventory(tester, const Size(1500, 950));
      expect(tester.takeException(), isNull);
      expect(find.textContaining('Deluxe Double Smash'), findsOneWidget);
    });

    testWidgets('the Delete action stays inside the visible viewport',
        (tester) async {
      await pumpInventory(tester, const Size(1500, 950));

      final deleteIcons = find.byIcon(Icons.delete_outline_rounded);
      expect(deleteIcons, findsNWidgets(2));

      final viewport = tester.view.physicalSize.width /
          tester.view.devicePixelRatio;

      for (var i = 0; i < 2; i++) {
        final rect = tester.getRect(deleteIcons.at(i));
        expect(rect.right, lessThanOrEqualTo(viewport),
            reason: 'Delete icon $i runs past the right edge of the page');
        expect(rect.left, greaterThanOrEqualTo(0));
      }
    });

    testWidgets('all three actions render for every row', (tester) async {
      await pumpInventory(tester, const Size(1500, 950));

      expect(find.byIcon(Icons.edit_outlined), findsNWidgets(2));
      expect(find.byIcon(Icons.delete_outline_rounded), findsNWidgets(2));
      // The availability pill, one per row, showing each product's state.
      expect(find.text('Out of Stock'), findsOneWidget);
      expect(find.text('In Stock'), findsOneWidget);
    });

    testWidgets('the Delete action is tappable, not covered by a neighbour',
        (tester) async {
      await pumpInventory(tester, const Size(1500, 950));

      // warnIfMissed would fire if the hit test landed on something else.
      await tester.tap(find.byIcon(Icons.delete_outline_rounded).first);
      await tester.pumpAndSettle();

      // The confirmation dialog proves the tap reached the Delete button.
      expect(find.textContaining('delete'), findsWidgets);
    });

    testWidgets('a narrow window scrolls sideways rather than clipping',
        (tester) async {
      await pumpInventory(tester, const Size(760, 900));
      expect(tester.takeException(), isNull);

      // Below the minimum table width the row scrolls instead of squeezing.
      expect(
        find.byWidgetPredicate((w) =>
            w is SingleChildScrollView && w.scrollDirection == Axis.horizontal),
        findsWidgets,
      );
    });
  });

  // ══════════════════════════════════════════════════════
  //  SKU UNIQUENESS
  //
  //  The SKU is the product's barcode, so two products sharing one would make
  //  a scan resolve to whichever row came back first — a wrong item rung up at
  //  the till. The server refuses the save; what matters here is that the
  //  refusal reaches the person who pressed Save instead of looking like a
  //  successful write.
  // ══════════════════════════════════════════════════════

  group('duplicate SKU', () {
    const clash =
        'SKU "CHK-BUR-001" is already used by "Chicken Burger". Each product '
        'needs its own SKU — it is the value the barcode carries.';

    /// Answers every write with the server's duplicate-SKU refusal, and
    /// records what was sent.
    MockClient rejectingClient(List<http.BaseRequest> seen) {
      return MockClient((request) async {
        if (request.method == 'POST' || request.method == 'PUT') {
          seen.add(request);
          return http.Response(
            jsonEncode({'success': false, 'message': clash}),
            409,
          );
        }
        return _client().send(request).then(http.Response.fromStream);
      });
    }

    test('addProduct surfaces the refusal instead of reporting success',
        () async {
      final seen = <http.BaseRequest>[];
      ProductService.instance.client = rejectingClient(seen);

      final res = await ProductService.instance.addProduct(
        name: 'Another Burger',
        sku: 'CHK-BUR-001',
        price: 150,
      );

      expect(res['success'], isFalse);
      // The server's own wording, naming the clashing product — a generic
      // "failed to save" would leave the operator guessing which SKU to change.
      expect(res['message'], contains('already used by'));
      expect(res['message'], contains('Chicken Burger'));
    });

    test('the SKU actually reaches the server', () async {
      // Guards the plumbing: addProduct used the top-level `http` functions
      // rather than the injectable client, so nothing verified its body.
      final seen = <http.BaseRequest>[];
      ProductService.instance.client = rejectingClient(seen);

      await ProductService.instance.addProduct(
        name: 'Another Burger',
        sku: 'CHK-BUR-001',
        price: 150,
      );

      expect(seen, hasLength(1));
      final body = jsonDecode((seen.single as http.Request).body)
          as Map<String, dynamic>;
      expect(body['sku'], 'CHK-BUR-001');
      // No separate barcode is sent any more — the SKU is the barcode.
      expect(body.containsKey('barcode'), isFalse);
    });

    test('updateProduct is refused the same way', () async {
      final seen = <http.BaseRequest>[];
      ProductService.instance.client = rejectingClient(seen);

      final res = await ProductService.instance.updateProduct(
        id: 2,
        name: 'Tea',
        sku: 'CHK-BUR-001',
        price: 20,
      );

      expect(res['success'], isFalse);
      expect(res['message'], contains('already used by'));
    });

    test('a save with no SKU is not blocked', () async {
      // Plenty of dishes have no SKU. Only a *duplicate* is refused, and the
      // server treats blank as no SKU at all.
      ProductService.instance.client = MockClient((request) async {
        if (request.method == 'POST') {
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          expect(body['sku'], anyOf(isNull, ''));
          return http.Response(jsonEncode({'success': true}), 201);
        }
        return _client().send(request).then(http.Response.fromStream);
      });

      final res = await ProductService.instance
          .addProduct(name: 'House Dal', price: 90);

      expect(res['success'], isTrue);
    });
  });
}
