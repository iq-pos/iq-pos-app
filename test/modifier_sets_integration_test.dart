@TestOn('vm')
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:flutter_frontend/constants/app_constants.dart';
import 'package:flutter_frontend/data/product_cache.dart';
import 'package:flutter_frontend/data/product_cache_sqlite.dart';
import 'package:flutter_frontend/data/product_repository.dart';
import 'package:flutter_frontend/models/category_model.dart';
import 'package:flutter_frontend/models/modifier_model.dart';
import 'package:flutter_frontend/models/product_model.dart';
import 'package:flutter_frontend/models/receipt_model.dart';
import 'package:flutter_frontend/models/terminal_model.dart';
import 'package:flutter_frontend/printing/esc_pos.dart';
import 'package:flutter_frontend/screens/inventory_screen.dart';
import 'package:flutter_frontend/services/category_service.dart';
import 'package:flutter_frontend/services/image_sync_service.dart';
import 'package:flutter_frontend/services/product_service.dart';
import 'package:flutter_frontend/services/terminal_service.dart';
import 'package:flutter_frontend/state/product_catalog.dart';
import 'package:flutter_frontend/utils/cart_signature.dart';
import 'package:flutter_frontend/utils/currency.dart';
import 'package:flutter_frontend/widgets/modifier_selection_dialogs.dart';
import 'package:flutter_frontend/widgets/product_sync_required_dialog.dart';

ProductModel _normalProduct(int id, String name, double price) {
  return ProductModel(
    id: id,
    name: name,
    sku: 'SKU-$id',
    price: price,
    categoryId: 1,
    categoryName: 'Mains',
    productType: 'normal',
    status: 'Active',
  );
}

void main() {
  late Directory dbDir;

  setUpAll(() {
    GoogleFonts.config.allowRuntimeFetching = false;
  });

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    dbDir = Directory.systemTemp.createTempSync('modset_integ_test_');
    SqliteProductCache.directoryOverride = dbDir.path;
  });

  tearDown(() {
    SqliteProductCache.directoryOverride = null;
    try {
      dbDir.deleteSync(recursive: true);
    } catch (_) {}
  });

  test('SQLite v7 persists modifiers, modifier sets & mappings and handles delta upserts', () async {
    const biz = '100';
    final cache = SqliteProductCache();
    await cache.open();

    final burger = _normalProduct(10, 'Classic Burger', 10.0);
    final fries = _normalProduct(11, 'Regular Fries', 4.0);
    final combo = ProductModel(
      id: 12,
      name: 'Burger Combo',
      sku: 'CMB-12',
      price: 13.0,
      categoryId: 1,
      categoryName: 'Mains',
      productType: 'combo',
      comboItems: [burger, fries],
    );

    const mCheese = ModifierModel(id: 101, businessId: biz, name: 'Extra Cheese', price: 2.0, status: 'Active');
    const mPatty = ModifierModel(id: 102, businessId: biz, name: 'Extra Patty', price: 3.0, status: 'Active');
    const mBacon = ModifierModel(id: 103, businessId: biz, name: 'Smoked Bacon', price: 2.5, status: 'Inactive');

    const set1 = ModifierSetModel(
      id: 201,
      businessId: biz,
      name: 'Burger Add-ons',
      minSelection: 1,
      maxSelection: 3,
      status: 'Active',
      displayOrder: 0,
      productIds: [10],
      modifierIds: [101, 102, 103],
    );

    await cache.replaceCatalog(
      businessId: biz,
      products: [burger, fries, combo],
      categories: [CategoryModel(id: 1, name: 'Mains')],
      modifiers: [mCheese, mPatty, mBacon],
      modifierSets: [set1],
      syncedAt: DateTime.utc(2026, 11, 29, 10, 0),
    );

    final readBack = await cache.read(biz);
    expect(readBack.products.length, 3);
    expect(readBack.modifiers.length, 3);
    expect(readBack.modifierSets.length, 1);

    final readSet = readBack.modifierSets.first;
    expect(readSet.name, 'Burger Add-ons');
    expect(readSet.minSelection, 1);
    expect(readSet.maxSelection, 3);
    expect(readSet.productIds, [10]);
    expect(readSet.modifierIds, [101, 102, 103]);

    // Delta upsert: link fries (11) as well and rename modifier 101
    await cache.upsertModifiers(biz, [
      const ModifierModel(id: 101, businessId: biz, name: 'Aged Cheddar', price: 2.5, status: 'Active'),
    ]);
    await cache.upsertModifierSets(biz, [
      const ModifierSetModel(
        id: 201,
        businessId: biz,
        name: 'Updated Add-ons',
        minSelection: 0,
        maxSelection: 4,
        status: 'Active',
        productIds: [10, 11],
        modifierIds: [101, 102],
      ),
    ]);

    final afterDelta = await cache.read(biz);
    expect(afterDelta.modifiers.firstWhere((m) => m.id == 101).name, 'Aged Cheddar');
    expect(afterDelta.modifierSets.first.productIds, [10, 11]);
    expect(afterDelta.modifierSets.first.maxSelection, 4);

    // Delete modifier set and confirm clean removal
    await cache.removeModifierSets(biz, [201]);
    final afterRemove = await cache.read(biz);
    expect(afterRemove.modifierSets, isEmpty);
  });

  test('ProductCatalog filters inactive sets/modifiers and cartSignatureV2 distinguishes modifier qty', () {
    final p1 = _normalProduct(10, 'Classic Burger', 10.0);
    final setActive = ModifierSetModel(
      id: 1,
      name: 'Burger Add-ons',
      minSelection: 1,
      maxSelection: 3,
      status: 'Active',
      productIds: const [10],
      modifierIds: const [101, 102, 103],
      inlineModifiers: const [
        ModifierModel(id: 101, name: 'Extra Cheese', price: 2.0, status: 'Active'),
        ModifierModel(id: 102, name: 'Extra Patty', price: 3.0, status: 'Active'),
        ModifierModel(id: 103, name: 'Off-season Herb', price: 1.0, status: 'Inactive'),
      ],
    );
    final setInactive = ModifierSetModel(
      id: 2,
      name: 'Inactive Set',
      minSelection: 0,
      maxSelection: 2,
      status: 'Inactive',
      productIds: const [10],
      modifierIds: const [101],
      inlineModifiers: const [
        ModifierModel(id: 101, name: 'Extra Cheese', price: 2.0, status: 'Active'),
      ],
    );

    final pWithInline = p1.copyWith(modifierSets: [setActive, setInactive]);
    // Ensure fresh catalog fallback works even without repository sync
    ProductRepository.instance.cache = InMemoryProductCache();
    ProductCatalog.instance.endSession();

    final resolved = ProductCatalog.instance.getModifierSetsForProduct(pWithInline);
    expect(resolved.length, 1);
    expect(resolved.first.name, 'Burger Add-ons');
    expect(resolved.first.modifiers.map((m) => m.name).toList(), ['Extra Cheese', 'Extra Patty']);
    expect(ProductCatalog.instance.hasCustomizationsForProduct(pWithInline), isTrue);

    final sigQty2 = cartSignatureV2(
      product: p1,
      unitPrice: 14.0,
      modifierEntries: const [
        SelectedModifierEntry(modifierSetId: 1, modifierId: 101, modifierName: 'Extra Cheese', unitPrice: 2.0, quantity: 2),
      ],
    );
    final sigQty3 = cartSignatureV2(
      product: p1,
      unitPrice: 16.0,
      modifierEntries: const [
        SelectedModifierEntry(modifierSetId: 1, modifierId: 101, modifierName: 'Extra Cheese', unitPrice: 2.0, quantity: 3),
      ],
    );
    final sigSame = cartSignatureV2(
      product: p1,
      unitPrice: 14.0,
      modifierEntries: const [
        SelectedModifierEntry(modifierSetId: 1, modifierId: 101, modifierName: 'Extra Cheese', unitPrice: 2.0, quantity: 2),
      ],
    );

    expect(sigQty2, isNot(equals(sigQty3)));
    expect(sigQty2, equals(sigSame));
  });

  testWidgets('ProductModifierSelectionDialog enforces min/max and allows same modifier up to maxSelection=3', (tester) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    final burger = _normalProduct(10, 'Classic Burger', 10.0);
    const modSet = ResolvedModifierSet(
      modifierSet: ModifierSetModel(
        id: 1,
        name: 'Burger Add-ons',
        minSelection: 1,
        maxSelection: 3,
        productIds: [10],
        modifierIds: [101, 102],
      ),
      modifiers: [
        ModifierModel(id: 101, name: 'Extra Cheese', price: 2.0),
        ModifierModel(id: 102, name: 'Extra Patty', price: 3.0),
      ],
    );

    List<SelectedModifierEntry>? dialogResult;

    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: ElevatedButton(
                onPressed: () async {
                  dialogResult = await ProductModifierSelectionDialog.show(
                    context,
                    product: burger,
                    modifierSets: const [modSet],
                    formatCurrency: formatCurrency,
                  );
                },
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();

    // Tapping Add to Cart before meeting minSelection = 1 shows validation error and keeps dialog open
    await tester.tap(find.text('Add to Cart'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Select at least 1 option(s)'), findsOneWidget);

    // Select Extra Cheese 3 times (same modifier qty = 3 up to maxSelection = 3)
    final addButtons = find.byIcon(Icons.add);
    await tester.tap(addButtons.first);
    await tester.pump();
    await tester.tap(addButtons.first);
    await tester.pump();
    await tester.tap(addButtons.first);
    await tester.pump();
    // 4th tap must be ignored once total hits maxSelection = 3
    await tester.tap(addButtons.first);
    await tester.pumpAndSettle();

    // Base ₹10.00 + 3 x ₹2.00 = ₹16.00
    expect(find.text('₹16.00'), findsOneWidget);
    expect(find.textContaining('(3/3)'), findsOneWidget);

    await tester.tap(find.text('Add to Cart'));
    await tester.pumpAndSettle();

    expect(dialogResult, isNotNull);
    expect(dialogResult!.length, 1);
    expect(dialogResult!.first.modifierName, 'Extra Cheese');
    expect(dialogResult!.first.quantity, 3);
    expect(dialogResult!.first.totalPerParentUnit, 6.0);
  });

  testWidgets('ComboModifierSelectionDialog customizes included item independently and adds price to combo', (tester) async {
    tester.view.physicalSize = const Size(1280, 960);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    final burger = _normalProduct(10, 'Classic Burger', 10.0);
    final fries = _normalProduct(11, 'Regular Fries', 4.0);
    final combo = ProductModel(
      id: 12,
      name: 'Family Burger Combo',
      sku: 'CMB-12',
      price: 15.0,
      categoryId: 1,
      productType: 'combo',
      comboItems: [burger, fries],
    );

    const modSet = ResolvedModifierSet(
      modifierSet: ModifierSetModel(
        id: 1,
        name: 'Burger Add-ons',
        minSelection: 1,
        maxSelection: 3,
        productIds: [10],
        modifierIds: [101],
      ),
      modifiers: [
        ModifierModel(id: 101, name: 'Extra Cheese', price: 2.0),
      ],
    );

    ComboSelectionResult? comboResult;

    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: ElevatedButton(
                onPressed: () async {
                  comboResult = await ComboModifierSelectionDialog.show(
                    context,
                    comboProduct: combo,
                    resolveSetsForItem: (item) =>
                        item.id == burger.id ? const [modSet] : const [],
                    formatCurrency: formatCurrency,
                  );
                },
                child: const Text('Open Combo'),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Open Combo'));
    await tester.pumpAndSettle();

    // Blocking when included Classic Burger hasn't satisfied min = 1
    await tester.tap(find.text('Add to Cart'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Select at least 1 option(s)'), findsOneWidget);

    // Add Extra Cheese x2 on Classic Burger (+₹4.00) -> Combo total ₹19.00
    final firstPlus = find.byIcon(Icons.add).first;
    await tester.tap(firstPlus);
    await tester.pump();
    await tester.tap(firstPlus);
    await tester.pumpAndSettle();

    expect(find.text('₹19.00'), findsOneWidget);

    await tester.tap(find.text('Add to Cart'));
    await tester.pumpAndSettle();

    expect(comboResult, isNotNull);
    expect(comboResult!.configs.length, 2);
    expect(comboResult!.configs[0].includedProduct.id, burger.id);
    expect(comboResult!.configs[0].selectedModifiers.first.quantity, 2);
    expect(comboResult!.configs[0].modifiersTotal, 4.0);
    expect(comboResult!.configs[1].includedProduct.id, fries.id);
    expect(comboResult!.configs[1].selectedModifiers, isEmpty);
  });

  test('ReceiptItem.fromOrderItem hydrates nested combo item modifiers from API & multiline fallback', () {
    final structuredItem = ReceiptItem.fromOrderItem({
      'id': 1,
      'product_id': 12,
      'product_name': 'Burger Combo',
      'quantity': 1,
      'price': 19.0,
      'line_total': 19.0,
      'combo_items': [
        {
          'included_product_id': 10,
          'included_product_name': 'Classic Burger',
        },
        {
          'included_product_id': 11,
          'included_product_name': 'Regular Fries',
        },
      ],
      'modifiers': [
        {
          'included_product_id': 10,
          'modifier_name': 'Extra Cheese',
          'unit_price': 2.0,
          'quantity': 2,
        },
      ],
    }, 0);

    expect(structuredItem.comboItems.length, 2);
    expect(structuredItem.comboItems[0].name, 'Classic Burger');
    expect(structuredItem.comboItems[0].modifiers.length, 1);
    expect(structuredItem.comboItems[0].modifiers.first.name, 'Extra Cheese (x2) (+₹4.00)');
    expect(structuredItem.comboItems[1].modifiers, isEmpty);
    expect(structuredItem.rawSubLines, [
      '> Classic Burger',
      '  • Extra Cheese (x2) (+₹4.00)',
      '> Regular Fries',
    ]);
  });

  test('Today Report omits product_modifier_breakdown from its Z-report summary', () {
    final summaryWithLegacyPm = {
      'shift_number': 'TODAY-2026-11-29',
      'terminal_name': 'All Terminals',
      'is_todays_report': true,
      'gross_sales': 60.0,
      'net_sales': 60.0,
      'product_modifier_breakdown': {
        'normal_products': [
          {
            'product_name': 'Classic Burger',
            'net_qty': 3,
            'base_net_total': 30.0,
            'line_net_total': 40.0,
            'modifiers': [
              {'modifier_name': 'Extra Cheese', 'qty': 5, 'total': 10.0},
            ],
          },
        ],
      },
    };

    final todayLines = buildShiftZReportLines(
      businessName: 'Test Grill',
      summary: summaryWithLegacyPm,
      isTodaysReport: true,
    ).map((l) => l.text).join('\n');

    expect(todayLines.contains('PRODUCT & MODIFIER BREAKDOWN'), isFalse);
  });

  test('ProductCatalog.refresh(forceFull: true) resolves typed List<ResolvedModifierSet> without type cast errors', () async {
    final imgDir = Directory.systemTemp.createTempSync('modset_refresh_img_');
    ImageSyncService.setImagesDirPath(imgDir.path);
    addTearDown(() {
      try {
        imgDir.deleteSync(recursive: true);
      } catch (_) {}
    });

    const term = TerminalModel(
      id: 9,
      businessId: '100',
      terminalName: 'Counter',
      terminalCode: 'POS-9',
      terminalType: 'Primary',
      status: 'Active',
    );
    SharedPreferences.setMockInitialValues({
      AppConstants.prefTerminal: term.toJsonString(),
    });
    await TerminalService.instance.loadStoredTerminal();

    final mockClient = MockClient((request) async {
      final path = request.url.path;
      if (path.endsWith('/api/categories')) {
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
      if (path.endsWith('/api/products/sync-ack')) {
        return http.Response(jsonEncode({'success': true}), 200);
      }
      if (path.endsWith('/api/modifiers/sync-bundle')) {
        return http.Response(
          jsonEncode({
            'success': true,
            'modifiers': [
              {
                'id': 101,
                'business_id': '100',
                'name': 'Extra Cheese',
                'price': 2.0,
                'status': 'Active',
              },
            ],
            'modifier_sets': [
              {
                'id': 201,
                'business_id': '100',
                'name': 'Burger Add-ons',
                'min_selection': 1,
                'max_selection': 3,
                'status': 'Active',
                'display_order': 0,
                'product_ids': [10],
                'modifier_ids': [101],
              },
            ],
          }),
          200,
        );
      }
      if (path.endsWith('/api/products')) {
        return http.Response(
          jsonEncode({
            'success': true,
            'products': [
              {
                'id': 10,
                'name': 'Classic Burger',
                'sku': 'SKU-10',
                'price': 10.0,
                'category_id': 1,
                'category_name': 'Mains',
                'product_type': 'normal',
                'status': 'Active',
              },
            ],
            'pagination': {'page': 1, 'limit': 100, 'totalPages': 1},
          }),
          200,
        );
      }
      return http.Response('{"success":false}', 404);
    });

    ProductService.instance.client = mockClient;
    CategoryService.instance.client = mockClient;
    ProductRepository.instance.cache = SqliteProductCache();
    ProductCatalog.instance.resolveBusinessId = () async => '100';
    await ProductCatalog.instance.resetForTests();

    addTearDown(() async {
      await ProductCatalog.instance.resetForTests();
      await TerminalService.instance.clearTerminal();
      ProductService.instance.client = http.Client();
      CategoryService.instance.client = http.Client();
    });

    // Simulate cold start load + manual Refresh button (`refresh(forceFull: true)`)
    await ProductCatalog.instance.ensureLoaded();
    final ok = await ProductCatalog.instance.refresh(forceFull: true);

    expect(ok, isTrue);
    expect(ProductCatalog.instance.lastError, isNull);
    final burger = ProductCatalog.instance.productById(10)!;
    final resolvedSets = ProductCatalog.instance.getModifierSetsForProduct(burger);
    expect(resolvedSets, isA<List<ResolvedModifierSet>>());
    expect(resolvedSets, hasLength(1));
    expect(resolvedSets.first.name, 'Burger Add-ons');
    expect(resolvedSets.first.modifiers.single.name, 'Extra Cheese');

    // Simulate app reopen (warm SQLite read followed by manual Refresh)
    await ProductCatalog.instance.resetForTests();
    await ProductCatalog.instance.ensureLoaded();
    final okAfterReopen = await ProductCatalog.instance.refresh(forceFull: true);
    expect(okAfterReopen, isTrue);
    final setsAfterReopen = ProductCatalog.instance.getModifierSetsForProduct(burger);
    expect(setsAfterReopen, hasLength(1));
  });

  testWidgets('InventoryScreen 3-way toggle hides Category outside Products and supports Add Modifier & Add Modifier Set CRUD', (tester) async {
    tester.view.physicalSize = const Size(1400, 960);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    const term = TerminalModel(
      id: 5,
      businessId: '100',
      terminalName: 'Counter',
      terminalCode: 'POS-5',
      terminalType: 'Primary',
      status: 'Active',
    );
    SharedPreferences.setMockInitialValues({
      AppConstants.prefTerminal: term.toJsonString(),
    });
    await TerminalService.instance.loadStoredTerminal();

    final createdModifiers = <Map<String, dynamic>>[];
    final createdSets = <Map<String, dynamic>>[];
    final deletedPaths = <String>[];

    final mockClient = MockClient((request) async {
      final path = request.url.path;
      if (request.method == 'POST' && path.endsWith('/api/modifiers')) {
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        final created = {
          'id': 301,
          'business_id': '100',
          'name': body['name'],
          'price': body['price'],
          'status': body['status'] ?? 'Active',
        };
        createdModifiers.add(created);
        return http.Response(
          jsonEncode({'success': true, 'modifier': created}),
          201,
        );
      }
      if (request.method == 'POST' && path.endsWith('/api/modifier-sets')) {
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        final created = {
          'id': 401,
          'business_id': '100',
          'name': body['name'],
          'min_selection': body['min_selection'],
          'max_selection': body['max_selection'],
          'status': body['status'] ?? 'Active',
          'product_ids': body['product_ids'] ?? [],
          'modifier_ids': body['modifier_ids'] ?? [],
        };
        createdSets.add(created);
        return http.Response(
          jsonEncode({'success': true, 'modifier_set': created}),
          201,
        );
      }
      if (request.method == 'DELETE') {
        deletedPaths.add(path);
        return http.Response(jsonEncode({'success': true}), 200);
      }
      return http.Response('{"success":false}', 404);
    });

    ProductService.instance.client = mockClient;
    final memCache = InMemoryProductCache();
    ProductRepository.instance.cache = memCache;
    ProductCatalog.instance.resolveBusinessId = () async => '100';
    await ProductCatalog.instance.resetForTests();
    await memCache.replaceCatalog(
      businessId: '100',
      products: [
        _normalProduct(10, 'Classic Burger', 10.0),
      ],
      categories: [CategoryModel(id: 1, name: 'Mains')],
      modifiers: const [],
      modifierSets: const [],
      syncedAt: DateTime.now(),
    );
    await ProductCatalog.instance.ensureLoaded();

    addTearDown(() async {
      await ProductCatalog.instance.resetForTests();
      await TerminalService.instance.clearTerminal();
      ProductService.instance.client = http.Client();
    });

    await tester.pumpWidget(
      const MaterialApp(home: Scaffold(body: InventoryScreen())),
    );
    await tester.pumpAndSettle();

    // 3-way toggle shows Products, Modifier Set, Modifiers and hides old left-side 'All Items' header text
    expect(find.text('Products'), findsOneWidget);
    expect(find.text('Modifier Set'), findsOneWidget);
    expect(find.text('Modifiers'), findsOneWidget);
    // 'All Categories' is visible on Products tab
    expect(find.text('All Categories'), findsOneWidget);

    // Switch to Modifier Set -> Category dropdown disappears
    await tester.tap(find.text('Modifier Set'));
    await tester.pumpAndSettle();
    expect(find.text('All Categories'), findsNothing);
    expect(find.text('No modifier sets found'), findsOneWidget);

    // Switch to Modifiers -> Category dropdown stays hidden
    await tester.tap(find.text('Modifiers'));
    await tester.pumpAndSettle();
    expect(find.text('All Categories'), findsNothing);
    expect(find.text('No modifiers found'), findsOneWidget);

    // Switch back to Products -> All Categories returns
    await tester.tap(find.text('Products'));
    await tester.pumpAndSettle();
    expect(find.text('All Categories'), findsOneWidget);

    // Create a Modifier via Add Product -> Add Modifier
    await tester.tap(find.text('Add Product'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Add Modifier'));
    await tester.pumpAndSettle();

    await tester.enterText(
      find.byKey(const ValueKey('modifier_name_field')),
      'Extra Cheese',
    );
    await tester.enterText(
      find.byKey(const ValueKey('modifier_price_field')),
      '2.50',
    );
    await tester.tap(find.text('Save Modifier'));
    await tester.pumpAndSettle();

    expect(createdModifiers, hasLength(1));
    expect(createdModifiers.single['name'], 'Extra Cheese');
    expect(createdModifiers.single['price'], 2.5);
    expect(find.text('Extra Cheese'), findsOneWidget);

    // Create a Modifier Set via Add Product -> Add Modifier Set
    await tester.tap(find.text('Add Product'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Add Modifier Set'));
    await tester.pumpAndSettle();

    await tester.enterText(
      find.byKey(const ValueKey('modifier_set_name_field')),
      'Burger Add-ons',
    );
    await tester.enterText(
      find.byKey(const ValueKey('modifier_set_min_field')),
      '1',
    );
    await tester.enterText(
      find.byKey(const ValueKey('modifier_set_max_field')),
      '3',
    );

    // Pick Normal Product + Modifier inside right-side drawer
    final burgerTile = find.text('Classic Burger').last;
    await tester.ensureVisible(burgerTile);
    await tester.tap(burgerTile);
    await tester.pump();

    final modTile = find.text('Extra Cheese').last;
    await tester.ensureVisible(modTile);
    await tester.tap(modTile);
    await tester.pump();

    await tester.tap(find.text('Save Modifier Set'));
    await tester.pumpAndSettle();

    expect(createdSets, hasLength(1));
    expect(createdSets.single['name'], 'Burger Add-ons');
    expect(createdSets.single['min_selection'], 1);
    expect(createdSets.single['max_selection'], 3);
    expect(createdSets.single['product_ids'], [10]);
    expect(createdSets.single['modifier_ids'], [301]);
    expect(find.text('Burger Add-ons'), findsOneWidget);
    expect(find.text('Required · 1–3'), findsOneWidget);

    // Delete Modifier Set from the table
    await tester.tap(find.byTooltip('Delete Modifier Set'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete'));
    await tester.pumpAndSettle();
    expect(deletedPaths, contains('/api/modifier-sets/401'));
  });

  test('ProductCatalog.syncUpdatedProducts reconciles inline modifier_sets with zero extra HTTP calls', () async {
    const term = TerminalModel(
      id: 9,
      businessId: 'B1',
      terminalName: 'Counter',
      terminalCode: 'POS-9',
      terminalType: 'Primary',
      status: 'Active',
    );
    SharedPreferences.setMockInitialValues({
      'business_id': 'B1',
      AppConstants.prefTerminal: term.toJsonString(),
    });
    await TerminalService.instance.loadStoredTerminal();
    final memCache = InMemoryProductCache();
    ProductRepository.instance.cache = memCache;
    ProductCatalog.instance.resolveBusinessId = () async => 'B1';
    await ProductCatalog.instance.resetForTests();

    final oldProd = _normalProduct(1, 'Old Plain Item', 5.0);
    final oldPizza = _normalProduct(2, 'Old Pizza', 10.0);
    const unlinkedSet = ModifierSetModel(
      id: 10,
      name: 'Pizza Toppings',
      minSelection: 0,
      maxSelection: 2,
      status: 'Active',
      productIds: [],
      modifierIds: [201],
      inlineModifiers: [
        ModifierModel(id: 201, name: 'Olives', price: 1.5, status: 'Active'),
      ],
    );

    await memCache.replaceCatalog(
      businessId: 'B1',
      products: [oldProd, oldPizza],
      categories: [CategoryModel(id: 1, name: 'Food')],
      modifiers: const [ModifierModel(id: 201, name: 'Olives', price: 1.5)],
      modifierSets: [unlinkedSet],
      syncedAt: DateTime.now(),
    );
    await ProductCatalog.instance.ensureLoaded();

    final requestedPaths = <String>[];
    ProductService.instance.client = MockClient((req) async {
      requestedPaths.add(req.url.path);
      if (req.url.path == '/api/products/2') {
        return http.Response(
          jsonEncode({
            'success': true,
            'product': {
              'id': 2,
              'name': 'Synced Truffle Pizza',
              'price': 14.0,
              'category_id': 1,
              'category_name': 'Food',
              'status': 'Active',
              'product_type': 'normal',
              'updated_at': '2026-11-29T18:00:00Z',
              'modifier_sets': [
                {
                  'id': 10,
                  'name': 'Pizza Toppings',
                  'min_selection': 1,
                  'max_selection': 3,
                  'status': 'Active',
                  'product_ids': [2],
                  'modifier_ids': [201, 202],
                  'modifiers': [
                    {'id': 201, 'name': 'Olives', 'price': 1.5, 'status': 'Active'},
                    {'id': 202, 'name': 'Burrata', 'price': 3.0, 'status': 'Active'},
                  ],
                },
              ],
            },
          }),
          200,
        );
      }
      if (req.url.path.endsWith('/api/products/sync-ack')) {
        return http.Response(jsonEncode({'success': true}), 200);
      }
      return http.Response(jsonEncode({'success': false}), 404);
    });

    final ok = await ProductCatalog.instance.syncUpdatedProducts([2]);
    expect(ok, isTrue);
    expect(requestedPaths, ['/api/products/2', '/api/products/sync-ack']);

    final syncedPizza = ProductCatalog.instance.productById(2)!;
    expect(syncedPizza.name, 'Synced Truffle Pizza');
    final resolved = ProductCatalog.instance.getModifierSetsForProduct(syncedPizza);
    expect(resolved, hasLength(1));
    expect(resolved.first.name, 'Pizza Toppings');
    expect(resolved.first.modifiers.map((m) => m.name).toList(), ['Olives', 'Burrata']);
    expect(ProductCatalog.instance.getModifierSetsForProduct(oldProd), isEmpty);

    await ProductCatalog.instance.resetForTests();
    await TerminalService.instance.clearTerminal();
    ProductService.instance.client = http.Client();
  });

  testWidgets('InventoryScreen surfaces newest synced products on page 1 with exact assigned modifiers', (tester) async {
    tester.view.physicalSize = const Size(1440, 960);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    SharedPreferences.setMockInitialValues({'business_id': 'B1'});
    final memCache = InMemoryProductCache();
    ProductRepository.instance.cache = memCache;
    ProductCatalog.instance.resolveBusinessId = () async => 'B1';
    await ProductCatalog.instance.resetForTests();

    final seededProducts = <ProductModel>[
      for (int i = 1; i <= 45; i++)
        _normalProduct(i, 'Legacy Item $i', 5.0 + i),
      ProductModel(
        id: 46,
        name: 'Newest Synced Burger',
        price: 12.0,
        categoryId: 1,
        categoryName: 'Mains',
        status: 'Active',
        productType: 'normal',
        updatedAt: '2026-11-29T18:30:00Z',
      ),
    ];

    const mods = [
      ModifierModel(id: 501, name: 'Extra Cheese', price: 2.0, status: 'Active'),
      ModifierModel(id: 502, name: 'Extra Patty', price: 3.5, status: 'Active'),
      ModifierModel(id: 503, name: 'Oat Milk', price: 1.5, status: 'Active'),
    ];
    const sets = [
      ModifierSetModel(
        id: 601,
        name: 'Burger Add-ons',
        minSelection: 1,
        maxSelection: 3,
        status: 'Active',
        productIds: [46],
        modifierIds: [501, 502],
      ),
      ModifierSetModel(
        id: 602,
        name: 'Coffee Add-ons',
        minSelection: 0,
        maxSelection: 1,
        status: 'Active',
        productIds: [45],
        modifierIds: [503],
      ),
    ];

    await memCache.replaceCatalog(
      businessId: 'B1',
      products: seededProducts,
      categories: [CategoryModel(id: 1, name: 'Mains')],
      modifiers: mods,
      modifierSets: sets,
      syncedAt: DateTime.now(),
    );
    await ProductCatalog.instance.ensureLoaded();

    addTearDown(() async {
      await ProductCatalog.instance.resetForTests();
    });

    await tester.pumpWidget(
      const MaterialApp(home: Scaffold(body: InventoryScreen())),
    );
    await tester.pumpAndSettle();

    // Newest synchronized product (#46) MUST appear on page 1 instead of being buried after IDs 1..40
    expect(find.text('Newest Synced Burger'), findsOneWidget);
    // Exact assigned modifier summary & badge shown ONLY for assigned product
    expect(find.text('Burger Add-ons: Extra Cheese, Extra Patty'), findsOneWidget);
    expect(find.text('Modifiers (2)'), findsOneWidget);
    expect(find.text('Coffee Add-ons: Oat Milk'), findsOneWidget);
    expect(find.text('Modifiers (1)'), findsOneWidget);

    // Open assigned modifiers details popup for Newest Synced Burger
    await tester.tap(find.text('Modifiers (2)'));
    await tester.pumpAndSettle();

    expect(find.text('1 Modifier Set • 2 assigned modifiers'), findsOneWidget);
    expect(find.text('ASSIGNED MODIFIER SETS (1)'), findsOneWidget);
    expect(find.text('Required · 1–3'), findsOneWidget);
    expect(find.text('Extra Cheese'), findsOneWidget);
    expect(find.text('Extra Patty'), findsOneWidget);
    // Modifiers from other products must NOT leak into this product's popup
    expect(find.text('Oat Milk'), findsNothing);

    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();
  });

  testWidgets('Cart sync gate handles pending_modifier_ids and pending_modifier_set_ids via sync-delta without fetching unrelated products', (tester) async {
    const term = TerminalModel(
      id: 12,
      businessId: 'B2',
      terminalName: 'Counter',
      terminalCode: 'POS-12',
      terminalType: 'Primary',
      status: 'Active',
    );
    SharedPreferences.setMockInitialValues({
      'business_id': 'B2',
      AppConstants.prefTerminal: term.toJsonString(),
    });
    await TerminalService.instance.loadStoredTerminal();
    final memCache = InMemoryProductCache();
    ProductRepository.instance.cache = memCache;
    ProductCatalog.instance.resolveBusinessId = () async => 'B2';
    await ProductCatalog.instance.resetForTests();

    final linkedBurger = _normalProduct(10, 'Linked Burger', 10.0);
    final unrelatedSalad = _normalProduct(11, 'Unrelated Salad', 8.0);
    await memCache.replaceCatalog(
      businessId: 'B2',
      products: [linkedBurger, unrelatedSalad],
      categories: [CategoryModel(id: 1, name: 'Food')],
      modifiers: const [
        ModifierModel(id: 301, name: 'Extra Cheese', price: 2.0, status: 'Active'),
      ],
      modifierSets: const [
        ModifierSetModel(
          id: 401,
          name: 'Burger Extras',
          minSelection: 0,
          maxSelection: 2,
          status: 'Active',
          productIds: [10],
          modifierIds: [301],
        ),
      ],
      syncedAt: DateTime.now(),
    );
    await ProductCatalog.instance.ensureLoaded();

    final seenPaths = <String>[];
    Map<String, dynamic>? ackBody;
    ProductService.instance.client = MockClient((req) async {
      seenPaths.add(req.url.path);
      if (req.url.path.endsWith('/api/products/sync-status')) {
        return http.Response(
          jsonEncode({
            'success': true,
            'terminal_id': 12,
            'sync_required': true,
            'pending_count': 2,
            'pending_product_ids': [],
            'pending_modifier_ids': [301],
            'pending_modifier_set_ids': [401],
          }),
          200,
        );
      }
      if (req.url.path.endsWith('/api/products/sync-delta')) {
        return http.Response(
          jsonEncode({
            'success': true,
            'has_changes': true,
            'server_time': '2026-11-29T19:00:00Z',
            'upserted_products': [],
            'deleted_product_ids': [],
            'synced_product_ids': [],
            'upserted_modifiers': [
              {'id': 301, 'name': 'Aged Cheddar', 'price': 3.5, 'status': 'Active'},
            ],
            'deleted_modifier_ids': [],
            'synced_modifier_ids': [301],
            'upserted_modifier_sets': [
              {
                'id': 401,
                'name': 'Burger Extras',
                'min_selection': 1,
                'max_selection': 2,
                'status': 'Active',
                'product_ids': [10],
                'modifier_ids': [301],
              },
            ],
            'deleted_modifier_set_ids': [],
            'synced_modifier_set_ids': [401],
          }),
          200,
        );
      }
      if (req.url.path.endsWith('/api/products/sync-ack')) {
        ackBody = jsonDecode(req.body) as Map<String, dynamic>;
        return http.Response(jsonEncode({'success': true}), 200);
      }
      return http.Response('{"success":false}', 404);
    });

    ProductSyncGateResult? gateResult;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (ctx) => ElevatedButton(
              onPressed: () async {
                gateResult = await checkProductSyncBeforeProceeding(
                  ctx,
                  actionTitle: 'Kitchen In',
                );
              },
              child: const Text('Place Order Gate'),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Place Order Gate'));
    await tester.pumpAndSettle();

    expect(find.text('Update Product'), findsOneWidget);
    await tester.tap(find.text('Update Product'));
    await tester.pumpAndSettle();

    expect(find.text('Products Updated Successfully'), findsOneWidget);
    await tester.tap(find.text('Okay'));
    await tester.pumpAndSettle();

    expect(gateResult, ProductSyncGateResult.synced);
    expect(seenPaths.any((p) => p == '/api/products/11'), isFalse);
    expect(seenPaths, contains('/api/products/sync-delta'));
    expect(seenPaths, contains('/api/products/sync-ack'));
    expect(ackBody?['modifier_ids'], [301]);
    expect(ackBody?['modifier_set_ids'], [401]);

    // Cart reconciliation helper reflects updated modifier price/name cleanly
    final reconciled = reconcileCartItemWithCatalog(
      product: linkedBurger,
      modifierEntries: const [
        SelectedModifierEntry(
          modifierSetId: 401,
          modifierSetName: 'Burger Extras',
          modifierId: 301,
          modifierName: 'Extra Cheese',
          unitPrice: 2.0,
          quantity: 1,
        ),
      ],
      comboSelections: const [],
      legacyModifiers: const [],
      currentCustomPrice: 12.0,
      allModifiers: ProductCatalog.instance.modifiers,
      allModifierSets: ProductCatalog.instance.modifierSets,
      productLookup: ProductCatalog.instance.productById,
    );
    expect(reconciled.changed, isTrue);
    expect(reconciled.modifierEntries.single.modifierName, 'Aged Cheddar');
    expect(reconciled.modifierEntries.single.unitPrice, 3.5);
    expect(reconciled.customPrice, 13.5);

    // Unrelated product remained untouched
    expect(ProductCatalog.instance.productById(11)?.name, 'Unrelated Salad');

    // Typed 409 parser preserves modifier & set IDs cleanly
    final parsed409 = ProductSyncRequiredException.tryFromResponseMap({
      'code': 'PRODUCT_SYNC_REQUIRED',
      'pending_product_ids': [],
      'pending_modifier_ids': [301],
      'pending_modifier_set_ids': [401],
      'message': 'Sync required',
    });
    expect(parsed409, isNotNull);
    expect(parsed409!.pendingModifierIds, [301]);
    expect(parsed409.pendingModifierSetIds, [401]);
    expect(parsed409.hasModifierUpdates, isTrue);

    await ProductCatalog.instance.resetForTests();
    await TerminalService.instance.clearTerminal();
    ProductService.instance.client = http.Client();
  });
}
