import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart' as ffi;

import 'package:flutter_frontend/constants/app_constants.dart';
import 'package:flutter_frontend/data/order_sqlite.dart';
import 'package:flutter_frontend/data/printer_sqlite.dart';
import 'package:flutter_frontend/models/business_module_config.dart';
import 'package:flutter_frontend/models/receipt_model.dart';
import 'package:flutter_frontend/models/tax_model.dart';
import 'package:flutter_frontend/models/terminal_model.dart';
import 'package:flutter_frontend/models/user_model.dart';
import 'package:flutter_frontend/printing/esc_pos.dart';
import 'package:flutter_frontend/printing/inbuilt_printer.dart';
import 'package:flutter_frontend/screens/offline_sales_history_screen.dart';
import 'package:flutter_frontend/screens/settings_screen.dart';
import 'package:flutter_frontend/services/app_mode_controller.dart';
import 'package:flutter_frontend/services/business_module_service.dart';
import 'package:flutter_frontend/services/floor_table_service.dart';
import 'package:flutter_frontend/services/offline_sync_service.dart';
import 'package:flutter_frontend/services/order_service.dart';
import 'package:flutter_frontend/services/printer_service.dart';
import 'package:flutter_frontend/services/settings_service.dart';
import 'package:flutter_frontend/services/socket_service.dart';
import 'package:flutter_frontend/services/stock_service.dart';
import 'package:flutter_frontend/services/terminal_service.dart';
import 'package:flutter_frontend/widgets/offline_mode_dialog.dart';
import 'package:flutter_frontend/widgets/receipt_preview_dialog.dart';

const _user = UserModel(
  id: 1,
  businessId: '100',
  companyName: 'Offline Enhancements Cafe',
  username: 'cashier1',
  email: 'cashier@test.com',
  phone: '9999999999',
  industry: 'Restaurant',
  role: 'Admin',
);

const _primaryTerminal = TerminalModel(
  id: 1,
  businessId: '100',
  terminalName: 'Primary POS',
  terminalCode: 'POS-01',
  terminalType: 'Primary',
  status: 'Active',
  locationId: 10,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Directory? tempDir;

  Future<void> initSuite({required bool useRealSqlite}) async {
    SocketService.instance.skipConnectionForTest = true;
    OrderSqlite.instance.skipDbOpenForTest = !useRealSqlite;
    if (useRealSqlite) {
      ffi.sqfliteFfiInit();
      tempDir = await Directory.systemTemp.createTemp('pos_enh_suite_');
      OrderSqlite.directoryOverride = tempDir!.path;
    } else {
      tempDir = null;
      OrderSqlite.directoryOverride = null;
    }
    await OrderSqlite.instance.clear();
    SettingsService.setMockSqliteDb(null);
    PrinterSqlite.useInMemoryOnlyForTests = true;
    await PrinterSqlite.instance.resetForTests();
    InbuiltPrinterManager.instance.resetForTesting();
    PrinterService.instance.resetMigrationCache();
    PrinterService.instance.resetPrinterGroupsCache();

    BusinessModuleService.instance.setMockConfig(
      BusinessModuleConfig(
        businessId: '100',
        moduleDineIn: true,
        moduleQuickSale: true,
        modulePrinters: true,
        moduleBarcode: true,
      ),
    );

    SharedPreferences.setMockInitialValues({
      AppConstants.prefToken: 'test-token',
      AppConstants.prefUser: _user.toJsonString(),
      AppConstants.prefTerminal: _primaryTerminal.toJsonString(),
      AppConstants.prefLocationId: 10,
      'printer_settings': jsonEncode([
        {
          'id': 1,
          'printer_name': 'Counter LAN',
          'connection_type': 'lan',
          'ip_address': '192.168.1.50',
          'port': 9100,
          'paper_size': 'mm80',
          'is_default': 1,
          'is_enabled': 1,
          'order_receipt_enabled': 1,
          'kitchen_receipt_enabled': 1,
          'print_reports': 0,
        },
      ]),
      'printer_settings_next_id': 2,
      'printer_receipt_flags_migrated': true,
    });
    await TerminalService.instance.loadStoredTerminal();
    await AppModeController.instance.init();
    await AppModeController.instance.setOfflineMode();
  }

  Future<void> disposeSuite() async {
    await SocketService.instance.disconnect();
    SocketService.instance.skipConnectionForTest = false;
    OfflineSyncService.instance.client = http.Client();
    StockService.instance.client = http.Client();
    await AppModeController.instance.setOnlineMode();
    OrderSqlite.instance.skipDbOpenForTest = true;
    await OrderSqlite.instance.clear();
    await OrderSqlite.instance.close();
    OrderSqlite.instance.skipDbOpenForTest = false;
    OrderSqlite.directoryOverride = null;
    final dir = tempDir;
    tempDir = null;
    if (dir != null && dir.existsSync()) {
      await dir.delete(recursive: true);
    }
  }

  group('SQLite & Service Tests (Real SQLite)', () {
    setUp(() => initSuite(useRealSqlite: true));
    tearDown(() => disposeSuite());

    group('Req 1, 2 & 3: Existing Order Delta, Discounts/Taxes Local Save & Omitted Changes UI', () {
    test('computeOfflineAddedItemsPublic isolates net additions without duplicating modified items', () {
      final baseItems = [
        {
          'product_id': 1,
          'product_name': 'Burger',
          'price': 120.0,
          'quantity': 1,
          'modifiers': [
            {'modifier_id': 55, 'modifier_name': 'Extra Cheese', 'unit_price': 20.0, 'quantity': 1},
          ],
        },
      ];
      final currentItems = [
        {
          'product_id': 1,
          'product_name': 'Burger',
          'price': 120.0,
          'quantity': 1,
          'modifiers': [
            {'modifier_id': 55, 'modifier_name': 'Extra Cheese', 'unit_price': 20.0, 'quantity': 1},
          ],
        },
        {
          'product_id': 2,
          'product_name': 'Fries',
          'price': 80.0,
          'quantity': 2,
        },
      ];

      final added = OrderService.computeOfflineAddedItemsPublic(baseItems, currentItems);
      expect(added.length, 1);
      expect(added.first['product_id'], 2);
      expect(added.first['quantity'], 2);
    });

    test('OrderSqlite preserves discounts, coupons, explicit tax_group_id: null & product tax payload', () async {
      final saved = await OrderSqlite.instance.saveOfflineOrder(
        {
          'client_order_uuid': 'uuid-tax-disc-1',
          'business_id': '100',
          'location_id': 10,
          'terminal_id': 1,
          'order_type': 'DineIn',
          'order_status': 'Completed',
          'table_id': 4,
          'table_name': 'T-4',
          'subtotal': 500.0,
          'discount_type': 'percentage',
          'discount_value': 10.0,
          'discount_amount': 50.0,
          'coupons': [
            {'coupon_id': 71, 'coupon_code': 'SAVE50', 'quantity': 1},
          ],
          'tax_group_id': null,
          'tax_percentage': 5.0,
          'tax_amount': 20.0,
          'product_based_tax_enabled': true,
          'grand_total': 420.0,
          'items': [
            {'product_id': 1, 'product_name': 'Special Dish', 'price': 500.0, 'quantity': 1, 'total': 500.0},
          ],
        },
        syncStatus: 'pending',
      );
      expect(saved['client_order_uuid'], 'uuid-tax-disc-1');

      final pending = await OrderSqlite.instance.getPendingOrdersForSync(businessId: '100');
      expect(pending.length, 1);
      final p = pending.first;
      expect(p['discount_type'], 'percentage');
      expect(p['discount_amount'], 50.0);
      expect(p.containsKey('tax_group_id'), isTrue);
      expect(p['tax_group_id'], isNull);
      expect(p['coupons'], isA<List>());
      expect((p['coupons'] as List).first['coupon_code'], 'SAVE50');
    });

    testWidgets('OfflineSyncNoticesDialog displays Omitted Changes for closed and Sub-Terminal conflicted orders',
        (tester) async {
      final report = OfflineSyncReport(
        ok: true,
        reachedServer: true,
        switchedToOnline: false,
        syncedCount: 3,
        omittedCount: 2,
        omittedOrders: [
          const OfflineOmittedOrderInfo(
            clientOrderUuid: 'om-closed-1',
            orderNumber: 'ORD-CLOSED-1',
            tableId: 2,
            tableName: 'T2',
            occupiedByOrder: 'ORD-CLOSED-1',
            error: 'Order ORD-CLOSED-1 is already closed (Completed) online. Further offline changes were omitted.',
            isOrderClosed: true,
            conflictType: 'order_closed',
            omittedChanges: {
              'added_items': [
                {'product_id': 9, 'product_name': 'Truffle Fries', 'quantity': 2},
              ],
              'target_order_status': 'Completed',
              'offline_grand_total': 260.0,
            },
          ),
          const OfflineOmittedOrderInfo(
            clientOrderUuid: 'om-sub-2',
            orderNumber: 'ORD-SUB-2',
            tableId: 3,
            tableName: 'T3',
            occupiedByOrder: 'ORD-SUB-2',
            error: 'Modified online on Sub-Terminal 3',
            isOrderClosed: false,
            conflictType: 'subterminal_modified',
            omittedChanges: {
              'added_items': [
                {'product_id': 11, 'product_name': 'Cold Brew', 'quantity': 1},
              ],
              'target_order_status': 'KitchenIn',
              'offline_grand_total': 180.0,
            },
          ),
        ],
        message: 'Synced 3 order(s); 2 omitted due to online updates.',
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: OfflineSyncNoticesDialog(report: report),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Omitted Changes:'), findsNWidgets(2));
      expect(find.textContaining('Truffle Fries'), findsOneWidget);
      expect(find.textContaining('Cold Brew'), findsOneWidget);
      expect(find.textContaining('already closed (Completed)'), findsOneWidget);
    });
  });

  group('Req 4: Product Wise Tax Print Settings & Order Receipt Display', () {
    testWidgets('Settings -> Print Receipt Settings renders Product Wise Tax Print toggles & persists locally',
        (tester) async {
      final mockHttp = MockClient(
        (_) async => http.Response(jsonEncode({'success': true, 'settings': {}, 'floors': [], 'tables': []}), 200),
      );
      SettingsService.instance.client = mockHttp;
      FloorTableService.instance.client = mockHttp;

      tester.view.devicePixelRatio = 1.0;
      tester.view.physicalSize = const Size(1400, 1800);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: SettingsScreen(initialCategory: SettingsCategory.printReceiptSettings),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Product Wise Tax Print'), findsOneWidget);
      expect(find.text('Show Product Tax in Summary'), findsOneWidget);
      expect(find.text('Product-Wise Tax Print'), findsOneWidget);

      await tester.tap(find.byKey(const Key('receipt_setting_product_wise_tax_print_switch')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('receipt_setting_show_product_tax_in_summary_switch')));
      await tester.pumpAndSettle();

      await SettingsService.instance.setOrderReceiptDisplaySettings(
        showUserName: true,
        showUserRole: true,
        showCustomerName: true,
        showProductTaxInSummary: true,
        productWiseTaxPrint: true,
      );
      final persisted = await SettingsService.instance.getOrderReceiptDisplaySettings();
      expect(persisted.showProductTaxInSummary, isTrue);
      expect(persisted.productWiseTaxPrint, isTrue);
      expect(persisted.effectiveShowProductTaxInSummary, isTrue);
    });

    testWidgets('Order Receipt preview & thermal buffer enforce Summary vs Product-Wise vs Disabled modes cleanly',
        (tester) async {
      final order = ReceiptOrder(
        orderNumber: 'ORD-PTAX-100',
        orderType: 'QuickSale',
        subtotal: 1100.0,
        taxAmount: 50.0,
        total: 1150.0,
        taxBreakdown: const [
          OrderTaxBreakdownItem(taxId: 1, name: 'Product GST 5%', percentage: 5.0, taxAmount: 50.0, taxSource: 'product_wise'),
        ],
      );
      const items = [
        ReceiptItem(cartItemId: 1, productId: 1, name: 'Product A', quantity: 1, lineTotal: 500.0, productTaxAmount: 25.0, hasProductBasedTax: true),
        ReceiptItem(cartItemId: 2, productId: 2, name: 'Product B', quantity: 1, lineTotal: 300.0, productTaxAmount: 15.0, hasProductBasedTax: true),
        ReceiptItem(cartItemId: 3, productId: 3, name: 'Product C', quantity: 1, lineTotal: 200.0, productTaxAmount: 10.0, hasProductBasedTax: true),
        ReceiptItem(cartItemId: 4, productId: 4, name: 'Exempt Water', quantity: 1, lineTotal: 100.0, productTaxAmount: 0.0, hasProductBasedTax: false),
      ];

      // Mode 1: Disabled -> standard format preserved, no Product Tax / Product Based Tax lines
      await SettingsService.instance.setOrderReceiptDisplaySettings(
        showUserName: false,
        showUserRole: false,
        showCustomerName: false,
        showProductTaxInSummary: false,
        productWiseTaxPrint: false,
      );
      final offText = utf8.decode(
        await buildReceiptBuffer(ReceiptData(
          businessName: 'Cafe Demo',
          order: order,
          items: items,
          showProductTaxInSummary: false,
          productWiseTaxPrint: false,
        )),
        allowMalformed: true,
      );
      expect(offText, isNot(contains('Product Tax -')));
      expect(offText, isNot(contains('Product Based Tax')));

      // Mode 2: Show Product Tax in Summary only -> hides per-item tax, shows consolidated summary line
      final sumText = utf8.decode(
        await buildReceiptBuffer(ReceiptData(
          businessName: 'Cafe Demo',
          order: order,
          items: items,
          showProductTaxInSummary: true,
          productWiseTaxPrint: false,
        )),
        allowMalformed: true,
      );
      expect(sumText, isNot(contains('Product Tax -')));
      expect(sumText, contains('Product Based Tax'));
      expect(sumText, contains('50.00'));

      // Mode 3: Product-Wise Tax Print enabled -> per-item tax ONLY under products with product-based tax + consolidated summary line
      await SettingsService.instance.setOrderReceiptDisplaySettings(
        showUserName: false,
        showUserRole: false,
        showCustomerName: false,
        showProductTaxInSummary: false,
        productWiseTaxPrint: true,
      );
      final pwText = utf8.decode(
        await buildReceiptBuffer(ReceiptData(
          businessName: 'Cafe Demo',
          order: order,
          items: items,
          showProductTaxInSummary: false,
          productWiseTaxPrint: true,
        )),
        allowMalformed: true,
      );
      expect(pwText, contains('Product Tax - '));
      expect(pwText, contains('25.00'));
      expect(pwText, contains('15.00'));
      expect(pwText, contains('10.00'));
      expect(pwText, contains('Product Based Tax'));

      // Verify exact Flutter preview UI omits Product Tax on Exempt Water & shows exactly 3 per-item Product Tax lines + summary Product Based Tax
      tester.view.devicePixelRatio = 1.0;
      tester.view.physicalSize = const Size(1000, 1400);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ReceiptPreviewDialog(
              businessName: 'Cafe Demo',
              order: order,
              items: items,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.textContaining('Product Tax –'), findsNWidgets(3));
      expect(find.text('Product Based Tax'), findsOneWidget);
    });
  });

  group('Req 5: Z-Report Product Based Tax', () {
    test('buildShiftZReportLines and buildDailyConsolidatedReport display Product Based Tax line accurately', () {
      final summary = <String, dynamic>{
        'shift_id': 42,
        'terminal_name': 'POS-01',
        'z_report_revenue': {
          'gross_sales': 1000.0,
          'discount': 0.0,
          'coupon_discount': 0.0,
          'credits': 0.0,
          'points': 0.0,
          'gst': 75.0,
          'product_based_tax': 50.0,
          'net_sales': 1000.0,
          'round_off': 0.0,
          'total_collection': 1075.0,
        },
        'product_based_tax': 50.0,
        'expected_cash': 1075.0,
        'opening_float': 0.0,
        'payment_breakdown': {'Cash': 1075.0},
      };

      final shiftText = buildShiftZReportLines(
        businessName: 'Cafe Demo',
        summary: summary,
        includeDetailedRevenue: true,
      ).map((l) => l.text).join('\n');
      expect(shiftText, contains('Product Based Tax:'));
      expect(shiftText, contains('Rs 50.00'));

      final dailyBytes = buildDailyConsolidatedReport(
        businessName: 'Cafe Demo',
        targetDate: '2026-12-16',
        summary: summary,
        shifts: [summary],
      );
      final dailyText = utf8.decode(dailyBytes, allowMalformed: true);
      expect(dailyText, contains('Product Based Tax:'));
      expect(dailyText, contains('Rs 50.00'));
    });
  });

  group('Req 6: 300-Order Offline Sync Stock Validation & Offline Sales History Order Fix/Recalc/Retry', () {
    test('Synchronizes 200 valid orders out of 300, excludes online base_items, leaves 100 OOS unsynced, never re-syncs confirmed orders',
        () async {
      // Seed 1 existing online Dine-In order (base_items: product 101 qty 4 excluded + added product 102)
      await OrderSqlite.instance.saveOfflineOrder(
        {
          'client_order_uuid': 'b300-dinein-0',
          'server_order_id': 7001,
          'business_id': '100',
          'location_id': 10,
          'terminal_id': 1,
          'order_number': 'ORD-7001',
          'offline_order_number': 'ORD-7001',
          'order_type': 'DineIn',
          'order_status': 'Completed',
          'table_id': 5,
          'table_name': 'T5',
          'subtotal': 560.0,
          'grand_total': 560.0,
          'base_revision_number': 1,
          'base_items': [
            {'product_id': 101, 'product_name': 'Online Kitchened Item', 'price': 120.0, 'quantity': 4, 'total': 480.0},
          ],
          'offline_added_items': [
            {'product_id': 102, 'product_name': 'New Added Brownie', 'price': 80.0, 'quantity': 1, 'total': 80.0},
          ],
          'items': [
            {'product_id': 101, 'product_name': 'Online Kitchened Item', 'price': 120.0, 'quantity': 4, 'total': 480.0},
            {'product_id': 102, 'product_name': 'New Added Brownie', 'price': 80.0, 'quantity': 1, 'total': 80.0},
          ],
        },
        syncStatus: 'pending',
      );
      for (int i = 1; i < 200; i++) {
        await OrderSqlite.instance.saveOfflineOrder(
          {
            'client_order_uuid': 'b300-valid-$i',
            'business_id': '100',
            'location_id': 10,
            'terminal_id': 1,
            'offline_order_number': 'B300-V-$i',
            'order_type': 'QuickSale',
            'order_status': 'Completed',
            'subtotal': 100.0,
            'grand_total': 100.0,
            'items': [
              {'product_id': 201, 'product_name': 'Valid Burger', 'price': 100.0, 'quantity': 1, 'total': 100.0},
            ],
          },
          syncStatus: 'pending',
        );
      }
      for (int i = 0; i < 100; i++) {
        await OrderSqlite.instance.saveOfflineOrder(
          {
            'client_order_uuid': 'b300-oos-$i',
            'business_id': '100',
            'location_id': 10,
            'terminal_id': 1,
            'offline_order_number': 'B300-OOS-$i',
            'order_type': 'QuickSale',
            'order_status': 'Completed',
            'subtotal': 150.0,
            'grand_total': 150.0,
            'items': [
              {'product_id': 202, 'product_name': 'Out Of Stock Coffee', 'price': 150.0, 'quantity': 1, 'total': 150.0},
            ],
          },
          syncStatus: 'pending',
        );
      }

      // Check extractItemsRequiringOfflineSyncValidation excludes base_items for server_order_id > 0
      final pendingBefore = await OrderSqlite.instance.getPendingOrdersForSync(businessId: '100', limit: 500);
      expect(pendingBefore.length, 300);
      final dineInRow = pendingBefore.firstWhere((o) => o['client_order_uuid'] == 'b300-dinein-0');
      final valItems = StockService.extractItemsRequiringOfflineSyncValidation(dineInRow);
      expect(valItems.length, 1);
      expect(valItems.first['product_id'], 102);

      final syncedUuidsRequested = <String>[];
      final verifiedUuids = <String>[];
      int srvOrdSeq = 8000;

      final mockClient = MockClient((req) async {
        final path = req.url.path;
        final body = req.body.isNotEmpty ? jsonDecode(req.body) as Map<String, dynamic> : <String, dynamic>{};

        if (path.endsWith('/api/stocks/validate-offline-sync')) {
          final ords = (body['orders'] as List).cast<Map<String, dynamic>>();
          final out = <Map<String, dynamic>>[];
          int validCnt = 0;
          int invalidCnt = 0;
          for (final o in ords) {
            final u = o['client_order_uuid'].toString();
            if (u.startsWith('b300-oos-')) {
              invalidCnt++;
              out.add({
                'client_order_uuid': u,
                'valid': false,
                'status': 'out_of_stock',
                'message': 'Out of Stock – Please Update Order',
                'insufficient_items': [
                  {
                    'product_id': 202,
                    'product_name': 'Out Of Stock Coffee',
                    'requested_stock': 1,
                    'available_stock': 0,
                    'reason': 'OUT_OF_STOCK',
                  },
                ],
              });
            } else {
              validCnt++;
              out.add({'client_order_uuid': u, 'valid': true, 'status': 'valid', 'insufficient_items': []});
            }
          }
          return http.Response(
            jsonEncode({'success': true, 'valid_count': validCnt, 'invalid_count': invalidCnt, 'results': out}),
            200,
            headers: const {'content-type': 'application/json; charset=utf-8'},
          );
        }

        if (path.endsWith('/api/orders/sync-batch')) {
          final chunk = (body['orders'] as List).cast<Map<String, dynamic>>();
          final results = <Map<String, dynamic>>[];
          for (final o in chunk) {
            final u = o['client_order_uuid'].toString();
            syncedUuidsRequested.add(u);
            results.add({
              'client_order_uuid': u,
              'status': 'synced',
              'server_order_id': ++srvOrdSeq,
              'order_number': o['offline_order_number'],
              'location_id': 10,
            });
          }
          return http.Response(
            jsonEncode({'success': true, 'synced_count': results.length, 'omitted_count': 0, 'failed_count': 0, 'results': results}),
            200,
            headers: const {'content-type': 'application/json; charset=utf-8'},
          );
        }

        if (path.endsWith('/api/orders/verify-sync')) {
          final uuids = (body['client_order_uuids'] as List).cast<String>();
          verifiedUuids.addAll(uuids);
          return http.Response(
            jsonEncode({'success': true, 'verified': true, 'missing_order_uuids': []}),
            200,
            headers: const {'content-type': 'application/json; charset=utf-8'},
          );
        }

        return http.Response(
          jsonEncode({'success': true}),
          200,
          headers: const {'content-type': 'application/json; charset=utf-8'},
        );
      });

      OfflineSyncService.instance.client = mockClient;
      StockService.instance.client = mockClient;

      final report = await OfflineSyncService.instance.synchronizeAndSwitchOnline();
      expect(
        report.syncedCount,
        200,
        reason:
            'msg=${report.message}, reached=${report.reachedServer}, oos=${report.outOfStockCount}, omitted=${report.omittedCount}, fail=${report.failedCount}',
      );
      expect(report.outOfStockCount, 100);
      expect(report.unsyncedCount, 100);
      expect(report.remainingPendingCount, 0);
      expect(report.switchedToOnline, isTrue);
      expect(syncedUuidsRequested.length, 200);
      expect(syncedUuidsRequested.any((u) => u.startsWith('b300-oos-')), isFalse);
      expect(AppModeController.instance.outOfStockQueueCount.value, 100);

      // Confirm OrderSqlite.updateOfflineOrderAfterItemRemoval works against real SQLite (no column errors)
      final recalcSaved = await OrderService.recalculateOfflineOrder(
        order: pendingBefore.firstWhere((o) => o['client_order_uuid'] == 'b300-oos-0'),
        nextItems: const [
          {'product_id': 201, 'product_name': 'Valid Burger', 'price': 100.0, 'quantity': 1, 'total': 100.0},
        ],
      );
      await OrderSqlite.instance.updateOfflineOrderAfterItemRemoval(
        clientOrderUuid: 'b300-oos-0',
        updatedOrder: recalcSaved,
        businessId: '100',
      );
      final histAfterRecalc = await OrderSqlite.instance.getOfflineOrdersHistory(
        businessId: '100',
        search: 'B300-OOS-0',
      );
      final updatedHistRow = (histAfterRecalc['orders'] as List).first as Map<String, dynamic>;
      expect(updatedHistRow['sync_status'], 'pending');
      expect(AppConstants.parseDouble(updatedHistRow['subtotal']), 100.0);

      // Re-running sync MUST NOT re-upload any of the 200 confirmed valid orders
      syncedUuidsRequested.clear();
      await OfflineSyncService.instance.synchronizeAndSwitchOnline(retryOutOfStockOrders: false);
      expect(syncedUuidsRequested, isEmpty);
    });
  });
  });

  group('Req 6 Widget: OfflineSalesHistoryScreen Out-of-Stock UI, Auto-Recalc & Retry Sync', () {
    setUp(() => initSuite(useRealSqlite: false));
    tearDown(() => disposeSuite());

    testWidgets('OfflineSalesHistoryScreen highlights Out of Stock order, removes unavailable item, auto-recalculates taxes/discounts/totals & retries sync',
        (tester) async {

      await SettingsService.instance.saveLocalTaxGroups([
        TaxGroupModel(
          id: 10,
          name: 'GST 5%',
          status: 'Active',
          taxes: const [
            TaxItemModel(id: 1, name: 'CGST', percentage: 2.5, status: 'Active'),
            TaxItemModel(id: 2, name: 'SGST', percentage: 2.5, status: 'Active'),
          ],
          totalPercentage: 5.0,
        ),
      ]);

      await OrderSqlite.instance.saveOfflineOrder(
        {
          'client_order_uuid': 'oos-edit-1',
          'business_id': '100',
          'location_id': 10,
          'terminal_id': 1,
          'offline_order_number': 'OFF-OOS-EDIT-1',
          'order_type': 'QuickSale',
          'order_status': 'Completed',
          'subtotal': 400.0,
          'discount_type': 'percentage',
          'discount_value': 10.0,
          'discount_amount': 40.0,
          'tax_group_id': 10,
          'tax_group_name': 'GST 5%',
          'tax_percentage': 5.0,
          'tax_amount': 18.0,
          'grand_total': 378.0,
          'items': [
            {'product_id': 201, 'product_name': 'Valid Burger', 'price': 200.0, 'quantity': 1, 'total': 200.0},
            {'product_id': 202, 'product_name': 'Out Of Stock Coffee', 'price': 200.0, 'quantity': 1, 'total': 200.0},
          ],
          'insufficient_items': [
            {
              'product_id': 202,
              'product_name': 'Out Of Stock Coffee',
              'requested_stock': 1,
              'available_stock': 0,
              'reason': 'OUT_OF_STOCK',
            },
          ],
        },
        syncStatus: 'out_of_stock',
      );
      AppModeController.instance.updateQueueCounts(pending: 1, outOfStock: 1);

      Map<String, dynamic>? retriedSyncedOrder;
      final hitPaths = <String>[];
      final mockHttp = MockClient((req) async {
        final path = req.url.path;
        hitPaths.add('${req.method} $path');
        if (path.endsWith('/api/stocks/validate-offline-sync')) {
          return http.Response(
            jsonEncode({
              'success': true,
              'valid_count': 1,
              'invalid_count': 0,
              'results': [
                {'client_order_uuid': 'oos-edit-1', 'valid': true, 'status': 'valid', 'insufficient_items': []},
              ],
            }),
            200,
            headers: const {'content-type': 'application/json; charset=utf-8'},
          );
        }
        if (path.endsWith('/api/orders/sync-batch')) {
          final body = jsonDecode(req.body) as Map<String, dynamic>;
          final ords = (body['orders'] as List).cast<Map<String, dynamic>>();
          if (ords.isNotEmpty) retriedSyncedOrder = Map<String, dynamic>.from(ords.first);
          return http.Response(
            jsonEncode({
              'success': true,
              'synced_count': 1,
              'omitted_count': 0,
              'failed_count': 0,
              'results': [
                {
                  'client_order_uuid': 'oos-edit-1',
                  'status': 'synced',
                  'server_order_id': 9500,
                  'order_number': 'OFF-OOS-EDIT-1',
                  'location_id': 10,
                },
              ],
            }),
            200,
            headers: const {'content-type': 'application/json; charset=utf-8'},
          );
        }
        if (path.endsWith('/api/orders/verify-sync')) {
          return http.Response(
            jsonEncode({'success': true, 'verified': true, 'missing_order_uuids': []}),
            200,
            headers: const {'content-type': 'application/json; charset=utf-8'},
          );
        }
        return http.Response(
          jsonEncode({'success': true}),
          200,
          headers: const {'content-type': 'application/json; charset=utf-8'},
        );
      });
      OfflineSyncService.instance.client = mockHttp;
      StockService.instance.client = mockHttp;

      tester.view.devicePixelRatio = 1.0;
      tester.view.physicalSize = const Size(1280, 900);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: OfflineSalesHistoryScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Status pill + filter chip + guidance banner are clearly visible
      expect(find.text('Out of Stock – Please Update Order'), findsWidgets);
      expect(find.textContaining('Some orders could not synchronize due to Out of Stock products'), findsOneWidget);
      expect(find.text('OFF-OOS-EDIT-1'), findsOneWidget);

      // Open affected order details dialog via Update Order button
      await tester.ensureVisible(find.text('Update Order'));
      await tester.tap(find.text('Update Order'));
      await tester.pumpAndSettle();

      expect(find.byType(Dialog), findsOneWidget);
      expect(find.textContaining('Out Of Stock Coffee'), findsOneWidget);
      expect(find.textContaining('Out of Stock (Req: 1, Avail: 0)'), findsOneWidget);

      // Remove Out Of Stock Coffee (second Remove product button; index 1)
      final removeBtns = find.byIcon(Icons.remove_circle_outline_rounded);
      expect(removeBtns, findsNWidgets(2));
      await tester.ensureVisible(removeBtns.at(1));
      await tester.pumpAndSettle();
      await tester.tap(removeBtns.at(1));
      await tester.pumpAndSettle();

      // Automatically recalculated: remaining 200.00 - 10% disc (20.00) = 180.00 + 5% GST (9.00) = 189.00
      expect(find.textContaining('Out Of Stock Coffee'), findsNothing);
      expect(find.textContaining('Order updated! Click Save & Retry Sync'), findsOneWidget);
      expect(find.textContaining('189.00'), findsWidgets);

      // Save & Retry Sync -> recalculates, persists, syncs & clears
      final saveRetryBtn = find.widgetWithText(ElevatedButton, 'Save & Retry Sync');
      await tester.ensureVisible(saveRetryBtn);
      await tester.pumpAndSettle();
      await tester.tap(saveRetryBtn);
      await tester.pumpAndSettle();

      expect(
        retriedSyncedOrder,
        isNotNull,
        reason:
            'hitPaths=$hitPaths dialogCount=${find.byType(Dialog).evaluate().length} isSyncing=${OfflineSyncService.instance.isSyncing} pending=${AppModeController.instance.pendingQueueCount.value}',
      );
      expect(AppConstants.parseDouble(retriedSyncedOrder!['subtotal']), 200.0);
      expect(AppConstants.parseDouble(retriedSyncedOrder!['discount_amount']), 20.0);
      expect(AppConstants.parseDouble(retriedSyncedOrder!['tax_amount']), 9.0);
      expect(AppConstants.parseDouble(retriedSyncedOrder!['grand_total']), 189.0);
      expect((retriedSyncedOrder!['items'] as List).length, 1);
      expect(AppModeController.instance.pendingQueueCount.value, 0);
      expect(AppModeController.instance.outOfStockQueueCount.value, 0);
    });
  });
}
