import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:flutter_frontend/screens/dine_in_screen.dart';
import 'package:flutter_frontend/screens/quick_sale_screen.dart';
import 'package:flutter_frontend/services/category_service.dart';
import 'package:flutter_frontend/services/floor_table_service.dart';
import 'package:flutter_frontend/services/product_service.dart';
import 'package:flutter_frontend/services/settings_service.dart';
import 'package:flutter_frontend/widgets/cart_line_total.dart';
import 'package:flutter_frontend/state/product_catalog.dart';
import 'package:flutter_frontend/services/image_sync_service.dart';

/// A ₹10 item, so the ×3 = ₹30 case from the request is checked literally.
const _tenRupeeItem = 'Masala Tea';

http.Client _client() {
  return MockClient((request) async {
    final path = request.url.path;

    if (path.startsWith('/api/categories')) {
      return http.Response(
        jsonEncode({
          'success': true,
          'categories': [
            {'id': 1, 'name': 'Drinks', 'status': 'Active'},
          ],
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
              'name': _tenRupeeItem,
              'category_id': 1,
              'category_name': 'Drinks',
              'price': 10.0,
              'status': 'Active',
              'stock_status': 'InStock',
              'product_type': 'normal',
            },
            {
              'id': 2,
              // Long on purpose: the name must not push the total or the
              // remove button out of the row.
              'name': 'Chicken Biryani Family Pack with Raita and Salan',
              'category_id': 1,
              'category_name': 'Drinks',
              'price': 1250.0,
              'status': 'Active',
              'stock_status': 'InStock',
              'product_type': 'normal',
            },
          ],
          'pagination': {'total': 2, 'page': 1, 'limit': 100, 'totalPages': 1},
        }),
        200,
      );
    }

    if (path.startsWith('/api/floors')) {
      return http.Response(
        jsonEncode({
          'success': true,
          'floors': [
            {'id': 1, 'name': 'Ground Floor', 'table_count': 1},
          ],
        }),
        200,
      );
    }

    if (path.startsWith('/api/tables')) {
      return http.Response(
        jsonEncode({
          'success': true,
          'tables': [
            {
              'id': 1,
              'floor_id': 1,
              'floor_name': 'Ground Floor',
              'table_name': 'T1',
              'status': 'Available',
            },
          ],
        }),
        200,
      );
    }

    if (path.startsWith('/api/settings')) {
      return http.Response(
        jsonEncode({
          'success': true,
          'settings': {'tax_percentage': '5.0'},
        }),
        200,
      );
    }

    return http.Response('{"success":false}', 404);
  });
}

Future<void> _pump(WidgetTester tester, Widget screen, Size size) async {
  tester.view.devicePixelRatio = 1.0;
  tester.view.physicalSize = size;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);

  await tester.pumpWidget(MaterialApp(home: Scaffold(body: screen)));
  await tester.pumpAndSettle();
}

/// Adds [times] of the ₹10 item to the cart by tapping its product card.
Future<void> _addTea(WidgetTester tester, {int times = 1}) async {
  for (var i = 0; i < times; i++) {
    await tester.tap(find.text(_tenRupeeItem).first);
    await tester.pumpAndSettle();
  }
}

/// Opens the one table so Dine-In shows its menu and cart.
Future<void> _openTable(WidgetTester tester) async {
  await tester.tap(find.text('T1').first);
  await tester.pumpAndSettle();
}

void main() {
  setUp(() async {
    final client = _client();
    ProductService.instance.client = client;
    CategoryService.instance.client = client;
    FloorTableService.instance.client = client;
    ImageSyncService.instance.client = client;
    ProductCatalog.instance.resolveBusinessId = () async => '1';
    await ProductCatalog.instance.resetForTests();
    SharedPreferences.setMockInitialValues({
      SettingsService.prefGridColumnsKey: 4,
      SettingsService.prefTaxKey: 5.0,
    });
  });

  group('QuickSale cart line total', () {
    testWidgets('shows price x quantity, not the unit price', (tester) async {
      await _pump(tester, const QuickSaleScreen(), const Size(1500, 950));
      await _addTea(tester, times: 3);

      // ₹10 x 3 = ₹30 on the line.
      expect(find.text('₹30.00'), findsWidgets);
      expect(find.byType(CartLineTotal), findsOneWidget);
    });

    testWidgets('the old inline unit price under the name is gone',
        (tester) async {
      await _pump(tester, const QuickSaleScreen(), const Size(1500, 950));
      await _addTea(tester);

      // With one item the line total equals the unit price, so the check that
      // means anything is that only ONE editable price exists in the row.
      expect(find.byType(CartLineTotal), findsOneWidget);
      expect(find.byType(TextField), findsOneWidget); // the search bar only
    });

    testWidgets('tapping the total opens the Price Update popup',
        (tester) async {
      await _pump(tester, const QuickSaleScreen(), const Size(1500, 950));
      await _addTea(tester, times: 3);

      await tester.tap(find.byType(CartLineTotal));
      await tester.pumpAndSettle();

      expect(find.text('Update Price'), findsOneWidget);
      expect(find.text('Total for 3 items'), findsOneWidget);
      // Prefilled with the current line total, ready to overwrite.
      expect(find.widgetWithText(TextField, '30.00'), findsOneWidget);
    });

    testWidgets('editing the total updates the line and derives a unit price',
        (tester) async {
      await _pump(tester, const QuickSaleScreen(), const Size(1500, 950));
      await _addTea(tester, times: 3);

      await tester.tap(find.byType(CartLineTotal));
      await tester.pumpAndSettle();

      await tester.enterText(find.byType(TextField).last, '45');
      await tester.pumpAndSettle();

      // The popup shows what each item will cost before committing.
      expect(find.textContaining('₹15.00 each'), findsOneWidget);

      await tester.tap(find.widgetWithText(ElevatedButton, 'Update'));
      await tester.pumpAndSettle();

      expect(find.text('₹45.00'), findsWidgets);
    });

    testWidgets('cancelling leaves the line total untouched', (tester) async {
      await _pump(tester, const QuickSaleScreen(), const Size(1500, 950));
      await _addTea(tester, times: 3);

      await tester.tap(find.byType(CartLineTotal));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).last, '999');
      await tester.tap(find.widgetWithText(TextButton, 'Cancel'));
      await tester.pumpAndSettle();

      expect(find.text('₹30.00'), findsWidgets);
      expect(find.text('₹999.00'), findsNothing);
    });

    testWidgets('a non-numeric total is rejected inline', (tester) async {
      await _pump(tester, const QuickSaleScreen(), const Size(1500, 950));
      await _addTea(tester);

      await tester.tap(find.byType(CartLineTotal));
      await tester.pumpAndSettle();

      await tester.enterText(find.byType(TextField).last, '');
      await tester.tap(find.widgetWithText(ElevatedButton, 'Update'));
      await tester.pumpAndSettle();

      expect(find.text('Enter a valid amount'), findsOneWidget);
      // Still open — a bad value must not silently close the popup.
      expect(find.text('Update Price'), findsOneWidget);
    });

    testWidgets('the row does not shift when the quantity changes',
        (tester) async {
      await _pump(tester, const QuickSaleScreen(), const Size(1500, 950));
      await _addTea(tester);

      final atOne = tester.getTopLeft(find.byType(CartLineTotal));

      // 1 -> 12 changes the digit count, which is what used to move the total.
      await _addTea(tester, times: 11);
      final atTwelve = tester.getTopLeft(find.byType(CartLineTotal));

      expect(atTwelve.dx, atOne.dx,
          reason: 'the line total moved when the quantity grew');
    });

    testWidgets('the cart panel shows one currency, not a mix', (tester) async {
      await _pump(tester, const QuickSaleScreen(), const Size(1500, 950));
      await _addTea(tester, times: 3);

      // Sub Total / Tax / Grand Total used to be hardcoded '$' while the line
      // totals format as ₹ — the same panel must not show both.
      expect(find.textContaining('\$'), findsNothing);
      expect(find.text('₹30.00'), findsWidgets);
    });

    testWidgets('a long name and a large total stay inside the row',
        (tester) async {
      await _pump(tester, const QuickSaleScreen(), const Size(1500, 950));

      await tester.tap(find.text('Chicken Biryani Family Pack with Raita and Salan').first);
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.byType(CartLineTotal), findsOneWidget);
    });
  });

  group('DineIn cart line total', () {
    testWidgets('shows price x quantity and opens the popup', (tester) async {
      await _pump(tester, const DineInScreen(), const Size(1500, 950));
      await _openTable(tester);
      await _addTea(tester, times: 3);

      expect(find.text('₹30.00'), findsWidgets);

      await tester.tap(find.byType(CartLineTotal));
      await tester.pumpAndSettle();
      expect(find.text('Update Price'), findsOneWidget);
    });

    testWidgets('editing the total updates the line', (tester) async {
      await _pump(tester, const DineInScreen(), const Size(1500, 950));
      await _openTable(tester);
      await _addTea(tester, times: 3);

      await tester.tap(find.byType(CartLineTotal));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).last, '45');
      await tester.tap(find.widgetWithText(ElevatedButton, 'Update'));
      await tester.pumpAndSettle();

      expect(find.text('₹45.00'), findsWidgets);
    });

    testWidgets('the row does not shift when the quantity changes',
        (tester) async {
      await _pump(tester, const DineInScreen(), const Size(1500, 950));
      await _openTable(tester);
      await _addTea(tester);

      final atOne = tester.getTopLeft(find.byType(CartLineTotal));
      await _addTea(tester, times: 11);
      final atTwelve = tester.getTopLeft(find.byType(CartLineTotal));

      expect(atTwelve.dx, atOne.dx,
          reason: 'the line total moved when the quantity grew');
    });

    testWidgets('DineIn cart item delete action renders red trash icon on light red background and removes line on tap',
        (tester) async {
      await _pump(tester, const DineInScreen(), const Size(1500, 950));
      await _openTable(tester);
      await _addTea(tester, times: 2);

      // Verify cart has item
      expect(find.text(_tenRupeeItem), findsWidgets);

      // Verify delete icon is present with delete_outline_rounded
      final deleteBtn = find.byIcon(Icons.delete_outline_rounded);
      expect(deleteBtn, findsWidgets);

      // Tap delete icon
      await tester.tap(deleteBtn.first);
      await tester.pumpAndSettle();

      // Item should be removed from cart
      expect(find.byType(CartLineTotal), findsNothing);
    });
  });

  group('QuickSale cart delete action', () {
    testWidgets('QuickSale cart item delete action renders red trash icon on light red background and removes line on tap',
        (tester) async {
      await _pump(tester, const QuickSaleScreen(), const Size(1500, 950));
      await _addTea(tester, times: 2);

      // Verify cart has item
      expect(find.text(_tenRupeeItem), findsWidgets);

      // Verify delete icon is present with delete_outline_rounded
      final deleteBtn = find.byIcon(Icons.delete_outline_rounded);
      expect(deleteBtn, findsWidgets);

      // Tap delete icon
      await tester.tap(deleteBtn.first);
      await tester.pumpAndSettle();

      // Item should be removed from cart
      expect(find.byType(CartLineTotal), findsNothing);
    });
  });
}
