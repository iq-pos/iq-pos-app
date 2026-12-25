import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:flutter_frontend/constants/app_constants.dart';
import 'package:flutter_frontend/data/order_sqlite.dart';
import 'package:flutter_frontend/data/printer_sqlite.dart';
import 'package:flutter_frontend/models/printer_settings_model.dart';
import 'package:flutter_frontend/models/receipt_model.dart';
import 'package:flutter_frontend/models/terminal_model.dart';
import 'package:flutter_frontend/models/user_model.dart';
import 'package:flutter_frontend/printing/inbuilt_printer.dart';
import 'package:flutter_frontend/services/order_service.dart';
import 'package:flutter_frontend/services/post_payment_receipt_coordinator.dart';
import 'package:flutter_frontend/services/printer_service.dart';
import 'package:flutter_frontend/services/receipt_auto_print.dart';
import 'package:flutter_frontend/services/settings_service.dart';
import 'package:flutter_frontend/services/terminal_service.dart';
import 'package:flutter_frontend/widgets/receipt_preview_dialog.dart';

const _primaryTerminal = TerminalModel(
  id: 1,
  businessId: '100',
  terminalName: 'POS-1',
  terminalCode: 'POS-1',
  terminalType: 'Primary',
  status: 'Active',
  printReceipt: true,
);

const _testUser = UserModel(
  id: 1,
  businessId: '100',
  companyName: 'Fast Cafe',
  username: 'Cashier',
  email: 'cashier@test.com',
  phone: '9999999999',
  industry: 'Restaurant',
  role: 'Admin',
);

PrinterSettings _printer({
  required int id,
  required String name,
  required String ip,
  required bool orderReceipt,
  required bool kitchenReceipt,
}) {
  return PrinterSettings(
    id: id,
    printerName: name,
    connectionType: 'lan',
    ipAddress: ip,
    port: 9100,
    paperSize: '80mm',
    isDefault: orderReceipt,
    isEnabled: true,
    orderReceiptEnabled: orderReceipt,
    kitchenReceiptEnabled: kitchenReceipt,
    businessName: 'Fast Cafe',
    addrLine1: '1 Main Street',
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  GoogleFonts.config.allowRuntimeFetching = false;

  late List<String> events;

  setUp(() async {
    events = [];
    ReceiptAutoPrint.instance.clearPrintedHistory();
    SettingsService.setMockSqliteDb(null);
    OrderSqlite.instance.skipDbOpenForTest = true;
    await OrderSqlite.instance.clear();
    PrinterSqlite.useInMemoryOnlyForTests = true;
    await PrinterSqlite.instance.resetForTests();
    InbuiltPrinterManager.instance.resetForTesting();
    PrinterService.instance.resetMigrationCache();
    PrinterService.instance.resetPrinterGroupsCache();
    PrinterService.instance.sendReceiptOverride = null;

    final printers = [
      _printer(
        id: 1,
        name: 'OrderPrinter',
        ip: '192.168.1.10',
        orderReceipt: true,
        kitchenReceipt: false,
      ),
      _printer(
        id: 2,
        name: 'KitchenPrinter',
        ip: '192.168.1.20',
        orderReceipt: false,
        kitchenReceipt: true,
      ),
    ];

    SharedPreferences.setMockInitialValues({
      AppConstants.prefToken: 'test-token',
      AppConstants.prefUser: jsonEncode(_testUser.toJson()),
      AppConstants.prefTerminal: jsonEncode(_primaryTerminal.toJson()),
      'printer_settings': jsonEncode(printers.map((p) => p.toJson()).toList()),
      'printer_receipt_flags_migrated': true,
    });
    await TerminalService.instance.loadStoredTerminal();
  });

  tearDown(() {
    PostPaymentReceiptCoordinator.instance.resetForTests();
    OrderSqlite.instance.clearMemoryPrintJobsForTest();
    PrinterService.instance.sendReceiptOverride = null;
    OrderService.instance.client = http.Client();
  });

  testWidgets(
    'Quick Sale preview renders immediately and both kitchen + customer prints finish after dialog closes',
    (tester) async {
      final kitchenGate = Completer<void>();
      final customerGate = Completer<void>();

      OrderService.instance.client = MockClient((req) async {
        final p = req.url.path;
        if (p == '/api/orders/101/kitchen-print') {
          events.add('claim_kitchen_print');
          return http.Response(jsonEncode({'success': true, 'claimed': true}), 200);
        }
        if (p == '/api/orders/101') {
          events.add('fetch_full_order');
          return http.Response(
            jsonEncode({
              'success': true,
              'order': {
                'id': 101,
                'order_number': 'ORD-101',
                'order_type': 'QuickSale',
                'order_status': 'Completed',
                'grand_total': 120.0,
                'items': [
                  {'id': 1, 'product_id': 10, 'product_name': 'Latte', 'quantity': 1, 'price': 120.0},
                ],
              },
            }),
            200,
          );
        }
        return http.Response(jsonEncode({'success': true}), 200);
      });

      PrinterService.instance.sendReceiptOverride = (printer, payload) async {
        if (printer.kitchenReceiptEnabled) {
          events.add('kitchen_print_start');
          await kitchenGate.future;
          events.add('kitchen_print_done');
        } else {
          events.add('customer_print_start');
          await customerGate.future;
          events.add('customer_print_done');
        }
      };

      final order = ReceiptOrder(
        orderNumber: 'ORD-101',
        status: OrderService.statusCompleted,
        subtotal: 120.0,
        total: 120.0,
        payableAmount: 120.0,
        createdAt: DateTime.now(),
        orderType: OrderService.typeQuickSale,
      );
      const items = [
        ReceiptItem(cartItemId: 1, productId: 10, name: 'Latte', quantity: 1, lineTotal: 120.0),
      ];

      bool? result;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (ctx) => Scaffold(
              body: ElevatedButton(
                onPressed: () async {
                  result = await showReceiptPreview(
                    context: ctx,
                    forceShowPreview: true,
                    loadReceipt: () async {
                      ReceiptAutoPrint.instance.markAsPrinted(101);
                      final job = PostPaymentReceiptCoordinator.instance
                          .startQuickSalePostPayment(
                        order: order,
                        items: items,
                        kitchenOrderSnapshot: {
                          'id': 101,
                          'order_number': 'ORD-101',
                          'items': [
                            {'product_id': 10, 'product_name': 'Latte', 'quantity': 1, 'price': 120.0},
                          ],
                        },
                        shouldPrintKitchen: true,
                        initialBusinessName: 'Fast Cafe',
                      );
                      return ReceiptLoadPayload(
                        order: order,
                        items: items,
                        businessName: 'Fast Cafe',
                        externalJob: job,
                      );
                    },
                  );
                },
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      expect(find.text('ORD-101'), findsOneWidget);
      expect(find.text('Done'), findsOneWidget);
      expect(ReceiptAutoPrint.instance.isAlreadyPrinted(101), isTrue);
      expect(events, isNot(contains('kitchen_print_done')));
      expect(events, isNot(contains('customer_print_done')));

      // Cashier closes preview immediately while prints are still blocked.
      await tester.tap(find.text('Done'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(result, isTrue);

      // Now unblock both printers and verify EVERYTHING ran to completion.
      kitchenGate.complete();
      customerGate.complete();
      var idle = false;
      PostPaymentReceiptCoordinator.instance.waitForIdle().then((_) => idle = true);
      for (var i = 0; i < 50 && !idle; i++) {
        await tester.pump(const Duration(milliseconds: 20));
      }
      expect(idle, isTrue);

      expect(events, contains('claim_kitchen_print'));
      expect(events, contains('fetch_full_order'));
      expect(events, contains('kitchen_print_done'));
      expect(events, contains('customer_print_done'));
    },
  );

  test(
    'Dine-In background kitchen delta preserves claim -> fetch -> print -> settle(printed: false) on printer error',
    () async {
      bool? settledPrinted;

      OrderService.instance.client = MockClient((req) async {
        final p = req.url.path;
        if (p == '/api/orders/202/kitchen-batch') {
          events.add('claim_batch');
          return http.Response(
            jsonEncode({
              'success': true,
              'claimed': true,
              'batch_id': 77,
              'first_send': true,
              'new_items': [
                {'item_key': '10:Pizza:100.00', 'product_id': 10, 'product_name': 'Pizza', 'quantity': 1, 'price': 100.0},
              ],
              'void_items': [],
            }),
            200,
          );
        }
        if (p == '/api/orders/202') {
          events.add('fetch_full_order');
          return http.Response(
            jsonEncode({
              'success': true,
              'order': {
                'id': 202,
                'order_number': 'ORD-202',
                'order_type': 'DineIn',
                'order_status': 'Completed',
                'table_name': 'T1',
                'grand_total': 100.0,
                'items': [
                  {'id': 1, 'product_id': 10, 'product_name': 'Pizza', 'quantity': 1, 'price': 100.0},
                ],
              },
            }),
            200,
          );
        }
        if (p == '/api/orders/202/kitchen-batch/77/settle') {
          final body = jsonDecode(req.body) as Map<String, dynamic>;
          settledPrinted = body['printed'] as bool?;
          events.add('settle_batch');
          return http.Response(jsonEncode({'success': true, 'settled': true}), 200);
        }
        return http.Response(jsonEncode({'success': true}), 200);
      });

      PrinterService.instance.sendReceiptOverride = (printer, payload) async {
        if (printer.kitchenReceiptEnabled) {
          events.add('kitchen_print_fail');
          throw Exception('Kitchen printer offline');
        }
        events.add('customer_print_ok');
      };

      final job = PostPaymentReceiptCoordinator.instance.startDineInPostPayment(
        order: ReceiptOrder(
          orderNumber: 'ORD-202',
          status: OrderService.statusCompleted,
          subtotal: 100.0,
          total: 100.0,
          payableAmount: 100.0,
          orderType: OrderService.typeDineIn,
          tableName: 'T1',
          createdAt: DateTime.now(),
        ),
        items: const [
          ReceiptItem(cartItemId: 1, productId: 10, name: 'Pizza', quantity: 1, lineTotal: 100.0),
        ],
        orderId: 202,
        orderNumber: 'ORD-202',
        shouldPrintKitchenDelta: true,
        pointsInputs: const DineInPointsPreviewInputs(
          customerId: null,
          qualifyingAmount: 100.0,
          paymentMethod: 'Cash',
        ),
        initialBusinessName: 'Fast Cafe',
      );

      await job.allDone;

      expect(settledPrinted, isFalse);
      expect(events, contains('customer_print_ok'));
      expect(events.indexOf('claim_batch'), lessThan(events.indexOf('fetch_full_order')));
      expect(events.indexOf('fetch_full_order'), lessThan(events.indexOf('kitchen_print_fail')));
      expect(events.indexOf('kitchen_print_fail'), lessThan(events.indexOf('settle_batch')));
    },
  );

  testWidgets(
    'Direct ReceiptPreviewDialog still finishes customer print when closed early',
    (tester) async {
      final customerGate = Completer<void>();
      var printed = false;

      PrinterService.instance.sendReceiptOverride = (printer, payload) async {
        await customerGate.future;
        printed = true;
      };

      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (ctx) => Scaffold(
              body: ElevatedButton(
                onPressed: () {
                  showReceiptPreview(
                    context: ctx,
                    forceShowPreview: true,
                    order: ReceiptOrder(
                      orderNumber: 'ORD-303',
                      status: OrderService.statusCompleted,
                      subtotal: 50.0,
                      total: 50.0,
                      payableAmount: 50.0,
                      createdAt: DateTime.now(),
                    ),
                    items: const [
                      ReceiptItem(cartItemId: 1, productId: 1, name: 'Tea', quantity: 1, lineTotal: 50.0),
                    ],
                    businessName: 'Fast Cafe',
                  );
                },
                child: const Text('Reprint'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Reprint'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      expect(find.text('ORD-303'), findsOneWidget);
      await tester.tap(find.text('Done'));
      await tester.pumpAndSettle();
      expect(printed, isFalse);

      customerGate.complete();
      var idle = false;
      PostPaymentReceiptCoordinator.instance.waitForIdle().then((_) => idle = true);
      for (var i = 0; i < 50 && !idle; i++) {
        await tester.pump(const Duration(milliseconds: 20));
      }
      expect(idle, isTrue);
      expect(printed, isTrue);
    },
  );

  test('markKitchenAlreadyPrinted preserves concurrent order_status in memory', () async {
    await OrderSqlite.instance.saveOfflineOrder(
      {
        'id': -5,
        'order_number': 'OFF-5',
        'order_status': 'Completed',
        'items': const [],
      },
      syncStatus: 'pending',
    );

    await OrderSqlite.instance.markKitchenAlreadyPrinted(-5);
    final loaded = await OrderSqlite.instance.getOrderById(-5);
    expect(loaded, isNotNull);
    expect(loaded!['kitchen_already_printed'], isTrue);
    expect(loaded['order_status'], 'Completed');
  });
}
