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
import 'package:flutter_frontend/widgets/pending_print_jobs_banner.dart';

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
  companyName: 'Crash Safe Cafe',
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
    businessName: 'Crash Safe Cafe',
    addrLine1: '1 Main Street',
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  GoogleFonts.config.allowRuntimeFetching = false;

  setUp(() async {
    ReceiptAutoPrint.instance.clearPrintedHistory();
    PostPaymentReceiptCoordinator.instance.resetForTests();
    SettingsService.setMockSqliteDb(null);
    OrderSqlite.instance.skipDbOpenForTest = true;
    await OrderSqlite.instance.clear();
    OrderSqlite.instance.clearMemoryPrintJobsForTest();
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

  test('Quick Sale two-phase claim sends two_phase=true and settles Abandoned on failure', () async {
    bool? sawTwoPhase;
    bool? settledPrinted;
    int? settledBatchId;

    OrderService.instance.client = MockClient((req) async {
      final p = req.url.path;
      if (p == '/api/orders/501/kitchen-print') {
        final body = jsonDecode(req.body) as Map<String, dynamic>;
        sawTwoPhase = body['two_phase'] as bool?;
        return http.Response(
          jsonEncode({'success': true, 'claimed': true, 'busy': false, 'batch_id': 88}),
          200,
        );
      }
      if (p == '/api/orders/501') {
        return http.Response(
          jsonEncode({
            'success': true,
            'order': {
              'id': 501,
              'order_number': 'ORD-501',
              'order_type': 'QuickSale',
              'order_status': 'Completed',
              'grand_total': 90.0,
              'items': [
                {'id': 1, 'product_id': 10, 'product_name': 'Soup', 'quantity': 1, 'price': 90.0},
              ],
            },
          }),
          200,
        );
      }
      if (p.startsWith('/api/orders/501/kitchen-batch/') && p.endsWith('/settle')) {
        settledBatchId = int.tryParse(p.split('/')[5]);
        final body = jsonDecode(req.body) as Map<String, dynamic>;
        settledPrinted = body['printed'] as bool?;
        return http.Response(jsonEncode({'success': true, 'settled': true}), 200);
      }
      return http.Response(jsonEncode({'success': true}), 200);
    });

    PrinterService.instance.sendReceiptOverride = (printer, payload) async {
      if (printer.kitchenReceiptEnabled) {
        throw Exception('Kitchen offline');
      }
    };

    final job = PostPaymentReceiptCoordinator.instance.startQuickSalePostPayment(
      order: ReceiptOrder(
        orderNumber: 'ORD-501',
        status: OrderService.statusCompleted,
        subtotal: 90.0,
        total: 90.0,
        payableAmount: 90.0,
        orderType: OrderService.typeQuickSale,
        createdAt: DateTime.now(),
      ),
      items: const [
        ReceiptItem(cartItemId: 1, productId: 10, name: 'Soup', quantity: 1, lineTotal: 90.0),
      ],
      kitchenOrderSnapshot: {
        'id': 501,
        'order_number': 'ORD-501',
        'items': [
          {'product_id': 10, 'product_name': 'Soup', 'quantity': 1, 'price': 90.0},
        ],
      },
      shouldPrintKitchen: true,
      initialBusinessName: 'Crash Safe Cafe',
    );
    await job.allDone;

    expect(sawTwoPhase, isTrue);
    expect(settledBatchId, 88);
    expect(settledPrinted, isFalse);

    // Kitchen job failed (retry scheduled); customer job completed!
    final rows = await OrderSqlite.instance.getUnfinishedPrintJobs(
      businessId: '100',
      locationId: 0,
      terminalId: 1,
    );
    expect(rows.length, 1);
    expect(rows.first['job_type'], 'kitchen_ticket');
    expect(rows.first['batch_id'], 88);
    expect(rows.first['status'], 'failed');
    expect(rows.first['retry_count'], 1);
  });

  test('recoverPendingJobs auto-resumes fresh pending, expires stale pending, and holds in_progress', () async {
    final printedOrders = <String>[];
    PrinterService.instance.sendReceiptOverride = (printer, payload) async {
      printedOrders.add(payload.order.orderNumber ?? '');
    };

    final now = DateTime.now();
    // 1. Fresh pending customer receipt (2 min old) -> auto-resumes
    await OrderSqlite.instance.insertRawPrintJobForTest({
      'id': 1,
      'job_key': 'customer:100:601',
      'order_id': 601,
      'order_number': 'ORD-601',
      'order_type': 'QuickSale',
      'job_type': 'customer_receipt',
      'business_id': '100',
      'location_id': 0,
      'terminal_id': 1,
      'payload_json': jsonEncode({
        'order': {'order_number': 'ORD-601', 'subtotal': 50.0, 'total': 50.0, 'payable_amount': 50.0},
        'items': [{'cart_item_id': 1, 'name': 'Tea', 'quantity': 1, 'line_total': 50.0}],
      }),
      'business_name': 'Crash Safe Cafe',
      'status': 'pending',
      'retry_count': 0,
      'max_retries': 3,
      'is_offline_order': 0,
      'created_at': now.subtract(const Duration(minutes: 2)).toIso8601String(),
      'updated_at': now.subtract(const Duration(minutes: 2)).toIso8601String(),
    });

    // 2. Stale pending kitchen ticket (25 min old > 15 min window) -> expired to failed
    await OrderSqlite.instance.insertRawPrintJobForTest({
      'id': 2,
      'job_key': 'kitchen_qs:100:602',
      'order_id': 602,
      'order_number': 'ORD-602',
      'order_type': 'QuickSale',
      'job_type': 'kitchen_ticket',
      'business_id': '100',
      'location_id': 0,
      'terminal_id': 1,
      'payload_json': jsonEncode({
        'kitchen_order': {'id': 602, 'order_number': 'ORD-602'},
      }),
      'business_name': 'Crash Safe Cafe',
      'status': 'pending',
      'retry_count': 0,
      'max_retries': 3,
      'is_offline_order': 0,
      'created_at': now.subtract(const Duration(minutes: 25)).toIso8601String(),
      'updated_at': now.subtract(const Duration(minutes: 25)).toIso8601String(),
    });

    // 3. Ambiguous in_progress kitchen ticket (crashed mid-send) -> NEVER auto-reprinted!
    await OrderSqlite.instance.insertRawPrintJobForTest({
      'id': 3,
      'job_key': 'kitchen_qs:100:603',
      'order_id': 603,
      'order_number': 'ORD-603',
      'order_type': 'QuickSale',
      'job_type': 'kitchen_ticket',
      'business_id': '100',
      'location_id': 0,
      'terminal_id': 1,
      'payload_json': jsonEncode({
        'kitchen_order': {'id': 603, 'order_number': 'ORD-603'},
      }),
      'business_name': 'Crash Safe Cafe',
      'batch_id': 91,
      'status': 'in_progress',
      'retry_count': 0,
      'max_retries': 3,
      'is_offline_order': 0,
      'created_at': now.subtract(const Duration(minutes: 1)).toIso8601String(),
      'updated_at': now.subtract(const Duration(minutes: 1)).toIso8601String(),
    });

    // 4. Different terminal job -> ignored!
    await OrderSqlite.instance.insertRawPrintJobForTest({
      'id': 4,
      'job_key': 'customer:100:604',
      'order_id': 604,
      'order_number': 'ORD-604',
      'order_type': 'QuickSale',
      'job_type': 'customer_receipt',
      'business_id': '100',
      'location_id': 0,
      'terminal_id': 99,
      'payload_json': jsonEncode({
        'order': {'order_number': 'ORD-604', 'subtotal': 50.0, 'total': 50.0, 'payable_amount': 50.0},
        'items': [{'cart_item_id': 1, 'name': 'Tea', 'quantity': 1, 'line_total': 50.0}],
      }),
      'status': 'pending',
      'retry_count': 0,
      'max_retries': 3,
      'is_offline_order': 0,
      'created_at': now.toIso8601String(),
      'updated_at': now.toIso8601String(),
    });

    await PostPaymentReceiptCoordinator.instance.recoverPendingJobs();
    await PostPaymentReceiptCoordinator.instance.waitForIdle();

    expect(printedOrders, ['ORD-601']);
    final attention = PostPaymentReceiptCoordinator.instance.attentionJobs.value;
    expect(attention.map((e) => e.orderNumber).toList(), containsAll(['ORD-602', 'ORD-603']));
    expect(attention.map((e) => e.orderNumber), isNot(contains('ORD-601')));
    expect(attention.map((e) => e.orderNumber), isNot(contains('ORD-604')));
  });

  testWidgets('PendingPrintJobsBanner is hidden when empty and resolves interrupted job', (tester) async {
    int? settledOrderId;
    int? settledBatchId;
    bool? settledPrinted;
    OrderService.instance.client = MockClient((req) async {
      if (req.url.path.endsWith('/settle')) {
        final parts = req.url.path.split('/');
        settledOrderId = int.tryParse(parts[3]);
        settledBatchId = int.tryParse(parts[5]);
        settledPrinted = (jsonDecode(req.body) as Map)['printed'] as bool?;
      }
      return http.Response(jsonEncode({'success': true}), 200);
    });

    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(body: PendingPrintJobsBanner()),
      ),
    );
    expect(find.text('Review'), findsNothing);

    await OrderSqlite.instance.insertRawPrintJobForTest({
      'id': 10,
      'job_key': 'kitchen_qs:100:701',
      'order_id': 701,
      'order_number': 'ORD-701',
      'order_type': 'QuickSale',
      'job_type': 'kitchen_ticket',
      'business_id': '100',
      'location_id': 0,
      'terminal_id': 1,
      'payload_json': jsonEncode({'kitchen_order': {'id': 701, 'order_number': 'ORD-701'}}),
      'batch_id': 55,
      'status': 'in_progress',
      'retry_count': 0,
      'max_retries': 3,
      'is_offline_order': 0,
      'created_at': DateTime.now().toIso8601String(),
      'updated_at': DateTime.now().toIso8601String(),
    });
    await PostPaymentReceiptCoordinator.instance.refreshAttentionJobs();
    await tester.pumpAndSettle();

    expect(find.textContaining('ORD-701'), findsOneWidget);
    await tester.tap(find.text('Review'));
    await tester.pumpAndSettle();

    expect(find.text('Interrupted'), findsOneWidget);
    await tester.tap(find.text('Already Printed'));
    await tester.pumpAndSettle();

    expect(settledOrderId, 701);
    expect(settledBatchId, 55);
    expect(settledPrinted, isTrue);
    expect(PostPaymentReceiptCoordinator.instance.attentionJobs.value, isEmpty);
  });
}
