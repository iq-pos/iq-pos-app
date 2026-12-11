import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

import 'package:flutter_frontend/constants/app_constants.dart';
import 'package:flutter_frontend/data/product_cache.dart';
import 'package:flutter_frontend/data/product_cache_sqlite.dart';
import 'package:flutter_frontend/data/product_repository.dart';
import 'package:flutter_frontend/models/category_model.dart';
import 'package:flutter_frontend/models/modifier_model.dart';
import 'package:flutter_frontend/models/product_model.dart';
import 'package:flutter_frontend/models/terminal_model.dart';
import 'package:flutter_frontend/screens/inventory_screen.dart';
import 'package:flutter_frontend/services/category_service.dart';
import 'package:flutter_frontend/services/image_sync_service.dart';
import 'package:flutter_frontend/services/product_service.dart';
import 'package:flutter_frontend/services/terminal_service.dart';
import 'package:flutter_frontend/state/product_catalog.dart';
import 'package:flutter_frontend/widgets/product_sync_required_dialog.dart';

/// Cache double that throws on `replaceCatalog` so we can verify `sync-ack` is
/// NOT called when local SQLite updating fails.
class _FailingWriteCache extends InMemoryProductCache {
  @override
  Future<void> replaceCatalog({
    required String businessId,
    int? locationId,
    required List<ProductModel> products,
    required List<CategoryModel> categories,
    List<ModifierModel> modifiers = const [],
    List<ModifierSetModel> modifierSets = const [],
    required DateTime syncedAt,
  }) async {
    throw StateError('Simulated SQLite write failure');
  }
}

void main() {
  late Directory imagesDir;
  late Directory dbDir;
  late List<http.Request> recordedRequests;
  late bool pendingForTerminal5;
  late bool failProductsApi;

  const primaryTerminal = TerminalModel(
    id: 5,
    businessId: '100',
    terminalName: 'Counter Primary',
    terminalCode: 'POS-1',
    terminalType: 'Primary',
    status: 'Active',
  );

  setUp(() async {
    imagesDir = Directory.systemTemp.createTempSync('term_sync_img_');
    dbDir = Directory.systemTemp.createTempSync('term_sync_db_');
    ImageSyncService.setImagesDirPath(imagesDir.path);
    SqliteProductCache.directoryOverride = dbDir.path;

    recordedRequests = [];
    pendingForTerminal5 = true;
    failProductsApi = false;

    SharedPreferences.setMockInitialValues({
      AppConstants.prefTerminal: primaryTerminal.toJsonString(),
    });
    await TerminalService.instance.loadStoredTerminal();

    final mockClient = MockClient((request) async {
      recordedRequests.add(request);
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

      if (path.endsWith('/api/products/sync-status')) {
        final tid = request.url.queryParameters['terminal_id'];
        final required = tid == '5' && pendingForTerminal5;
        return http.Response(
          jsonEncode({
            'success': true,
            'terminal_id': int.tryParse(tid ?? '0'),
            'sync_required': required,
            'pending_count': required ? 2 : 0,
            'pending_product_ids': required ? [101, 102] : [],
            'message': required
                ? 'Some products have been updated in the Admin Panel. Please synchronize the latest product information before proceeding with payment.'
                : 'Products are up to date.',
          }),
          200,
        );
      }

      if (path.endsWith('/api/products/sync-ack')) {
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        if (body['terminal_id'] == 5) {
          pendingForTerminal5 = false;
        }
        return http.Response(
          jsonEncode({
            'success': true,
            'terminal_id': body['terminal_id'],
            'cleared_count': 2,
            'sync_required': false,
          }),
          200,
        );
      }

      if (path.endsWith('/api/products')) {
        if (failProductsApi) {
          return http.Response(
            jsonEncode({'success': false, 'message': 'Server offline'}),
            503,
          );
        }
        return http.Response(
          jsonEncode({
            'success': true,
            'products': [
              {
                'id': 101,
                'name': 'Updated Burger',
                'price': 15.0,
                'stock': 25,
                'track_stock': true,
                'status': 'Active',
                'stock_status': 'InStock',
                'category_id': 1,
                'category_name': 'Mains',
                'product_type': 'normal',
              },
            ],
            'pagination': {'total': 1, 'page': 1, 'limit': 500, 'totalPages': 1},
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
    recordedRequests.clear();
  });

  tearDown(() async {
    SqliteProductCache.directoryOverride = null;
    await TerminalService.instance.clearTerminal();
    try {
      if (imagesDir.existsSync()) imagesDir.deleteSync(recursive: true);
    } catch (_) {}
    try {
      if (dbDir.existsSync()) dbDir.deleteSync(recursive: true);
    } catch (_) {}
  });

  group('Terminal-Based Product Synchronization', () {
    test('Product API sends terminal_id and sync-ack fires ONLY after SQLite succeeds', () async {
      // 1. Successful sync sends terminal_id=5 on GET /api/products AND calls POST /api/products/sync-ack
      final ok = await ProductCatalog.instance.refresh();
      expect(ok, isTrue);

      final prodReqs = recordedRequests
          .where((r) => r.url.path.endsWith('/api/products') && r.method == 'GET')
          .toList();
      expect(prodReqs, hasLength(1));
      expect(prodReqs.single.url.queryParameters['terminal_id'], '5');
      expect(prodReqs.single.headers['X-Terminal-Id'], '5');

      final ackReqs = recordedRequests
          .where((r) => r.url.path.endsWith('/api/products/sync-ack'))
          .toList();
      expect(ackReqs, hasLength(1));
      expect((jsonDecode(ackReqs.single.body) as Map)['terminal_id'], 5);
      expect(pendingForTerminal5, isFalse);

      // SQLite now contains the updated product
      final cached = await SqliteProductCache().read('100');
      expect(cached.products.single.name, 'Updated Burger');
      expect(cached.products.single.stock, 25);
    });

    test('Does NOT acknowledge terminal sync when Product API fails or SQLite write fails', () async {
      // Case A: Product API fails
      failProductsApi = true;
      final okApiFail = await ProductCatalog.instance.refresh();
      expect(okApiFail, isFalse);
      expect(
        recordedRequests.where((r) => r.url.path.endsWith('/api/products/sync-ack')),
        isEmpty,
      );
      expect(pendingForTerminal5, isTrue);

      // Case B: Product API succeeds, but SQLite replaceCatalog throws
      failProductsApi = false;
      recordedRequests.clear();
      ProductRepository.instance.cache = _FailingWriteCache();

      await ProductCatalog.instance.refresh();
      expect(
        recordedRequests.where((r) => r.url.path.endsWith('/api/products/sync-ack')),
        isEmpty,
      );
      expect(pendingForTerminal5, isTrue);
    });

    test('Incremental delta sync fetches ONLY added, updated, and deleted products & downloads/deletes ONLY changed images', () async {
      final pngA = Uint8List.fromList([0x89, 0x50, 0x4E, 0x47, 1, 2, 3, 4]);
      final pngB = Uint8List.fromList([0x89, 0x50, 0x4E, 0x47, 9, 8, 7, 6]);

      // Seed 4 local images on disk & 4 products in SQLite:
      // 1 = Unchanged
      // 2 = Stock/Price updated ONLY (same image URL → must NOT re-download image)
      // 3 = Updated with NEW image URL (must download new & delete old)
      // 4 = Deleted in Admin Panel (must delete from SQLite & delete image)
      File seedImg(String name, Uint8List bytes) {
        final f = File(p.join(imagesDir.path, name));
        f.writeAsBytesSync(bytes);
        return f;
      }

      final img1 = seedImg('product_1_100_aaa11111.png', pngA);
      final img2 = seedImg('product_2_100_bbb22222.png', pngA);
      final img3Old = seedImg('product_3_100_ccc33333.png', pngA);
      final img4Deleted = seedImg('product_4_100_ddd44444.png', pngA);

      final sqlite = SqliteProductCache();
      await sqlite.replaceCatalog(
        businessId: '100',
        products: [
          ProductModel(
            id: 1,
            name: 'Unchanged Coffee',
            price: 5.0,
            stock: 10,
            trackStock: true,
            categoryId: 1,
            categoryName: 'Mains',
            imageUrl: '/uploads/coffee.png',
            localImagePath: img1.path,
          ),
          ProductModel(
            id: 2,
            name: 'Burger',
            price: 10.0,
            stock: 10,
            trackStock: true,
            categoryId: 1,
            categoryName: 'Mains',
            imageUrl: '/uploads/burger.png',
            localImagePath: img2.path,
          ),
          ProductModel(
            id: 3,
            name: 'Old Pizza',
            price: 12.0,
            categoryId: 1,
            categoryName: 'Mains',
            imageUrl: '/uploads/pizza_v1.png',
            localImagePath: img3Old.path,
          ),
          ProductModel(
            id: 4,
            name: 'Removed Fries',
            price: 4.0,
            categoryId: 1,
            categoryName: 'Mains',
            imageUrl: '/uploads/fries.png',
            localImagePath: img4Deleted.path,
          ),
        ],
        categories: [CategoryModel(id: 1, name: 'Mains')],
        syncedAt: DateTime.utc(2026, 11, 18, 10, 0),
      );

      ProductRepository.instance.cache = sqlite;
      await ProductCatalog.instance.ensureLoaded();
      expect(ProductCatalog.instance.products, hasLength(4));

      final apiCalls = <String>[];
      final imageDownloads = <String>[];
      Map<String, dynamic>? ackBody;

      final deltaClient = MockClient((request) async {
        apiCalls.add('${request.method} ${request.url.path}');
        if (request.url.path.endsWith('/api/products/sync-delta')) {
          expect(request.url.queryParameters['terminal_id'], '5');
          return http.Response(
            jsonEncode({
              'success': true,
              'terminal_id': 5,
              'has_changes': true,
              'server_time': '2026-11-18 15:20:00',
              'upserted_products': [
                // #2: stock/price changed ONLY, same image_url
                {
                  'id': 2,
                  'name': 'Burger',
                  'price': 11.5,
                  'stock': 25,
                  'track_stock': true,
                  'status': 'Active',
                  'stock_status': 'InStock',
                  'category_id': 1,
                  'category_name': 'Mains',
                  'image_url': '/uploads/burger.png',
                  'product_type': 'normal',
                },
                // #3: name + NEW image_url
                {
                  'id': 3,
                  'name': 'Deluxe Pizza',
                  'price': 14.0,
                  'status': 'Active',
                  'stock_status': 'InStock',
                  'category_id': 1,
                  'category_name': 'Mains',
                  'image_url': '/uploads/pizza_v2.png',
                  'product_type': 'normal',
                },
                // #5: brand new product
                {
                  'id': 5,
                  'name': 'New Brownie',
                  'price': 6.0,
                  'status': 'Active',
                  'stock_status': 'InStock',
                  'category_id': 1,
                  'category_name': 'Mains',
                  'image_url': '/uploads/brownie.png',
                  'product_type': 'normal',
                },
              ],
              'deleted_product_ids': [4],
              'synced_product_ids': [2, 3, 4, 5],
              'categories': [
                {'id': 1, 'name': 'Mains', 'status': 'Active'},
              ],
            }),
            200,
          );
        }
        if (request.url.path.endsWith('/api/products/sync-ack')) {
          ackBody = jsonDecode(request.body) as Map<String, dynamic>;
          return http.Response('{"success":true,"cleared_count":4}', 200);
        }
        return http.Response('{"success":false}', 404);
      });

      ImageSyncService.instance.client = MockClient((request) async {
        imageDownloads.add(request.url.path);
        return http.Response.bytes(
          pngB,
          200,
          headers: {'content-type': 'image/png'},
        );
      });

      ProductService.instance.client = deltaClient;
      CategoryService.instance.client = deltaClient;

      // Trigger incremental sync via refresh()
      final ok = await ProductCatalog.instance.refresh();
      expect(ok, isTrue);

      // Must call sync-delta + sync-ack ONLY (NEVER full GET /api/products!)
      expect(apiCalls, ['GET /api/products/sync-delta', 'POST /api/products/sync-ack']);
      expect(ackBody?['terminal_id'], 5);
      expect(ackBody?['product_ids'], [2, 3, 4, 5]);
      expect(ackBody?['synced_before'], '2026-11-18 15:20:00');

      // Must download ONLY pizza_v2.png and brownie.png (NEVER coffee.png or burger.png!)
      expect(imageDownloads.length, 2);
      expect(imageDownloads.any((u) => u.endsWith('/uploads/pizza_v2.png')), isTrue);
      expect(imageDownloads.any((u) => u.endsWith('/uploads/brownie.png')), isTrue);
      expect(imageDownloads.any((u) => u.endsWith('/uploads/coffee.png')), isFalse);
      expect(imageDownloads.any((u) => u.endsWith('/uploads/burger.png')), isFalse);

      // Verify local Android storage consistency:
      // - Unchanged #1 & same-image #2 files untouched
      expect(img1.existsSync(), isTrue);
      expect(img2.existsSync(), isTrue);
      // - Old #3 v1 image & deleted #4 image removed from disk
      expect(img3Old.existsSync(), isFalse);
      expect(img4Deleted.existsSync(), isFalse);

      // Verify offline SQLite readback in a fresh instance:
      final offlineRead = await SqliteProductCache().read('100');
      expect(offlineRead.products.map((p) => p.id).toList(), [1, 2, 3, 5]);
      expect(offlineRead.products.firstWhere((p) => p.id == 1).localImagePath, img1.path);
      final p2 = offlineRead.products.firstWhere((p) => p.id == 2);
      expect(p2.price, 11.5);
      expect(p2.stock, 25);
      expect(p2.localImagePath, img2.path);
      final p3 = offlineRead.products.firstWhere((p) => p.id == 3);
      expect(p3.name, 'Deluxe Pizza');
      expect(p3.localImagePath, isNot(img3Old.path));
      expect(File(p3.localImagePath!).existsSync(), isTrue);
      final p5 = offlineRead.products.firstWhere((p) => p.id == 5);
      expect(p5.name, 'New Brownie');
      expect(File(p5.localImagePath!).existsSync(), isTrue);
    });

    testWidgets('Proceed to Payment shows Update Products dialog when pending, syncs SQLite, and clears terminal', (tester) async {
      GoogleFonts.config.allowRuntimeFetching = false;
      ProductRepository.instance.cache = InMemoryProductCache();
      await ProductCatalog.instance.resetForTests();

      ProductSyncGateResult? gateResult;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => ElevatedButton(
                onPressed: () async {
                  gateResult = await checkProductSyncBeforeProceeding(context);
                },
                child: const Text('Proceed'),
              ),
            ),
          ),
        ),
      );

      // Tap Proceed while terminal 5 has pending updates
      await tester.tap(find.text('Proceed'));
      await tester.pumpAndSettle();

      // Dialog must appear with pending badge and Update Products button
      expect(find.text('Product Synchronization Required'), findsOneWidget);
      expect(find.text('2 updates pending'), findsOneWidget);
      expect(find.byKey(const Key('sync_required_update_btn')), findsOneWidget);

      // Tap Update Products → fetches Product API with terminal_id=5, updates SQLite, calls sync-ack
      await tester.tap(find.byKey(const Key('sync_required_update_btn')));
      await tester.pumpAndSettle();

      // Neat success dialog is shown with "Okay" button
      expect(find.text('Products Updated Successfully'), findsOneWidget);
      await tester.tap(find.text('Okay'));
      await tester.pumpAndSettle();

      expect(gateResult, ProductSyncGateResult.synced);
      expect(pendingForTerminal5, isFalse);
      expect(ProductCatalog.instance.productById(101)?.name, 'Updated Burger');

      // Second tap on Proceed → no pending updates → returns upToDate immediately without showing dialog
      gateResult = null;
      await tester.tap(find.text('Proceed'));
      await tester.pumpAndSettle();

      expect(gateResult, ProductSyncGateResult.upToDate);
      expect(find.text('Product Synchronization Required'), findsNothing);
    });

    test('ProductService write calls include Primary POS terminal_id & X-Terminal-Id header', () async {
      final writeReqs = <http.Request>[];
      ProductService.instance.client = MockClient((req) async {
        writeReqs.add(req);
        return http.Response('{"success":true}', 200);
      });

      await ProductService.instance.addProduct(name: 'Tea', price: 3.0);
      await ProductService.instance.updateProduct(id: 1, name: 'Tea 2', price: 4.0);
      await ProductService.instance.updateStockStatus(id: 1, outOfStock: true);
      await ProductService.instance.adjustStock(id: 1, newStock: 20);
      await ProductService.instance.deleteProduct(1);

      expect(writeReqs, hasLength(5));
      for (final req in writeReqs) {
        expect(req.headers['X-Terminal-Id'], '5');
      }
      // POST / PUT / PATCH carry terminal_id in JSON body
      for (final req in writeReqs.take(4)) {
        final body = jsonDecode(req.body) as Map<String, dynamic>;
        expect(body['terminal_id'], 5);
      }
      // DELETE carries terminal_id in query string
      expect(writeReqs.last.url.queryParameters['terminal_id'], '5');
    });

    testWidgets('InventoryScreen hides Actions column & Add Product button when logged in with Sub-Terminal', (tester) async {
      GoogleFonts.config.allowRuntimeFetching = false;
      tester.view.physicalSize = const Size(1400, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final memCache = InMemoryProductCache();
      await memCache.replaceCatalog(
        businessId: '100',
        products: [
          ProductModel(
            id: 1,
            name: 'Masala Dosa',
            price: 8.5,
            trackStock: true,
            stock: 15,
            categoryId: 1,
            categoryName: 'Mains',
          ),
        ],
        categories: [CategoryModel(id: 1, name: 'Mains')],
        syncedAt: DateTime.now(),
      );
      ProductRepository.instance.cache = memCache;
      await ProductCatalog.instance.resetForTests();
      await memCache.replaceCatalog(
        businessId: '100',
        products: [
          ProductModel(
            id: 1,
            name: 'Masala Dosa',
            price: 8.5,
            trackStock: true,
            stock: 15,
            categoryId: 1,
            categoryName: 'Mains',
          ),
        ],
        categories: [CategoryModel(id: 1, name: 'Mains')],
        syncedAt: DateTime.now(),
      );
      await ProductCatalog.instance.ensureLoaded();

      // 1. Primary Terminal → Add Product & ACTIONS column & Edit/Delete ARE shown
      await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: InventoryScreen())),
      );
      await tester.pumpAndSettle();

      expect(find.text('Masala Dosa'), findsOneWidget);
      expect(find.text('Add Product'), findsOneWidget);
      expect(find.text('ACTIONS'), findsOneWidget);
      expect(find.byTooltip('Edit'), findsOneWidget);
      expect(find.byTooltip('Delete'), findsOneWidget);
      // Add Stock / Quick Adjust Stock button must be removed even for tracked products
      expect(find.byTooltip('Quick Adjust Stock'), findsNothing);
      expect(find.byIcon(Icons.add_circle_outline_rounded), findsNothing);

      // 2. Switch to Sub-Terminal → Add Product & ACTIONS column & Edit/Delete MUST BE HIDDEN
      const subTerminal = TerminalModel(
        id: 15,
        businessId: '100',
        terminalName: 'Waiter Handheld 1',
        terminalCode: 'SUB-1',
        terminalType: 'Sub',
        status: 'Active',
      );
      SharedPreferences.setMockInitialValues({
        AppConstants.prefTerminal: subTerminal.toJsonString(),
      });
      await TerminalService.instance.loadStoredTerminal();

      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(body: InventoryScreen(key: ValueKey('sub_inventory'))),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Masala Dosa'), findsOneWidget);
      expect(find.text('Add Product'), findsNothing);
      expect(find.text('ACTIONS'), findsNothing);
      expect(find.byTooltip('Edit'), findsNothing);
      expect(find.byTooltip('Delete'), findsNothing);
    });
  });
}
