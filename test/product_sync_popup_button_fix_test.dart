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
import 'package:flutter_frontend/models/terminal_model.dart';
import 'package:flutter_frontend/services/image_sync_service.dart';
import 'package:flutter_frontend/services/product_service.dart';
import 'package:flutter_frontend/services/terminal_service.dart';
import 'package:flutter_frontend/widgets/product_sync_required_dialog.dart';

void main() {
  late Directory imagesDir;
  late Directory dbDir;
  late List<http.Request> recordedRequests;
  late bool syncStatusRequired;
  late bool syncSuccess;

  const terminal = TerminalModel(
    id: 1,
    businessId: '100',
    terminalName: 'Main Terminal',
    terminalCode: 'POS-1',
    terminalType: 'Primary',
    status: 'Active',
  );

  setUp(() async {
    GoogleFonts.config.allowRuntimeFetching = false;
    imagesDir = Directory.systemTemp.createTempSync('sync_popup_img_');
    dbDir = Directory.systemTemp.createTempSync('sync_popup_db_');
    ImageSyncService.setImagesDirPath(imagesDir.path);
    SqliteProductCache.directoryOverride = dbDir.path;

    recordedRequests = [];
    syncStatusRequired = true;
    syncSuccess = true;

    SharedPreferences.setMockInitialValues({
      AppConstants.prefTerminal: terminal.toJsonString(),
      AppConstants.prefToken: 'test-token',
      AppConstants.prefUser: jsonEncode({
        'id': 1,
        'business_id': '100',
        'customer_id': 'CUST-100',
        'role': 'Admin',
        'status': 'Active',
      }),
    });
    await TerminalService.instance.loadStoredTerminal();

    final mockClient = MockClient((request) async {
      recordedRequests.add(request);
      final path = request.url.path;

      if (path.endsWith('/api/products/sync-status')) {
        return http.Response(
          jsonEncode({
            'success': true,
            'terminal_id': 1,
            'sync_required': syncStatusRequired,
            'pending_count': syncStatusRequired ? 1 : 0,
            'pending_product_ids': syncStatusRequired ? [10] : [],
            'message': 'Some products have been updated in the Admin Panel. Please synchronize the latest product information before proceeding.',
          }),
          200,
        );
      }

      if (path == '/api/products/10') {
        if (!syncSuccess) {
          return http.Response(jsonEncode({'success': false, 'message': 'Network error'}), 500);
        }
        return http.Response(
          jsonEncode({
            'success': true,
            'product': {
              'id': 10,
              'name': 'Updated Dish',
              'price': 99.0,
              'stock': 20,
              'category_id': 1,
              'status': 'Active',
            },
          }),
          200,
        );
      }

      if (!syncSuccess && path.startsWith('/api/products')) {
        return http.Response(jsonEncode({'success': false, 'message': 'Network error'}), 500);
      }

      if (path.endsWith('/api/products/sync-ack')) {
        return http.Response(jsonEncode({'success': true}), 200);
      }

      return http.Response(jsonEncode({'success': true}), 200);
    });

    ProductService.instance.client = mockClient;
  });

  tearDown(() {
    try {
      imagesDir.deleteSync(recursive: true);
    } catch (_) {}
    try {
      dbDir.deleteSync(recursive: true);
    } catch (_) {}
  });

  group('Product Synchronization Popup & Button Fix Tests', () {
    testWidgets('Popup displays custom action title (Place Order / Kitchen In / Complete Order), message, Close and Update Product buttons', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: ProductSyncRequiredDialog(
              title: 'Place Order',
              pendingCount: 2,
              pendingProductIds: [10],
            ),
          ),
        ),
      );

      // Verify title matches expected action
      expect(find.text('Place Order'), findsOneWidget);

      // Verify message matches expected wording
      expect(
        find.textContaining('Some products have been updated in the Admin Panel.'),
        findsOneWidget,
      );
      expect(
        find.textContaining('Please synchronize the latest product information'),
        findsOneWidget,
      );

      // Verify Close and Update Product buttons exist (and Retry does NOT exist)
      expect(find.text('Close'), findsOneWidget);
      expect(find.text('Update Product'), findsOneWidget);
      expect(find.text('Retry'), findsNothing);
    });

    testWidgets('Clicking Close pops dialog without synchronizing', (tester) async {
      ProductSyncGateResult? result;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (ctx) => ElevatedButton(
                onPressed: () async {
                  result = await checkProductSyncBeforeProceeding(
                    ctx,
                    actionTitle: 'Kitchen In',
                  );
                },
                child: const Text('Open Sync Check'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open Sync Check'));
      await tester.pumpAndSettle();

      // Popup is visible
      expect(find.text('Kitchen In'), findsOneWidget);
      expect(find.text('Close'), findsOneWidget);

      // Click Close
      await tester.tap(find.text('Close'));
      await tester.pumpAndSettle();

      // Dialog is closed
      expect(find.text('Kitchen In'), findsNothing);
      expect(result, ProductSyncGateResult.cancelled);

      // Verify no GET /api/products/10 was requested
      final syncCalls = recordedRequests.where((r) => r.url.path == '/api/products/10');
      expect(syncCalls, isEmpty);
    });

    testWidgets('Clicking Update Product syncs only updated products into SQLite and returns synced without auto-proceeding', (tester) async {
      ProductSyncGateResult? result;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (ctx) => ElevatedButton(
                onPressed: () async {
                  result = await checkProductSyncBeforeProceeding(
                    ctx,
                    actionTitle: 'Complete Order',
                  );
                },
                child: const Text('Open Sync Check'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open Sync Check'));
      await tester.pumpAndSettle();

      // Dialog is open
      expect(find.text('Complete Order'), findsOneWidget);
      expect(find.text('Update Product'), findsOneWidget);

      // Click Update Product
      await tester.tap(find.text('Update Product'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pumpAndSettle();

      // Neat success dialog is shown with "Products Updated Successfully" and "Okay" button
      expect(find.text('Products Updated Successfully'), findsOneWidget);
      expect(find.text('Okay'), findsOneWidget);

      // Tap "Okay" button to close success popup
      await tester.tap(find.text('Okay'));
      await tester.pumpAndSettle();

      // All dialogs should be closed and return synced
      expect(find.text('Products Updated Successfully'), findsNothing);
      expect(find.text('Complete Order'), findsNothing);
      expect(result, ProductSyncGateResult.synced);

      // Verify ONLY product 10 was fetched (delta sync, not full catalog)
      final product10Calls = recordedRequests.where((r) => r.url.path == '/api/products/10');
      expect(product10Calls.length, 1);

      // Verify sync-ack was called
      final ackCalls = recordedRequests.where((r) => r.url.path.endsWith('/api/products/sync-ack'));
      expect(ackCalls.length, 1);
    });

    testWidgets('If synchronization fails, displays error message in popup and allows retry', (tester) async {
      syncSuccess = false; // Mock failure

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (ctx) => ElevatedButton(
                onPressed: () async {
                  await checkProductSyncBeforeProceeding(
                    ctx,
                    actionTitle: 'Place Order',
                  );
                },
                child: const Text('Open Sync Check'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open Sync Check'));
      await tester.pumpAndSettle();

      // Click Update Product
      await tester.tap(find.text('Update Product'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pumpAndSettle();

      // Dialog should REMAIN open and display standardized error message
      expect(find.text('Place Order'), findsOneWidget);
      expect(find.text('Update Product'), findsOneWidget);
      expect(find.text('Close'), findsOneWidget);
      expect(
        find.text(
          'Something went wrong. Please check the internet connection and try again.',
        ),
        findsWidgets,
      );
      expect(find.byKey(const Key('api_error_toaster')), findsOneWidget);
      await tester.tap(find.byKey(const Key('api_error_toaster_close')));
      await tester.pumpAndSettle();

      // Now fix connection and retry
      syncSuccess = true;
      await tester.tap(find.text('Update Product'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pumpAndSettle();

      // Successfully synchronized! Neat success dialog is shown
      expect(find.text('Products Updated Successfully'), findsOneWidget);
      expect(find.text('Okay'), findsOneWidget);

      await tester.tap(find.text('Okay'));
      await tester.pumpAndSettle();

      expect(find.text('Products Updated Successfully'), findsNothing);
      expect(find.text('Place Order'), findsNothing);
    });
  });
}
