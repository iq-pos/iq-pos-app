import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:flutter_frontend/constants/app_constants.dart';
import 'package:flutter_frontend/constants/pos_sections.dart';
import 'package:flutter_frontend/data/floor_table_cache.dart';
import 'package:flutter_frontend/data/floor_table_repository.dart';
import 'package:flutter_frontend/data/product_cache.dart';
import 'package:flutter_frontend/data/product_repository.dart';
import 'package:flutter_frontend/models/product_model.dart';
import 'package:flutter_frontend/models/user_model.dart';
import 'package:flutter_frontend/screens/dine_in_screen.dart';
import 'package:flutter_frontend/screens/quick_sale_screen.dart';
import 'package:flutter_frontend/services/category_service.dart';
import 'package:flutter_frontend/services/floor_table_service.dart';
import 'package:flutter_frontend/services/image_sync_service.dart';
import 'package:flutter_frontend/services/product_service.dart';
import 'package:flutter_frontend/services/settings_service.dart';
import 'package:flutter_frontend/state/floor_plan_state.dart';
import 'package:flutter_frontend/state/product_catalog.dart';
import 'package:flutter_frontend/widgets/app_header.dart';
import 'package:flutter_frontend/widgets/refresh_products_button.dart';

// ══════════════════════════════════════════════════════
//  The header and both ordering screens over one catalogue — the combination
//  the POS actually runs, and the one no other test covers. `app_header_test`
//  pumps the header alone and `pos_screens_layout_test` pumps each screen
//  alone, so nothing until now exercised a screen mounting *while* the header
//  is listening to the same catalogue.
// ══════════════════════════════════════════════════════

const _user = UserModel(
  id: 1,
  businessId: '100',
  companyName: 'Chili Restaurant',
  username: 'Sarah Jenkins',
  email: 'sarah@chili.test',
  phone: '9876543210',
  industry: 'Restaurant',
  role: 'Admin',
);

/// Every product request the fake server saw. The point of most of this file
/// is how short this list stays.
late List<Uri> _productRequests;
late String _dishName;

http.Client _client() {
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
      _productRequests.add(request.url);
      return http.Response(
        jsonEncode({
          'success': true,
          'products': [
            {
              'id': 1,
              'name': _dishName,
              'price': 9.5,
              'status': 'Active',
              'stock_status': 'InStock',
              'category_id': 1,
              'category_name': 'Starters',
              'product_type': 'normal',
            },
          ],
          'pagination': {'total': 1, 'page': 1, 'limit': 500, 'totalPages': 1},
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
          'settings': {
            'tax_percentage': '5.0',
            'product_grid_columns': 4,
            'show_product_images': true,
          },
        }),
        200,
      );
    }

    return http.Response('{"success":false}', 404);
  });
}

/// Pumps a fixed number of frames rather than `pumpAndSettle`.
///
/// The header carries a live clock and a Refresh button that spins while a sync
/// runs — both indefinite, and `pumpAndSettle` waits for a tree with *no*
/// pending frames, which one of those two never gives it. Explicit pumps are
/// the documented way round that, and 30 frames of fake time is far more than
/// the mocked server needs.
Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 30; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

/// The shell as `MainScreen` builds it: the fixed header above whichever
/// section is showing.
Future<void> _pumpShell(WidgetTester tester, Widget section) async {
  tester.view.devicePixelRatio = 1.0;
  tester.view.physicalSize = const Size(1500, 950);
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);

  await tester.pumpWidget(
    MaterialApp(
      routes: {'/login': (_) => const Scaffold(body: Text('LOGIN'))},
      home: Scaffold(
        body: Column(
          children: [
            AppHeader(
              activeSection: PosSection.quickSale,
              onSectionSelected: (_) {},
            ),
            Expanded(child: section),
          ],
        ),
      ),
    ),
  );
  await _settle(tester);
}

void main() {
  setUp(() async {
    SettingsService.setMockSqliteDb(null);
    _productRequests = [];
    _dishName = 'Paneer Tikka';

    final client = _client();
    ProductService.instance.client = client;
    CategoryService.instance.client = client;
    FloorTableService.instance.client = client;
    SettingsService.instance.client = client;
    ProductRepository.instance.cache = InMemoryProductCache();
    FloorTableRepository.instance.cache = InMemoryFloorTableCache();

    SharedPreferences.setMockInitialValues({
      AppConstants.prefToken: 'test-token',
      AppConstants.prefUser: _user.toJsonString(),
      SettingsService.prefGridColumnsKey: 4,
      SettingsService.prefTaxKey: 5.0,
    });

    ImageSyncService.setImagesDirPath(
      Directory.systemTemp.createTempSync('img_test').path,
    );
    await ProductCatalog.instance.resetForTests();
    await FloorPlanState.instance.resetForTests();
    ProductCatalog.instance.resolveBusinessId = () async => '100';
    FloorPlanState.instance.resolveBusinessId = () async => '100';
  });

  testWidgets('a screen mounting under the header raises no build error',
      (tester) async {
    await _pumpShell(tester, const QuickSaleScreen());

    // The screen asks the catalogue to load from `initState`, which notifies
    // the header's Refresh button while the frame is still building.
    expect(tester.takeException(), isNull);
    expect(find.byType(RefreshProductsButton), findsOneWidget);
    expect(find.text('Paneer Tikka'), findsWidgets);
  });

  testWidgets('walking Quick Sale → Dine-In → Quick Sale downloads once',
      (tester) async {
    await _pumpShell(tester, const QuickSaleScreen());
    expect(_productRequests, hasLength(1));
    expect(find.text('Paneer Tikka'), findsWidgets);

    // The server's answer changes underneath. Navigation must not pick it up —
    // only a Refresh may, which is the whole point of a cached catalogue.
    _dishName = 'Something Else';

    await _pumpShell(tester, const DineInScreen());
    await tester.tap(find.text('T1'));
    await _settle(tester);
    expect(find.text('Paneer Tikka'), findsWidgets);

    await _pumpShell(tester, const QuickSaleScreen());
    expect(find.text('Paneer Tikka'), findsWidgets);

    expect(_productRequests, hasLength(1));
  });

  testWidgets('the header Refresh updates the screen underneath it',
      (tester) async {
    await _pumpShell(tester, const QuickSaleScreen());
    expect(find.text('Paneer Tikka'), findsWidgets);

    _dishName = 'Chef Special';
    await tester.tap(find.byType(RefreshProductsButton));
    await _settle(tester);

    // Forced a request, and the grid behind the button followed it.
    expect(_productRequests, hasLength(2));
    expect(find.text('Chef Special'), findsWidgets);
    expect(find.text('Paneer Tikka'), findsNothing);
  });

  testWidgets('an Inventory edit reaches the open grid without a request',
      (tester) async {
    await _pumpShell(tester, const QuickSaleScreen());
    expect(find.text('Paneer Tikka'), findsWidgets);
    expect(_productRequests, hasLength(1));

    // What Inventory does after the server confirms a save: hand the catalogue
    // the row that came back. No form driving here — the point under test is
    // that one product write reaches the grid, not how the drawer is filled in.
    await ProductCatalog.instance.saveProduct(
      ProductModel.fromJson({
        'id': 1,
        'name': 'Paneer Tikka Masala',
        'price': 11.0,
        'status': 'Active',
        'stock_status': 'InStock',
        'category_id': 1,
        'category_name': 'Starters',
        'product_type': 'normal',
      }),
    );
    await _settle(tester);

    expect(find.text('Paneer Tikka Masala'), findsWidgets);
    expect(find.text('Paneer Tikka'), findsNothing);
    // The edit cost nothing: no re-download to learn about one renamed dish.
    expect(_productRequests, hasLength(1));
  });

  testWidgets('an Inventory delete removes the card from the open grid',
      (tester) async {
    await _pumpShell(tester, const QuickSaleScreen());
    expect(find.text('Paneer Tikka'), findsWidgets);

    await ProductCatalog.instance.removeProduct(1);
    await _settle(tester);

    expect(find.text('Paneer Tikka'), findsNothing);
    expect(_productRequests, hasLength(1));
  });

  testWidgets('Dine-In sees a refresh made from Quick Sale', (tester) async {
    await _pumpShell(tester, const QuickSaleScreen());

    _dishName = 'Chef Special';
    await tester.tap(find.byType(RefreshProductsButton));
    await _settle(tester);

    await _pumpShell(tester, const DineInScreen());
    await tester.tap(find.text('T1'));
    await _settle(tester);

    // Still two requests: Dine-In read the catalogue Quick Sale refreshed.
    expect(_productRequests, hasLength(2));
    expect(find.text('Chef Special'), findsWidgets);
  });
}
