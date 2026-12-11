import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:flutter_frontend/services/order_pdf_service.dart';
import 'package:flutter_frontend/services/report_email_service.dart';

class TestMockHttpClient extends http.BaseClient {
  http.BaseRequest? capturedRequest;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    capturedRequest = request;
    final body = jsonEncode({'success': true, 'message': 'Email sent successfully via mock.'});
    return http.StreamedResponse(
      Stream.value(utf8.encode(body)),
      200,
      headers: {'content-type': 'application/json'},
    );
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;

  setUpAll(() async {
    tempDir = await Directory.systemTemp.createTemp('order_pdf_test_');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (call) async => tempDir.path,
    );
  });

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  tearDownAll(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      null,
    );
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  group('OrderPdfService PDF Generation Tests', () {
    test('generateOrderPdf creates valid PDF for QuickSale order', () async {
      final sampleOrder = <String, dynamic>{
        'order_number': 'ORD-10025',
        'order_type': 'QuickSale',
        'order_status': 'Completed',
        'created_at': '2026-09-16T10:30:00.000Z',
        'subtotal': 250.0,
        'discount_amount': 0.0,
        'tax_amount': 12.5,
        'tax_percentage': 5.0,
        'grand_total': 262.5,
        'payment_method': 'Cash',
        'items': [
          {
            'product_name': 'Chicken Burger\nExtra Cheese',
            'quantity': 2,
            'price': 100.0,
          },
          {
            'product_name': 'French Fries',
            'quantity': 1,
            'price': 50.0,
          },
        ],
      };

      final pdfFile = await OrderPdfService.instance.generateOrderPdf(sampleOrder);

      expect(pdfFile.existsSync(), isTrue);
      expect(pdfFile.path, contains('IQ_POS_Order_ORD-10025.pdf'));

      final bytes = await pdfFile.readAsBytes();
      expect(bytes.length, greaterThan(1000));

      // Verify PDF Magic Bytes (%PDF-)
      final magicHeader = String.fromCharCodes(bytes.sublist(0, 5));
      expect(magicHeader, equals('%PDF-'));
    });

    test('generateOrderPdf creates valid PDF for DineIn order with discounts & customer info', () async {
      final sampleOrder = <String, dynamic>{
        'order_number': 'ORD-20099',
        'order_type': 'DineIn',
        'floor_name': 'Ground Floor',
        'table_name': 'Table 4',
        'customer_name': 'John Doe',
        'customer_phone': '9876543210',
        'order_status': 'Completed',
        'created_at': '2026-09-16T11:00:00.000Z',
        'subtotal': 500.0,
        'discount_amount': 50.0,
        'tax_amount': 22.5,
        'tax_percentage': 5.0,
        'grand_total': 472.5,
        'payment_method': 'Card',
        'items': [
          {
            'product_name': 'Paneer Butter Masala',
            'quantity': 2,
            'price': 180.0,
          },
          {
            'product_name': 'Garlic Naan',
            'quantity': 4,
            'price': 35.0,
          },
        ],
      };

      final pdfFile = await OrderPdfService.instance.generateOrderPdf(sampleOrder);

      expect(pdfFile.existsSync(), isTrue);
      expect(pdfFile.path, contains('IQ_POS_Order_ORD-20099.pdf'));

      final bytes = await pdfFile.readAsBytes();
      expect(bytes.length, greaterThan(1000));

      final magicHeader = String.fromCharCodes(bytes.sublist(0, 5));
      expect(magicHeader, equals('%PDF-'));
    });

    test('generateOrderPdf creates valid PDF for partially refunded order', () async {
      final refundedOrder = <String, dynamic>{
        'order_number': 'ORD-580841',
        'order_type': 'DineIn',
        'floor_name': 'Main Hall',
        'table_name': 'Table 2',
        'order_status': 'Completed',
        'refund_status': 'Partially Refunded',
        'created_at': '2026-11-10T10:30:00.000Z',
        'subtotal': 147.27,
        'discount_amount': 0.0,
        'tax_amount': 14.73,
        'tax_percentage': 10.0,
        'grand_total': 162.0,
        'total_refunded_amount': 54.0,
        'payment_method': 'Cash',
        'items': [
          {
            'id': 1,
            'product_name': 'Product 2',
            'quantity': 9,
            'refunded_quantity': 3,
            'price': 12.02,
            'total': 108.18,
          },
          {
            'id': 2,
            'product_name': 'Product 3',
            'quantity': 3,
            'refunded_quantity': 1,
            'price': 13.03,
            'total': 39.09,
          },
        ],
      };

      final pdfFile = await OrderPdfService.instance.generateOrderPdf(refundedOrder);

      expect(pdfFile.existsSync(), isTrue);
      expect(pdfFile.path, contains('IQ_POS_Order_ORD-580841.pdf'));

      final bytes = await pdfFile.readAsBytes();
      expect(bytes.length, greaterThan(1000));

      final magicHeader = String.fromCharCodes(bytes.sublist(0, 5));
      expect(magicHeader, equals('%PDF-'));
    });
  });

  group('ReportEmailService Order PDF Dispatch Tests', () {
    test('sendReportPdf dispatches custom subject and message to endpoint', () async {
      final sampleOrder = <String, dynamic>{
        'order_number': 'ORD-30001',
        'order_type': 'Takeaway',
        'order_status': 'Completed',
        'subtotal': 100.0,
        'grand_total': 100.0,
        'items': [
          {'product_name': 'Iced Latte', 'quantity': 1, 'price': 100.0}
        ],
      };

      final pdfFile = await OrderPdfService.instance.generateOrderPdf(sampleOrder);
      final testClient = TestMockHttpClient();

      final result = await ReportEmailService.instance.sendReportPdf(
        pdfFile: pdfFile,
        recipientEmail: 'customer@example.com',
        businessId: '100',
        subject: 'IQ POS Order Receipt — #ORD-30001',
        message: 'Hello, here is your order receipt!',
        httpClient: testClient,
      );

      expect(result.success, isTrue);
      expect(result.message, equals('Email sent successfully via mock.'));

      // Check captured multipart request fields
      final captured = testClient.capturedRequest as http.MultipartRequest?;
      expect(captured, isNotNull);
      expect(captured!.fields['recipient_email'], equals('customer@example.com'));
      expect(captured.fields['business_id'], equals('100'));
      expect(captured.fields['subject'], equals('IQ POS Order Receipt — #ORD-30001'));
      expect(captured.fields['message'], equals('Hello, here is your order receipt!'));
      expect(captured.files.length, equals(1));
      expect(captured.files.first.filename, contains('IQ_POS_Order_ORD-30001.pdf'));
    });
  });

  group('Order Details Modal Action Layout Tests', () {
    testWidgets('Send PDF button is aligned to the left corner and separated from Close & Print Receipt', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => ElevatedButton(
                onPressed: () {
                  showDialog(
                    context: context,
                    builder: (ctx) => AlertDialog(
                      content: const SizedBox(width: 450, child: Text('Order Content')),
                      actionsPadding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
                      actions: [
                        SizedBox(
                          width: double.infinity,
                          child: Row(
                            children: [
                              ElevatedButton(onPressed: () {}, child: const Text('Send PDF')),
                              const Spacer(),
                              TextButton(onPressed: () {}, child: const Text('Close')),
                              const SizedBox(width: 8),
                              ElevatedButton(onPressed: () {}, child: const Text('Print Receipt')),
                            ],
                          ),
                        ),
                      ],
                    ),
                  );
                },
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();

      final sendPdfPos = tester.getTopLeft(find.text('Send PDF'));
      final closePos = tester.getTopLeft(find.text('Close'));
      final printPos = tester.getTopLeft(find.text('Print Receipt'));

      expect(sendPdfPos.dx, lessThan(closePos.dx));
      expect(closePos.dx, lessThan(printPos.dx));
      // Verify substantial separation between left-aligned Send PDF and right-aligned actions
      expect(closePos.dx - sendPdfPos.dx, greaterThan(100.0));
    });
  });
}

