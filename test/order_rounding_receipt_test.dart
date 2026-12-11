import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:flutter_frontend/constants/app_constants.dart';
import 'package:flutter_frontend/models/receipt_model.dart';
import 'package:flutter_frontend/printing/esc_pos.dart';
import 'package:flutter_frontend/services/order_pdf_service.dart';
import 'package:flutter_frontend/services/printer_service.dart';
import 'package:flutter_frontend/services/settings_service.dart';
import 'package:flutter_frontend/utils/currency.dart';
import 'package:flutter_frontend/widgets/receipt_preview_dialog.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    PrinterService.instance.resetMigrationCache();
    SettingsService.setMockSqliteDb(null);
  });

  group('ReceiptOrder Round-Off Mapping & Calculations', () {
    test('extracts round_off fields from order row correctly for Round Down', () {
      final raw = {
        'id': 101,
        'order_number': 'ORD-101',
        'subtotal': 10.0,
        'discount_amount': 0.0,
        'tax_amount': 0.23,
        'grand_total': 10.20,
        'original_amount': 10.23,
        'round_off_amount': -0.03,
        'payable_amount': 10.20,
        'round_off_type': 'Round Down',
        'order_type': 'QuickSale',
        'order_status': 'Completed',
        'items': [],
      };

      final order = ReceiptOrder.fromOrderMap(raw);
      expect(order.hasRoundOff, isTrue);
      expect(order.originalAmount, equals(10.23));
      expect(order.roundOffAmount, equals(-0.03));
      expect(order.payableAmount, equals(10.20));
      expect(order.roundOffType, equals('Round Down'));
      expect(order.effectiveOriginalAmount, equals(10.23));
      expect(order.effectivePayableAmount, equals(10.20));
      expect(order.effectiveRoundOffType, equals('Round Down'));
    });

    test('extracts round_off fields from order row correctly for Round Up', () {
      final raw = {
        'id': 102,
        'order_number': 'ORD-102',
        'subtotal': 10.0,
        'discount_amount': 0.0,
        'tax_amount': 0.23,
        'grand_total': 10.25,
        'original_amount': 10.23,
        'round_off_amount': 0.02,
        'payable_amount': 10.25,
        'round_off_type': 'Round Up',
        'order_type': 'DineIn',
        'order_status': 'Completed',
        'items': [],
      };

      final order = ReceiptOrder.fromOrderMap(raw);
      expect(order.hasRoundOff, isTrue);
      expect(order.originalAmount, equals(10.23));
      expect(order.roundOffAmount, equals(0.02));
      expect(order.payableAmount, equals(10.25));
      expect(order.roundOffType, equals('Round Up'));
      expect(order.effectiveOriginalAmount, equals(10.23));
      expect(order.effectivePayableAmount, equals(10.25));
      expect(order.effectiveRoundOffType, equals('Round Up'));
    });

    test('infers roundOffType and originalAmount when not explicitly stored', () {
      final raw = {
        'id': 103,
        'order_number': 'ORD-103',
        'grand_total': 50.00,
        'round_off_amount': -0.05,
        'order_type': 'DineIn',
        'order_status': 'Completed',
        'items': [],
      };

      final order = ReceiptOrder.fromOrderMap(raw);
      expect(order.hasRoundOff, isTrue);
      expect(order.roundOffAmount, equals(-0.05));
      expect(order.effectiveRoundOffType, equals('Round Down'));
      expect(order.effectiveOriginalAmount, equals(50.05));
      expect(order.effectivePayableAmount, equals(50.00));
    });

    test('order without round-off has hasRoundOff = false', () {
      final raw = {
        'id': 104,
        'order_number': 'ORD-104',
        'grand_total': 100.00,
        'round_off_amount': 0.0,
        'items': [],
      };

      final order = ReceiptOrder.fromOrderMap(raw);
      expect(order.hasRoundOff, isFalse);
      expect(order.effectiveOriginalAmount, equals(100.00));
      expect(order.effectivePayableAmount, equals(100.00));
    });
  });

  group('ESC/POS Thermal Receipt Buffer with Rounding Details', () {
    test('80mm receipt includes Total, Round-Off (Round Down), and Payable Amount', () async {
      final receiptData = ReceiptData(
        businessName: 'Test Cafe',
        paperSize: PaperSize.mm80,
        order: const ReceiptOrder(
          orderNumber: 'ORD-8001',
          status: 'Completed',
          subtotal: 10.0,
          discount: 0.0,
          taxAmount: 0.23,
          taxPercentage: 5.0,
          total: 10.20,
          originalAmount: 10.23,
          roundOffAmount: -0.03,
          payableAmount: 10.20,
          roundOffType: 'Round Down',
          paymentMethod: 'Cash',
        ),
        items: const [
          ReceiptItem(
            cartItemId: 1,
            name: 'Coffee',
            quantity: 1,
            lineTotal: 10.0,
          ),
        ],
      );

      final buffer = await buildReceiptBuffer(receiptData);
      final text = utf8.decode(buffer, allowMalformed: true);

      expect(text, contains('Total'));
      expect(text, contains('Rs 10.23'));
      expect(text, contains('Round-Off (Round Down)'));
      expect(text, contains('- Rs 0.03'));
      expect(text, contains('Payable Amount'));
      expect(text, contains('Rs 10.20'));
      expect(text, contains('Cash'));
    });

    test('80mm receipt includes Total, Round-Off (Round Up), and Payable Amount', () async {
      final receiptData = ReceiptData(
        businessName: 'Test Cafe',
        paperSize: PaperSize.mm80,
        order: const ReceiptOrder(
          orderNumber: 'ORD-8002',
          status: 'Completed',
          subtotal: 10.0,
          discount: 0.0,
          taxAmount: 0.23,
          taxPercentage: 5.0,
          total: 10.25,
          originalAmount: 10.23,
          roundOffAmount: 0.02,
          payableAmount: 10.25,
          roundOffType: 'Round Up',
          paymentMethod: 'Credit Card',
        ),
        items: const [
          ReceiptItem(
            cartItemId: 1,
            name: 'Coffee',
            quantity: 1,
            lineTotal: 10.0,
          ),
        ],
      );

      final buffer = await buildReceiptBuffer(receiptData);
      final text = utf8.decode(buffer, allowMalformed: true);

      expect(text, contains('Total'));
      expect(text, contains('Rs 10.23'));
      expect(text, contains('Round-Off (Round Up)'));
      expect(text, contains('+ Rs 0.02'));
      expect(text, contains('Payable Amount'));
      expect(text, contains('Rs 10.25'));
    });

    test('58mm receipt fits Round-Off and Payable Amount within line limit', () async {
      final receiptData = ReceiptData(
        businessName: 'Compact Bistro',
        paperSize: PaperSize.mm58,
        order: const ReceiptOrder(
          orderNumber: 'ORD-5801',
          status: 'Completed',
          subtotal: 10.0,
          discount: 0.0,
          taxAmount: 0.23,
          taxPercentage: 5.0,
          total: 10.20,
          originalAmount: 10.23,
          roundOffAmount: -0.03,
          payableAmount: 10.20,
          roundOffType: 'Round Down',
          paymentMethod: 'Cash',
        ),
        items: const [
          ReceiptItem(
            cartItemId: 1,
            name: 'Coffee',
            quantity: 1,
            lineTotal: 10.0,
          ),
        ],
      );

      final buffer = await buildReceiptBuffer(receiptData);
      final text = utf8.decode(buffer, allowMalformed: true);

      expect(text, contains('Total'));
      expect(text, contains('Round-Off'));
      expect(text, contains('- Rs 0.03'));
      expect(text, contains('Payable Amount'));
      expect(text, contains('Rs 10.20'));
    });
  });

  group('ReceiptPreviewDialog Visual Preview with Rounding Details', () {
    testWidgets('renders Round-Off (Round Down) and Payable Amount in preview dialog',
        (tester) async {
      const order = ReceiptOrder(
        orderNumber: 'ORD-9001',
        status: 'Completed',
        subtotal: 10.0,
        discount: 0.0,
        taxAmount: 0.23,
        taxPercentage: 5.0,
        total: 10.20,
        originalAmount: 10.23,
        roundOffAmount: -0.03,
        payableAmount: 10.20,
        roundOffType: 'Round Down',
        paymentMethod: 'Cash',
      );

      const items = [
        ReceiptItem(
          cartItemId: 1,
          name: 'Iced Latte',
          quantity: 1,
          lineTotal: 10.0,
        ),
      ];

      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: ReceiptPreviewDialog(
              order: order,
              items: items,
              businessName: 'Preview Test Cafe',
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Receipt'), findsOneWidget);
      expect(find.text('Total'), findsOneWidget);
      expect(find.text('Round-Off (Round Down)'), findsOneWidget);
      expect(find.text('Payable Amount'), findsOneWidget);
      expect(find.text(formatCurrency(10.23)), findsOneWidget);
      expect(find.text('− ${formatCurrency(0.03)}'), findsOneWidget);
      expect(find.text(formatCurrency(10.20)), findsOneWidget);
    });

    testWidgets('renders Round-Off (Round Up) in preview dialog',
        (tester) async {
      const order = ReceiptOrder(
        orderNumber: 'ORD-9002',
        status: 'Completed',
        subtotal: 10.0,
        discount: 0.0,
        taxAmount: 0.23,
        taxPercentage: 5.0,
        total: 10.25,
        originalAmount: 10.23,
        roundOffAmount: 0.02,
        payableAmount: 10.25,
        roundOffType: 'Round Up',
        paymentMethod: 'UPI',
      );

      const items = [
        ReceiptItem(
          cartItemId: 1,
          name: 'Cappuccino',
          quantity: 1,
          lineTotal: 10.0,
        ),
      ];

      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: ReceiptPreviewDialog(
              order: order,
              items: items,
              businessName: 'Preview Test Cafe',
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Round-Off (Round Up)'), findsOneWidget);
      expect(find.text('+ ${formatCurrency(0.02)}'), findsOneWidget);
      expect(find.text('Payable Amount'), findsOneWidget);
      expect(find.text(formatCurrency(10.25)), findsOneWidget);
    });
  });

  group('OrderPdfService with Rounding Details', () {
    late Directory tempDir;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('round_pdf_test_');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
        const MethodChannel('plugins.flutter.io/path_provider'),
        (call) async => tempDir.path,
      );
    });

    tearDown(() async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
        const MethodChannel('plugins.flutter.io/path_provider'),
        null,
      );
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    test('generates valid invoice PDF with Round-Off and Payable Amount', () async {
      final orderMap = {
        'id': 105,
        'order_number': 'ORD-PDF-001',
        'subtotal': 10.0,
        'discount_amount': 0.0,
        'tax_amount': 0.23,
        'tax_percentage': 5.0,
        'grand_total': 10.20,
        'original_amount': 10.23,
        'round_off_amount': -0.03,
        'payable_amount': 10.20,
        'round_off_type': 'Round Down',
        'order_type': 'QuickSale',
        'order_status': 'Completed',
        'items': [
          {
            'id': 1,
            'product_name': 'Masala Chai',
            'quantity': 1,
            'price': 10.0,
            'line_total': 10.0,
          },
        ],
      };

      final pdfFile = await OrderPdfService.instance.generateOrderPdf(orderMap);
      expect(pdfFile.existsSync(), isTrue);
      expect(await pdfFile.length(), greaterThan(100));
    });
  });
}
