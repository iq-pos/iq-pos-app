import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:flutter_frontend/constants/app_constants.dart';
import 'package:flutter_frontend/models/receipt_model.dart';
import 'package:flutter_frontend/models/terminal_model.dart';
import 'package:flutter_frontend/models/user_model.dart';
import 'package:flutter_frontend/printing/esc_pos.dart';
import 'package:flutter_frontend/screens/reports_screen.dart';
import 'package:flutter_frontend/services/cash_float_service.dart';
import 'package:flutter_frontend/services/order_pdf_service.dart';
import 'package:flutter_frontend/services/order_service.dart';
import 'package:flutter_frontend/services/printer_service.dart';
import 'package:flutter_frontend/services/report_service.dart';
import 'package:flutter_frontend/services/settings_service.dart';
import 'package:flutter_frontend/services/terminal_service.dart';
import 'package:flutter_frontend/utils/refund_calculator.dart';
import 'package:flutter_frontend/widgets/receipt_preview_dialog.dart';
import 'package:flutter_frontend/widgets/refund_dialog.dart';

const _testUser = UserModel(
  id: 19,
  businessId: '988',
  companyName: 'Test Restaurant',
  username: 'santhosh',
  email: 'santhosh@test.com',
  phone: '9999999999',
  industry: 'Restaurant',
  role: 'Admin',
);

const _testTerminal = TerminalModel(
  id: 3,
  businessId: '988',
  terminalName: 'Primary Counter',
  terminalCode: '10001',
  terminalType: 'Primary',
  status: 'Active',
  printReceipt: false,
);

Map<String, dynamic> _exactPromptOrderMap({bool partiallyRefunded = false}) {
  final map = <String, dynamic>{
    'id': 901,
    'order_number': 'ORD-901901',
    'order_type': 'QuickSale',
    'order_status': 'Completed',
    'payment_method': 'Cash',
    'subtotal': 186.56,
    'discount_amount': 15.97,
    'coupon_discount_amount': 25.00,
    'coupon_deduction_mode': 'before_gst',
    'tax_percentage': 30.0,
    'tax_amount': 43.68,
    'tax_group_id': 7,
    'tax_group_name': 'Special 3-Tax Group',
    'tax_breakdown': [
      {
        'tax_id': 1,
        'name': 'Service Charge',
        'percentage': 10.0,
        'taxable_amount': 145.59,
        'tax_amount': 14.56,
      },
      {
        'tax_id': 2,
        'name': 'Indian Tax',
        'percentage': 10.0,
        'taxable_amount': 145.59,
        'tax_amount': 14.56,
      },
      {
        'tax_id': 3,
        'name': 'Other Tax',
        'percentage': 10.0,
        'taxable_amount': 145.59,
        'tax_amount': 14.56,
      },
    ],
    'original_amount': 189.27,
    'round_off_amount': 0.03,
    'payable_amount': 189.30,
    'grand_total': 189.30,
    'round_off_enabled': 1,
    'round_off_type': 'Round Up',
    'round_off_value': 0.05,
    'created_at': '2026-11-27T10:00:00.000Z',
    'items': [
      {
        'id': 801,
        'order_id': 901,
        'product_id': 11,
        'product_name': 'Item A',
        'quantity': 1,
        'refunded_quantity': partiallyRefunded ? 1 : 0,
        'remaining_quantity': partiallyRefunded ? 0 : 1,
        'price': 89.29,
        'total': 89.29,
      },
      {
        'id': 802,
        'order_id': 901,
        'product_id': 12,
        'product_name': 'Item B',
        'quantity': 1,
        'refunded_quantity': 0,
        'remaining_quantity': 1,
        'price': 97.27,
        'total': 97.27,
      },
    ],
  };

  if (partiallyRefunded) {
    map.addAll({
      'refund_status': 'Partially Refunded',
      'refunded_subtotal': 89.29,
      'refunded_discount_amount': 7.64,
      'refunded_coupon_amount': 11.97,
      'refunded_tax_amount': 20.91,
      'refunded_round_off_amount': 0.01,
      'total_refunded_amount': 90.60,
      'remaining_refundable_amount': 98.70,
      'refunded_tax_breakdown': [
        {'tax_id': 1, 'name': 'Service Charge', 'percentage': 10.0, 'taxable_amount': 69.68, 'tax_amount': 6.97},
        {'tax_id': 2, 'name': 'Indian Tax', 'percentage': 10.0, 'taxable_amount': 69.68, 'tax_amount': 6.97},
        {'tax_id': 3, 'name': 'Other Tax', 'percentage': 10.0, 'taxable_amount': 69.68, 'tax_amount': 6.97},
      ],
      'previous_refunds': [
        {
          'id': 701,
          'refund_number': 'RFND-ORD-901901-1',
          'refund_type': 'Partial',
          'refund_subtotal': 89.29,
          'refund_discount_amount': 7.64,
          'refund_coupon_amount': 11.97,
          'refund_tax_amount': 20.91,
          'refund_round_off_amount': 0.01,
          'refund_total_amount': 90.60,
          'refund_reason': 'Customer Request',
          'refund_payment_method': 'Cash',
          'created_at': '2026-11-27T10:05:00.000Z',
          'items': [
            {
              'order_item_id': 801,
              'product_name': 'Item A',
              'refund_quantity': 1,
              'item_net_refund': 90.60,
            },
          ],
        },
      ],
    });
  } else {
    map.addAll({
      'refund_status': 'No Refund',
      'refunded_subtotal': 0.0,
      'refunded_discount_amount': 0.0,
      'refunded_coupon_amount': 0.0,
      'refunded_tax_amount': 0.0,
      'refunded_round_off_amount': 0.0,
      'total_refunded_amount': 0.0,
      'remaining_refundable_amount': 189.30,
      'previous_refunds': [],
    });
  }

  return map;
}

Future<void> _setupState(MockClient client) async {
  SharedPreferences.setMockInitialValues({
    AppConstants.prefToken: 'test-jwt-token',
    AppConstants.prefUser: jsonEncode(_testUser.toJson()),
    AppConstants.prefTerminal: jsonEncode(_testTerminal.toJson()),
  });
  PrinterService.instance.resetMigrationCache();
  SettingsService.setMockSqliteDb(null);
  await TerminalService.instance.loadStoredTerminal();
  CashFloatService.instance.isOpen.value = true;
  CashFloatService.instance.client = client;
  TerminalService.instance.client = client;
  OrderService.instance.client = client;
  SettingsService.instance.client = client;
  ReportService.instance.client = client;
}

ThemeData _testTheme() {
  return ThemeData.dark().copyWith(
    scaffoldBackgroundColor: AppConstants.backgroundDark,
    colorScheme: const ColorScheme.dark(
      primary: AppConstants.primary,
      secondary: AppConstants.accent,
      surface: AppConstants.surfaceDark,
      error: AppConstants.error,
    ),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  tearDown(() {
    CashFloatService.instance.client = http.Client();
    TerminalService.instance.client = http.Client();
    OrderService.instance.client = http.Client();
    SettingsService.instance.client = http.Client();
    ReportService.instance.client = http.Client();
    SettingsService.setMockSqliteDb(null);
  });

  group('Post-Refund Round-Off Calculator & Receipt Consistency', () {
    test('RefundCalculator.computeSnapshot reproduces exact prompt post-refund round-off (98.68 + 0.02 = 98.70)', () {
      final order = _exactPromptOrderMap();
      final snap = RefundCalculator.computeSnapshot(
        order,
        currentRefundSubtotal: 89.29,
      );

      expect(snap.original.originalAmount, equals(189.27));
      expect(snap.original.roundOffAmount, equals(0.03));
      expect(snap.original.payableAmount, equals(189.30));

      expect(snap.newRemaining.subtotal, equals(97.27));
      expect(snap.newRemaining.discountAmount, equals(8.33));
      expect(snap.newRemaining.couponAmount, equals(13.03));
      expect(snap.newRemaining.taxableSubtotal, equals(75.91));
      expect(snap.newRemaining.taxAmount, equals(22.77));
      expect(snap.newRemaining.originalAmount, equals(98.68));
      expect(snap.newRemaining.roundOffAmount, equals(0.02));
      expect(snap.newRemaining.payableAmount, equals(98.70));
      expect(snap.newRemaining.finalTotal, equals(98.70));

      expect(snap.currentReduction.payableAmount, equals(90.60));
      expect(snap.currentReduction.roundOffAmount, equals(0.01));

      // Fallback round-off settings inference for legacy orders without round_off_enabled/type/value columns
      final legacyOrder = Map<String, dynamic>.from(order)
        ..remove('round_off_enabled')
        ..remove('round_off_type')
        ..remove('round_off_value');
      final legacySnap = RefundCalculator.computeSnapshot(
        legacyOrder,
        currentRefundSubtotal: 89.29,
        fallbackRoundOffEnabled: true,
        fallbackRoundOffType: 'Round Up',
        fallbackRoundOffValue: 0.05,
      );
      expect(legacySnap.newRemaining.originalAmount, equals(98.68));
      expect(legacySnap.newRemaining.roundOffAmount, equals(0.02));
      expect(legacySnap.newRemaining.payableAmount, equals(98.70));

      // Full remaining refund leaves 0 round-off and 0 payable
      final afterPartial = _exactPromptOrderMap(partiallyRefunded: true);
      final fullSnap = RefundCalculator.computeSnapshot(
        afterPartial,
        currentRefundSubtotal: 97.27,
        isAllRefunded: true,
      );
      expect(fullSnap.newRemaining.roundOffAmount, equals(0.0));
      expect(fullSnap.newRemaining.payableAmount, equals(0.0));
      expect(fullSnap.currentReduction.payableAmount, equals(98.70));
    });

    test('ReceiptOrder & ESC/POS receipt render recalculated Rem. Total, Rem. Round-Off (+0.02) and Rem. Payable Amount (98.70)', () async {
      final orderMap = _exactPromptOrderMap(partiallyRefunded: true);
      final receiptOrder = ReceiptOrder.fromOrderMap(orderMap);

      expect(receiptOrder.hasRoundOff, isTrue);
      expect(receiptOrder.remainingSummary, isNotNull);
      expect(receiptOrder.remainingSummary.originalAmount, equals(98.68));
      expect(receiptOrder.remainingSummary.roundOffAmount, equals(0.02));
      expect(receiptOrder.remainingSummary.payableAmount, equals(98.70));

      final buffer = await buildReceiptBuffer(
        ReceiptData(
          businessName: 'RoundOff Bistro',
          paperSize: PaperSize.mm80,
          order: receiptOrder,
          items: const [
            ReceiptItem(
              cartItemId: 801,
              name: 'Item A',
              quantity: 1,
              refundedQuantity: 1,
              lineTotal: 89.29,
            ),
            ReceiptItem(
              cartItemId: 802,
              name: 'Item B',
              quantity: 1,
              lineTotal: 97.27,
            ),
          ],
        ),
      );
      final text = utf8.decode(buffer, allowMalformed: true);
      expect(text, contains('Rem. Total'));
      expect(text, contains('Rs 98.68'));
      expect(text, contains('Rem. Round-Off'));
      expect(text, contains('+ Rs 0.02'));
      expect(text, contains('Rem. Payable Amount'));
      expect(text, contains('Rs 98.70'));
      expect(text, contains('Service Charge'));
      expect(text, contains('Indian Tax'));
      expect(text, contains('Other Tax'));
    });

    test('OrderPdfService generates valid PDF for partially refunded rounded order', () async {
      final tempDir = await Directory.systemTemp.createTemp('refund_round_pdf_');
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

      final pdfFile = await OrderPdfService.instance.generateOrderPdf(
        _exactPromptOrderMap(partiallyRefunded: true),
      );
      expect(pdfFile.existsSync(), isTrue);
      expect(await pdfFile.length(), greaterThan(100));
    });

    testWidgets('ReceiptPreviewDialog displays Rem. Total, Rem. Round-Off, and Rem. Payable Amount after refund', (tester) async {
      final receiptOrder = ReceiptOrder.fromOrderMap(
        _exactPromptOrderMap(partiallyRefunded: true),
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ReceiptPreviewDialog(
              order: receiptOrder,
              items: const [
                ReceiptItem(
                  cartItemId: 801,
                  name: 'Item A',
                  quantity: 1,
                  refundedQuantity: 1,
                  lineTotal: 89.29,
                ),
                ReceiptItem(
                  cartItemId: 802,
                  name: 'Item B',
                  quantity: 1,
                  lineTotal: 97.27,
                ),
              ],
              businessName: 'Preview Cafe',
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Rem. Total'), findsOneWidget);
      expect(find.text(formatCurrency(98.68)), findsOneWidget);
      expect(find.textContaining('Rem. Round-Off'), findsOneWidget);
      expect(find.text('+ ${formatCurrency(0.02)}'), findsOneWidget);
      expect(find.text('Rem. Payable Amount'), findsOneWidget);
      expect(find.text(formatCurrency(98.70)), findsAtLeastNWidgets(1));
    });
  });

  group("Today's Report Individual Tax Names & Post-Refund Round-Off", () {
    test('buildShiftZReportLines renders Service Charge, Indian Tax, Other Tax individually instead of common Tax', () {
      final summary = <String, dynamic>{
        'opened_at': '2026-11-27T08:00:00.000Z',
        'total_orders': 10,
        'cash_sales': 1175.10,
        'card_sales': 0.0,
        'upi_sales': 0.0,
        'other_sales': 0.0,
        'total_refunds': 362.40,
        'gross_sales': 1175.10,
        'net_sales': 812.70,
        'round_off': 0.32,
        'round_up': 0.32,
        'round_down': 0.0,
        'z_report_revenue': {
          'gross_sales': 989.14,
          'discount': 33.32,
          'coupons': 52.12,
          'gst': 271.08,
          'round_off': 0.32,
          'round_up': 0.32,
          'round_down': 0.0,
          'net_sales': 903.70,
          'total_collection': 1175.10,
          'tax_breakdown': [
            {'tax_id': 1, 'name': 'Service Charge', 'percentage': 10.0, 'tax_amount': 90.36},
            {'tax_id': 2, 'name': 'Indian Tax', 'percentage': 10.0, 'tax_amount': 90.36},
            {'tax_id': 3, 'name': 'Other Tax', 'percentage': 10.0, 'tax_amount': 90.36},
          ],
        },
      };

      final lines = buildShiftZReportLines(
        businessName: 'RoundOff Bistro',
        summary: summary,
        paperSize: PaperSize.mm80,
        includeDetailedRevenue: true,
        isTodaysReport: true,
      );
      final text = lines.map((l) => l.text).join('\n');

      expect(text, contains('Service Charge'));
      expect(text, contains('Indian Tax'));
      expect(text, contains('Other Tax'));
      expect(text, contains('Rs 90.36'));
      expect(text, contains('ROUND OFF:'));
      expect(text, contains('+Rs 0.32'));
    });

    testWidgets("ReportsScreen Today's Report shows individual tax names separately and post-refund round-off sum", (tester) async {
      await tester.binding.setSurfaceSize(const Size(1440, 1000));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final mockClient = MockClient((request) async {
        final p = request.url.path;
        if (p.endsWith('/api/reports/today')) {
          return http.Response(
            jsonEncode({
              'success': true,
              'summary': {
                'date': '2026-11-27',
                'total_orders': 10,
                'completed_orders': 10,
                'cancelled_orders': 0,
                'cash_sales': 1175.10,
                'cash_refunds': 362.40,
                'total_refunds': 362.40,
                'card_sales': 0.0,
                'upi_sales': 0.0,
                'other_sales': 0.0,
                'gross_sales': 1537.50,
                'net_sales': 1175.10,
                'round_off': 0.32,
                'round_up': 0.32,
                'round_down': 0.0,
                'total_collection': 1175.10,
                'tax_breakdown': [
                  {'tax_id': 1, 'name': 'Service Charge', 'percentage': 10.0, 'tax_amount': 90.36},
                  {'tax_id': 2, 'name': 'Indian Tax', 'percentage': 10.0, 'tax_amount': 90.36},
                  {'tax_id': 3, 'name': 'Other Tax', 'percentage': 10.0, 'tax_amount': 90.36},
                ],
                'z_report_revenue': {
                  'gross_sales': 989.14,
                  'discount': 33.32,
                  'coupons': 52.12,
                  'gst': 271.08,
                  'round_off': 0.32,
                  'round_up': 0.32,
                  'round_down': 0.0,
                  'net_sales': 903.70,
                  'total_collection': 1175.10,
                  'tax_breakdown': [
                    {'tax_id': 1, 'name': 'Service Charge', 'percentage': 10.0, 'tax_amount': 90.36},
                    {'tax_id': 2, 'name': 'Indian Tax', 'percentage': 10.0, 'tax_amount': 90.36},
                    {'tax_id': 3, 'name': 'Other Tax', 'percentage': 10.0, 'tax_amount': 90.36},
                  ],
                  'coupon_breakdown': {
                    'discount_items': [],
                    'total_coupon_discount': 52.12,
                    'promo_code_items': [],
                    'total_coupon_promo_code': 0.0,
                    'voucher_items': [],
                    'total_coupon_voucher': 0.0,
                    'total_coupons': 52.12,
                  },
                },
              },
            }),
            200,
          );
        }
        return http.Response(jsonEncode({'success': true}), 200);
      });

      await _setupState(mockClient);

      await tester.pumpWidget(
        MaterialApp(
          theme: _testTheme(),
          home: const Scaffold(body: ReportsScreen()),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('reports_view_receipt_btn')));
      await tester.pumpAndSettle();

      expect(find.textContaining('Service Charge'), findsAtLeastNWidgets(1));
      expect(find.textContaining('Indian Tax'), findsAtLeastNWidgets(1));
      expect(find.textContaining('Other Tax'), findsAtLeastNWidgets(1));
      expect(find.textContaining('ROUND OFF:'), findsOneWidget);
      expect(find.textContaining('+Rs 0.32'), findsAtLeastNWidgets(1));
      expect(find.textContaining('Rs 90.36'), findsAtLeastNWidgets(3));
    });

    testWidgets('RefundDialog displays post-refund Total, Round-Off (+0.02), and Payable Amount (98.70) in breakdown and confirm modal', (tester) async {
      await tester.binding.setSurfaceSize(const Size(1440, 1000));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final orderPayload = _exactPromptOrderMap();
      final client = MockClient((request) async {
        final p = request.url.path;
        if (p.endsWith('/api/orders/901/refundable')) {
          return http.Response(jsonEncode({'success': true, 'order': orderPayload}), 200);
        }
        if (p.endsWith('/api/payment-methods')) {
          return http.Response(
            jsonEncode({
              'success': true,
              'payment_methods': [
                {'id': 1, 'name': 'Cash', 'code': 'cash', 'is_enabled': 1, 'available_in': 'Both'},
              ],
            }),
            200,
          );
        }
        if (p.endsWith('/api/settings/round-off')) {
          return http.Response(
            jsonEncode({
              'success': true,
              'round_off_enabled': true,
              'round_off_type': 'Round Up',
              'round_off_value': 0.05,
            }),
            200,
          );
        }
        return http.Response(jsonEncode({'success': true}), 200);
      });

      await _setupState(client);

      await tester.pumpWidget(
        MaterialApp(
          theme: _testTheme(),
          home: Scaffold(
            body: Builder(
              builder: (context) => Center(
                child: ElevatedButton(
                  onPressed: () {
                    showRefundDialog(
                      context,
                      rawOrder: const {
                        'id': 901,
                        'order_number': 'ORD-901901',
                        'payment_method': 'Cash',
                      },
                    );
                  },
                  child: const Text('Open Refund'),
                ),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open Refund'));
      await tester.pumpAndSettle();

      // Increment Item A (89.29) by 1
      await tester.tap(find.byIcon(Icons.add_rounded).first);
      await tester.pumpAndSettle();

      expect(find.text('Payable Amount'), findsAtLeastNWidgets(1));
      expect(find.text(formatCurrency(98.68)), findsOneWidget);
      expect(find.text(formatCurrency(98.70)), findsAtLeastNWidgets(1));
      expect(find.text('+ ${formatCurrency(0.02)}'), findsOneWidget);

      // Open Confirm Refund modal and verify Round-Off rows
      final submitBtn = find.textContaining('Process Refund');
      await tester.ensureVisible(submitBtn.last);
      await tester.tap(submitBtn.last);
      await tester.pumpAndSettle();

      expect(find.text('Confirm Refund'), findsOneWidget);
      expect(find.text('Round-Off Adjustment'), findsOneWidget);
      expect(find.text('Remaining Round-Off'), findsOneWidget);
      expect(find.text('Remaining Payable Amount'), findsOneWidget);
    });
  });
}
