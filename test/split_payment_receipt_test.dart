import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:flutter_frontend/models/receipt_model.dart';
import 'package:flutter_frontend/printing/esc_pos.dart';
import 'package:flutter_frontend/services/printer_service.dart';
import 'package:flutter_frontend/services/settings_service.dart';
import 'package:flutter_frontend/widgets/receipt_preview_dialog.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    PrinterService.instance.resetMigrationCache();
    SettingsService.setMockSqliteDb(null);
  });
  group('Split Payment Receipts & ESC/POS Thermal Printing', () {
    test('ReceiptOrder.fromOrderMap correctly captures parsed split_payments', () {
      final orderFromList = ReceiptOrder.fromOrderMap({
        'order_number': 'ORD-SPLIT-80',
        'order_status': 'Completed',
        'subtotal': 60.0,
        'grand_total': 60.0,
        'payment_method': 'Split',
        'split_payments': [
          {'payment_method': 'Google Pay', 'amount': 10.0},
          {'payment_method': 'Card', 'amount': 20.0},
          {'payment_method': 'Cash', 'amount': 30.0},
        ],
      });

      expect(orderFromList.paymentMethod, 'Split');
      expect(orderFromList.isSplitPayment, isTrue);
      expect(orderFromList.splitPayments, isNotNull);
      expect(orderFromList.splitPayments!.length, 3);
      expect(orderFromList.splitPayments![0]['payment_method'], 'Google Pay');
      expect(orderFromList.splitPayments![0]['amount'], 10.0);

      // Verify JSON string format (e.g. from raw database query)
      final orderFromJsonString = ReceiptOrder.fromOrderMap({
        'order_number': 'ORD-SPLIT-81',
        'order_status': 'Completed',
        'subtotal': 50.0,
        'grand_total': 50.0,
        'payment_method': 'Split',
        'split_payments': jsonEncode([
          {'payment_method': 'Credits', 'amount': 20.0},
          {'payment_method': 'Cash', 'amount': 30.0},
        ]),
      });

      expect(orderFromJsonString.isSplitPayment, isTrue);
      expect(orderFromJsonString.splitPayments!.length, 2);
      expect(orderFromJsonString.splitPayments![0]['payment_method'], 'Credits');
      expect(orderFromJsonString.splitPayments![0]['amount'], 20.0);
    });

    test('ESC/POS 80mm thermal receipt formats split payment breakdown lines', () async {
      final order = ReceiptOrder.fromOrderMap({
        'order_number': 'ORD-THERMAL-80',
        'order_status': 'Completed',
        'subtotal': 60.0,
        'tax_percentage': 0,
        'tax_amount': 0,
        'discount_amount': 0,
        'grand_total': 60.0,
        'payment_method': 'Split',
        'split_payments': [
          {'payment_method': 'Google Pay', 'amount': 10.0},
          {'payment_method': 'Card', 'amount': 20.0},
          {'payment_method': 'Cash', 'amount': 30.0},
        ],
      });

      final bytes = await buildReceiptBuffer(
        ReceiptData(
          businessName: 'IQ Restaurant',
          paperSize: PaperSize.mm80,
          order: order,
          items: const [
            ReceiptItem(cartItemId: 1, quantity: 1, name: 'Combo Meal', lineTotal: 60.0),
          ],
        ),
      );

      final ascii = String.fromCharCodes(bytes);
      expect(ascii, contains('Payment'));
      expect(ascii, contains('Split'));
      expect(ascii, contains('Google Pay'));
      expect(ascii, contains('10.00'));
      expect(ascii, contains('Card'));
      expect(ascii, contains('20.00'));
      expect(ascii, contains('Cash'));
      expect(ascii, contains('30.00'));
    });

    test('ESC/POS 58mm thermal receipt formats split payment breakdown lines', () async {
      final order = ReceiptOrder.fromOrderMap({
        'order_number': 'ORD-THERMAL-58',
        'order_status': 'Completed',
        'subtotal': 50.0,
        'tax_percentage': 0,
        'tax_amount': 0,
        'discount_amount': 0,
        'grand_total': 50.0,
        'payment_method': 'Split',
        'split_payments': [
          {'payment_method': 'Credits', 'amount': 15.0},
          {'payment_method': 'Cash', 'amount': 35.0},
        ],
      });

      final bytes = await buildReceiptBuffer(
        ReceiptData(
          businessName: 'IQ Restaurant',
          paperSize: PaperSize.mm58,
          order: order,
          items: const [
            ReceiptItem(cartItemId: 1, quantity: 1, name: 'Burger', lineTotal: 50.0),
          ],
        ),
      );

      final ascii = String.fromCharCodes(bytes);
      expect(ascii, contains('Payment'));
      expect(ascii, contains('Split'));
      expect(ascii, contains('Credits'));
      expect(ascii, contains('15.00'));
      expect(ascii, contains('Cash'));
      expect(ascii, contains('35.00'));
    });

    testWidgets('Digital Receipt Preview Dialog renders split payment tender rows',
        (tester) async {
      tester.view.physicalSize = const Size(1024, 768);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      final order = ReceiptOrder(
        orderNumber: 'ORD-PREVIEW-1',
        status: 'Completed',
        subtotal: 60.0,
        total: 60.0,
        paymentMethod: 'Split',
        splitPayments: const [
          {'payment_method': 'Google Pay', 'amount': 10.0},
          {'payment_method': 'Card', 'amount': 20.0},
          {'payment_method': 'Cash', 'amount': 30.0},
        ],
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ReceiptPreviewDialog(
              order: order,
              items: const [
                ReceiptItem(cartItemId: 1, quantity: 1, name: 'Thali', lineTotal: 60.0),
              ],
              businessName: 'IQ Restaurant',
            ),
          ),
        ),
      );

      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.text('Payment'), findsOneWidget);
      expect(find.text('Split'), findsOneWidget);
      expect(find.text('  Google Pay'), findsOneWidget);
      expect(find.text('  Card'), findsOneWidget);
      expect(find.text('  Cash'), findsOneWidget);
      expect(find.text('₹10.00'), findsOneWidget);
      expect(find.text('₹20.00'), findsOneWidget);
      expect(find.text('₹30.00'), findsOneWidget);
    });
  });
}
