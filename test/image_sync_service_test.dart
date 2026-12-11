import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:path/path.dart' as p;

import 'package:flutter_frontend/data/product_cache_sqlite.dart';
import 'package:flutter_frontend/data/product_repository.dart';
import 'package:flutter_frontend/models/product_model.dart';
import 'package:flutter_frontend/services/category_service.dart';
import 'package:flutter_frontend/services/image_sync_service.dart';
import 'package:flutter_frontend/services/product_service.dart';
import 'package:flutter_frontend/state/product_catalog.dart';
import 'package:flutter_frontend/widgets/product_image.dart';

/// Minimal valid 1x1 transparent PNG bytes so Flutter's Image.file decodes cleanly.
final Uint8List _validPngBytesA = Uint8List.fromList(<int>[
  0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x00, 0x00, 0x0D,
  0x49, 0x48, 0x44, 0x52, 0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
  0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4, 0x89, 0x00, 0x00, 0x00,
  0x0A, 0x49, 0x44, 0x41, 0x54, 0x78, 0x9C, 0x63, 0x00, 0x01, 0x00, 0x00,
  0x05, 0x00, 0x01, 0x0D, 0x0A, 0x2D, 0xB4, 0x00, 0x00, 0x00, 0x00, 0x49,
  0x45, 0x4E, 0x44, 0xAE, 0x42, 0x60, 0x82,
]);

final Uint8List _validPngBytesB = Uint8List.fromList(<int>[
  ..._validPngBytesA,
  0x00, // distinct payload for byte comparison
]);

List<File> _imageFilesIn(Directory dir) {
  if (!dir.existsSync()) return const [];
  return dir
      .listSync()
      .whereType<File>()
      .where((f) => p.basename(f.path).startsWith('product_'))
      .toList();
}

void main() {
  late Directory imagesDir;
  late Directory dbDir;

  setUp(() async {
    imagesDir = Directory.systemTemp.createTempSync('image_sync_test_');
    dbDir = Directory.systemTemp.createTempSync('product_db_sync_test_');
    ImageSyncService.setImagesDirPath(imagesDir.path);
    SqliteProductCache.directoryOverride = dbDir.path;
  });

  tearDown(() {
    SqliteProductCache.directoryOverride = null;
    try {
      if (imagesDir.existsSync()) imagesDir.deleteSync(recursive: true);
    } catch (_) {}
    try {
      if (dbDir.existsSync()) dbDir.deleteSync(recursive: true);
    } catch (_) {}
  });

  group('ImageSyncService Directory & Path Management', () {
    test('setImagesDirPath normalizes path and exposes cachedImagesDirPath', () {
      final unnormalized =
          '${imagesDir.path}${Platform.pathSeparator}sub${Platform.pathSeparator}..';
      ImageSyncService.setImagesDirPath(unnormalized);
      expect(ImageSyncService.cachedImagesDirPath, p.normalize(unnormalized));
    });

    test('initialize returns valid directory path and creates it', () async {
      final targetSubdir = p.join(imagesDir.path, 'custom_images');
      ImageSyncService.setImagesDirPath(targetSubdir);

      final path = await ImageSyncService.instance.initialize();
      expect(path, targetSubdir);
      expect(Directory(path).existsSync(), isTrue);
    });

    test('getCachedLocalPath returns null when directory is empty or URL is null', () {
      expect(
        ImageSyncService.getCachedLocalPath(101, 'http://example.com/img.jpg'),
        isNull,
      );
      expect(ImageSyncService.getCachedLocalPath(101, null), isNull);
      expect(ImageSyncService.getCachedLocalPath(101, ''), isNull);
    });

    test('getCachedLocalPath matches only the exact URL hash (never stale images)', () {
      const remoteUrl = 'http://example.com/products/burger.jpg';
      final urlHash = md5.convert(utf8.encode(remoteUrl)).toString().substring(0, 8);

      final filename = 'product_101_123456_1_$urlHash.jpg';
      final file = File(p.join(imagesDir.path, filename));
      file.writeAsBytesSync(_validPngBytesA);

      // Exact URL matches
      final found = ImageSyncService.getCachedLocalPath(101, remoteUrl);
      expect(found, isNotNull);
      expect(p.basename(found!), filename);

      // Different URL must NOT match stale file
      final stale = ImageSyncService.getCachedLocalPath(
        101,
        'http://example.com/products/new_burger.jpg',
      );
      expect(stale, isNull);
    });
  });

  group('ImageSyncService Complete Replacement, Updates & Deletes', () {
    test('replaceAllImages downloads images, clears old files, and updates stats', () async {
      // Seed an old orphaned image from a previous sync
      final staleFile = File(p.join(imagesDir.path, 'product_999_oldhash1.jpg'));
      staleFile.writeAsBytesSync(_validPngBytesA);
      expect(staleFile.existsSync(), isTrue);

      ImageSyncService.instance.client = MockClient((request) async {
        if (request.url.path.contains('pizza.png')) {
          return http.Response.bytes(
            _validPngBytesA,
            200,
            headers: {'content-type': 'image/png'},
          );
        }
        return http.Response('Not Found', 404);
      });

      final products = <ProductModel>[
        ProductModel(
          id: 42,
          name: 'Pizza',
          price: 20.0,
          imageUrl: '/uploads/pizza.png',
        ),
        ProductModel(
          id: 43,
          name: 'Water (no image)',
          price: 2.0,
          imageUrl: null,
        ),
      ];

      final enriched = await ImageSyncService.instance.replaceAllImages(products);
      expect(enriched[0].localImagePath, isNotNull);
      expect(enriched[1].localImagePath, isNull);

      final downloadedFile = File(enriched[0].localImagePath!);
      expect(downloadedFile.existsSync(), isTrue);
      expect(downloadedFile.readAsBytesSync(), _validPngBytesA);

      // Old orphaned image was deleted completely
      expect(staleFile.existsSync(), isFalse);

      // Only the 1 active product image exists on disk (no leftover staging dir)
      expect(_imageFilesIn(imagesDir), hasLength(1));
      final stats = await ImageSyncService.instance.getCacheStats();
      expect(stats['count'], 1);
      expect(stats['sizeBytes'], _validPngBytesA.length);
    });

    test('replaceAllImages deletes all cached images when API returns empty list', () async {
      final oldFile = File(p.join(imagesDir.path, 'product_1_abc12345.jpg'));
      oldFile.writeAsBytesSync(_validPngBytesA);
      expect(oldFile.existsSync(), isTrue);

      final enriched = await ImageSyncService.instance.replaceAllImages(const []);
      expect(enriched, isEmpty);
      expect(oldFile.existsSync(), isFalse);
      expect(_imageFilesIn(imagesDir), isEmpty);
    });

    test('rejects HTML error pages returned with HTTP 200 and handles 404 gracefully', () async {
      ImageSyncService.instance.client = MockClient((request) async {
        if (request.url.path.contains('ngrok_interstitial')) {
          return http.Response(
            '<html><body>ngrok warning</body></html>',
            200,
            headers: {'content-type': 'text/html; charset=utf-8'},
          );
        }
        if (request.url.path.contains('missing.jpg')) {
          return http.Response('Not found', 404);
        }
        return http.Response.bytes(
          _validPngBytesA,
          200,
          headers: {'content-type': 'image/png'},
        );
      });

      final enriched = await ImageSyncService.instance.replaceAllImages([
        ProductModel(id: 1, name: 'HTML Fail', price: 5, imageUrl: '/uploads/ngrok_interstitial.jpg'),
        ProductModel(id: 2, name: '404 Fail', price: 5, imageUrl: '/uploads/missing.jpg'),
        ProductModel(id: 3, name: 'Good', price: 5, imageUrl: '/uploads/good.png'),
      ]);

      expect(enriched[0].localImagePath, isNull);
      expect(enriched[1].localImagePath, isNull);
      expect(enriched[2].localImagePath, isNotNull);
      expect(_imageFilesIn(imagesDir), hasLength(1));
    });

    test('syncSingleProductImage deletes old image when image is updated or cleared', () async {
      ImageSyncService.instance.client = MockClient((request) async {
        if (request.url.path.contains('v1.png')) {
          return http.Response.bytes(
            _validPngBytesA,
            200,
            headers: {'content-type': 'image/png'},
          );
        }
        if (request.url.path.contains('v2.png')) {
          return http.Response.bytes(
            _validPngBytesB,
            200,
            headers: {'content-type': 'image/png'},
          );
        }
        return http.Response('Not found', 404);
      });

      // 1. Save initial v1 image
      final v1 = await ImageSyncService.instance.syncSingleProductImage(
        ProductModel(id: 10, name: 'Burger', price: 10, imageUrl: '/uploads/v1.png'),
      );
      expect(v1.localImagePath, isNotNull);
      final v1File = File(v1.localImagePath!);
      expect(v1File.existsSync(), isTrue);

      // 2. Update to v2 image → old v1 image MUST be deleted, only v2 exists
      final v2 = await ImageSyncService.instance.syncSingleProductImage(
        ProductModel(id: 10, name: 'Burger', price: 12, imageUrl: '/uploads/v2.png'),
        previousLocalPath: v1.localImagePath,
      );
      expect(v2.localImagePath, isNotNull);
      expect(v2.localImagePath, isNot(v1.localImagePath));
      expect(v1File.existsSync(), isFalse);
      expect(File(v2.localImagePath!).existsSync(), isTrue);
      expect(File(v2.localImagePath!).readAsBytesSync(), _validPngBytesB);
      expect(_imageFilesIn(imagesDir), hasLength(1));

      // 3. Remove product image (imageUrl: null) → v2 image MUST be deleted
      final cleared = await ImageSyncService.instance.syncSingleProductImage(
        ProductModel(id: 10, name: 'Burger', price: 12, imageUrl: null),
        previousLocalPath: v2.localImagePath,
      );
      expect(cleared.localImagePath, isNull);
      expect(File(v2.localImagePath!).existsSync(), isFalse);
      expect(_imageFilesIn(imagesDir), isEmpty);
    });

    test('deleteLocalImage deletes cached image for a product', () async {
      final file = File(p.join(imagesDir.path, 'product_99_12345_abcdef12.png'));
      file.writeAsBytesSync(_validPngBytesA);
      expect(file.existsSync(), isTrue);

      await ImageSyncService.instance.deleteLocalImage(99);
      expect(file.existsSync(), isFalse);
    });
  });

  group('End-to-End Complete Product + Image + SQLite Synchronization', () {
    late List<Map<String, dynamic>> serverProducts;
    late List<Uri> recordedProductRequests;
    late bool failProductsApi;

    setUp(() async {
      serverProducts = [
        {
          'id': 1,
          'name': 'Classic Burger',
          'sku': 'BRG-001',
          'price': 10.0,
          'status': 'Active',
          'stock_status': 'InStock',
          'category_id': 1,
          'category_name': 'Mains',
          'image_url': '/uploads/burger_v1.png',
          'product_type': 'normal',
        },
        {
          'id': 2,
          'name': 'Old Fries',
          'sku': 'FRS-002',
          'price': 4.0,
          'status': 'Active',
          'stock_status': 'InStock',
          'category_id': 2,
          'category_name': 'Sides',
          'image_url': '/uploads/fries.png',
          'product_type': 'normal',
        },
      ];
      recordedProductRequests = [];
      failProductsApi = false;

      final apiClient = MockClient((request) async {
        final path = request.url.path;
        if (path.startsWith('/api/categories')) {
          return http.Response(
            jsonEncode({
              'success': true,
              'categories': [
                {'id': 1, 'name': 'Mains', 'status': 'Active'},
                {'id': 2, 'name': 'Sides', 'status': 'Active'},
              ],
            }),
            200,
          );
        }
        if (path == '/api/products/sync-ack') {
          return http.Response(jsonEncode({'success': true}), 200);
        }
        if (path == '/api/products/modifiers/sync') {
          return http.Response(
            jsonEncode({'success': true, 'modifiers': [], 'modifier_sets': []}),
            200,
          );
        }
        if (path.startsWith('/api/products')) {
          recordedProductRequests.add(request.url);
          if (failProductsApi) {
            return http.Response(
              jsonEncode({'success': false, 'message': 'Offline'}),
              503,
            );
          }
          return http.Response(
            jsonEncode({
              'success': true,
              'products': serverProducts,
              'pagination': {
                'total': serverProducts.length,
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

      ImageSyncService.instance.client = MockClient((request) async {
        if (request.url.path.contains('burger_v2.png') ||
            request.url.path.contains('pizza_new.png')) {
          return http.Response.bytes(
            _validPngBytesB,
            200,
            headers: {'content-type': 'image/png'},
          );
        }
        return http.Response.bytes(
          _validPngBytesA,
          200,
          headers: {'content-type': 'image/png'},
        );
      });

      ProductRepository.instance.cache = SqliteProductCache();
      ProductService.instance.client = apiClient;
      CategoryService.instance.client = apiClient;
      ProductCatalog.instance.resolveBusinessId = () async => '100';
      await ProductCatalog.instance.resetForTests();
    });

    test('full sync on refresh handles added, updated, and deleted products + images + offline SQLite', () async {
      // ── Step 1: Manual full refresh syncs products & images ─────
      await ProductCatalog.instance.refresh(forceFull: true);
      expect(recordedProductRequests, hasLength(1));
      expect(recordedProductRequests.single.queryParameters['updated_since'], isNull);

      final initialBurger = ProductCatalog.instance.productById(1)!;
      final initialFries = ProductCatalog.instance.productById(2)!;
      expect(initialBurger.localImagePath, isNotNull);
      expect(initialFries.localImagePath, isNotNull);
      expect(File(initialBurger.localImagePath!).existsSync(), isTrue);
      expect(File(initialFries.localImagePath!).existsSync(), isTrue);
      expect(_imageFilesIn(imagesDir), hasLength(2));

      // Verify SQLite holds both products with their local_image_path
      final freshDbRead1 = await SqliteProductCache().read('100');
      expect(freshDbRead1.products, hasLength(2));
      expect(
        freshDbRead1.products.firstWhere((p) => p.id == 1).localImagePath,
        initialBurger.localImagePath,
      );

      // ── Step 2: Admin Panel updates #1 (name, price & image), deletes #2, adds #3 (and duplicate #3 guard)
      serverProducts = [
        {
          'id': 1,
          'name': 'Deluxe Burger',
          'sku': 'BRG-001',
          'price': 14.5,
          'status': 'Active',
          'stock_status': 'InStock',
          'category_id': 1,
          'category_name': 'Mains',
          'image_url': '/uploads/burger_v2.png',
          'product_type': 'normal',
        },
        {
          'id': 3,
          'name': 'Margherita Pizza',
          'sku': 'PZA-003',
          'price': 16.0,
          'status': 'Active',
          'stock_status': 'InStock',
          'category_id': 1,
          'category_name': 'Mains',
          'image_url': '/uploads/pizza_new.png',
          'product_type': 'normal',
        },
        // Duplicate product ID in API response should not create duplicate DB rows or images
        {
          'id': 3,
          'name': 'Margherita Pizza',
          'sku': 'PZA-003',
          'price': 16.0,
          'status': 'Active',
          'stock_status': 'InStock',
          'category_id': 1,
          'category_name': 'Mains',
          'image_url': '/uploads/pizza_new.png',
          'product_type': 'normal',
        },
      ];

      final ok = await ProductCatalog.instance.refresh();
      expect(ok, isTrue);

      // Full sync: must NOT send updated_since
      expect(recordedProductRequests, hasLength(2));
      expect(recordedProductRequests.last.queryParameters['updated_since'], isNull);

      // Verify catalog state: #1 updated, #2 deleted, #3 added (no duplicates)
      expect(ProductCatalog.instance.products.map((p) => p.id).toList(), [1, 3]);
      final updatedBurger = ProductCatalog.instance.productById(1)!;
      final newPizza = ProductCatalog.instance.productById(3)!;
      expect(updatedBurger.name, 'Deluxe Burger');
      expect(updatedBurger.price, 14.5);
      expect(ProductCatalog.instance.productById(2), isNull);

      // Old images (#1 v1 and deleted #2) MUST be completely deleted from storage
      expect(File(initialBurger.localImagePath!).existsSync(), isFalse);
      expect(File(initialFries.localImagePath!).existsSync(), isFalse);

      // New images (#1 v2 and #3) MUST exist in storage with fresh paths
      expect(updatedBurger.localImagePath, isNotNull);
      expect(updatedBurger.localImagePath, isNot(initialBurger.localImagePath));
      expect(File(updatedBurger.localImagePath!).existsSync(), isTrue);
      expect(File(updatedBurger.localImagePath!).readAsBytesSync(), _validPngBytesB);
      expect(newPizza.localImagePath, isNotNull);
      expect(File(newPizza.localImagePath!).existsSync(), isTrue);
      expect(_imageFilesIn(imagesDir), hasLength(2));

      // Verify SQLite consistency + offline barcode lookup + category filtering
      final reopenedSqlite = SqliteProductCache();
      final persisted = await reopenedSqlite.read('100');
      expect(persisted.products.map((p) => p.id).toList(), [1, 3]);
      expect(
        persisted.products.firstWhere((p) => p.id == 1).localImagePath,
        updatedBurger.localImagePath,
      );
      expect(
        persisted.products.firstWhere((p) => p.id == 3).localImagePath,
        newPizza.localImagePath,
      );

      final scannedPizza = await reopenedSqlite.findByScanCode('100', 'PZA-003');
      expect(scannedPizza, isNotNull);
      expect(scannedPizza!.id, 3);
      expect(scannedPizza.localImagePath, newPizza.localImagePath);

      final deletedScan = await reopenedSqlite.findByScanCode('100', 'FRS-002');
      expect(deletedScan, isNull);

      expect(
        ProductCatalog.instance.filter(categoryName: 'Mains').map((p) => p.id),
        [1, 3],
      );

      // ── Step 3: Failed / Offline refresh keeps existing SQLite & images intact
      failProductsApi = true;
      final offlineRefresh = await ProductCatalog.instance.refresh();
      expect(offlineRefresh, isFalse);
      expect(ProductCatalog.instance.products.map((p) => p.id).toList(), [1, 3]);
      expect(File(updatedBurger.localImagePath!).existsSync(), isTrue);
      expect(File(newPizza.localImagePath!).existsSync(), isTrue);
      expect(_imageFilesIn(imagesDir), hasLength(2));

      // ── Step 4: Single-product delete removes both SQLite row AND local image
      await ProductCatalog.instance.removeProduct(3);
      expect(ProductCatalog.instance.productById(3), isNull);
      expect(File(newPizza.localImagePath!).existsSync(), isFalse);
      expect(_imageFilesIn(imagesDir), hasLength(1));
      expect((await SqliteProductCache().read('100')).products.map((p) => p.id), [1]);
    });

    testWidgets('ProductImage displays directly from local storage file (Image.file)', (tester) async {
      final localFile = File(p.join(imagesDir.path, 'product_50_1_abcd1234.png'));
      localFile.writeAsBytesSync(_validPngBytesA);

      final productWithLocal = ProductModel(
        id: 50,
        name: 'Local Dish',
        price: 9.0,
        imageUrl: '/uploads/dish.png',
        localImagePath: localFile.path,
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ProductImage(
              product: productWithLocal,
              fallback: const Text('FALLBACK'),
            ),
          ),
        ),
      );
      await tester.pump();

      final imageWidget = tester.widget<Image>(find.byType(Image));
      expect(imageWidget.image, isA<FileImage>());
      expect((imageWidget.image as FileImage).file.path, localFile.path);
      expect(imageWidget.gaplessPlayback, isTrue);

      // Product with no image renders fallback directly without Image widget
      final productNoImage = ProductModel(
        id: 51,
        name: 'No Image Dish',
        price: 5.0,
        imageUrl: null,
        localImagePath: localFile.path, // even if stale path existed
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ProductImage(
              product: productNoImage,
              fallback: const Text('FALLBACK'),
            ),
          ),
        ),
      );
      await tester.pump();

      expect(find.text('FALLBACK'), findsOneWidget);
      expect(find.byType(Image), findsNothing);
    });

    test('optimized sync downloads ONLY newly added/updated images and reopens app with ZERO API or image downloads', () async {
      final downloadedImagePaths = <String>[];
      ImageSyncService.instance.client = MockClient((request) async {
        downloadedImagePaths.add(request.url.path);
        final bytes = request.url.path.contains('v2') || request.url.path.contains('new')
            ? _validPngBytesB
            : _validPngBytesA;
        return http.Response.bytes(
          bytes,
          200,
          headers: {'content-type': 'image/png'},
        );
      });

      // Step 1: Manual refresh downloads images for #1 and #2 once.
      await ProductCatalog.instance.refresh(forceFull: true);
      expect(recordedProductRequests, hasLength(1));
      expect(downloadedImagePaths, hasLength(2));
      final initialBurgerPath = ProductCatalog.instance.productById(1)!.localImagePath!;
      final initialFriesPath = ProductCatalog.instance.productById(2)!.localImagePath!;

      // Step 2: Simulate closing and reopening the app (new session + fresh SQLite handle).
      downloadedImagePaths.clear();
      recordedProductRequests.clear();
      ProductCatalog.instance.endSession();
      ProductRepository.instance.cache = SqliteProductCache();

      await ProductCatalog.instance.ensureLoaded();
      // ZERO Product API calls and ZERO image downloads on app reopen!
      expect(recordedProductRequests, isEmpty);
      expect(downloadedImagePaths, isEmpty);
      expect(ProductCatalog.instance.productById(1)!.localImagePath, initialBurgerPath);
      expect(ProductCatalog.instance.productById(2)!.localImagePath, initialFriesPath);
      expect(File(initialBurgerPath).existsSync(), isTrue);
      expect(File(initialFriesPath).existsSync(), isTrue);

      // Step 3: Refresh when #1 is unchanged (even price changed), #2 has a NEW image, and #3 is newly added.
      serverProducts = [
        {
          'id': 1,
          'name': 'Classic Burger (New Price)',
          'sku': 'BRG-001',
          'price': 11.5,
          'status': 'Active',
          'stock_status': 'InStock',
          'category_id': 1,
          'category_name': 'Mains',
          'image_url': '/uploads/burger_v1.png', // SAME image!
          'product_type': 'normal',
        },
        {
          'id': 2,
          'name': 'Loaded Fries',
          'sku': 'FRS-002',
          'price': 5.5,
          'status': 'Active',
          'stock_status': 'InStock',
          'category_id': 2,
          'category_name': 'Sides',
          'image_url': '/uploads/fries_v2.png', // UPDATED image!
          'product_type': 'normal',
        },
        {
          'id': 3,
          'name': 'New Salad',
          'sku': 'SLD-003',
          'price': 7.0,
          'status': 'Active',
          'stock_status': 'InStock',
          'category_id': 2,
          'category_name': 'Sides',
          'image_url': '/uploads/salad_new.png', // NEW product!
          'product_type': 'normal',
        },
      ];

      final ok = await ProductCatalog.instance.refresh(forceFull: true);
      expect(ok, isTrue);

      // Manual header refresh downloads all latest product images into Android local storage
      expect(downloadedImagePaths, hasLength(3));
      expect(downloadedImagePaths.any((p) => p.endsWith('/uploads/burger_v1.png')), isTrue);
      expect(downloadedImagePaths.any((p) => p.endsWith('/uploads/fries_v2.png')), isTrue);
      expect(downloadedImagePaths.any((p) => p.endsWith('/uploads/salad_new.png')), isTrue);

      // Verify all 3 local image files are saved and valid on disk
      final refreshedBurgerPath = ProductCatalog.instance.productById(1)!.localImagePath!;
      expect(File(refreshedBurgerPath).existsSync(), isTrue);

      // #2's old image was replaced with the new local file
      expect(File(initialFriesPath).existsSync(), isFalse);
      final updatedFriesPath = ProductCatalog.instance.productById(2)!.localImagePath!;
      expect(File(updatedFriesPath).existsSync(), isTrue);

      // #3's new image was saved locally
      final newSaladPath = ProductCatalog.instance.productById(3)!.localImagePath!;
      expect(File(newSaladPath).existsSync(), isTrue);
      expect(_imageFilesIn(imagesDir), hasLength(3));

      // Host-independent URL lookup (e.g. after ngrok domain change) resolves straight to local storage
      expect(
        ImageSyncService.getCachedLocalPathByUrl(
          'https://different-tunnel.ngrok-free.dev/uploads/burger_v1.png',
        ),
        refreshedBurgerPath,
      );

      // Step 4: Single-product update with unchanged image URL makes ZERO downloads
      downloadedImagePaths.clear();
      await ProductCatalog.instance.saveProduct(
        ProductModel(
          id: 1,
          name: 'Classic Burger Updated Again',
          price: 12.0,
          imageUrl: '/uploads/burger_v1.png',
        ),
      );
      expect(downloadedImagePaths, isEmpty);
      expect(ProductCatalog.instance.productById(1)!.localImagePath, refreshedBurgerPath);
    });
  });
}
