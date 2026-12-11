import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:flutter_frontend/constants/app_constants.dart';
import 'package:flutter_frontend/data/product_cache_sqlite.dart';
import 'package:flutter_frontend/data/product_repository.dart';
import 'package:flutter_frontend/models/category_model.dart';
import 'package:flutter_frontend/models/product_model.dart';
import 'package:flutter_frontend/models/terminal_model.dart';
import 'package:flutter_frontend/services/auth_service.dart';
import 'package:flutter_frontend/services/category_service.dart';
import 'package:flutter_frontend/services/image_sync_service.dart';
import 'package:flutter_frontend/services/product_service.dart';
import 'package:flutter_frontend/services/terminal_service.dart';
import 'package:flutter_frontend/state/product_catalog.dart';
import 'package:flutter_frontend/widgets/kitchen_in_dialog.dart';
import 'package:flutter_frontend/widgets/payment_method_dialog.dart';
import 'package:flutter_frontend/widgets/product_sync_required_dialog.dart';
import 'package:flutter_frontend/widgets/quick_sale_dialogs.dart';

void main() {
  late Directory imagesDir;
  late Directory dbDir;
  late List<http.Request> recordedRequests;

  const terminal = TerminalModel(
    id: 1,
    businessId: '100',
    terminalName: 'Main Terminal',
    terminalCode: 'POS-1',
    terminalType: 'Primary',
    status: 'Active',
  );

  final existingProduct1 = ProductModel(
    id: 1,
    name: 'Burger',
    price: 50.0,
    stock: 10,
    categoryId: 10,
    categoryName: 'Food',
    status: 'Active',
  );

  setUp(() async {
    GoogleFonts.config.allowRuntimeFetching = false;
    imagesDir = Directory.systemTemp.createTempSync('single_sync_img_');
    dbDir = Directory.systemTemp.createTempSync('single_sync_db_');
    ImageSyncService.setImagesDirPath(imagesDir.path);
    SqliteProductCache.directoryOverride = dbDir.path;

    recordedRequests = [];

    SharedPreferences.setMockInitialValues({
      AppConstants.prefTerminal: terminal.toJsonString(),
      AppConstants.prefToken: 'test-token',
      AppConstants.prefUser: jsonEncode({
        'id': 1,
        'business_id': '100',
        'customer_id': 'CUST-100',
        'company_name': 'Test Co',
        'owner_name': 'Owner',
        'username': 'admin',
        'email': 'admin@test.com',
        'phone': '1234567890',
        'industry': 'Restaurant',
        'role': 'Admin',
        'status': 'Active',
      }),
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
              {'id': 10, 'name': 'Food', 'status': 'Active'},
            ],
          }),
          200,
        );
      }

      if (path.endsWith('/api/products/sync-status')) {
        return http.Response(
          jsonEncode({
            'success': true,
            'terminal_id': 1,
            'sync_required': true,
            'pending_count': 1,
            'pending_product_ids': [2],
            'message': 'Product updated in Admin Panel',
          }),
          200,
        );
      }

      if (path == '/api/products/2') {
        return http.Response(
          jsonEncode({
            'success': true,
            'product': {
              'id': 2,
              'name': 'Pizza Super',
              'price': 120.0,
              'stock': 5,
              'category_id': 10,
              'category_name': 'Food',
              'status': 'Active',
              'product_type': 'normal',
            },
          }),
          200,
        );
      }

      if (path.endsWith('/api/products/sync-ack')) {
        return http.Response(
          jsonEncode({
            'success': true,
            'message': 'Acknowledged',
          }),
          200,
        );
      }

      if (path.endsWith('/api/products/sync-delta')) {
        return http.Response(
          jsonEncode({
            'success': true,
            'upserted_products': [
              {
                'id': 2,
                'name': 'Pizza Super',
                'price': 120.0,
                'stock': 5,
                'category_id': 10,
                'category_name': 'Food',
                'status': 'Active',
                'product_type': 'normal',
              }
            ],
            'deleted_product_ids': [],
            'synced_product_ids': [2],
            'categories': [
              {'id': 10, 'name': 'Food', 'status': 'Active'},
            ],
          }),
          200,
        );
      }

      if (path.endsWith('/api/payment-methods')) {
        return http.Response(
          jsonEncode({
            'success': true,
            'data': [
              {'id': 1, 'name': 'Cash', 'type': 'cash', 'is_active': 1},
            ],
          }),
          200,
        );
      }

      return http.Response('{"success": false}', 404);
    });

    ProductService.instance.client = mockClient;
    CategoryService.instance.client = mockClient;
    AuthService.instance.client = mockClient;
    ImageSyncService.instance.client = mockClient;

    ProductRepository.instance.cache = SqliteProductCache();
    ProductCatalog.instance.resolveBusinessId = () async => '100';
    await ProductCatalog.instance.resetForTests();
  });

  tearDown(() {
    SqliteProductCache.directoryOverride = null;
    try {
      imagesDir.deleteSync(recursive: true);
      dbDir.deleteSync(recursive: true);
    } catch (_) {}
  });

  test('Single product update synchronizes only the updated product details & image', () async {
    final sqlite = SqliteProductCache();
    await sqlite.replaceCatalog(
      businessId: '100',
      products: [existingProduct1],
      categories: [CategoryModel(id: 10, name: 'Food')],
      syncedAt: DateTime.now(),
    );

    await ProductCatalog.instance.ensureLoaded();

    expect(ProductCatalog.instance.products.length, 1);
    expect(ProductCatalog.instance.productById(1)?.name, 'Burger');
    expect(ProductCatalog.instance.productById(2), isNull);

    // Synchronize ONLY product 2
    final syncSuccess = await ProductCatalog.instance.syncUpdatedProducts([2]);
    expect(syncSuccess, isTrue);

    // Verify existing product 1 was preserved and product 2 was added
    expect(ProductCatalog.instance.products.length, 2);
    expect(ProductCatalog.instance.productById(1)?.name, 'Burger');
    expect(ProductCatalog.instance.productById(2)?.name, 'Pizza Super');
    expect(ProductCatalog.instance.productById(2)?.price, 120.0);

    // Verify GET /api/products/2 was called with business_id=100
    final getProductCalls = recordedRequests.where((r) => r.url.path == '/api/products/2').toList();
    expect(getProductCalls.length, 1);
    expect(getProductCalls.first.url.queryParameters['business_id'], '100');

    // Verify sync-ack was called for product 2
    final ackCalls = recordedRequests.where((r) => r.url.path.endsWith('/api/products/sync-ack')).toList();
    expect(ackCalls.length, 1);
    final ackBody = jsonDecode(ackCalls.first.body);
    expect(ackBody['product_ids'], [2]);
    expect(ackBody['business_id'], '100');
  });

  testWidgets('ProductSyncRequiredDialog displays Update Product button instead of Retry', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: ProductSyncRequiredDialog(
            pendingProductIds: [2],
            pendingCount: 1,
          ),
        ),
      ),
    );

    // Must show 'Update Product' and NOT 'Retry'
    expect(find.text('Update Product'), findsOneWidget);
    expect(find.text('Retry'), findsNothing);
  });

  testWidgets('KitchenInDialog catches sync required and shows Update Product button instead of Retry', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: KitchenInDialog(
            tableName: 'Table 1',
            initialOrderNum: '101',
            initialTotal: 100.0,
            itemCount: 1,
            onSendToKitchen: () async {
              throw ProductSyncRequiredException(
                message: 'Products have been updated in Admin Panel',
                pendingProductIds: const [2],
                pendingCount: 1,
              );
            },
            onFinish: () {},
          ),
        ),
      ),
    );

    // Initial load
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    // Must show 'Update Product' button instead of 'Retry'
    expect(find.text('Update Product'), findsOneWidget);
    expect(find.text('Retry'), findsNothing);
  });

  testWidgets('PaymentMethodSelectionDialog catches sync required and shows Update Product button instead of Retry', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: PaymentMethodSelectionDialog(
            grandTotal: 150.0,
            preLoadCheck: () async {
              throw ProductSyncRequiredException(
                message: 'Products have been updated in Admin Panel',
                pendingProductIds: const [2],
                pendingCount: 1,
              );
            },
          ),
        ),
      ),
    );

    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    // Must show 'Update Product' button instead of 'Retry'
    expect(find.text('Update Product'), findsOneWidget);
    expect(find.text('Retry'), findsNothing);
  });

  testWidgets('QuickSalePlaceOrderDialog catches sync required and shows Update Product button instead of Retry', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: QuickSalePlaceOrderDialog(
            grandTotal: 200.0,
            onPreCheck: () async {
              throw ProductSyncRequiredException(
                message: 'Products have been updated in Admin Panel',
                pendingProductIds: const [2],
                pendingCount: 1,
              );
            },
          ),
        ),
      ),
    );

    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    // Must show 'Update Product' button instead of 'Retry'
    expect(find.text('Update Product'), findsOneWidget);
    expect(find.text('Retry'), findsNothing);
  });
}
