import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:flutter_frontend/data/product_cache.dart';
import 'package:flutter_frontend/data/product_cache_sqlite.dart';
import 'package:flutter_frontend/data/product_repository.dart';
import 'package:flutter_frontend/models/category_model.dart';
import 'package:flutter_frontend/models/product_model.dart';
import 'package:flutter_frontend/screens/inventory_screen.dart';
import 'package:flutter_frontend/services/category_service.dart';
import 'package:flutter_frontend/services/product_service.dart';
import 'package:flutter_frontend/state/product_catalog.dart';
import 'package:flutter_frontend/utils/serving_schedule_helper.dart';
import 'package:flutter_frontend/widgets/custom_on_screen_keyboard.dart';
import 'package:flutter_frontend/widgets/serving_schedule_pickers.dart';

Map<String, dynamic> _apiProduct(
  int id,
  String name, {
  int categoryId = 1,
  String categoryName = 'Mains',
  String status = 'Active',
  double price = 15.0,
  String? sku,
  String? servingStartDate,
  String? servingEndDate,
  String? servingStartTime,
  String? servingEndTime,
  String? servingDays,
  int? servingSequence,
}) {
  return {
    'id': id,
    'name': name,
    'sku': sku ?? 'SKU-$id',
    'price': price,
    'status': status,
    'stock_status': 'InStock',
    'category_id': categoryId,
    'category_name': categoryName,
    'product_type': 'normal',
    'modifiers': <dynamic>[],
    'combo_items': <dynamic>[],
    'serving_start_date': servingStartDate,
    'serving_end_date': servingEndDate,
    'serving_start_time': servingStartTime,
    'serving_end_time': servingEndTime,
    'serving_days': servingDays,
    'serving_sequence': servingSequence,
  };
}

void main() {
  group('ServingScheduleHelper & ProductModel', () {
    test('normalizes dates, times, weekdays, sequences and formats labels', () {
      expect(ServingScheduleHelper.normalizeDateYmd('2026-06-15'), '2026-06-15');
      expect(ServingScheduleHelper.normalizeDateYmd('15/06/2026'), '2026-06-15');
      expect(ServingScheduleHelper.normalizeDateYmd('2026-02-30'), isNull);

      expect(ServingScheduleHelper.normalizeTimeHms('08:30'), '08:30:00');
      expect(ServingScheduleHelper.normalizeTimeHms('2:45 PM'), '14:45:00');
      expect(ServingScheduleHelper.normalizeTimeHms('25:00'), isNull);

      expect(
        ServingScheduleHelper.normalizeDaysCsv(['fri', 'Monday', 'wed']),
        'Mon,Wed,Fri',
      );
      expect(ServingScheduleHelper.normalizeSequence('7'), 7);
      expect(ServingScheduleHelper.normalizeSequence('-2'), isNull);

      expect(
        ServingScheduleHelper.formatDisplayDate('2026-06-05'),
        '05 Jun 2026',
      );
      expect(
        ServingScheduleHelper.formatDisplayTime('14:05:00'),
        '02:05 PM',
      );
    });

    test('ProductModel JSON round-trip and clearServingSchedule', () {
      final model = ProductModel.fromJson({
        'id': 42,
        'name': 'Brunch Platter',
        'price': 22.5,
        'serving_start_date': '2026-06-01',
        'serving_end_date': '2026-08-31',
        'serving_start_time': '08:00:00',
        'serving_end_time': '11:30:00',
        'serving_days': 'sat, sun',
        'serving_sequence': 3,
      });

      expect(model.hasServingSchedule, isTrue);
      expect(model.servingStartDate, '2026-06-01');
      expect(model.servingEndDate, '2026-08-31');
      expect(model.servingStartTime, '08:00:00');
      expect(model.servingEndTime, '11:30:00');
      expect(model.servingDays, 'Sat,Sun');
      expect(model.servingSequence, 3);

      final roundTrip = ProductModel.fromJson(model.toJson());
      expect(roundTrip.servingStartDate, '2026-06-01');
      expect(roundTrip.servingDays, 'Sat,Sun');
      expect(roundTrip.servingSequence, 3);

      final cleared = model.copyWith(clearServingSchedule: true);
      expect(cleared.hasServingSchedule, isFalse);
      expect(cleared.servingStartDate, isNull);
      expect(cleared.servingEndDate, isNull);
      expect(cleared.servingStartTime, isNull);
      expect(cleared.servingEndTime, isNull);
      expect(cleared.servingDays, isNull);
      expect(cleared.servingSequence, isNull);
    });
  });

  group('SqliteProductCache serving schedule persistence', () {
    late Directory tempDir;

    setUp(() {
      tempDir = Directory.systemTemp.createTempSync('pos_sched_sqlite_test');
      SqliteProductCache.directoryOverride = tempDir.path;
    });

    tearDown(() {
      SqliteProductCache.directoryOverride = null;
      try {
        tempDir.deleteSync(recursive: true);
      } catch (_) {}
    });

    test('persists, queries by scan & search, and clears all 6 columns', () async {
      final scheduled = ProductModel(
        id: 11,
        name: 'Sunset Bento',
        sku: 'BENTO-11',
        price: 19.0,
        categoryId: 2,
        categoryName: 'Dinner',
        servingStartDate: '2026-06-01',
        servingEndDate: '2026-09-30',
        servingStartTime: '17:00:00',
        servingEndTime: '22:00:00',
        servingDays: 'Fri,Sat,Sun',
        servingSequence: 2,
      );

      final writer = SqliteProductCache();
      await writer.replaceCatalog(
        businessId: '100',
        products: [scheduled],
        categories: [CategoryModel(id: 2, name: 'Dinner')],
        syncedAt: DateTime.utc(2026, 6, 1),
      );

      final reader = SqliteProductCache();
      final catalog = await reader.read('100');
      expect(catalog.products, hasLength(1));
      final loaded = catalog.products.single;
      expect(loaded.servingStartDate, '2026-06-01');
      expect(loaded.servingEndDate, '2026-09-30');
      expect(loaded.servingStartTime, '17:00:00');
      expect(loaded.servingEndTime, '22:00:00');
      expect(loaded.servingDays, 'Fri,Sat,Sun');
      expect(loaded.servingSequence, 2);

      final scanned = await reader.findByScanCode('100', 'BENTO-11');
      expect(scanned, isNotNull);
      expect(scanned!.servingSequence, 2);
      expect(scanned.servingDays, 'Fri,Sat,Sun');

      final searched = await reader.searchProducts('100', 'Sunset');
      expect(searched, hasLength(1));
      expect(searched.single.servingStartTime, '17:00:00');

      // Clearing schedule via upsertProducts must save NULLs in SQLite
      await reader.upsertProducts(
        '100',
        [loaded.copyWith(clearServingSchedule: true)],
      );
      final reloaded = await SqliteProductCache().read('100');
      final afterClear = reloaded.products.single;
      expect(afterClear.servingStartDate, isNull);
      expect(afterClear.servingEndDate, isNull);
      expect(afterClear.servingStartTime, isNull);
      expect(afterClear.servingEndTime, isNull);
      expect(afterClear.servingDays, isNull);
      expect(afterClear.servingSequence, isNull);
    });
  });

  group('ProductCatalog availability filtering & serving_sequence ordering', () {
    late InMemoryProductCache memCache;
    late List<Map<String, dynamic>> serverList;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      memCache = InMemoryProductCache();
      ProductRepository.instance.cache = memCache;
      ProductCatalog.instance.resolveBusinessId = () async => '100';

      serverList = [
        _apiProduct(1, 'Regular Tea', categoryId: 1, categoryName: 'Drinks'),
        _apiProduct(
          2,
          'Morning Oats',
          categoryId: 1,
          categoryName: 'Drinks',
          servingStartDate: '2026-06-01',
          servingEndDate: '2026-06-30',
          servingStartTime: '08:00:00',
          servingEndTime: '11:00:00',
          servingDays: 'Mon,Wed,Fri',
          servingSequence: 2,
        ),
        _apiProduct(
          3,
          'Signature Espresso',
          categoryId: 1,
          categoryName: 'Drinks',
          servingStartTime: '08:00:00',
          servingEndTime: '11:00:00',
          servingSequence: 1,
        ),
        _apiProduct(
          4,
          'Late Night Wrap',
          categoryId: 2,
          categoryName: 'Specials',
          servingStartTime: '22:00:00',
          servingEndTime: '02:00:00',
          servingSequence: 0,
        ),
        _apiProduct(
          5,
          'Tuesday Taco',
          categoryId: 2,
          categoryName: 'Specials',
          servingDays: 'Tue',
          servingSequence: 1,
        ),
        _apiProduct(
          6,
          'Expired Seasonal Soup',
          categoryId: 2,
          categoryName: 'Specials',
          servingEndDate: '2026-05-31',
          servingSequence: 1,
        ),
      ];

      final client = MockClient((request) async {
        if (request.url.path.startsWith('/api/categories')) {
          return http.Response(
            jsonEncode({
              'success': true,
              'categories': [
                {'id': 1, 'name': 'Drinks', 'status': 'Active'},
                {'id': 2, 'name': 'Specials', 'status': 'Active'},
              ],
            }),
            200,
          );
        }
        if (request.url.path.startsWith('/api/products')) {
          return http.Response(
            jsonEncode({
              'success': true,
              'products': serverList,
              'pagination': {
                'total': serverList.length,
                'page': 1,
                'limit': 500,
                'totalPages': 1,
              },
            }),
            200,
          );
        }
        return http.Response('{"success":false}', 404);
      });

      ProductService.instance.client = client;
      CategoryService.instance.client = client;
      await ProductCatalog.instance.resetForTests();
    });

    tearDown(() {
      ProductCatalog.instance.clock = DateTime.now;
    });

    test('filters Dine-In / Quick Sale menu by schedule while keeping Inventory complete', () async {
      // Monday 2026-06-01 at 09:30 AM
      ProductCatalog.instance.clock = () => DateTime(2026, 6, 1, 9, 30);
      await ProductCatalog.instance.ensureLoaded();
      await ProductCatalog.instance.refresh(forceFull: true);

      // Inventory holds all 6 rows unfiltered
      expect(ProductCatalog.instance.products, hasLength(6));

      // Menu only exposes Signature Espresso (seq 1), Morning Oats (seq 2), Regular Tea (null)
      final monMenu = ProductCatalog.instance.menuProducts;
      expect(
        monMenu.map((p) => p.name).toList(),
        ['Signature Espresso', 'Morning Oats', 'Regular Tea'],
      );
      expect(
        ProductCatalog.instance
            .filter(categoryName: 'Drinks')
            .map((p) => p.name)
            .toList(),
        ['Signature Espresso', 'Morning Oats', 'Regular Tea'],
      );
      expect(ProductCatalog.instance.categoryCounts['Drinks'], 3);
      expect(ProductCatalog.instance.categoryCounts['Specials'], 0);

      // Overnight window: Monday 2026-06-01 at 23:15 unlocks Late Night Wrap (seq 0)
      ProductCatalog.instance.clock = () => DateTime(2026, 6, 1, 23, 15);
      expect(
        ProductCatalog.instance.menuProducts.map((p) => p.name).toList(),
        ['Late Night Wrap', 'Regular Tea'],
      );
      expect(ProductCatalog.instance.categoryCounts['Specials'], 1);

      // Tuesday 2026-06-02 at 01:30 keeps Late Night Wrap (overnight) and shows Tuesday Taco
      ProductCatalog.instance.clock = () => DateTime(2026, 6, 2, 1, 30);
      expect(
        ProductCatalog.instance.menuProducts.map((p) => p.name).toList(),
        ['Late Night Wrap', 'Tuesday Taco', 'Regular Tea'],
      );
    });
  });

  group('ProductService Serving Schedule payloads', () {
    test('sends all 6 fields when included and preserves omission when omitted', () async {
      final seenBodies = <Map<String, dynamic>>[];
      SharedPreferences.setMockInitialValues({});
      ProductService.instance.client = MockClient((request) async {
        seenBodies.add(jsonDecode(request.body) as Map<String, dynamic>);
        return http.Response(jsonEncode({'success': true}), 200);
      });

      await ProductService.instance.addProduct(name: 'Plain Water', price: 2.0);
      expect(seenBodies.last.containsKey('serving_start_date'), isFalse);
      expect(seenBodies.last.containsKey('serving_sequence'), isFalse);

      await ProductService.instance.updateProduct(
        id: 9,
        name: 'Plain Water',
        price: 2.0,
        servingStartDate: null,
        servingEndDate: null,
        servingStartTime: null,
        servingEndTime: null,
        servingDays: null,
        servingSequence: null,
        includeServingSchedule: true,
      );
      expect(seenBodies.last.containsKey('serving_start_date'), isTrue);
      expect(seenBodies.last['serving_start_date'], isNull);
      expect(seenBodies.last.containsKey('serving_end_date'), isTrue);
      expect(seenBodies.last['serving_end_date'], isNull);
      expect(seenBodies.last.containsKey('serving_start_time'), isTrue);
      expect(seenBodies.last['serving_start_time'], isNull);
      expect(seenBodies.last.containsKey('serving_end_time'), isTrue);
      expect(seenBodies.last['serving_end_time'], isNull);
      expect(seenBodies.last.containsKey('serving_days'), isTrue);
      expect(seenBodies.last['serving_days'], isNull);
      expect(seenBodies.last.containsKey('serving_sequence'), isTrue);
      expect(seenBodies.last['serving_sequence'], isNull);
    });
  });

  group('InventoryScreen Serving Schedule UI', () {
    late Map<String, dynamic>? lastSavedBody;

    setUp(() async {
      lastSavedBody = null;
      SharedPreferences.setMockInitialValues({});
      ProductRepository.instance.cache = InMemoryProductCache();
      ProductCatalog.instance.resolveBusinessId = () async => '100';

      final mockClient = MockClient((request) async {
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
        if (path == '/api/products' && request.method == 'GET') {
          return http.Response(
            jsonEncode({
              'success': true,
              'products': [
                _apiProduct(
                  1,
                  'Breakfast Pancakes',
                  servingStartDate: '2026-06-01',
                  servingEndDate: '2026-06-30',
                  servingStartTime: '08:00:00',
                  servingEndTime: '11:00:00',
                  servingDays: 'Mon,Wed,Fri',
                  servingSequence: 2,
                ),
              ],
              'stats': {'totalProducts': 1, 'totalCategories': 1, 'activeItems': 1},
              'pagination': {'total': 1, 'page': 1, 'limit': 40, 'totalPages': 1},
            }),
            200,
          );
        }
        if (path == '/api/products/1' && request.method == 'PUT') {
          lastSavedBody = jsonDecode(request.body) as Map<String, dynamic>;
          return http.Response(
            jsonEncode({
              'success': true,
              'product': {
                ..._apiProduct(1, 'Breakfast Pancakes'),
                ...lastSavedBody!,
              },
            }),
            200,
          );
        }
        return http.Response('{"success":false}', 404);
      });

      ProductService.instance.client = mockClient;
      CategoryService.instance.client = mockClient;
      await ProductCatalog.instance.resetForTests();
      await ProductCatalog.instance.refresh(forceFull: true);
    });

    testWidgets(
      'displays all 6 fields by default, opens left-side pickers, and Remove saves NULLs',
      (tester) async {
        tester.view.devicePixelRatio = 1.0;
        tester.view.physicalSize = const Size(1400, 950);
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await tester.pumpWidget(
          const MaterialApp(home: Scaffold(body: InventoryScreen())),
        );
        await tester.pumpAndSettle();

        // Open Edit Drawer for Breakfast Pancakes
        await tester.tap(find.byIcon(Icons.edit_outlined).first);
        await tester.pumpAndSettle();

        // Scroll Serving Schedule into view inside drawer
        final schedTitle = find.text('Serving Schedule');
        expect(schedTitle, findsOneWidget);
        await tester.ensureVisible(schedTitle);
        await tester.pumpAndSettle();

        expect(find.byKey(const ValueKey('serving_start_date_field')), findsOneWidget);
        expect(find.byKey(const ValueKey('serving_end_date_field')), findsOneWidget);
        expect(find.byKey(const ValueKey('serving_start_time_field')), findsOneWidget);
        expect(find.byKey(const ValueKey('serving_end_time_field')), findsOneWidget);
        expect(find.byKey(const ValueKey('serving_days_field')), findsOneWidget);
        expect(find.byKey(const ValueKey('serving_sequence_field')), findsOneWidget);
        expect(find.byKey(const ValueKey('serving_schedule_remove_btn')), findsOneWidget);

        // Tap Start Date -> opens Calendar popup on the left side
        final startDateField = find.byKey(const ValueKey('serving_start_date_field'));
        await tester.ensureVisible(startDateField);
        await tester.pumpAndSettle();
        await tester.tap(startDateField);
        await tester.pumpAndSettle();
        expect(find.byType(ServingCalendarPopup), findsOneWidget);

        // Tap Start Time -> opens Clock popup on the left side
        final startTimeField = find.byKey(const ValueKey('serving_start_time_field'));
        await tester.ensureVisible(startTimeField);
        await tester.pumpAndSettle();
        await tester.tap(startTimeField);
        await tester.pumpAndSettle();
        expect(find.byType(ServingClockPopup), findsOneWidget);

        // Tap Serving Days -> opens weekday checkboxes popup on the left side
        final daysField = find.byKey(const ValueKey('serving_days_field'));
        await tester.ensureVisible(daysField);
        await tester.pumpAndSettle();
        await tester.tap(daysField);
        await tester.pumpAndSettle();
        expect(find.byType(ServingDaysPopup), findsOneWidget);

        // Tap Sequence -> opens numeric CustomOnScreenKeyboard on the left side
        final seqField = find.byKey(const ValueKey('serving_sequence_field'));
        await tester.ensureVisible(seqField);
        await tester.pumpAndSettle();
        await tester.tap(seqField);
        await tester.pumpAndSettle();
        expect(find.byType(CustomOnScreenKeyboard), findsOneWidget);

        // Tap Remove -> clears all 6 fields
        final removeBtn = find.byKey(const ValueKey('serving_schedule_remove_btn'));
        await tester.ensureVisible(removeBtn);
        await tester.pumpAndSettle();
        await tester.tap(removeBtn);
        await tester.pumpAndSettle();

        // Save changes via Update Product -> payload explicitly nulls all 6 columns
        final updateBtn = find.text('Update Product');
        await tester.ensureVisible(updateBtn);
        await tester.pumpAndSettle();
        await tester.tap(updateBtn);
        await tester.pumpAndSettle();

        expect(lastSavedBody, isNotNull);
        expect(lastSavedBody!.containsKey('serving_start_date'), isTrue);
        expect(lastSavedBody!['serving_start_date'], isNull);
        expect(lastSavedBody!['serving_end_date'], isNull);
        expect(lastSavedBody!['serving_start_time'], isNull);
        expect(lastSavedBody!['serving_end_time'], isNull);
        expect(lastSavedBody!['serving_days'], isNull);
        expect(lastSavedBody!['serving_sequence'], isNull);
      },
    );
  });
}
