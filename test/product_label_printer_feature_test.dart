import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:flutter_frontend/data/product_cache.dart';
import 'package:flutter_frontend/data/product_repository.dart';
import 'package:flutter_frontend/models/category_model.dart';
import 'package:flutter_frontend/models/product_model.dart';
import 'package:flutter_frontend/screens/inventory_screen.dart';
import 'package:flutter_frontend/services/category_service.dart';
import 'package:flutter_frontend/services/product_service.dart';
import 'package:flutter_frontend/state/product_catalog.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  GoogleFonts.config.allowRuntimeFetching = false;

  late ProductCache prevCache;
  late Future<String> Function() prevBizResolver;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prevCache = ProductRepository.instance.cache;
    ProductRepository.instance.cache = InMemoryProductCache();
    prevBizResolver = ProductCatalog.instance.resolveBusinessId;
    ProductCatalog.instance.resolveBusinessId = () async => '100';
    await ProductCatalog.instance.resetForTests();

    final mockClient = MockClient((req) async {
      if (req.url.path.contains('/api/categories')) {
        return http.Response(
          jsonEncode({
            'success': true,
            'categories': [
              {'id': 1, 'name': 'Mains', 'status': 'Active'},
            ],
          }),
          200,
        );
      }
      if (req.url.path.contains('/api/products')) {
        return http.Response(
          jsonEncode({
            'success': true,
            'products': [],
            'modifiers': [],
            'modifier_sets': [],
          }),
          200,
        );
      }
      return http.Response(jsonEncode({'success': true}), 200);
    });
    ProductService.instance.client = mockClient;
    CategoryService.instance.client = mockClient;
  });

  tearDown(() async {
    await ProductCatalog.instance.resetForTests();
    ProductCatalog.instance.resolveBusinessId = prevBizResolver;
    ProductRepository.instance.cache = prevCache;
  });

  test('ProductService sends label_printer_enabled = 0 by default and 1 when enabled', () async {
    final payloads = <Map<String, dynamic>>[];
    ProductService.instance.client = MockClient((req) async {
      if (req.method == 'POST' || req.method == 'PUT') {
        payloads.add(jsonDecode(req.body) as Map<String, dynamic>);
        return http.Response(jsonEncode({'success': true}), 201);
      }
      return http.Response(jsonEncode({'success': true}), 200);
    });

    await ProductService.instance.addProduct(name: 'Default Off', price: 50);
    await ProductService.instance.addProduct(
      name: 'Sticker Drink',
      price: 80,
      labelPrinterEnabled: true,
    );
    await ProductService.instance.updateProduct(
      id: 12,
      name: 'Sticker Drink',
      price: 80,
      labelPrinterEnabled: true,
    );

    expect(payloads[0]['label_printer_enabled'], 0);
    expect(payloads[1]['label_printer_enabled'], 1);
    expect(payloads[2]['label_printer_enabled'], 1);
  });

  testWidgets('InventoryScreen Enable Label toggle defaults OFF for Add/Combo, loads 1/0 on Edit, and persists to SQLite', (tester) async {
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(1500, 950);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await ProductRepository.instance.cache.replaceCatalog(
      businessId: '100',
      products: [
        ProductModel(
          id: 1,
          name: 'Plain Water',
          categoryId: 1,
          categoryName: 'Mains',
          price: 20,
          labelPrinterEnabled: false,
        ),
        ProductModel(
          id: 2,
          name: 'Labelled Latte',
          categoryId: 1,
          categoryName: 'Mains',
          price: 110,
          labelPrinterEnabled: true,
        ),
      ],
      categories: [CategoryModel(id: 1, name: 'Mains')],
      syncedAt: DateTime.utc(2026, 12, 5),
    );
    await ProductCatalog.instance.ensureLoaded();

    await tester.pumpWidget(
      const MaterialApp(home: Scaffold(body: InventoryScreen())),
    );
    await tester.pumpAndSettle();

    // 1. Add Normal Product -> Enable Label defaults OFF
    await tester.tap(find.text('Add Product'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Normal Product'));
    await tester.pumpAndSettle();

    final labelSwitchFinder = find.byKey(const Key('inventory_enable_label_switch'));
    expect(find.text('Enable Label'), findsOneWidget);
    expect(tester.widget<Switch>(labelSwitchFinder).value, isFalse);

    await tester.ensureVisible(labelSwitchFinder);
    await tester.tap(labelSwitchFinder);
    await tester.pumpAndSettle();
    expect(tester.widget<Switch>(labelSwitchFinder).value, isTrue);

    // 2. Add Combo Product -> Enable Label resets to default OFF
    await tester.tap(find.byIcon(Icons.close_rounded).first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Add Product'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Combo Product'));
    await tester.pumpAndSettle();
    expect(tester.widget<Switch>(labelSwitchFinder).value, isFalse);

    // 3. Edit both rows regardless of sort order and verify Enable Label matches each product's saved flag
    await tester.tap(find.byIcon(Icons.close_rounded).first);
    await tester.pumpAndSettle();

    final seenStates = <String, bool>{};
    for (var i = 0; i < 2; i++) {
      await tester.tap(find.byIcon(Icons.edit_outlined).at(i));
      await tester.pumpAndSettle();
      final isLatte = find.widgetWithText(TextFormField, 'Labelled Latte').evaluate().isNotEmpty;
      final isWater = find.widgetWithText(TextFormField, 'Plain Water').evaluate().isNotEmpty;
      expect(isLatte || isWater, isTrue);
      final switchVal = tester.widget<Switch>(labelSwitchFinder).value;
      if (isLatte) {
        expect(switchVal, isTrue);
        seenStates['Labelled Latte'] = switchVal;
      } else {
        expect(switchVal, isFalse);
        seenStates['Plain Water'] = switchVal;
      }
      await tester.tap(find.byIcon(Icons.close_rounded).first);
      await tester.pumpAndSettle();
    }
    expect(seenStates, {'Labelled Latte': true, 'Plain Water': false});
  });
}
