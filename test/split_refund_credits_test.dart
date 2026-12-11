import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:flutter_frontend/models/receipt_model.dart';
import 'package:flutter_frontend/printing/esc_pos.dart';
import 'package:flutter_frontend/services/cash_float_service.dart';
import 'package:flutter_frontend/services/order_pdf_service.dart';
import 'package:flutter_frontend/services/order_service.dart';
import 'package:flutter_frontend/services/settings_service.dart';
import 'package:flutter_frontend/services/terminal_service.dart';
import 'package:flutter_frontend/utils/refund_calculator.dart';
import 'package:flutter_frontend/widgets/receipt_preview_dialog.dart';
import 'package:flutter_frontend/widgets/refund_dialog.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  GoogleFonts.config.allowRuntimeFetching = false;

  setUp(() {
    SettingsService.setMockSqliteDb(null);
    SharedPreferences.setMockInitialValues({
      'auth_token': 'test-token',
      'business_id': '988',
      'user_data': jsonEncode({'id': 1, 'business_id': '988', 'role': 'admin'}),
    });
  });

  tearDown(() {
    CashFloatService.instance.isOpen.value = false;
    OrderService.instance.client = http.Client();
    SettingsService.instance.client = http.Client();
    CashFloatService.instance.client = http.Client();
    TerminalService.instance.client = http.Client();
  });

  group('RefundCalculator.allocateRefundDestinations', () {
    test('Credits-only returns 100% to Credits in credits_only mode', () {
      final plan = RefundCalculator.allocateRefundDestinations(
        order: {
          'payment_method': 'Credits',
          'payable_amount': 100.0,
          'order_payments': [
            {'payment_method': 'Credits', 'amount': 100.0},
          ],
        },
        currentRefundTotal: 40.0,
        isAllRefunded: false,
      );
      expect(plan.mode, 'credits_only');
      expect(plan.summaryPaymentMethod, 'Credits');
      expect(plan.creditsRestored, 40.0);
      expect(plan.cashRefundAmount, 0.0);
    });

    test('Credits + Cash split (20 + 40 = 60, refund 30) distributes proportionally (10 Credits + 20 Cash)', () {
      final plan = RefundCalculator.allocateRefundDestinations(
        order: {
          'payment_method': 'Split',
          'payable_amount': 60.0,
          'split_payments': [
            {'payment_method': 'Credits', 'amount': 20.0},
            {'payment_method': 'Cash', 'amount': 40.0},
          ],
        },
        currentRefundTotal: 30.0,
        isAllRefunded: false,
      );
      expect(plan.mode, 'forced_split');
      expect(plan.summaryPaymentMethod, 'Split');
      expect(plan.creditsRestored, 10.0);
      expect(plan.cashRefundAmount, 20.0);
      expect(plan.allocations.length, 2);
      expect(plan.allocations[0].refundMethod, 'Credits');
      expect(plan.allocations[0].amount, 10.0);
      expect(plan.allocations[1].refundMethod, 'Cash');
      expect(plan.allocations[1].amount, 20.0);
    });

    test('Multiple cumulative partial refunds reconcile to exact original tender amounts', () {
      final orderBase = <String, dynamic>{
        'payment_method': 'Split',
        'payable_amount': 60.0,
        'order_payments': [
          {'payment_method': 'Credits', 'amount': 20.0},
          {'payment_method': 'Cash', 'amount': 40.0},
        ],
      };

      final p1 = RefundCalculator.allocateRefundDestinations(
        order: orderBase,
        currentRefundTotal: 10.0,
        isAllRefunded: false,
      );
      expect(p1.creditsRestored, 3.33);
      expect(p1.cashRefundAmount, 6.67);

      final orderAfter1 = {
        ...orderBase,
        'total_refunded_amount': 10.0,
        'already_refunded_by_method': {'Credits': 3.33, 'Cash': 6.67},
      };
      final p2 = RefundCalculator.allocateRefundDestinations(
        order: orderAfter1,
        currentRefundTotal: 10.0,
        isAllRefunded: false,
      );
      expect(p2.creditsRestored, 3.34);
      expect(p2.cashRefundAmount, 6.66);

      final orderAfter2 = {
        ...orderBase,
        'total_refunded_amount': 20.0,
        'already_refunded_by_method': {'Credits': 6.67, 'Cash': 13.33},
      };
      final p3 = RefundCalculator.allocateRefundDestinations(
        order: orderAfter2,
        currentRefundTotal: 40.0,
        isAllRefunded: true,
      );
      expect(p3.creditsRestored, 13.33);
      expect(p3.cashRefundAmount, 26.67);
      expect(p1.creditsRestored + p2.creditsRestored + p3.creditsRestored, 20.0);
      expect(p1.cashRefundAmount + p2.cashRefundAmount + p3.cashRefundAmount, 40.0);
    });

    test('Points + Credits returns 100% to Credits only and never Points', () {
      final plan = RefundCalculator.allocateRefundDestinations(
        order: {
          'payment_method': 'Split',
          'payable_amount': 50.0,
          'order_payments': [
            {'payment_method': 'Points', 'amount': 20.0, 'reference_number': 'points:200'},
            {'payment_method': 'Credits', 'amount': 30.0},
          ],
        },
        currentRefundTotal: 25.0,
        isAllRefunded: false,
      );
      expect(plan.mode, 'credits_only');
      expect(plan.summaryPaymentMethod, 'Credits');
      expect(plan.creditsRestored, 25.0);
      expect(plan.cashRefundAmount, 0.0);
    });

    test('Points + Cash maps Points portion to Credits and Cash portion to Cash', () {
      final plan = RefundCalculator.allocateRefundDestinations(
        order: {
          'payment_method': 'Split',
          'payable_amount': 60.0,
          'order_payments': [
            {'payment_method': 'Points', 'amount': 20.0, 'reference_number': 'points:200'},
            {'payment_method': 'Cash', 'amount': 40.0},
          ],
        },
        currentRefundTotal: 30.0,
        isAllRefunded: false,
      );
      expect(plan.mode, 'forced_split');
      expect(plan.creditsRestored, 10.0);
      expect(plan.cashRefundAmount, 20.0);
    });
  });

  group('RefundDialog UI for Credits & Split Payments', () {
    Future<void> seedSettings(MockClient client) async {
      CashFloatService.instance.isOpen.value = true;
      OrderService.instance.client = client;
      SettingsService.instance.client = client;
      CashFloatService.instance.client = client;
      TerminalService.instance.client = client;
      await SettingsService.instance.saveSyncedPosPaymentMethods(const [
        {'id': 1, 'name': 'Cash', 'code': 'cash', 'is_enabled': 1, 'available_in': 'POS'},
        {'id': 2, 'name': 'Card', 'code': 'card', 'is_enabled': 1, 'available_in': 'POS'},
        {'id': 3, 'name': 'Credits', 'code': 'credits', 'is_enabled': 1, 'available_in': 'POS'},
      ]);
    }

    testWidgets('Credits-only order hides dropdown and shows Credits Refund only', (tester) async {
      await tester.binding.setSurfaceSize(const Size(1280, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final posts = <Map<String, dynamic>>[];
      final client = MockClient((req) async {
        if (req.url.path == '/api/orders/701/refundable') {
          return http.Response(
            jsonEncode({
              'success': true,
              'order': {
                'id': 701,
                'order_number': 'ORD-701',
                'order_status': 'Completed',
                'subtotal': 100.0,
                'tax_percentage': 0.0,
                'tax_amount': 0.0,
                'grand_total': 100.0,
                'payable_amount': 100.0,
                'total_refunded_amount': 0.0,
                'payment_method': 'Credits',
                'order_payments': [
                  {'payment_method': 'Credits', 'amount': 100.0},
                ],
                'refund_mode': 'credits_only',
                'items': [
                  {
                    'id': 1,
                    'order_id': 701,
                    'product_id': 5,
                    'product_name': 'Bowl',
                    'quantity': 2,
                    'refunded_quantity': 0,
                    'remaining_quantity': 2,
                    'price': '50.00',
                    'total': '100.00',
                  },
                ],
                'previous_refunds': [],
              },
            }),
            200,
          );
        }
        if (req.url.path == '/api/orders/701/refund') {
          posts.add(jsonDecode(req.body) as Map<String, dynamic>);
          return http.Response(
            jsonEncode({
              'success': true,
              'refund': {
                'id': 11,
                'refund_number': 'RFND-ORD-701-1',
                'order_id': 701,
                'order_number': 'ORD-701',
                'refund_total_amount': 50.0,
                'refund_payment_method': 'Credits',
                'credits_restored': 50.0,
                'items': [],
              },
            }),
            201,
          );
        }
        return http.Response(jsonEncode({'success': true}), 200);
      });
      await seedSettings(client);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (ctx) => ElevatedButton(
                onPressed: () => showRefundDialog(ctx, rawOrder: {'id': 701, 'order_number': 'ORD-701', 'payment_method': 'Credits'}),
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('return_method_dropdown')), findsNothing);
      expect(find.text('Credits Refund'), findsOneWidget);

      await tester.tap(find.byIcon(Icons.add_rounded).first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Process Refund (₹50.00)'));
      await tester.pumpAndSettle();

      expect(find.textContaining('added back to the customer\'s Credits balance'), findsOneWidget);
      await tester.tap(find.text('Yes, Process Refund'));
      await tester.pumpAndSettle();

      expect(posts.length, 1);
      expect(posts.first['refund_payment_method'], 'Credits');
    });

    testWidgets('Points + Cash split displays live Credits Refund & Cash Refund proportions', (tester) async {
      await tester.binding.setSurfaceSize(const Size(1280, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final posts = <Map<String, dynamic>>[];
      final client = MockClient((req) async {
        if (req.url.path == '/api/orders/702/refundable') {
          return http.Response(
            jsonEncode({
              'success': true,
              'order': {
                'id': 702,
                'order_number': 'ORD-702',
                'order_status': 'Completed',
                'subtotal': 60.0,
                'tax_percentage': 0.0,
                'tax_amount': 0.0,
                'grand_total': 60.0,
                'payable_amount': 60.0,
                'total_refunded_amount': 0.0,
                'payment_method': 'Split',
                'order_payments': [
                  {'payment_method': 'Points', 'amount': 20.0, 'reference_number': 'points:200'},
                  {'payment_method': 'Cash', 'amount': 40.0},
                ],
                'refund_mode': 'forced_split',
                'items': [
                  {
                    'id': 2,
                    'order_id': 702,
                    'product_id': 6,
                    'product_name': 'Thali',
                    'quantity': 2,
                    'refunded_quantity': 0,
                    'remaining_quantity': 2,
                    'price': '30.00',
                    'total': '60.00',
                  },
                ],
                'previous_refunds': [],
              },
            }),
            200,
          );
        }
        if (req.url.path == '/api/orders/702/refund') {
          posts.add(jsonDecode(req.body) as Map<String, dynamic>);
          return http.Response(
            jsonEncode({
              'success': true,
              'refund': {
                'id': 12,
                'refund_number': 'RFND-ORD-702-1',
                'order_id': 702,
                'order_number': 'ORD-702',
                'refund_total_amount': 30.0,
                'refund_payment_method': 'Split',
                'credits_restored': 10.0,
                'items': [],
              },
            }),
            201,
          );
        }
        return http.Response(jsonEncode({'success': true}), 200);
      });
      await seedSettings(client);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (ctx) => ElevatedButton(
                onPressed: () => showRefundDialog(ctx, rawOrder: {'id': 702, 'order_number': 'ORD-702', 'payment_method': 'Split'}),
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();

      await tester.tap(find.byIcon(Icons.add_rounded).first);
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('auto_refund_destination_box')), findsOneWidget);
      expect(find.textContaining('Credits Refund'), findsOneWidget);
      expect(find.textContaining('Cash Refund'), findsOneWidget);
      expect(find.text('₹10.00'), findsOneWidget);
      expect(find.text('₹20.00'), findsOneWidget);

      await tester.tap(find.text('Process Refund (₹30.00)'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Yes, Process Refund'));
      await tester.pumpAndSettle();

      expect(posts.length, 1);
      expect(posts.first['refund_payment_method'], 'Split');
    });
  });

  group('Order Receipt & PDF Refund Breakdown', () {
    Map<String, dynamic> buildSampleOrder() => {
          'id': 800,
          'order_number': 'ORD-800',
          'order_status': 'Completed',
          'subtotal': 19.0,
          'tax_amount': 0.0,
          'grand_total': 19.0,
          'payable_amount': 19.0,
          'total_refunded_amount': 19.0,
          'refund_status': 'Fully Refunded',
          'payment_method': 'Split',
          'split_payments': [
            {'payment_method': 'Credits', 'amount': 9.0},
            {'payment_method': 'PhonePe', 'amount': 10.0},
          ],
          'refund_destination_totals': [
            {'refund_method': 'Credits', 'amount': 9.0},
            {'refund_method': 'PhonePe', 'amount': 10.0},
          ],
          'items': [
            {'id': 1, 'product_name': 'Juice', 'quantity': 1, 'price': 19.0, 'total': 19.0},
          ],
        };

    test('OrderPdfService generates valid PDF with Refund Details destinations', () async {
      final rawOrder = buildSampleOrder();
      final tempDir = await Directory.systemTemp.createTemp('split_refund_pdf_');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
        const MethodChannel('plugins.flutter.io/path_provider'),
        (call) async => tempDir.path,
      );
      addTearDown(() async {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          null,
        );
        if (await tempDir.exists()) {
          await tempDir.delete(recursive: true);
        }
      });
      final pdfFile = await OrderPdfService.instance.generateOrderPdf(rawOrder);
      expect(await pdfFile.exists(), true);
      expect(await pdfFile.length(), greaterThan(200));
    });

    testWidgets('ESC/POS and ReceiptPreviewDialog include Refund Details destinations', (tester) async {
      final rawOrder = buildSampleOrder();
      final receiptOrder = ReceiptOrder.fromOrderMap(rawOrder);
      final receiptItems = const [
        ReceiptItem(cartItemId: 1, name: 'Juice', quantity: 1, lineTotal: 19.0),
      ];

      final bytes = await buildReceiptBuffer(
        ReceiptData(
          businessName: 'Demo Cafe',
          order: receiptOrder,
          items: receiptItems,
        ),
      );
      final text = String.fromCharCodes(bytes);
      expect(text, contains('Refund Details:'));
      expect(text, contains('Credits Refund'));
      expect(text, contains('9.00'));
      expect(text, contains('PhonePe Refund'));
      expect(text, contains('10.00'));
      expect(text, contains('Total Refunded'));
      expect(text, contains('19.00'));

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ReceiptPreviewDialog(
              businessName: 'Demo Cafe',
              order: receiptOrder,
              items: receiptItems,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Refund Details'), findsOneWidget);
      expect(find.text('  Credits Refund'), findsOneWidget);
      expect(find.text('  PhonePe Refund'), findsOneWidget);
      expect(find.text('  Total Refunded'), findsOneWidget);
    });

    testWidgets(
      'Order receipt renders Payment & Points above Refunded Amount and Refund Details at bottom',
      (tester) async {
        final rawOrder = {
          'id': 801,
          'order_number': 'ORD-801',
          'order_status': 'Completed',
          'subtotal': 200.0,
          'tax_amount': 0.0,
          'grand_total': 200.0,
          'payable_amount': 200.0,
          'total_refunded_amount': 50.0,
          'refunded_subtotal': 50.0,
          'refund_status': 'Partially Refunded',
          'payment_method': 'Split',
          'points_redeemed': 10,
          'points_earned': 15,
          'split_payments': [
            {'payment_method': 'Credits', 'amount': 50.0},
            {'payment_method': 'Google Pay', 'amount': 150.0},
          ],
          'refund_destination_totals': [
            {'refund_method': 'Credits', 'amount': 12.5},
            {'refund_method': 'Google Pay', 'amount': 37.5},
          ],
          'items': [
            {
              'id': 1,
              'product_name': 'Paneer Bowl',
              'quantity': 2,
              'price': 100.0,
              'total': 200.0,
            },
          ],
        };
        final receiptOrder = ReceiptOrder.fromOrderMap(rawOrder);
        final receiptItems = const [
          ReceiptItem(
            cartItemId: 1,
            name: 'Paneer Bowl',
            quantity: 2,
            lineTotal: 200.0,
          ),
        ];

        final bytes = await buildReceiptBuffer(
          ReceiptData(
            businessName: 'Demo Cafe',
            order: receiptOrder,
            items: receiptItems,
          ),
        );
        final text = String.fromCharCodes(bytes);
        final idxPayment = text.indexOf('Payment');
        final idxGooglePay = text.indexOf('  Google Pay');
        final idxPointsEarned = text.indexOf('Points Earned');
        final idxRefundedAmount = text.indexOf('Refunded Amount');
        final idxNetAmount = text.indexOf('Net Amount');
        final idxRemaining = text.indexOf('Remaining After Refund:');
        final idxRefundDetails = text.indexOf('Refund Details:');
        final idxThankYou = text.indexOf('Thank You!');

        expect(idxPayment, greaterThan(0));
        expect(idxGooglePay, greaterThan(idxPayment));
        expect(idxPointsEarned, greaterThan(idxGooglePay));
        expect(idxRefundedAmount, greaterThan(idxPointsEarned));
        expect(idxNetAmount, greaterThan(idxRefundedAmount));
        expect(idxRemaining, greaterThan(idxNetAmount));
        expect(idxRefundDetails, greaterThan(idxRemaining));
        expect(idxThankYou, greaterThan(idxRefundDetails));
        expect(text.indexOf('Google Pay Refund', idxRefundDetails), greaterThan(idxRefundDetails));

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: ReceiptPreviewDialog(
                businessName: 'Demo Cafe',
                order: receiptOrder,
                items: receiptItems,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final yPayment = tester.getTopLeft(find.text('Payment')).dy;
        final yGooglePay = tester.getTopLeft(find.text('  Google Pay')).dy;
        final yPointsEarned = tester.getTopLeft(find.text('Points Earned')).dy;
        final yRefundedAmount = tester.getTopLeft(find.text('Refunded Amount')).dy;
        final yNetAmount = tester.getTopLeft(find.text('Net Amount')).dy;
        final yRemaining = tester.getTopLeft(find.text('Remaining After Refund')).dy;
        final yRefundDetails = tester.getTopLeft(find.text('Refund Details')).dy;
        final yThankYou = tester.getTopLeft(find.text('Thank You!')).dy;

        expect(yPayment, lessThan(yGooglePay));
        expect(yGooglePay, lessThan(yPointsEarned));
        expect(yPointsEarned, lessThan(yRefundedAmount));
        expect(yRefundedAmount, lessThan(yNetAmount));
        expect(yNetAmount, lessThan(yRemaining));
        expect(yRemaining, lessThan(yRefundDetails));
        expect(yRefundDetails, lessThan(yThankYou));
      },
    );
  });
}
