import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:flutter_frontend/constants/app_constants.dart';
import 'package:flutter_frontend/data/order_sqlite.dart';
import 'package:flutter_frontend/models/receipt_model.dart';
import 'package:flutter_frontend/models/terminal_model.dart';
import 'package:flutter_frontend/models/user_model.dart';
import 'package:flutter_frontend/printing/esc_pos.dart';
import 'package:flutter_frontend/screens/sales_history_screen.dart';
import 'package:flutter_frontend/services/cash_float_service.dart';
import 'package:flutter_frontend/services/order_pdf_service.dart';
import 'package:flutter_frontend/services/order_service.dart';
import 'package:flutter_frontend/services/printer_service.dart';
import 'package:flutter_frontend/services/settings_service.dart';
import 'package:flutter_frontend/services/terminal_service.dart';
import 'package:flutter_frontend/utils/refund_calculator.dart';
import 'package:flutter_frontend/widgets/receipt_preview_dialog.dart';
import 'package:flutter_frontend/widgets/refund_dialog.dart';

const _testUser = UserModel(
  id: 19,
  businessId: '95',
  companyName: 'Test Kitchen',
  username: 'cashier1',
  email: 'cashier@test.com',
  phone: '9999999999',
  industry: 'Restaurant',
  role: 'Admin',
);

const _testTerminal = TerminalModel(
  id: 3,
  businessId: '95',
  terminalName: 'Primary Counter',
  terminalCode: '9501',
  terminalType: 'Primary',
  status: 'Active',
  printReceipt: false,
);

ThemeData _realAppDarkTheme() {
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

void _assertNoException(WidgetTester tester, String stage) {
  final err = tester.takeException();
  if (err != null) {
    if (err is FlutterError) {
      fail(
        'Unexpected Flutter exception at [$stage]:\n'
        '${err.diagnostics.map((d) => d.toStringDeep()).join('\n')}',
      );
    }
    fail('Unexpected Flutter exception at [$stage]: $err');
  }
}

Map<String, dynamic> _order755514Base({
  double refundedSubtotal = 0.0,
  double refundedDiscount = 0.0,
  double refundedCoupon = 0.0,
  double refundedTax = 0.0,
  double totalRefunded = 0.0,
  int biriyaniRefundedQty = 0,
  String refundStatus = 'No Refund',
}) {
  return <String, dynamic>{
    'id': 4942,
    'order_number': 'ORD-755514',
    'order_type': 'QuickSale',
    'order_status': 'Completed',
    'refund_status': refundStatus,
    'payment_method': 'Cash',
    'created_at': '2026-11-12T10:15:00.000Z',
    'subtotal': 160.0,
    'discount_type': 'fixed',
    'discount_value': 130.0,
    'discount_amount': 130.0,
    'tax_percentage': 10.0,
    'tax_amount': 3.0,
    'coupon_id': 99,
    'applied_coupon_code': '123334',
    'coupon_name': 'Gift Voucher 25',
    'coupon_type': 'Voucher',
    'coupon_deduction_mode': 'after_gst',
    'coupon_discount_amount': 25.0,
    'grand_total': 8.0,
    'refunded_subtotal': refundedSubtotal,
    'refunded_discount_amount': refundedDiscount,
    'refunded_coupon_amount': refundedCoupon,
    'refunded_tax_amount': refundedTax,
    'total_refunded_amount': totalRefunded,
    'coupon_details': <String, dynamic>{
      'id': 1,
      'sale_id': 4942,
      'coupon_id': 99,
      'coupon_name': 'Gift Voucher 25',
      'coupon_code': '123334',
      'coupon_type': 'Voucher',
      'discount_type': 'fixed',
      'coupon_value': 25.0,
      'actual_discount_amount': 25.0,
      'deduction_mode': 'after_gst',
      'applied_at': '2026-11-12T10:15:02.000Z',
      'is_staged': false,
    },
    'items': <Map<String, dynamic>>[
      <String, dynamic>{
        'id': 101,
        'product_id': 1,
        'product_name': 'Chicken Biriyani',
        'quantity': 3,
        'refunded_quantity': biriyaniRefundedQty,
        'remaining_quantity': 3 - biriyaniRefundedQty,
        'price': 20.0,
        'line_total': 60.0,
      },
      <String, dynamic>{
        'id': 102,
        'product_id': 2,
        'product_name': 'Mutton Biriyani',
        'quantity': 2,
        'refunded_quantity': 0,
        'remaining_quantity': 2,
        'price': 30.0,
        'line_total': 60.0,
      },
      <String, dynamic>{
        'id': 103,
        'product_id': 3,
        'product_name': 'Parota',
        'quantity': 2,
        'refunded_quantity': 0,
        'remaining_quantity': 2,
        'price': 20.0,
        'line_total': 40.0,
      },
    ],
  };
}

MockClient _build755514MockClient({
  required Map<String, dynamic> orderMap,
  List<Map<String, dynamic>>? recordedPosts,
}) {
  return MockClient((request) async {
    final path = request.url.path;

    if (path.endsWith('/api/payment-methods')) {
      return http.Response(
        jsonEncode({
          'success': true,
          'payment_methods': [
            {
              'id': 1,
              'name': 'Cash',
              'code': 'cash',
              'is_enabled': 1,
              'available_in': 'Both',
            },
            {
              'id': 2,
              'name': 'Card',
              'code': 'card',
              'is_enabled': 1,
              'available_in': 'Both',
            },
          ],
        }),
        200,
      );
    }

    if (path.endsWith('/api/orders/stats')) {
      return http.Response(
        jsonEncode({
          'success': true,
          'stats': {'all': 1, 'completed': 1, 'pending': 0, 'cancelled': 0},
        }),
        200,
      );
    }

    if (path == '/api/orders') {
      return http.Response(
        jsonEncode({
          'success': true,
          'orders': [orderMap],
          'pagination': {'page': 1, 'totalPages': 1, 'total': 1, 'limit': 40},
        }),
        200,
      );
    }

    if (path == '/api/orders/4942') {
      return http.Response(
        jsonEncode({'success': true, 'order': orderMap}),
        200,
      );
    }

    if (path == '/api/orders/4942/refundable') {
      final snap = RefundCalculator.computeSnapshot(orderMap);
      return http.Response(
        jsonEncode({
          'success': true,
          'order': <String, dynamic>{
            ...orderMap,
            'remaining_refundable_amount': snap.previousRemaining.finalTotal,
          },
        }),
        200,
      );
    }

    if (path == '/api/orders/4942/refund' && request.method == 'POST') {
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      recordedPosts?.add(body);
      final items = (body['items'] as List<dynamic>? ?? []);
      double refSub = 0.0;
      for (final raw in items) {
        final m = raw as Map<String, dynamic>;
        final id = AppConstants.parseInt(m['order_item_id']);
        final qty = AppConstants.parseInt(m['refund_quantity']);
        final origItem = (orderMap['items'] as List<dynamic>).firstWhere(
          (e) => AppConstants.parseInt((e as Map)['id']) == id,
        ) as Map<String, dynamic>;
        refSub += qty * AppConstants.parseDouble(origItem['price']);
      }
      final snap = RefundCalculator.computeSnapshot(
        orderMap,
        currentRefundSubtotal: refSub,
        isAllRefunded: body['refund_type'] == 'Full',
      );
      return http.Response(
        jsonEncode({
          'success': true,
          'refund': {
            'id': 801,
            'refund_number': 'REF-755514-01',
            'order_id': 4942,
            'order_number': 'ORD-755514',
            'refund_type': body['refund_type'],
            'refund_subtotal': snap.currentReduction.subtotal,
            'refund_discount_amount': snap.currentReduction.discountAmount,
            'refund_coupon_amount': snap.currentReduction.couponAmount,
            'refund_taxable_subtotal': snap.currentReduction.taxableSubtotal,
            'refund_tax_amount': snap.currentReduction.taxAmount,
            'refund_total_incl_gst': snap.currentReduction.totalInclGst,
            'refund_total_amount': snap.currentReduction.finalTotal,
            'remaining_balance': snap.newRemaining.finalTotal,
          },
        }),
        201,
      );
    }

    return http.Response(jsonEncode({'success': false}), 404);
  });
}

Future<void> _setupTestState({required MockClient client}) async {
  SharedPreferences.setMockInitialValues({
    AppConstants.prefToken: 'test-jwt-token',
    AppConstants.prefUser: jsonEncode(_testUser.toJson()),
    AppConstants.prefTerminal: jsonEncode(_testTerminal.toJson()),
  });
  OrderSqlite.instance.skipDbOpenForTest = true;
  await OrderSqlite.instance.clear();
  PrinterService.instance.resetMigrationCache();
  SettingsService.setMockSqliteDb(null);
  await TerminalService.instance.loadStoredTerminal();
  CashFloatService.instance.isOpen.value = true;
  CashFloatService.instance.client = client;
  TerminalService.instance.client = client;
  OrderService.instance.client = client;
  SettingsService.instance.client = client;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('RefundCalculator Unit Tests (755514 & TC01–TC09)', () {
    test('TC01 & TC04: Exact reference order 755514 single-unit refund', () {
      final order = _order755514Base();
      final snap = RefundCalculator.computeSnapshot(
        order,
        currentRefundSubtotal: 20.0,
      );

      expect(snap.original.subtotal, 160.0);
      expect(snap.original.discountAmount, 130.0);
      expect(snap.original.taxableSubtotal, 30.0);
      expect(snap.original.taxAmount, 3.0);
      expect(snap.original.totalInclGst, 33.0);
      expect(snap.original.couponAmount, 25.0);
      expect(snap.original.finalTotal, 8.0);

      expect(snap.currentReduction.subtotal, 20.0);
      expect(snap.currentReduction.discountAmount, 16.25);
      expect(snap.currentReduction.taxableSubtotal, 3.75);
      expect(snap.currentReduction.taxAmount, 0.37);
      expect(snap.currentReduction.totalInclGst, 4.12);
      expect(snap.currentReduction.couponAmount, 3.13);
      expect(snap.currentReduction.finalTotal, 0.99);

      expect(snap.newRemaining.subtotal, 140.0);
      expect(snap.newRemaining.discountAmount, 113.75);
      expect(snap.newRemaining.taxableSubtotal, 26.25);
      expect(snap.newRemaining.taxAmount, 2.63);
      expect(snap.newRemaining.totalInclGst, 28.88);
      expect(snap.newRemaining.couponAmount, 21.87);
      expect(snap.newRemaining.finalTotal, 7.01);
    });

    test('TC02 & TC03: Multi-quantity same product & multiple products', () {
      final order = _order755514Base();

      // TC02: 2x Chicken Biriyani = 40.00
      final tc02 = RefundCalculator.computeSnapshot(
        order,
        currentRefundSubtotal: 40.0,
      );
      expect(tc02.newRemaining.subtotal, 120.0);
      expect(tc02.newRemaining.discountAmount, 97.5);
      expect(tc02.newRemaining.couponAmount, 18.75);
      expect(tc02.newRemaining.taxableSubtotal, 22.5);
      expect(tc02.newRemaining.taxAmount, 2.25);
      expect(tc02.newRemaining.totalInclGst, 24.75);
      expect(tc02.newRemaining.finalTotal, 6.0);
      expect(tc02.currentReduction.finalTotal, 2.0);

      // TC03: 1x Chicken Biriyani (20) + 1x Mutton Biriyani (30) = 50.00
      final tc03 = RefundCalculator.computeSnapshot(
        order,
        currentRefundSubtotal: 50.0,
      );
      expect(tc03.currentReduction.discountAmount, 40.63);
      expect(tc03.newRemaining.discountAmount, 89.37);
      expect(tc03.currentReduction.couponAmount, 7.81);
      expect(tc03.newRemaining.couponAmount, 17.19);
      expect(tc03.newRemaining.taxableSubtotal, 20.63);
      expect(tc03.newRemaining.taxAmount, 2.06);
      expect(tc03.newRemaining.totalInclGst, 22.69);
      expect(tc03.newRemaining.finalTotal, 5.5);
      expect(tc03.currentReduction.finalTotal, 2.5);
    });

    test('TC05, TC06 & TC07: Sequential refunds, reopen retention, full zeroing', () {
      // TC07: Reopened after 1 Chicken Biriyani refunded
      final reopened = _order755514Base(
        refundedSubtotal: 20.0,
        refundedDiscount: 16.25,
        refundedCoupon: 3.13,
        refundedTax: 0.37,
        totalRefunded: 0.99,
        biriyaniRefundedQty: 1,
        refundStatus: 'Partially Refunded',
      );

      final reopenSnap = RefundCalculator.computeSnapshot(reopened);
      expect(reopenSnap.previousRemaining.subtotal, 140.0);
      expect(reopenSnap.previousRemaining.discountAmount, 113.75);
      expect(reopenSnap.previousRemaining.couponAmount, 21.87);
      expect(reopenSnap.previousRemaining.taxAmount, 2.63);
      expect(reopenSnap.previousRemaining.finalTotal, 7.01);

      // TC06: Second separate refund of 1 more Chicken Biriyani (cum 40.00)
      final secondSnap = RefundCalculator.computeSnapshot(
        reopened,
        currentRefundSubtotal: 20.0,
      );
      expect(secondSnap.cumulativeRefunded.subtotal, 40.0);
      expect(secondSnap.cumulativeRefunded.discountAmount, 32.5);
      expect(secondSnap.cumulativeRefunded.couponAmount, 6.25);
      expect(secondSnap.newRemaining.discountAmount, 97.5);
      expect(secondSnap.newRemaining.couponAmount, 18.75);
      expect(secondSnap.newRemaining.finalTotal, 6.0);
      expect(secondSnap.currentReduction.finalTotal, 1.01); // 7.01 - 6.00 = 1.01 (0.99 + 1.01 = 2.00)

      // TC05: Full refund of remaining items -> everything zeroes cleanly
      final fullSnap = RefundCalculator.computeSnapshot(
        reopened,
        currentRefundSubtotal: 140.0,
        isAllRefunded: true,
      );
      expect(fullSnap.newRemaining.subtotal, 0.0);
      expect(fullSnap.newRemaining.discountAmount, 0.0);
      expect(fullSnap.newRemaining.couponAmount, 0.0);
      expect(fullSnap.newRemaining.taxableSubtotal, 0.0);
      expect(fullSnap.newRemaining.taxAmount, 0.0);
      expect(fullSnap.newRemaining.totalInclGst, 0.0);
      expect(fullSnap.newRemaining.finalTotal, 0.0);
      expect(fullSnap.currentReduction.finalTotal, 7.01);
    });

    test('TC08 & TC09 & Before-GST coupon: Discount-only, Coupon-only, and before_gst', () {
      // TC08: Discount only, no coupon
      final noCoupon = <String, dynamic>{
        'subtotal': 160.0,
        'discount_amount': 130.0,
        'coupon_discount_amount': 0.0,
        'tax_percentage': 10.0,
        'tax_amount': 3.0,
        'grand_total': 33.0,
      };
      final tc08 = RefundCalculator.computeSnapshot(
        noCoupon,
        currentRefundSubtotal: 20.0,
      );
      expect(tc08.currentReduction.couponAmount, 0.0);
      expect(tc08.currentReduction.discountAmount, 16.25);
      expect(tc08.newRemaining.taxableSubtotal, 26.25);
      expect(tc08.newRemaining.taxAmount, 2.63);
      expect(tc08.newRemaining.finalTotal, 28.88);
      expect(tc08.currentReduction.finalTotal, 4.12);

      // TC09: Coupon only (after_gst), no normal discount
      final noDiscount = <String, dynamic>{
        'subtotal': 160.0,
        'discount_amount': 0.0,
        'coupon_discount_amount': 25.0,
        'coupon_deduction_mode': 'after_gst',
        'tax_percentage': 10.0,
        'tax_amount': 16.0,
        'grand_total': 151.0,
      };
      final tc09 = RefundCalculator.computeSnapshot(
        noDiscount,
        currentRefundSubtotal: 20.0,
      );
      expect(tc09.currentReduction.discountAmount, 0.0);
      expect(tc09.currentReduction.couponAmount, 3.13);
      expect(tc09.newRemaining.taxableSubtotal, 140.0);
      expect(tc09.newRemaining.taxAmount, 14.0);
      expect(tc09.newRemaining.couponAmount, 21.87);
      expect(tc09.newRemaining.finalTotal, 132.13);
      expect(tc09.currentReduction.finalTotal, 18.87);

      // Before-GST coupon + Normal Discount
      final beforeGst = <String, dynamic>{
        'subtotal': 160.0,
        'discount_amount': 80.0,
        'coupon_discount_amount': 20.0,
        'coupon_deduction_mode': 'before_gst',
        'coupon_type': 'Discount',
        'tax_percentage': 10.0,
        'tax_amount': 6.0,
        'grand_total': 66.0,
      };
      final bg = RefundCalculator.computeSnapshot(
        beforeGst,
        currentRefundSubtotal: 20.0,
      );
      expect(bg.newRemaining.discountAmount, 70.0);
      expect(bg.newRemaining.couponAmount, 17.5);
      expect(bg.newRemaining.taxableSubtotal, 52.5);
      expect(bg.newRemaining.taxAmount, 5.25);
      expect(bg.newRemaining.finalTotal, 57.75);
      expect(bg.currentReduction.finalTotal, 8.25);
    });
  });

  group('RefundDialog 755514 Widget Tests', () {
    for (final size in const [Size(1024, 768), Size(1280, 800)]) {
      testWidgets(
        'RefundDialog live 4-column table & submission match exact 755514 numbers at ${size.width.toInt()}x${size.height.toInt()}',
        (tester) async {
          tester.view.physicalSize = size;
          tester.view.devicePixelRatio = 1.0;
          addTearDown(() {
            tester.view.resetPhysicalSize();
            tester.view.resetDevicePixelRatio();
          });

          final posts = <Map<String, dynamic>>[];
          final orderMap = _order755514Base();
          final client = _build755514MockClient(
            orderMap: orderMap,
            recordedPosts: posts,
          );
          await _setupTestState(client: client);

          await tester.pumpWidget(
            MaterialApp(
              theme: _realAppDarkTheme(),
              home: Scaffold(
                body: Builder(
                  builder: (ctx) => Center(
                    child: ElevatedButton(
                      onPressed: () => showRefundDialog(ctx, rawOrder: orderMap),
                      child: const Text('Open'),
                    ),
                  ),
                ),
              ),
            ),
          );
          await tester.tap(find.text('Open'));
          await tester.pumpAndSettle();
          _assertNoException(tester, 'open RefundDialog 755514');

          // Increment Chicken Biriyani (first '+' icon in items table)
          await tester.tap(find.byIcon(Icons.add_rounded).first);
          await tester.pumpAndSettle();
          _assertNoException(tester, 'increment Chicken Biriyani to 1');

          // Verify exact 4-column values for 1 Chicken Biriyani refund
          expect(find.text('ORIGINAL'), findsOneWidget);
          expect(find.text('REDUCTION'), findsOneWidget);
          expect(find.text('REMAINING'), findsOneWidget);
          expect(find.text('₹160.00'), findsOneWidget);
          expect(find.text('₹20.00'), findsAtLeastNWidgets(1));
          expect(find.text('₹140.00'), findsOneWidget);
          expect(find.text('₹130.00'), findsOneWidget);
          expect(find.text('₹16.25'), findsOneWidget);
          expect(find.text('₹113.75'), findsOneWidget);
          expect(find.text('₹30.00'), findsAtLeastNWidgets(1));
          expect(find.text('₹3.75'), findsOneWidget);
          expect(find.text('₹26.25'), findsOneWidget);
          expect(find.text('₹3.00'), findsOneWidget);
          expect(find.text('₹0.37'), findsOneWidget);
          expect(find.text('₹2.63'), findsOneWidget);
          expect(find.text('₹33.00'), findsOneWidget);
          expect(find.text('₹4.12'), findsOneWidget);
          expect(find.text('₹28.88'), findsOneWidget);
          expect(find.text('₹25.00'), findsOneWidget);
          expect(find.text('₹3.13'), findsOneWidget);
          expect(find.text('₹21.87'), findsOneWidget);
          expect(find.text('₹8.00'), findsOneWidget);
          expect(find.text('₹0.99'), findsAtLeastNWidgets(1));
          expect(find.text('₹7.01'), findsOneWidget);
          expect(find.text('Process Refund (₹0.99)'), findsOneWidget);

          // Submit & confirm
          await tester.tap(find.text('Process Refund (₹0.99)'));
          await tester.pumpAndSettle();
          _assertNoException(tester, 'open confirm dialog');

          expect(find.text('PROPORTIONAL BREAKDOWN'), findsOneWidget);
          expect(find.text('Refund Subtotal'), findsOneWidget);
          expect(find.text('Discount Reduction'), findsOneWidget);
          expect(find.text('Coupon Reduction'), findsOneWidget);
          expect(find.text('Tax Reduction (10%)'), findsOneWidget);
          expect(find.text('Remaining Order Total'), findsOneWidget);

          await tester.tap(find.text('Yes, Process Refund'));
          await tester.pumpAndSettle();
          _assertNoException(tester, 'submit confirmed refund');

          expect(posts.length, 1);
          expect(posts.first['refund_type'], 'Partial');
          expect(posts.first['items'], [
            {'order_item_id': 101, 'refund_quantity': 1},
          ]);
        },
      );
    }

    testWidgets(
      'RefundDialog TC07 & TC06 & TC05: Reopened order preserves prior refund and second/full refunds calculate without duplication',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final reopenedOrder = _order755514Base(
          refundedSubtotal: 20.0,
          refundedDiscount: 16.25,
          refundedCoupon: 3.13,
          refundedTax: 0.37,
          totalRefunded: 0.99,
          biriyaniRefundedQty: 1,
          refundStatus: 'Partially Refunded',
        );
        final client = _build755514MockClient(orderMap: reopenedOrder);
        await _setupTestState(client: client);

        await tester.pumpWidget(
          MaterialApp(
            theme: _realAppDarkTheme(),
            home: Scaffold(
              body: RefundDialog(rawOrder: reopenedOrder),
            ),
          ),
        );
        await tester.pumpAndSettle();
        _assertNoException(tester, 'open reopened RefundDialog');

        // Prior refund banner visible with retained remaining
        expect(find.textContaining('Prior Refunds Applied: ₹20.00 subtotal'), findsOneWidget);
        expect(find.textContaining('Remaining before selection: ₹7.01'), findsOneWidget);

        // Select 1 more Chicken Biriyani -> cumulative 40.00 -> refund reduction = 1.01, new remaining = 6.00
        await tester.tap(find.byIcon(Icons.add_rounded).first);
        await tester.pumpAndSettle();

        expect(find.text('₹1.01'), findsAtLeastNWidgets(1));
        expect(find.text('₹6.00'), findsOneWidget);
        expect(find.text('Process Refund (₹1.01)'), findsOneWidget);

        // Switch to Full Refund (TC05) -> all Remaining become 0.00, refund = 7.01
        await tester.tap(find.text('Full Refund'));
        await tester.pumpAndSettle();
        expect(find.text('Process Refund (₹7.01)'), findsOneWidget);
        expect(find.text('₹0.00'), findsAtLeastNWidgets(5));
      },
    );
  });

  group('Receipt, Thermal Buffer, Sales History & PDF Consistency Tests', () {
    test('ReceiptOrder & ESC/POS buffer display Remaining After Refund breakdown for 755514', () async {
      final orderMap = _order755514Base(
        refundedSubtotal: 20.0,
        refundedDiscount: 16.25,
        refundedCoupon: 3.13,
        refundedTax: 0.37,
        totalRefunded: 0.99,
        biriyaniRefundedQty: 1,
        refundStatus: 'Partially Refunded',
      );
      final order = ReceiptOrder.fromOrderMap(orderMap);
      final items = ReceiptData.itemsFromOrderMap(orderMap);

      expect(order.hasProportionalRefundDetails, isTrue);
      expect(order.remainingSummary.subtotal, 140.0);
      expect(order.remainingSummary.discountAmount, 113.75);
      expect(order.remainingSummary.couponAmount, 21.87);
      expect(order.remainingSummary.taxAmount, 2.63);
      expect(order.remainingSummary.finalTotal, 7.01);

      final Uint8List escBytes = await buildReceiptBuffer(ReceiptData(
        businessName: 'Test Kitchen',
        paperSize: PaperSize.mm80,
        order: order,
        items: items,
      ));
      final escText = utf8.decode(escBytes, allowMalformed: true);
      expect(escText, contains('Remaining After Refund:'));
      expect(escText, contains('Rem. Subtotal'));
      expect(escText, contains('Rs 140.00'));
      expect(escText, contains('Rem. Discount'));
      expect(escText, contains('Rs 113.75'));
      expect(escText, contains('Rem. Coupon'));
      expect(escText, contains('Rs 21.87'));
      expect(escText, contains('Rem. Tax'));
      expect(escText, contains('Rs 2.63'));
      expect(escText, contains('Rem. Final Total'));
      expect(escText, contains('Rs 7.01'));
    });

    testWidgets('ReceiptPreviewDialog & SalesHistoryScreen Order Details render proportional remaining summary', (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final orderMap = _order755514Base(
        refundedSubtotal: 20.0,
        refundedDiscount: 16.25,
        refundedCoupon: 3.13,
        refundedTax: 0.37,
        totalRefunded: 0.99,
        biriyaniRefundedQty: 1,
        refundStatus: 'Partially Refunded',
      );
      final client = _build755514MockClient(orderMap: orderMap);
      await _setupTestState(client: client);

      // 1. ReceiptPreviewDialog
      await tester.pumpWidget(
        MaterialApp(
          theme: _realAppDarkTheme(),
          home: Scaffold(
            body: Center(
              child: ReceiptPreviewDialog(
                businessName: 'Test Kitchen',
                order: ReceiptOrder.fromOrderMap(orderMap),
                items: ReceiptData.itemsFromOrderMap(orderMap),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      _assertNoException(tester, 'render ReceiptPreviewDialog 755514');

      expect(find.text('Remaining After Refund'), findsOneWidget);
      expect(find.text('Rem. Subtotal'), findsOneWidget);
      expect(find.text('₹140.00'), findsOneWidget);
      expect(find.text('Rem. Discount'), findsOneWidget);
      expect(find.text('− ₹113.75'), findsOneWidget);
      expect(find.text('Rem. Final Total'), findsOneWidget);
      expect(find.text('₹7.01'), findsAtLeastNWidgets(1));

      // 2. SalesHistoryScreen Order Details modal
      await tester.pumpWidget(
        MaterialApp(
          theme: _realAppDarkTheme(),
          home: const Scaffold(body: SalesHistoryScreen()),
        ),
      );
      await tester.pumpAndSettle();
      _assertNoException(tester, 'render SalesHistoryScreen 755514');

      await tester.tap(find.text('#ORD-755514'));
      await tester.pumpAndSettle();
      _assertNoException(tester, 'open Order Details 755514');

      expect(find.text('REMAINING ORDER SUMMARY AFTER REFUND'), findsOneWidget);
      expect(find.text('Rem. Subtotal'), findsOneWidget);
      expect(find.text('₹140.00'), findsOneWidget);
      expect(find.text('Rem. Discount'), findsOneWidget);
      expect(find.text('- ₹113.75'), findsOneWidget);
      expect(find.text('Rem. Coupon'), findsOneWidget);
      expect(find.text('- ₹21.87'), findsOneWidget);
      expect(find.text('Rem. Final Total'), findsOneWidget);
      expect(find.text('₹7.01'), findsAtLeastNWidgets(1));
    });

    test('OrderPdfService generates valid PDF for partially refunded 755514 order', () async {
      final tempDir = await Directory.systemTemp.createTemp('prop_refund_pdf_');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
        const MethodChannel('plugins.flutter.io/path_provider'),
        (call) async => tempDir.path,
      );
      try {
        final orderMap = _order755514Base(
          refundedSubtotal: 20.0,
          refundedDiscount: 16.25,
          refundedCoupon: 3.13,
          refundedTax: 0.37,
          totalRefunded: 0.99,
          biriyaniRefundedQty: 1,
          refundStatus: 'Partially Refunded',
        );
        final pdfFile = await OrderPdfService.instance.generateOrderPdf(orderMap);
        expect(pdfFile.existsSync(), isTrue);
        final bytes = await pdfFile.readAsBytes();
        expect(bytes.length, greaterThan(1000));
        expect(utf8.decode(bytes.sublist(0, 5), allowMalformed: true), '%PDF-');
      } finally {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          null,
        );
        if (await tempDir.exists()) {
          await tempDir.delete(recursive: true);
        }
      }
    });
  });

  group('Multi-Coupon Mixed Proportional Refund Tests', () {
    test('splits mixed before_gst (qty=2) + after_gst coupon proportionally on partial refund', () async {
      // Subtotal ₹1,000 (2 x ₹500):
      // - Normal discount: 0
      // - Before-GST coupon (STACK50, ₹50 x qty 2 = ₹100)
      // - Taxable = ₹900, 5% GST = ₹45, TotalInclGST = ₹945
      // - After-GST coupon (VOUCH40, ₹40)
      // - Grand Total = ₹905.00
      // Refund 1 item (₹500, exact 50% ratio):
      // - Rem. Subtotal = ₹500, Rem. Before-GST Coupon = ₹50
      // - Rem. Taxable = ₹450, Rem. Tax = ₹22.50, Rem. TotalInclGST = ₹472.50
      // - Rem. After-GST Coupon = ₹20, Rem. Final Total = ₹452.50
      final orderMap = <String, dynamic>{
        'id': 8801,
        'order_number': 'ORD-8801',
        'order_type': 'QuickSale',
        'order_status': 'Completed',
        'refund_status': 'No Refund',
        'payment_method': 'Card',
        'created_at': '2026-11-15T12:00:00.000Z',
        'subtotal': 1000.0,
        'discount_type': 'none',
        'discount_amount': 0.0,
        'coupon_discount_amount': 140.0,
        'coupon_before_gst_amount': 100.0,
        'coupon_after_gst_amount': 40.0,
        'coupon_deduction_mode': 'mixed',
        'tax_percentage': 5.0,
        'tax_amount': 45.0,
        'grand_total': 905.0,
        'applied_coupons': [
          {
            'coupon_id': 1,
            'coupon_name': 'Stack Deal',
            'coupon_code': 'STACK50',
            'coupon_type': 'Discount',
            'discount_type': 'fixed',
            'coupon_value': 50.0,
            'unit_discount_amount': 50.0,
            'actual_discount_amount': 100.0,
            'quantity': 2,
            'deduction_mode': 'before_gst',
          },
          {
            'coupon_id': 2,
            'coupon_name': 'Gift Card',
            'coupon_code': 'VOUCH40',
            'coupon_type': 'Voucher',
            'discount_type': 'fixed',
            'coupon_value': 40.0,
            'unit_discount_amount': 40.0,
            'actual_discount_amount': 40.0,
            'quantity': 1,
            'deduction_mode': 'after_gst',
          },
        ],
        'items': [
          {
            'id': 901,
            'product_id': 1,
            'product_name': 'Platter',
            'quantity': 2,
            'price': 500.0,
            'line_total': 1000.0,
          },
        ],
      };

      final snap = RefundCalculator.computeSnapshot(
        orderMap,
        currentRefundSubtotal: 500.0,
      );

      final origSplit = RefundCalculator.extractCouponSplitAmounts(
        orderMap,
        snap.original.couponAmount,
        'mixed',
      );
      expect(origSplit.beforeGst, 100.0);
      expect(origSplit.afterGst, 40.0);
      expect(snap.original.couponAmount, 140.0);
      expect(snap.original.taxableSubtotal, 900.0);
      expect(snap.original.taxAmount, 45.0);
      expect(snap.original.finalTotal, 905.0);

      final remSplit = RefundCalculator.splitCouponAmountProportional(
        snap.newRemaining.couponAmount,
        origSplit.beforeGst,
        origSplit.afterGst,
        'mixed',
      );
      expect(snap.newRemaining.subtotal, 500.0);
      expect(remSplit.beforeGst, 50.0);
      expect(remSplit.afterGst, 20.0);
      expect(snap.newRemaining.couponAmount, 70.0);
      expect(snap.newRemaining.taxableSubtotal, 450.0);
      expect(snap.newRemaining.taxAmount, 22.5);
      expect(snap.newRemaining.totalInclGst, 472.5);
      expect(snap.newRemaining.finalTotal, 452.5);
      expect(snap.currentReduction.finalTotal, 452.5);

      // ReceiptOrder + ESC/POS verification after 50% partial refund:
      // 3 expanded coupon lines (2x Stack Deal + 1x Gift Card) with Coupon Name only (no codes)
      final refundedOrderMap = <String, dynamic>{
        ...orderMap,
        'refund_status': 'Partially Refunded',
        'refunded_subtotal': 500.0,
        'refunded_discount_amount': 0.0,
        'refunded_coupon_amount': 70.0,
        'refunded_tax_amount': 22.5,
        'total_refunded_amount': 452.5,
      };
      final ro = ReceiptOrder.fromOrderMap(refundedOrderMap);
      expect(ro.expandedCoupons.length, 3);
      expect(ro.remainingSummary.finalTotal, 452.5);

      final bytes = await buildReceiptBuffer(ReceiptData(
        businessName: 'Test Kitchen',
        paperSize: PaperSize.mm80,
        order: ro,
        items: ReceiptData.itemsFromOrderMap(refundedOrderMap),
      ));
      final text = latin1.decode(bytes);
      expect(RegExp('Stack Deal').allMatches(text).length, 2);
      expect(text, contains('Gift Card'));
      expect(text, contains('Rem. Coupon'));
      expect(text.contains('STACK50'), isFalse);
      expect(text.contains('VOUCH40'), isFalse);
    });
  });
}
