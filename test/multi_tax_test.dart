import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart' as ffi;

import 'package:flutter_frontend/models/coupon_model.dart';
import 'package:flutter_frontend/models/receipt_model.dart';
import 'package:flutter_frontend/models/tax_model.dart';
import 'package:flutter_frontend/printing/esc_pos.dart';
import 'package:flutter_frontend/services/order_pdf_service.dart';
import 'package:flutter_frontend/services/settings_service.dart';
import 'package:flutter_frontend/utils/order_pricing.dart';
import 'package:flutter_frontend/utils/refund_calculator.dart';
import 'package:flutter_frontend/widgets/tax_breakdown_dialog.dart';

CouponModel _coupon({
  required String type,
  String discountType = 'fixed',
  required double value,
}) {
  return CouponModel(
    id: 10,
    couponName: 'Promo $type',
    couponCode: 'MT10',
    couponType: type,
    discountType: discountType,
    discountValue: value,
    minPurchaseAmount: 0,
    minQuantity: 1,
    totalQuantity: 100,
    startDate: '2025-01-01',
    endDate: '2029-12-31',
    startTime: '00:00:00',
    endTime: '23:59:59',
    status: 'Active',
  );
}

void main() {
  late ffi.Database db;

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    ffi.sqfliteFfiInit();
    db = await ffi.databaseFactoryFfi.openDatabase(ffi.inMemoryDatabasePath);
    await db.execute('''
      CREATE TABLE IF NOT EXISTS app_settings (
        key TEXT PRIMARY KEY,
        value TEXT NOT NULL
      )
    ''');
    await db.execute('''
      CREATE TABLE IF NOT EXISTS floors (
        id INTEGER PRIMARY KEY,
        name TEXT NOT NULL,
        table_count INTEGER DEFAULT 0
      )
    ''');
    SettingsService.setMockSqliteDb(db);
  });

  tearDownAll(() async {
    SettingsService.setMockSqliteDb(null);
    await db.close();
  });

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    SettingsService.instance.client = http.Client();
  });

  group('SettingsService Multi-Tax Sync & Business Active Tax Group Persistence', () {
    test('syncSettings stores taxes, tax_groups, and active_tax_group across updates/clearances', () async {
      var syncStep = 1;
      SettingsService.instance.client = MockClient((req) async {
        if (req.url.path == '/api/settings/sync') {
          if (syncStep == 1) {
            return http.Response(
              jsonEncode({
                'success': true,
                'synced_at': '2026-11-26T10:00:00Z',
                'tax_percentage': 6.0,
                'active_tax_group_id': 11,
                'active_tax_group': {
                  'id': 11,
                  'name': 'Special 3-Tax GST',
                  'status': 'Active',
                  'total_percentage': 10.0,
                  'taxes': [
                    {'id': 1, 'name': 'CGST', 'percentage': 2.5, 'status': 'Active'},
                    {'id': 2, 'name': 'SGST', 'percentage': 2.5, 'status': 'Active'},
                    {'id': 3, 'name': 'Service Tax', 'percentage': 5.0, 'status': 'Active'},
                  ],
                },
                'floors': const [],
                'tables': const [],
                'payment_methods': const [],
                'taxes': [
                  {'id': 1, 'name': 'CGST', 'percentage': 2.5, 'status': 'Active'},
                  {'id': 2, 'name': 'SGST', 'percentage': 2.5, 'status': 'Active'},
                  {'id': 3, 'name': 'Service Tax', 'percentage': 5.0, 'status': 'Active'},
                ],
                'tax_groups': [
                  {
                    'id': 11,
                    'name': 'Special 3-Tax GST',
                    'status': 'Active',
                    'total_percentage': 10.0,
                    'taxes': [
                      {'id': 1, 'name': 'CGST', 'percentage': 2.5, 'status': 'Active'},
                      {'id': 2, 'name': 'SGST', 'percentage': 2.5, 'status': 'Active'},
                      {'id': 3, 'name': 'Service Tax', 'percentage': 5.0, 'status': 'Active'},
                    ],
                  },
                ],
              }),
              200,
            );
          }
          if (syncStep == 2) {
            // Step 2: CGST updated to 4%, Service Tax removed, active group updated to 6.5%
            return http.Response(
              jsonEncode({
                'success': true,
                'synced_at': '2026-11-26T11:00:00Z',
                'tax_percentage': 6.0,
                'active_tax_group_id': 11,
                'floors': const [],
                'tables': const [],
                'payment_methods': const [],
                'taxes': [
                  {'id': 1, 'name': 'CGST', 'percentage': 4.0, 'status': 'Active'},
                  {'id': 2, 'name': 'SGST', 'percentage': 2.5, 'status': 'Active'},
                ],
                'tax_groups': [
                  {
                    'id': 11,
                    'name': 'Updated GST',
                    'status': 'Active',
                    'total_percentage': 6.5,
                    'taxes': [
                      {'id': 1, 'name': 'CGST', 'percentage': 4.0, 'status': 'Active'},
                      {'id': 2, 'name': 'SGST', 'percentage': 2.5, 'status': 'Active'},
                    ],
                  },
                ],
              }),
              200,
            );
          }
          // Step 3: active_tax_group_id cleared on backend
          return http.Response(
            jsonEncode({
              'success': true,
              'synced_at': '2026-11-26T12:00:00Z',
              'tax_percentage': 6.0,
              'active_tax_group_id': null,
              'active_tax_group': null,
              'floors': const [],
              'tables': const [],
              'payment_methods': const [],
              'taxes': [
                {'id': 1, 'name': 'CGST', 'percentage': 4.0, 'status': 'Active'},
              ],
              'tax_groups': const [],
            }),
            200,
          );
        }
        return http.Response('{"success":false}', 404);
      });

      final res1 = await SettingsService.instance.syncSettings();
      expect(res1['success'], isTrue);
      var localTaxes = await SettingsService.instance.getLocalTaxes(forceReload: true);
      var localGroups = await SettingsService.instance.getLocalTaxGroups(forceReload: true);
      var activeGroup = await SettingsService.instance.getLocalActiveTaxGroup(forceReload: true);
      expect(localTaxes.length, 3);
      expect(localGroups.length, 1);
      expect(activeGroup, isNotNull);
      expect(activeGroup!.name, 'Special 3-Tax GST');
      expect(activeGroup.taxes.length, 3);

      // Sync step 2 -> updates resolve via synced tax_groups when only active_tax_group_id is sent
      syncStep = 2;
      final res2 = await SettingsService.instance.syncSettings();
      expect(res2['success'], isTrue);
      localTaxes = await SettingsService.instance.getLocalTaxes(forceReload: true);
      activeGroup = await SettingsService.instance.getLocalActiveTaxGroup(forceReload: true);
      expect(localTaxes.length, 2);
      expect(activeGroup, isNotNull);
      expect(activeGroup!.name, 'Updated GST');
      expect(activeGroup.taxes.firstWhere((t) => t.id == 1).percentage, 4.0);

      // Sync step 3 -> clearing active_tax_group_id clears local active group cleanly
      syncStep = 3;
      final res3 = await SettingsService.instance.syncSettings();
      expect(res3['success'], isTrue);
      activeGroup = await SettingsService.instance.getLocalActiveTaxGroup(forceReload: true);
      expect(activeGroup, isNull);
    });
  });

  group('OrderPricing Business/Cart-Level Multi-Tax Calculation & Coupons', () {
    const cartTaxGroup = TaxGroupModel(
      id: 10,
      name: 'Special 3-Tax GST',
      totalPercentage: 10.0,
      taxes: [
        TaxItemModel(id: 1, name: 'CGST', percentage: 2.5),
        TaxItemModel(id: 2, name: 'SGST', percentage: 2.5),
        TaxItemModel(id: 3, name: 'Service Tax', percentage: 5.0),
      ],
    );

    const items = [
      OrderPricingItem(productId: 1, lineSubtotal: 200.0),
      OrderPricingItem(productId: 2, lineSubtotal: 100.0),
    ];

    test('Normal discount + before_gst Discount coupon reduce taxable amounts across all group taxes', () {
      final p = OrderPricing.computeTotals(
        subtotal: 300.0,
        normalDiscountType: 'fixed',
        normalDiscountValue: 30.0,
        taxPercentage: 5.0,
        taxGroup: cartTaxGroup,
        coupon: _coupon(type: 'Discount', value: 30.0),
        items: items,
      );

      expect(p.hasTaxGroup, isTrue);
      expect(p.taxGroupId, 10);
      expect(p.taxGroupName, 'Special 3-Tax GST');
      expect(p.deductionMode, 'before_gst');
      expect(p.taxableSubtotal, 240.0);
      expect(p.taxPercentage, 10.0);
      expect(p.taxAmount, 24.00);
      expect(p.grandTotal, 264.00);
      expect(p.hasDetailedTaxes, isTrue);
      expect(p.taxBreakdown.length, 3);

      final byName = {for (final t in p.taxBreakdown) t.name: t.taxAmount};
      expect(byName['CGST'], 6.00);
      expect(byName['SGST'], 6.00);
      expect(byName['Service Tax'], 12.00);

      // Item proportional allocations sum to exact total
      expect(p.itemTaxBreakdowns.length, 2);
      expect(p.itemTaxBreakdowns[0].totalTaxAmount, 16.0);
      expect(p.itemTaxBreakdowns[1].totalTaxAmount, 8.0);
    });

    test('After-GST Voucher coupon preserves multi-tax calculation on normal-discounted amount', () {
      final p = OrderPricing.computeTotals(
        subtotal: 300.0,
        normalDiscountType: 'fixed',
        normalDiscountValue: 30.0,
        taxPercentage: 5.0,
        taxGroup: cartTaxGroup,
        coupon: _coupon(type: 'Voucher', value: 30.0),
        items: items,
      );

      expect(p.deductionMode, 'after_gst');
      expect(p.taxableSubtotal, 270.0);
      expect(p.taxAmount, 27.00); // 10% of 270
      expect(p.grandTotal, 267.00); // 297 - 30 voucher
    });

    test('Cart without active Tax Group falls back to single default tax percentage', () {
      final p = OrderPricing.computeTotals(
        subtotal: 300.0,
        taxPercentage: 6.0,
        taxGroup: null,
        items: items,
      );
      expect(p.hasTaxGroup, isFalse);
      expect(p.taxGroupName, isNull);
      expect(p.taxPercentage, 6.0);
      expect(p.taxAmount, 18.0);
      expect(p.grandTotal, 318.0);
      expect(p.taxBreakdown.length, 1);
    });

    testWidgets('CartTaxSummaryRow shows only Tax Group Name and opens 3-tax popup on tap', (tester) async {
      final p = OrderPricing.computeTotals(
        subtotal: 200.0,
        taxPercentage: 5.0,
        taxGroup: cartTaxGroup,
        items: const [OrderPricingItem(productId: 1, lineSubtotal: 200.0)],
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: CartTaxSummaryRow(pricing: p),
          ),
        ),
      );

      // Cart shows Tax Group name only — individual tax names are NOT shown inline
      expect(find.textContaining('Special 3-Tax GST (10%)'), findsOneWidget);
      expect(find.textContaining('CGST'), findsNothing);
      expect(find.textContaining('SGST'), findsNothing);
      expect(find.textContaining('Service Tax'), findsNothing);

      // Tapping Tax Group row opens popup showing all 3 taxes & calculated amounts
      await tester.tap(find.byType(CartTaxSummaryRow));
      await tester.pumpAndSettle();

      expect(find.text('Special 3-Tax GST'), findsWidgets);
      expect(find.text('CGST (2.5%)'), findsOneWidget);
      expect(find.text('SGST (2.5%)'), findsOneWidget);
      expect(find.text('Service Tax (5%)'), findsOneWidget);
      expect(find.text('+ ₹5.00'), findsNWidgets(2));
      expect(find.text('+ ₹10.00'), findsOneWidget);
      expect(find.text('Total Tax (10%)'), findsOneWidget);
    });
  });

  group('RefundCalculator Multi-Tax Snapshot Isolation', () {
    test('Partial & sequential refunds use stored order & item tax snapshots regardless of live settings', () {
      final orderMap = {
        'id': 501,
        'order_number': 'ORD-MT-501',
        'subtotal': 600.0,
        'discount_amount': 30.0,
        'coupon_discount_amount': 30.0,
        'coupon_type': 'Discount',
        'coupon_deduction_mode': 'before_gst',
        'tax_percentage': 6.6,
        'tax_amount': 39.6,
        'grand_total': 579.6,
        'refunded_subtotal': 0.0,
        'refunded_discount_amount': 0.0,
        'refunded_coupon_amount': 0.0,
        'refunded_tax_amount': 0.0,
        'total_refunded_amount': 0.0,
        'tax_breakdown': [
          {'tax_id': 1, 'name': 'CGST', 'percentage': 2.5, 'tax_amount': 9.0},
          {'tax_id': 2, 'name': 'SGST', 'percentage': 2.5, 'tax_amount': 9.0},
          {'tax_id': 3, 'name': 'Service Tax', 'percentage': 10.0, 'tax_amount': 9.0},
          {'tax_id': 4, 'name': 'Luxury Tax', 'percentage': 8.0, 'tax_amount': 7.2},
          {'tax_id': null, 'name': 'Tax', 'percentage': 6.0, 'tax_amount': 5.4, 'is_default': true},
        ],
        'items': [
          {
            'id': 1,
            'product_id': 101,
            'product_name': 'Pizza',
            'quantity': 2,
            'refunded_quantity': 0,
            'price': 200.0,
            'total': 400.0,
            'tax_breakdown': {
              'tax_group_id': 10,
              'tax_group_name': 'Standard GST',
              'taxable_amount': 360.0,
              'total_tax_amount': 18.0,
              'taxes': [
                {'tax_id': 1, 'name': 'CGST', 'percentage': 2.5, 'tax_amount': 9.0},
                {'tax_id': 2, 'name': 'SGST', 'percentage': 2.5, 'tax_amount': 9.0},
              ],
            },
          },
          {
            'id': 2,
            'product_id': 102,
            'product_name': 'Steak',
            'quantity': 1,
            'refunded_quantity': 0,
            'price': 100.0,
            'total': 100.0,
            'tax_breakdown': {
              'tax_group_id': 20,
              'tax_group_name': 'Luxury Dining',
              'taxable_amount': 90.0,
              'total_tax_amount': 16.2,
              'taxes': [
                {'tax_id': 3, 'name': 'Service Tax', 'percentage': 10.0, 'tax_amount': 9.0},
                {'tax_id': 4, 'name': 'Luxury Tax', 'percentage': 8.0, 'tax_amount': 7.2},
              ],
            },
          },
        ],
      };

      // Refund 1 Pizza (subtotal 200)
      final snap = RefundCalculator.computeSnapshot(
        orderMap,
        currentRefundSubtotal: 200.0,
        refundItems: [
          {'order_item_id': 1, 'refund_quantity': 1},
        ],
      );

      expect(snap.hasDetailedTaxBreakdown, isTrue);
      expect(snap.currentReduction.taxAmount, 9.0);
      expect(snap.currentReduction.finalTotal, 189.0);
      final redMap = {
        for (final t in snap.currentReductionTaxBreakdown) t.name: t.taxAmount,
      };
      expect(redMap['CGST'], 4.5);
      expect(redMap['SGST'], 4.5);
      expect(redMap['Luxury Tax'], 0.0);

      final remMap = {
        for (final t in snap.newRemainingTaxBreakdown) t.name: t.taxAmount,
      };
      expect(remMap['CGST'], 4.5);
      expect(remMap['Luxury Tax'], 7.2);
      expect(snap.newRemaining.taxAmount, 30.6);
    });
  });

  group('Receipts, ESC/POS, PDF & Z-Report Multi-Tax Output', () {
    test('ESC/POS, ReceiptOrder & OrderPdfService include individual tax component lines', () async {
      final orderMap = {
        'order_number': 'ORD-MT-1',
        'order_status': 'Completed',
        'subtotal': 200.0,
        'discount_amount': 0.0,
        'tax_amount': 10.0,
        'tax_percentage': 5.0,
        'grand_total': 210.0,
        'tax_breakdown': [
          {'tax_id': 1, 'name': 'CGST', 'percentage': 2.5, 'tax_amount': 5.0},
          {'tax_id': 2, 'name': 'SGST', 'percentage': 2.5, 'tax_amount': 5.0},
        ],
        'items': [
          {'id': 1, 'product_name': 'Pizza', 'quantity': 1, 'price': 200.0, 'total': 200.0},
        ],
      };

      final receiptOrder = ReceiptOrder.fromOrderMap(orderMap);
      expect(receiptOrder.hasDetailedTaxBreakdown, isTrue);

      final rawBytes = await buildReceiptBuffer(
        ReceiptData(
          businessName: 'MultiTax Cafe',
          order: receiptOrder,
          items: ReceiptData.itemsFromOrderMap(orderMap),
        ),
      );
      final text = latin1.decode(rawBytes, allowInvalid: true);
      expect(text, contains('CGST (2.5%)'));
      expect(text, contains('SGST (2.5%)'));

      // Z-report multi-tax sub-rows under GST
      final zLines = buildShiftZReportLines(
        businessName: 'MultiTax Cafe',
        summary: {
          'shift_number': 'SH-1',
          'z_report_revenue': {
            'gross_sales': 200.0,
            'discount': 0.0,
            'coupons': 0.0,
            'credits': 0.0,
            'gst': 10.0,
            'net_sales': 200.0,
            'round_off': 0.0,
            'total_collection': 210.0,
            'tax_breakdown': [
              {'tax_id': 1, 'name': 'CGST', 'percentage': 2.5, 'tax_amount': 5.0},
              {'tax_id': 2, 'name': 'SGST', 'percentage': 2.5, 'tax_amount': 5.0},
            ],
          },
        },
        includeDetailedRevenue: true,
      );
      final zText = zLines.map((l) => l.text).join('\n');
      expect(zText, contains('CGST (2.5%)'));
      expect(zText, contains('SGST (2.5%)'));

      // PDF generation succeeds cleanly with detailed tax breakdown
      final tempDir = await Directory.systemTemp.createTemp('multi_tax_pdf_');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
        const MethodChannel('plugins.flutter.io/path_provider'),
        (call) async => tempDir.path,
      );
      final pdfFile = await OrderPdfService.instance.generateOrderPdf(
        orderMap,
      );
      expect(await pdfFile.exists(), isTrue);
      expect(await pdfFile.length(), greaterThan(500));
    });
  });
}
