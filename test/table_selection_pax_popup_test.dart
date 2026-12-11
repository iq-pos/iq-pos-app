import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_frontend/data/order_sqlite.dart';
import 'package:flutter_frontend/models/receipt_model.dart';
import 'package:flutter_frontend/printing/esc_pos.dart';
import 'package:flutter_frontend/widgets/table_pax_selection_dialog.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('TablePaxSelectionDialog Widget Tests', () {
    testWidgets('displays Table Name, Floor, and initial Pax Count', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: TablePaxSelectionDialog(
              tableName: 'Table 4',
              floorName: 'Ground Floor',
              tablePax: 6,
              initialPax: 2,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Table 4'), findsOneWidget);
      expect(find.text('Ground Floor'), findsOneWidget);
      expect(find.text('2'), findsOneWidget);
      expect(find.text('Table Capacity: 6 Pax'), findsOneWidget);
      expect(find.text('Select Pax Count'), findsOneWidget);
    });

    testWidgets('increment and decrement buttons work correctly and clamp at 1', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: TablePaxSelectionDialog(
              tableName: 'Table 2',
              tablePax: 4,
              initialPax: 1,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('1'), findsOneWidget);

      // Decrementing at 1 should stay at 1
      final minusBtn = find.byIcon(Icons.remove_rounded);
      expect(minusBtn, findsOneWidget);
      await tester.tap(minusBtn);
      await tester.pumpAndSettle();
      expect(find.text('1'), findsOneWidget);

      // Incrementing increases to 2, then 3
      final plusBtn = find.byIcon(Icons.add_rounded);
      expect(plusBtn, findsOneWidget);
      await tester.tap(plusBtn);
      await tester.pumpAndSettle();
      expect(find.text('2'), findsOneWidget);

      await tester.tap(plusBtn);
      await tester.pumpAndSettle();
      expect(find.text('3'), findsOneWidget);

      // Decrement back to 2
      await tester.tap(minusBtn);
      await tester.pumpAndSettle();
      expect(find.text('2'), findsOneWidget);
    });

    testWidgets('enforces table capacity cap and shows warning message when exceeding table pax', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: TablePaxSelectionDialog(
              tableName: 'Table 5',
              tablePax: 5,
              initialPax: 4,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('4'), findsOneWidget);
      expect(find.text('Only 5 pax allowed for this table'), findsNothing);

      final plusBtn = find.byIcon(Icons.add_rounded);

      // Tap + to reach 5 (the limit)
      await tester.tap(plusBtn);
      await tester.pumpAndSettle();
      expect(find.text('5'), findsOneWidget);
      expect(find.text('Only 5 pax allowed for this table'), findsOneWidget);

      // Tap + again: should NOT increase beyond 5 and MUST continue showing warning
      await tester.tap(plusBtn);
      await tester.pumpAndSettle();
      expect(find.text('5'), findsOneWidget);
      expect(find.text('Only 5 pax allowed for this table'), findsOneWidget);

      // Tap -: reduces to 4 and clears the warning
      final minusBtn = find.byIcon(Icons.remove_rounded);
      await tester.tap(minusBtn);
      await tester.pumpAndSettle();
      expect(find.text('4'), findsOneWidget);
      expect(find.text('Only 5 pax allowed for this table'), findsNothing);
    });

    testWidgets('clicking Confirm returns selected pax, clicking Cancel returns null', (tester) async {
      int? resultPax;

      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: ElevatedButton(
                onPressed: () async {
                  resultPax = await showDialog<int>(
                    context: context,
                    builder: (_) => const TablePaxSelectionDialog(
                      tableName: 'Table 10',
                      tablePax: 5,
                      initialPax: 1,
                    ),
                  );
                },
                child: const Text('Open Dialog'),
              ),
            ),
          ),
        ),
      );

      // Open dialog
      await tester.tap(find.text('Open Dialog'));
      await tester.pumpAndSettle();

      // Increase to 3
      final plusBtn = find.byIcon(Icons.add_rounded);
      await tester.tap(plusBtn);
      await tester.pumpAndSettle();
      await tester.tap(plusBtn);
      await tester.pumpAndSettle();
      expect(find.text('3'), findsOneWidget);

      // Tap Confirm / Proceed
      final confirmBtn = find.text('Proceed');
      expect(confirmBtn, findsOneWidget);
      await tester.tap(confirmBtn);
      await tester.pumpAndSettle();

      expect(resultPax, equals(3));

      // Test Cancel
      resultPax = 999;
      await tester.tap(find.text('Open Dialog'));
      await tester.pumpAndSettle();

      final cancelBtn = find.text('Cancel');
      expect(cancelBtn, findsOneWidget);
      await tester.tap(cancelBtn);
      await tester.pumpAndSettle();

      expect(resultPax, isNull);
    });
  });

  group('ReceiptOrder and ESC/POS Pax Formatting Tests', () {
    test('ReceiptOrder.fromOrderMap parses pax field correctly', () {
      final orderMapWithPax = {
        'id': 101,
        'order_number': 'ORD-101',
        'order_type': 'DineIn',
        'table_name': 'Table 7',
        'pax': 4,
        'grand_total': 120.0,
      };

      final receiptOrder = ReceiptOrder.fromOrderMap(orderMapWithPax);
      expect(receiptOrder.orderNumber, equals('ORD-101'));
      expect(receiptOrder.tableName, equals('Table 7'));
      expect(receiptOrder.pax, equals(4));

      // Test with string pax
      final orderMapWithStringPax = {
        'id': 102,
        'order_number': 'ORD-102',
        'order_type': 'DineIn',
        'table_name': 'Table 8',
        'pax': '5',
      };
      final receiptOrder2 = ReceiptOrder.fromOrderMap(orderMapWithStringPax);
      expect(receiptOrder2.pax, equals(5));

      // Test with null pax
      final orderMapWithoutPax = {
        'id': 103,
        'order_number': 'ORD-103',
        'order_type': 'QuickSale',
      };
      final receiptOrder3 = ReceiptOrder.fromOrderMap(orderMapWithoutPax);
      expect(receiptOrder3.pax, isNull);
    });

    test('Kitchen Ticket ESC/POS buffer includes (X Pax) in destination', () async {
      const order = ReceiptOrder(
        orderNumber: 'ORD-555',
        orderType: 'DineIn',
        tableName: 'Table 5',
        pax: 4,
      );

      final buffer = await buildKitchenTicketBuffer(
        const ReceiptData(
          businessName: 'My Restaurant',
          order: order,
          items: [
            ReceiptItem(cartItemId: 1, name: 'Burger', quantity: 2, lineTotal: 200.0),
          ],
        ),
      );

      final decoded = utf8.decode(buffer, allowMalformed: true);
      expect(decoded.contains('Table 5 (4 Pax)'), isTrue);
    });

    test('Customer Receipt ESC/POS buffer displays Pax Count on left and Table Number on right directly above Order Receipt for Dine-In', () async {
      const order = ReceiptOrder(
        orderNumber: 'ORD-777',
        orderType: 'DineIn',
        tableName: 'Table 9',
        pax: 6,
        total: 500.0,
      );

      final buffer = await buildReceiptBuffer(
        const ReceiptData(
          businessName: 'My Restaurant',
          order: order,
          items: [
            ReceiptItem(cartItemId: 1, name: 'Pasta', quantity: 1, lineTotal: 500.0),
          ],
        ),
      );

      final decoded = utf8.decode(buffer, allowMalformed: true);
      
      // Verify Pax Count on left and Table Number on right
      expect(decoded.contains('Pax: 6'), isTrue);
      expect(decoded.contains('Table 9'), isTrue);

      // Verify the row appears directly before "Order Receipt" title
      final paxIndex = decoded.indexOf('Pax: 6');
      final titleIndex = decoded.indexOf('Order Receipt');
      expect(paxIndex, isNonNegative);
      expect(titleIndex, isNonNegative);
      expect(paxIndex < titleIndex, isTrue);
      // Verify Dine-In does NOT contain Quick Sale
      expect(decoded.contains('Quick Sale'), isFalse);
    });

    test('Customer Receipt ESC/POS buffer displays Quick Sale directly above Order Receipt for QuickSale orders', () async {
      const quickSaleOrder = ReceiptOrder(
        orderNumber: 'ORD-QS-888',
        orderType: 'QuickSale',
        tableName: null,
        pax: null,
        total: 250.0,
      );

      final buffer = await buildReceiptBuffer(
        const ReceiptData(
          businessName: 'My Restaurant',
          order: quickSaleOrder,
          items: [
            ReceiptItem(cartItemId: 1, name: 'Coffee', quantity: 1, lineTotal: 250.0),
          ],
        ),
      );

      final decoded = utf8.decode(buffer, allowMalformed: true);
      
      // Verify Quick Sale is displayed directly above Order Receipt
      expect(decoded.contains('Quick Sale'), isTrue);
      expect(decoded.contains('Order Receipt'), isTrue);
      final qsIndex = decoded.indexOf('Quick Sale');
      final titleIndex = decoded.indexOf('Order Receipt');
      expect(qsIndex, isNonNegative);
      expect(titleIndex, isNonNegative);
      expect(qsIndex < titleIndex, isTrue);

      // Verify Pax Count or Table Number are NOT displayed
      expect(decoded.contains('Pax:'), isFalse);
      expect(decoded.contains('Table:'), isFalse);
    });

    test('Customer Receipt ESC/POS buffer does NOT display Quick Sale or Pax/Table row for Retail/other orders', () async {
      const retailOrder = ReceiptOrder(
        orderNumber: 'ORD-RET-999',
        orderType: 'Retail',
        tableName: null,
        pax: null,
        total: 100.0,
      );

      final buffer = await buildReceiptBuffer(
        const ReceiptData(
          businessName: 'My Restaurant',
          order: retailOrder,
          items: [
            ReceiptItem(cartItemId: 1, name: 'T-Shirt', quantity: 1, lineTotal: 100.0),
          ],
        ),
      );

      final decoded = utf8.decode(buffer, allowMalformed: true);
      expect(decoded.contains('Order Receipt'), isTrue);
      expect(decoded.contains('Quick Sale'), isFalse);
      expect(decoded.contains('Pax:'), isFalse);
      expect(decoded.contains('Table:'), isFalse);
    });
  });

  group('OrderSqlite Pax Persistence Tests', () {
    late Directory tempDir;

    setUp(() {
      tempDir = Directory.systemTemp.createTempSync('order_sqlite_test_');
      OrderSqlite.directoryOverride = tempDir.path;
    });

    tearDown(() {
      try {
        tempDir.deleteSync(recursive: true);
      } catch (_) {}
    });

    test('saves order with pax and retrieves active order for table', () async {
      final orderSqlite = OrderSqlite.instance;

      final testOrder = {
        'id': 201,
        'order_number': 'ORD-T1-201',
        'business_id': '100',
        'table_id': 12,
        'table_name': 'Table 12',
        'floor_id': 1,
        'floor_name': 'Main Floor',
        'pax': 5,
        'order_status': 'KitchenIn',
        'order_type': 'DineIn',
        'grand_total': 350.0,
        'items': [
          {'product_name': 'Fried Rice', 'quantity': 2, 'price': 175.0},
        ],
      };

      await orderSqlite.saveOrderFromMap(testOrder);

      // Retrieve active order for table 12
      final activeOrder = await orderSqlite.getActiveOrderForTable(12);
      expect(activeOrder, isNotNull);
      expect(activeOrder!['id'], equals(201));
      expect(activeOrder['table_name'], equals('Table 12'));
      expect(activeOrder['pax'], equals(5));

      // Retrieve by order ID
      final retrieved = await orderSqlite.getOrderById(201);
      expect(retrieved, isNotNull);
      expect(retrieved!['pax'], equals(5));

      // Update order status with new pax
      await orderSqlite.updateOrderStatus(201, 'Completed', pax: 6);
      final completedOrder = await orderSqlite.getOrderById(201);
      expect(completedOrder!['order_status'], equals('Completed'));
      expect(completedOrder['pax'], equals(6));
    });
  });
}
