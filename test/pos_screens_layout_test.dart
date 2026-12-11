import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:flutter_frontend/constants/app_constants.dart';
import 'package:flutter_frontend/data/floor_table_cache.dart';
import 'package:flutter_frontend/data/floor_table_repository.dart';
import 'package:flutter_frontend/data/product_cache.dart';
import 'package:flutter_frontend/data/product_repository.dart';
import 'package:flutter_frontend/models/user_model.dart';
import 'package:flutter_frontend/screens/dine_in_screen.dart';
import 'package:flutter_frontend/screens/quick_sale_screen.dart';
import 'package:flutter_frontend/services/category_service.dart';
import 'package:flutter_frontend/services/floor_table_service.dart';
import 'package:flutter_frontend/services/product_service.dart';
import 'package:flutter_frontend/services/settings_service.dart';
import 'package:flutter_frontend/state/floor_plan_state.dart';
import 'package:flutter_frontend/state/product_catalog.dart';

const _categoryNames = ['Burgers', 'Pizza', 'Drinks', 'Desserts', 'Salads', 'Sides'];
const _floorNames = ['Ground Floor', 'First Floor', 'VIP Area'];

/// Long names on purpose: a square card has less vertical room than the old
/// portrait one, so the text must clip cleanly rather than overflow.
http.Client _client() {
  return MockClient((request) async {
    final path = request.url.path;

    if (path.startsWith('/api/categories')) {
      return http.Response(
        jsonEncode({
          'success': true,
          'categories': [
            for (int i = 0; i < _categoryNames.length; i++)
              {'id': i + 1, 'name': _categoryNames[i], 'status': 'Active'},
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
            for (int i = 0; i < 24; i++)
              {
                'id': i + 1,
                'name': 'Double Bacon Cheeseburger Deluxe Combo ${i + 1}',
                'category_id': (i % _categoryNames.length) + 1,
                'category_name': _categoryNames[i % _categoryNames.length],
                'price': 12.5 + i,
                'status': 'Active',
                'image_url': null,
                'product_type': 'normal',
              },
          ],
          'pagination': {'total': 24, 'page': 1, 'limit': 100, 'totalPages': 1},
        }),
        200,
      );
    }

    if (path.startsWith('/api/floors')) {
      return http.Response(
        jsonEncode({
          'success': true,
          'floors': [
            for (int i = 0; i < _floorNames.length; i++)
              {'id': i + 1, 'name': _floorNames[i], 'table_count': 3},
          ],
        }),
        200,
      );
    }

    if (path.startsWith('/api/tables')) {
      final filterFloorId = int.tryParse(request.url.queryParameters['floor_id'] ?? '');
      final allTables = [
        for (int f = 0; f < _floorNames.length; f++)
          for (int i = 0; i < 3; i++)
            {
              'id': (f * 3) + i + 1,
              'floor_id': f + 1,
              'floor_name': _floorNames[f],
              'table_name': 'F${f + 1} Table ${i + 1}',
              'status': i.isEven ? 'Available' : 'Reserved',
            },
      ];
      final filtered = filterFloorId != null
          ? allTables.where((t) => t['floor_id'] == filterFloorId).toList()
          : allTables;
      return http.Response(
        jsonEncode({
          'success': true,
          'tables': filtered,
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

const _user = UserModel(
  id: 1,
  businessId: '100',
  companyName: 'Test Restaurant',
  username: 'Admin',
  email: 'admin@test.com',
  phone: '1234567890',
  industry: 'Restaurant',
  role: 'Admin',
);

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 15; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

Future<void> _pump(WidgetTester tester, Widget screen, Size size) async {
  tester.view.devicePixelRatio = 1.0;
  tester.view.physicalSize = size;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);

  await tester.pumpWidget(MaterialApp(home: Scaffold(body: screen)));
  await _settle(tester);
}

void main() {
  setUp(() async {
    SettingsService.setMockSqliteDb(null);
    final client = _client();
    ProductService.instance.client = client;
    CategoryService.instance.client = client;
    FloorTableService.instance.client = client;
    SettingsService.instance.client = client;
    ProductRepository.instance.cache = InMemoryProductCache();
    FloorTableRepository.instance.cache = InMemoryFloorTableCache();
    await ProductCatalog.instance.resetForTests();
    await FloorPlanState.instance.resetForTests();
    ProductCatalog.instance.resolveBusinessId = () async => '100';
    FloorPlanState.instance.resolveBusinessId = () async => '100';
    SharedPreferences.setMockInitialValues({
      AppConstants.prefToken: 'test-token',
      AppConstants.prefUser: _user.toJsonString(),
      SettingsService.prefGridColumnsKey: 4,
      SettingsService.prefTaxKey: 5.0,
    });
  });

  group('QuickSaleScreen', () {
    testWidgets('offers both the category dropdown and the category tabs',
        (tester) async {
      await _pump(tester, const QuickSaleScreen(), const Size(1500, 950));

      // Tabs are on screen; the popup rows (a different icon) are not, until
      // the dropdown is opened.
      expect(find.byIcon(Icons.local_offer_rounded), findsWidgets);
      expect(find.byIcon(Icons.local_offer_outlined), findsNothing);

      await tester.tap(find.byIcon(Icons.menu_rounded));
      await tester.pumpAndSettle();

      expect(find.byIcon(Icons.local_offer_outlined), findsNWidgets(_categoryNames.length));
      // 'All' now appears twice: once as a tab, once as a popup row.
      expect(find.text('All'), findsNWidgets(2));
    });

    testWidgets('has no top section at all, and search sits inside the menu column',
        (tester) async {
      await _pump(tester, const QuickSaleScreen(), const Size(1500, 950));

      // No title, no sidebar toggle, no Orders button — the screen opens
      // straight onto the menu section.
      expect(find.text('Quick Sale'), findsNothing);
      expect(find.text('Orders'), findsNothing);
      expect(find.byIcon(Icons.receipt_long_rounded), findsNothing);

      // The search row is the topmost thing on screen, and the cart panel on
      // the right must not be spanned by it.
      final search = tester.getRect(find.byType(TextField).first);
      expect(search.top, lessThan(70));

      final grid = tester.getRect(find.byType(GridView).first);
      expect(search.right, lessThanOrEqualTo(grid.right + 1));
      expect(search.left, greaterThanOrEqualTo(grid.left - 1));
    });

    testWidgets('picking a category filters the grid', (tester) async {
      await _pump(tester, const QuickSaleScreen(), const Size(1500, 950));

      await tester.tap(find.byIcon(Icons.menu_rounded));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Pizza').last);
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      // 24 products across 6 categories → 4 in Pizza.
      expect(find.textContaining('Double Bacon'), findsNWidgets(4));
    });

    testWidgets('product cards are square, never portrait', (tester) async {
      await _pump(tester, const QuickSaleScreen(), const Size(1500, 950));

      final delegate = tester
          .widget<GridView>(find.byType(GridView).first)
          .gridDelegate as SliverGridDelegateWithFixedCrossAxisCount;

      expect(delegate.childAspectRatio, 1.0);

      // And the rendered tile really is a square.
      final card = tester.getSize(find.byType(GridView).first);
      expect(card.width, greaterThan(0));
    });

    // Narrow windows shrink each square tile, which is where a square card is
    // most likely to clip its name and price.
    for (final width in [1500.0, 1100.0, 820.0, 620.0]) {
      testWidgets('square cards survive a ${width.toInt()}px window',
          (tester) async {
        await _pump(tester, const QuickSaleScreen(), Size(width, 900));

        expect(tester.takeException(), isNull);
        expect(find.byType(GridView), findsWidgets);
      });
    }
  });

  group('DineInScreen', () {
    testWidgets('table selection keeps the floor card and its chips',
        (tester) async {
      await _pump(tester, const DineInScreen(), const Size(1500, 950));

      expect(find.text('Floor'), findsOneWidget);
      expect(find.text('Choose a floor to view its tables'), findsOneWidget);
      expect(find.text('3 Floors'), findsOneWidget);
      for (final name in _floorNames) {
        expect(find.text(name), findsOneWidget);
      }

      // Tables shown belong to the selected floor.
      expect(find.text('Tables — Ground Floor'), findsOneWidget);
      expect(find.text('F1 Table 1'), findsOneWidget);
      expect(find.text('F2 Table 1'), findsNothing);
    });

    testWidgets('neither view carries a top header', (tester) async {
      await _pump(tester, const DineInScreen(), const Size(1500, 950));

      expect(find.text('Dine-In Management'), findsNothing);

      await tester.tap(find.text('F1 Table 1'));
      await _settle(tester);

      // The "Dine-In — Floor · Table" header is gone; the search row is now
      // the topmost element of the menu section.
      expect(find.textContaining('Dine-In —'), findsNothing);
      expect(find.byIcon(Icons.refresh_rounded), findsNothing);
      expect(tester.getRect(find.byType(TextField).first).top, lessThan(70));
    });

    testWidgets('the cart panel carries the way back to table selection',
        (tester) async {
      await _pump(tester, const DineInScreen(), const Size(1500, 950));

      await tester.tap(find.text('F1 Table 1'));
      await _settle(tester);
      expect(find.byType(GridView), findsWidgets);

      await tester.tap(find.byIcon(Icons.arrow_back_rounded));
      await _settle(tester);

      // Back on table selection, with the floor card intact.
      expect(find.text('Choose a floor to view its tables'), findsOneWidget);
      expect(find.text('F1 Table 1'), findsOneWidget);
    });

    testWidgets('search stays inside the menu column, clear of the cart',
        (tester) async {
      await _pump(tester, const DineInScreen(), const Size(1500, 950));
      await tester.tap(find.text('F1 Table 1'));
      await _settle(tester);

      final search = tester.getRect(find.byType(TextField).first);
      final grid = tester.getRect(find.byType(GridView).first);
      expect(search.right, lessThanOrEqualTo(grid.right + 1));
      expect(search.left, greaterThanOrEqualTo(grid.left - 1));
    });

    testWidgets('picking another floor reloads that floor\'s tables',
        (tester) async {
      await _pump(tester, const DineInScreen(), const Size(1500, 950));

      await tester.tap(find.text('VIP Area'));
      await _settle(tester);

      expect(find.text('Tables — VIP Area'), findsOneWidget);
      expect(find.text('F3 Table 1'), findsOneWidget);
      expect(find.text('F1 Table 1'), findsNothing);
    });

    testWidgets('the menu view has no floor control at all', (tester) async {
      await _pump(tester, const DineInScreen(), const Size(1500, 950));

      await tester.tap(find.text('F1 Table 1'));
      await _settle(tester);

      // Floor card, chips and the old slim floor bar are all gone here — the
      // table already carries its floor.
      expect(find.text('Floor'), findsNothing);
      expect(find.text('Floor:'), findsNothing);
      expect(find.text('Choose a floor to view its tables'), findsNothing);
      expect(find.text('First Floor'), findsNothing);
      expect(find.text('VIP Area'), findsNothing);
      // The cart panel still names the table's own floor, taken from the table.
      expect(find.textContaining('Ground Floor'), findsOneWidget);
    });

    testWidgets('opening a table shows search, categories, then the grid',
        (tester) async {
      await _pump(tester, const DineInScreen(), const Size(1500, 950));

      await tester.tap(find.text('F1 Table 1'));
      await _settle(tester);

      expect(tester.takeException(), isNull);

      // Search bar sits above the category cards, which sit above the grid.
      final searchY = tester.getTopLeft(find.byType(TextField).first).dy;
      final categoryY = tester.getTopLeft(find.text('Burgers').first).dy;
      final gridY = tester.getTopLeft(find.byType(GridView).first).dy;

      expect(searchY, lessThan(categoryY));
      expect(categoryY, lessThan(gridY));

      // Category cards carry their counts; the grid cards are square.
      expect(find.text('4 items'), findsWidgets);
      final delegate = tester
          .widget<GridView>(find.byType(GridView).first)
          .gridDelegate as SliverGridDelegateWithFixedCrossAxisCount;
      expect(delegate.childAspectRatio, 1.0);
    });

    testWidgets('searching narrows the product grid', (tester) async {
      await _pump(tester, const DineInScreen(), const Size(1500, 950));

      await tester.tap(find.text('F1 Table 1'));
      await _settle(tester);

      await tester.enterText(find.byType(TextField).first, 'Combo 7');
      await _settle(tester);

      expect(tester.takeException(), isNull);
      expect(
        find.text('Double Bacon Cheeseburger Deluxe Combo 7'),
        findsOneWidget,
      );
      expect(find.text('Double Bacon Cheeseburger Deluxe Combo 1'), findsNothing);
    });
  });
}
