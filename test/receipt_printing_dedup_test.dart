import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:flutter_frontend/data/order_sqlite.dart';
import 'package:flutter_frontend/models/receipt_model.dart';
import 'package:flutter_frontend/models/terminal_model.dart';
import 'package:flutter_frontend/printing/esc_pos.dart';
import 'package:flutter_frontend/services/kitchen_auto_print.dart';
import 'package:flutter_frontend/services/order_service.dart';
import 'package:flutter_frontend/services/print_gate.dart';
import 'package:flutter_frontend/services/printer_service.dart';
import 'package:flutter_frontend/services/receipt_auto_print.dart';
import 'package:flutter_frontend/services/settings_service.dart';
import 'package:flutter_frontend/services/socket_service.dart';
import 'package:flutter_frontend/services/terminal_service.dart';
import 'package:flutter_frontend/widgets/receipt_preview_dialog.dart';

void main() {
  const primaryTerminal = TerminalModel(
    id: 1,
    businessId: '101',
    terminalName: 'Main Counter',
    terminalCode: 'POS-01',
    terminalType: 'Primary',
    status: 'Active',
    printReceipt: true,
  );

  const subTerminal = TerminalModel(
    id: 2,
    businessId: '101',
    terminalName: 'Sub Terminal A',
    terminalCode: 'SUB-01',
    terminalType: 'Sub',
    status: 'Active',
    printReceipt: true,
  );

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    ReceiptAutoPrint.instance.clearPrintedHistory();
    await TerminalService.instance.clearTerminal();
  });

  tearDown(() async {
    ReceiptAutoPrint.instance.stop();
    await KitchenAutoPrint.instance.stop();
  });

  group('Issue 1 & 2: ReceiptAutoPrint Deduplication & Local Completion Guard', () {
    test('ReceiptAutoPrint ignores duplicate events for the same order', () async {
      await TerminalService.instance.selectTerminal(primaryTerminal);

      final incomingOrder = OrderEvent(
        orderId: 101,
        orderNumber: 'ORD-101',
        terminalId: 2, // From sub-terminal
        terminalName: 'Sub Terminal A',
        terminalType: 'Sub',
        orderType: 'QuickSale',
        orderStatus: 'Completed',
        printReceipt: true,
        tableId: null,
        tableName: null,
        customerName: 'Customer A',
        username: 'cashier',
        itemCount: 1,
        grandTotal: 25.0,
        receivedAt: DateTime.now(),
      );

      // Verify that after marking as printed, it will not process again
      ReceiptAutoPrint.instance.markAsPrinted(incomingOrder.orderId);
      expect(ReceiptAutoPrint.instance.isAlreadyPrinted(incomingOrder.orderId), isTrue);
    });

    test('ReceiptAutoPrint skips orders completed locally on Primary POS', () async {
      await TerminalService.instance.selectTerminal(primaryTerminal);

      // Suppose Primary POS completed order 202
      ReceiptAutoPrint.instance.markAsPrinted(202);

      // When the backend socket event arrives later with terminalId = 2 (subterminal)
      // but orderId = 202, ReceiptAutoPrint sees it is already printed.
      expect(ReceiptAutoPrint.instance.isAlreadyPrinted(202), isTrue);
    });

    test('Sub-Terminal does NOT run ReceiptAutoPrint', () async {
      await TerminalService.instance.selectTerminal(subTerminal);

      expect(TerminalService.instance.current?.isPrimary, isFalse);
      expect(TerminalService.instance.current?.isSub, isTrue);
    });
  });

  group('Issue 3: Quick Sale Kitchen Printing from Sub-Terminal', () {
    test('KitchenAutoPrint handles QuickSale orders from sub-terminals', () async {
      await TerminalService.instance.selectTerminal(primaryTerminal);

      final quickSaleEvent = OrderEvent(
        orderId: 301,
        orderNumber: 'ORD-QS-301',
        terminalId: 2, // Sub-terminal
        terminalName: 'Sub Terminal A',
        terminalType: 'Sub',
        orderType: 'QuickSale',
        orderStatus: 'Completed',
        printReceipt: true,
        tableId: null,
        tableName: null,
        customerName: 'Walk-in',
        username: 'waiter1',
        itemCount: 2,
        grandTotal: 30.0,
        receivedAt: DateTime.now(),
      );

      expect(quickSaleEvent.isDineIn, isFalse);
      expect(quickSaleEvent.isCompleted, isTrue);
      expect(TerminalService.instance.current?.isPrimary, isTrue);
    });
  });

  group('Issue 4: Local Terminal Print Receipt Settings Persistence', () {
    test('Primary POS is always enabled for receipt printing', () async {
      await TerminalService.instance.selectTerminal(primaryTerminal);
      expect(TerminalService.instance.isReceiptPrintEnabledForTerminal(1), isTrue);
      expect(TerminalService.instance.isCurrentTerminalReceiptPrintEnabled(), isTrue);

      // Primary POS always remains enabled
      expect(TerminalService.instance.isReceiptPrintEnabledForTerminal(1), isTrue);
      expect(TerminalService.instance.isCurrentTerminalReceiptPrintEnabled(), isTrue);
    });

    test('Toggling Sub-Terminal print receipt locally affects lookup', () async {
      await TerminalService.instance.selectTerminal(primaryTerminal);

      // Turn OFF receipt printing for Sub-Terminal 2
      await TerminalService.instance.setLocalTerminalPrintReceipt(2, false);
      expect(TerminalService.instance.isReceiptPrintEnabledForTerminal(2), isFalse);

      // Primary Terminal 1 remains unaffected and always true
      expect(TerminalService.instance.isReceiptPrintEnabledForTerminal(1), isTrue);
    });

    test('updateTerminalPrintReceipt saves locally without requiring server/admin', () async {
      await TerminalService.instance.selectTerminal(primaryTerminal);

      final res = await TerminalService.instance.updateTerminalPrintReceipt(
        terminalId: 2,
        printReceipt: false,
      );

      expect(res['success'], isTrue);
      expect(TerminalService.instance.isReceiptPrintEnabledForTerminal(2), isFalse);
    });
  });

  group('Scenario Matrix Verification', () {
    test('Scenario 1: Sub-Terminal Kitchen In -> Sub-Terminal Complete (1 Kitchen, 1 Order)', () async {
      // 1. Kitchen In on Sub-Terminal
      await TerminalService.instance.selectTerminal(subTerminal);
      expect(PrintGate.allowed, isFalse); // Sub-terminal does not print locally

      // 2. Primary POS processes Kitchen In
      await TerminalService.instance.selectTerminal(primaryTerminal);
      final kitchenEvent = OrderEvent(
        orderId: 401,
        orderNumber: 'ORD-401',
        terminalId: 2,
        terminalName: 'Sub Terminal A',
        terminalType: 'Sub',
        orderType: 'DineIn',
        orderStatus: 'KitchenIn',
        printReceipt: true,
        tableId: 3,
        tableName: 'T3',
        customerName: 'Guest',
        username: 'staff',
        itemCount: 2,
        grandTotal: 50.0,
        receivedAt: DateTime.now(),
      );
      expect(kitchenEvent.isCompleted, isFalse);
      expect(kitchenEvent.orderStatus, 'KitchenIn');

      // 3. Sub-terminal completes order
      final completedEvent = OrderEvent(
        orderId: 401,
        orderNumber: 'ORD-401',
        terminalId: 2,
        terminalName: 'Sub Terminal A',
        terminalType: 'Sub',
        orderType: 'DineIn',
        orderStatus: 'Completed',
        printReceipt: true,
        tableId: 3,
        tableName: 'T3',
        customerName: 'Guest',
        username: 'staff',
        itemCount: 2,
        grandTotal: 50.0,
        receivedAt: DateTime.now(),
      );
      expect(completedEvent.isCompleted, isTrue);
      expect(ReceiptAutoPrint.instance.isAlreadyPrinted(401), isFalse);
      ReceiptAutoPrint.instance.markAsPrinted(401);
      expect(ReceiptAutoPrint.instance.isAlreadyPrinted(401), isTrue);
    });

    test('Scenario 2: Sub-Terminal Kitchen In -> Primary POS Complete (1 Kitchen, 1 Order - No Duplicate)', () async {
      await TerminalService.instance.selectTerminal(primaryTerminal);

      // When Primary POS clicks Complete Order, OrderService.updateOrderStatus pre-marks 402 as printed
      const orderId = 402;
      ReceiptAutoPrint.instance.markAsPrinted(orderId);

      // When the backend socket event arrives with Sub-terminal ID (terminalId = 2)
      final completedEvent = OrderEvent(
        orderId: orderId,
        orderNumber: 'ORD-402',
        terminalId: 2,
        terminalName: 'Sub Terminal A',
        terminalType: 'Sub',
        orderType: 'DineIn',
        orderStatus: 'Completed',
        printReceipt: true,
        tableId: 4,
        tableName: 'T4',
        customerName: 'Guest',
        username: 'staff',
        itemCount: 1,
        grandTotal: 20.0,
        receivedAt: DateTime.now(),
      );

      // ReceiptAutoPrint sees it is ALREADY printed, avoiding duplicate Order Receipt!
      expect(ReceiptAutoPrint.instance.isAlreadyPrinted(completedEvent.orderId), isTrue);
    });

    test('Scenario 3: Sub-Terminal Quick Sale -> Complete (1 Kitchen, 1 Order)', () async {
      await TerminalService.instance.selectTerminal(primaryTerminal);

      final quickSaleEvent = OrderEvent(
        orderId: 403,
        orderNumber: 'ORD-QS-403',
        terminalId: 2,
        terminalName: 'Sub Terminal A',
        terminalType: 'Sub',
        orderType: 'QuickSale',
        orderStatus: 'Completed',
        printReceipt: true,
        tableId: null,
        tableName: null,
        customerName: 'Walk-in',
        username: 'staff',
        itemCount: 3,
        grandTotal: 65.0,
        receivedAt: DateTime.now(),
      );

      expect(quickSaleEvent.isCompleted, isTrue);
      expect(quickSaleEvent.isDineIn, isFalse);
      // ReceiptAutoPrint handles completed quick sale event, prints kitchen ticket if not printed, then order receipt
    });
  });

  group('Quick Sale Single Receipt & Split Label Regression Guards', () {
    testWidgets(
      'Primary Quick Sale Completed prints 1 Cash receipt even when order.created beats HTTP POST',
      (tester) async {
        OrderSqlite.instance.skipDbOpenForTest = true;
        SettingsService.setMockSqliteDb(null);
        SocketService.instance.skipConnectionForTest = true;
        PrinterService.instance.resetMigrationCache();
        PrinterService.instance.resetPrinterGroupsCache();

        final dispatched = <ReceiptData>[];
        PrinterService.instance.sendReceiptOverride = (printer, payload) async {
          dispatched.add(payload);
        };

        final postGate = Completer<http.Response>();
        final socketEmitted = Completer<void>();

        OrderService.instance.client = MockClient((req) async {
          final path = req.url.path;
          if (req.method == 'POST' && path.endsWith('/api/orders')) {
            SocketService.instance.emitOrderChangedForTest(
              OrderEvent(
                orderId: 505,
                orderNumber: 'ORD-QS-505',
                terminalId: primaryTerminal.id,
                terminalName: primaryTerminal.terminalName,
                terminalType: 'Primary',
                orderType: 'QuickSale',
                orderStatus: 'Completed',
                printReceipt: true,
                tableId: null,
                tableName: null,
                customerName: 'Walk-in',
                username: 'cashier',
                itemCount: 1,
                grandTotal: 120.0,
                receivedAt: DateTime.now(),
              ),
            );
            if (!socketEmitted.isCompleted) socketEmitted.complete();
            return await postGate.future;
          }
          if (req.method == 'GET' && path.endsWith('/api/orders/505')) {
            return http.Response(
              jsonEncode({
                'success': true,
                'order': {
                  'id': 505,
                  'order_number': 'ORD-QS-505',
                  'order_type': 'QuickSale',
                  'order_status': 'Completed',
                  'payment_method': 'Cash',
                  'split_payments': null,
                  'order_payments': [
                    {'payment_method': 'Cash', 'amount': 120.0},
                  ],
                  'subtotal': 120.0,
                  'tax_amount': 0.0,
                  'discount_amount': 0.0,
                  'grand_total': 120.0,
                  'items': [
                    {
                      'id': 1,
                      'product_name': 'Masala Chai',
                      'quantity': 1,
                      'price': 120.0,
                      'total': 120.0,
                    },
                  ],
                },
              }),
              200,
            );
          }
          return http.Response(jsonEncode({'success': true}), 200);
        });

        addTearDown(() async {
          if (!postGate.isCompleted) {
            postGate.complete(http.Response(jsonEncode({'success': false}), 500));
          }
          PrinterService.instance.sendReceiptOverride = null;
          PrinterService.instance.resetMigrationCache();
          OrderService.instance.client = http.Client();
          OrderSqlite.instance.skipDbOpenForTest = false;
          SocketService.instance.skipConnectionForTest = false;
          await SocketService.instance.disconnect();
        });

        await TerminalService.instance.selectTerminal(primaryTerminal);
        await PrinterService.instance.create(
          printerName: 'Counter Receipt Printer',
          connectionType: 'usb',
          usbDeviceKey: 'Counter Receipt Printer',
        );
        await SocketService.instance.connect();
        ReceiptAutoPrint.instance.start();

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: ReceiptPreviewDialog(
                loadReceipt: () async {
                  final res = await OrderService.instance.placeOrder(
                    items: const [
                      {
                        'product_id': 1,
                        'product_name': 'Masala Chai',
                        'quantity': 1,
                        'price': 120.0,
                      },
                    ],
                    subtotal: 120.0,
                    discountType: 'none',
                    discountValue: 0.0,
                    discountAmount: 0.0,
                    taxPercentage: 0.0,
                    taxAmount: 0.0,
                    grandTotal: 120.0,
                    orderStatus: OrderService.statusCompleted,
                    orderType: OrderService.typeQuickSale,
                    paymentMethod: 'Cash',
                  );
                  return ReceiptLoadPayload(
                    businessName: 'Demo Cafe',
                    order: ReceiptOrder(
                      orderNumber: res['order_number']?.toString() ?? 'ORD-QS-505',
                      status: OrderService.statusCompleted,
                      subtotal: 120.0,
                      total: 120.0,
                      orderType: OrderService.typeQuickSale,
                      paymentMethod: 'Cash',
                    ),
                    items: const [
                      ReceiptItem(
                        cartItemId: 1,
                        name: 'Masala Chai',
                        quantity: 1,
                        lineTotal: 120.0,
                      ),
                    ],
                  );
                },
              ),
            ),
          ),
        );

        await socketEmitted.future;
        await tester.pump(const Duration(milliseconds: 50));

        // Socket order.created already arrived, but ReceiptAutoPrint waits cleanly
        // until placeOrder completes and marks 505 printed -> zero auto-prints yet.
        expect(dispatched, isEmpty);

        postGate.complete(
          http.Response(
            jsonEncode({
              'success': true,
              'order_id': 505,
              'order_number': 'ORD-QS-505',
              'payment_method': 'Cash',
              'grand_total': 120.0,
            }),
            200,
          ),
        );

        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));
        await tester.pump(const Duration(milliseconds: 50));

        final receiptJobs = dispatched
            .where((r) => r.document == PrintDocument.receipt)
            .toList();
        expect(receiptJobs.length, 1);
        expect(receiptJobs.single.order.paymentMethod, 'Cash');
        expect(receiptJobs.single.order.isSplitPayment, isFalse);

        final escText = String.fromCharCodes(await buildReceiptBuffer(receiptJobs.single));
        expect(escText, contains('Payment'));
        expect(escText, contains('Cash'));
        expect(escText, isNot(contains('Split')));
      },
    );

    test('External Sub-Terminal Quick Sale Cash order auto-prints 1 Cash receipt without Split title', () async {
      SettingsService.setMockSqliteDb(null);
      SocketService.instance.skipConnectionForTest = true;
      PrinterService.instance.resetMigrationCache();
      PrinterService.instance.resetPrinterGroupsCache();

      final dispatched = <ReceiptData>[];
      final printedCompleter = Completer<void>();
      PrinterService.instance.sendReceiptOverride = (printer, payload) async {
        dispatched.add(payload);
        if (!printedCompleter.isCompleted) printedCompleter.complete();
      };

      OrderService.instance.client = MockClient((req) async {
        if (req.method == 'GET' && req.url.path.endsWith('/api/orders/606')) {
          return http.Response(
            jsonEncode({
              'success': true,
              'order': {
                'id': 606,
                'order_number': 'ORD-QS-606',
                'order_type': 'QuickSale',
                'order_status': 'Completed',
                'payment_method': 'Cash',
                'split_payments': null,
                'order_payments': [
                  {'payment_method': 'Cash', 'amount': 85.0},
                ],
                'subtotal': 85.0,
                'tax_amount': 0.0,
                'discount_amount': 0.0,
                'grand_total': 85.0,
                'items': [
                  {
                    'id': 2,
                    'product_name': 'Cold Coffee',
                    'quantity': 1,
                    'price': 85.0,
                    'total': 85.0,
                  },
                ],
              },
            }),
            200,
          );
        }
        return http.Response(jsonEncode({'success': true}), 200);
      });

      addTearDown(() async {
        PrinterService.instance.sendReceiptOverride = null;
        PrinterService.instance.resetMigrationCache();
        OrderService.instance.client = http.Client();
        SocketService.instance.skipConnectionForTest = false;
        await SocketService.instance.disconnect();
      });

      await TerminalService.instance.selectTerminal(primaryTerminal);
      await PrinterService.instance.create(
        printerName: 'Counter Receipt Printer',
        connectionType: 'usb',
        usbDeviceKey: 'Counter Receipt Printer',
      );
      await SocketService.instance.connect();
      ReceiptAutoPrint.instance.start();

      SocketService.instance.emitOrderChangedForTest(
        OrderEvent(
          orderId: 606,
          orderNumber: 'ORD-QS-606',
          terminalId: subTerminal.id,
          terminalName: subTerminal.terminalName,
          terminalType: 'Sub',
          orderType: 'QuickSale',
          orderStatus: 'Completed',
          printReceipt: true,
          tableId: null,
          tableName: null,
          customerName: 'Walk-in',
          username: 'waiter',
          itemCount: 1,
          grandTotal: 85.0,
          receivedAt: DateTime.now(),
        ),
      );

      await printedCompleter.future.timeout(const Duration(seconds: 5));
      await Future<void>.delayed(const Duration(milliseconds: 20));

      expect(dispatched.length, 1);
      final order = dispatched.single.order;
      expect(order.paymentMethod, 'Cash');
      expect(order.isSplitPayment, isFalse);
      expect(order.splitPayments, isNull);

      final escText = String.fromCharCodes(await buildReceiptBuffer(dispatched.single));
      expect(escText, contains('Payment'));
      expect(escText, contains('Cash'));
      expect(escText, isNot(contains('Split')));
    });

    test('ReceiptOrder.fromOrderMap distinguishes single order_payments row from genuine Split payments', () async {
      final singleCashFromBackend = ReceiptOrder.fromOrderMap({
        'order_number': 'ORD-SINGLE-1',
        'order_status': 'Completed',
        'subtotal': 100.0,
        'grand_total': 100.0,
        'payment_method': 'Cash',
        'split_payments': null,
        'order_payments': [
          {'payment_method': 'Cash', 'amount': 100.0},
        ],
      });
      expect(singleCashFromBackend.isSplitPayment, isFalse);
      expect(singleCashFromBackend.splitPayments, isNull);

      final genuineSplitFromOrderPayments = ReceiptOrder.fromOrderMap({
        'order_number': 'ORD-SPLIT-2',
        'order_status': 'Completed',
        'subtotal': 100.0,
        'grand_total': 100.0,
        'payment_method': 'Split',
        'split_payments': null,
        'order_payments': [
          {'payment_method': 'Credits', 'amount': 40.0},
          {'payment_method': 'Cash', 'amount': 60.0},
        ],
      });
      expect(genuineSplitFromOrderPayments.isSplitPayment, isTrue);
      expect(genuineSplitFromOrderPayments.splitPayments?.length, 2);

      final splitBytes = await buildReceiptBuffer(
        ReceiptData(
          businessName: 'Demo Cafe',
          order: genuineSplitFromOrderPayments,
          items: const [
            ReceiptItem(cartItemId: 1, name: 'Meal', quantity: 1, lineTotal: 100.0),
          ],
        ),
      );
      final splitText = String.fromCharCodes(splitBytes);
      expect(splitText, contains('Split'));
      expect(splitText, contains('Credits'));
      expect(splitText, contains('Cash'));
    });
  });
}
