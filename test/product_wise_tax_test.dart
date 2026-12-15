import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart' as ffi;

import 'package:flutter_frontend/models/business_module_config.dart';
import 'package:flutter_frontend/models/coupon_model.dart';
import 'package:flutter_frontend/models/product_model.dart';
import 'package:flutter_frontend/models/receipt_model.dart';
import 'package:flutter_frontend/models/tax_model.dart';
import 'package:flutter_frontend/services/settings_service.dart';
import 'package:flutter_frontend/utils/order_pricing.dart';
import 'package:flutter_frontend/utils/refund_calculator.dart';

CouponModel _makeCoupon({
  required String type,
  String discountType = 'fixed',
  required double value,
}) {
  return CouponModel(
    id: 42,
    couponName: 'Promo $type',
    couponCode: 'PW10',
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
    SettingsService.setMockSqliteDb(db);
  });

  tearDownAll(() async {
    SettingsService.setMockSqliteDb(null);
    await db.close();
  });

  group('Product-Wise Tax Models & Config Modes', () {
    test('ProductModel parses, serializes, badges, and clears product tax cleanly', () {
      final disabledDefault = ProductModel.fromJson({
        'id': 1,
        'name': 'Plain Item',
        'price': 50.0,
      });
      expect(disabledDefault.productTaxEnabled, isFalse);
      expect(disabledDefault.productTaxBadgeLabel, isNull);

      final customEnabled = ProductModel.fromJson({
        'id': 2,
        'name': 'Beverage',
        'price': 100.0,
        'product_tax_enabled': 1,
        'product_tax_type': 'custom',
        'product_tax_name': 'Lux Tax',
        'product_tax_percentage': 12.0,
      });
      expect(customEnabled.productTaxEnabled, isTrue);
      expect(customEnabled.productTaxType, 'custom');
      expect(customEnabled.productTaxName, 'Lux Tax');
      expect(customEnabled.productTaxPercentage, 12.0);
      expect(customEnabled.toJson()['product_tax_enabled'], 1);
      expect(customEnabled.productTaxBadgeLabel, contains('12%'));

      final cleared = customEnabled.copyWith(clearProductTax: true);
      expect(cleared.productTaxEnabled, isFalse);
      expect(cleared.productTaxType, isNull);
      expect(cleared.productTaxPercentage, isNull);
    });

    test('BusinessModuleConfig parses module_product_tax permission defaulting false', () {
      final defaultCfg = BusinessModuleConfig.fromApi(
        businessData: {'business_id': 'B01'},
      );
      expect(defaultCfg.moduleProductTax, isFalse);
      expect(defaultCfg.isProductTaxEnabled, isFalse);

      final enabledCfg = BusinessModuleConfig.fromApi(
        businessData: {'business_id': 'B01'},
        effectiveModules: {'module_product_tax': 1},
      );
      expect(enabledCfg.moduleProductTax, isTrue);
      expect(enabledCfg.isProductTaxEnabled, isTrue);
    });

    test('SettingsService derives all 4 Tax Configurations accurately', () {
      const gstGroup = TaxGroupModel(
        id: 7,
        name: 'GST 5%',
        totalPercentage: 5.0,
        taxes: [
          TaxItemModel(id: 1, name: 'CGST', percentage: 2.5),
          TaxItemModel(id: 2, name: 'SGST', percentage: 2.5),
        ],
      );

      expect(
        SettingsService.deriveTaxMode(
          activeTaxGroup: gstGroup,
          productBasedTaxAllowed: true,
          productBasedTaxEnabled: false,
        ),
        'tax_group_only',
      );
      expect(
        SettingsService.deriveTaxMode(
          activeTaxGroup: null,
          productBasedTaxAllowed: true,
          productBasedTaxEnabled: false,
        ),
        'overall_tax_only',
      );
      expect(
        SettingsService.deriveTaxMode(
          activeTaxGroup: gstGroup,
          productBasedTaxAllowed: true,
          productBasedTaxEnabled: true,
        ),
        'tax_group_with_product_tax',
      );
      expect(
        SettingsService.deriveTaxMode(
          activeTaxGroup: null,
          productBasedTaxAllowed: true,
          productBasedTaxEnabled: true,
        ),
        'overall_tax_with_product_tax',
      );
      // Disallowed resets effective mode to global-only even if local enabled flag lingered
      expect(
        SettingsService.deriveTaxMode(
          activeTaxGroup: gstGroup,
          productBasedTaxAllowed: false,
          productBasedTaxEnabled: true,
        ),
        'tax_group_only',
      );
      expect(
        SettingsService.formatTaxModeLabel('overall_tax_with_product_tax'),
        'Overall Tax + Product-Based Tax',
      );
    });
  });

  group('OrderPricing 4 Tax Modes & Mixed Cart Discounts', () {
    const gstGroup = TaxGroupModel(
      id: 7,
      name: 'GST 5%',
      totalPercentage: 5.0,
      taxes: [
        TaxItemModel(id: 1, name: 'CGST', percentage: 2.5),
        TaxItemModel(id: 2, name: 'SGST', percentage: 2.5),
      ],
    );
    final vatTax = const TaxItemModel(id: 11, name: 'VAT', percentage: 18.0);

    final fallbackProduct = ProductModel(
      id: 1,
      name: 'Burger',
      price: 100.0,
      productTaxEnabled: false,
    );
    final customTaxProduct = ProductModel(
      id: 2,
      name: 'Soda',
      price: 100.0,
      productTaxEnabled: true,
      productTaxType: 'custom',
      productTaxName: 'Beverage Tax',
      productTaxPercentage: 12.0,
    );
    final exemptProduct = ProductModel(
      id: 3,
      name: 'Fresh Fruit',
      price: 100.0,
      productTaxEnabled: true,
      productTaxType: 'custom',
      productTaxName: 'Exempt',
      productTaxPercentage: 0.0,
    );
    final taxLinkedProduct = ProductModel(
      id: 4,
      name: 'Premium Drink',
      price: 200.0,
      productTaxEnabled: true,
      productTaxType: 'tax',
      productTaxId: 11,
      productTaxName: 'VAT',
      productTaxPercentage: 18.0,
    );

    test('Config 1 & 2 ignore per-product tax when productBasedTaxEnabled is false', () {
      final items = [
        OrderPricingItem.fromProduct(
          fallbackProduct,
          lineSubtotal: 100.0,
          productBasedTaxEnabled: false,
          availableTaxes: [vatTax],
        ),
        OrderPricingItem.fromProduct(
          customTaxProduct,
          lineSubtotal: 100.0,
          productBasedTaxEnabled: false,
          availableTaxes: [vatTax],
        ),
      ];

      // Config 1: Tax Group only -> 5% on 200 = 10.00 (CGST 5.00 + SGST 5.00)
      final cfg1 = OrderPricing.computeTotals(
        subtotal: 200.0,
        taxPercentage: 10.0,
        taxGroup: gstGroup,
        items: items,
        productBasedTaxEnabled: false,
      );
      expect(cfg1.taxAmount, 10.0);
      expect(cfg1.grandTotal, 210.0);
      expect(cfg1.taxBreakdown.length, 2);

      // Config 2: Overall Tax only -> 10% on 200 = 20.00
      final cfg2 = OrderPricing.computeTotals(
        subtotal: 200.0,
        taxPercentage: 10.0,
        taxGroup: null,
        items: items,
        productBasedTaxEnabled: false,
      );
      expect(cfg2.taxAmount, 20.0);
      expect(cfg2.grandTotal, 220.0);
    });

    test('Config 3 (Tax Group + Product-Based Tax) mixed cart with discounts & coupons', () {
      // Burger 100 (fallback GST 5%) + Soda 100 (Custom 12%) + Fruit 100 (Exempt 0%) = 300.00
      // Normal Discount: 10% = 30.00 -> proportional taxable: 90.00 each
      // Burger GST 5% on 90 = 4.50 (CGST 2.25 + SGST 2.25)
      // Soda Beverage Tax 12% on 90 = 10.80
      // Fruit Exempt 0% on 90 = 0.00
      // Total tax = 15.30 -> Grand total (before after-GST voucher) = 270 + 15.30 = 285.30
      final products = [fallbackProduct, customTaxProduct, exemptProduct];
      final items = products
          .map(
            (p) => OrderPricingItem.fromProduct(
              p,
              lineSubtotal: p.price,
              productBasedTaxEnabled: true,
              availableTaxes: [vatTax],
              availableTaxGroups: [gstGroup],
            ),
          )
          .toList();

      final pricing = OrderPricing.computeTotals(
        subtotal: 300.0,
        normalDiscountType: 'percentage',
        normalDiscountValue: 10.0,
        taxPercentage: 5.0,
        taxGroup: gstGroup,
        items: items,
        productBasedTaxEnabled: true,
      );

      expect(pricing.normalDiscountAmount, 30.0);
      expect(pricing.taxableSubtotal, 270.0);
      expect(pricing.taxAmount, 15.30);
      expect(pricing.grandTotal, 285.30);
      expect(pricing.itemTaxBreakdowns.length, 3);
      expect(pricing.itemTaxBreakdowns[0].source, 'tax_group');
      expect(pricing.itemTaxBreakdowns[0].totalTaxAmount, 4.50);
      expect(pricing.itemTaxBreakdowns[1].source, 'product_wise');
      expect(pricing.itemTaxBreakdowns[1].totalTaxAmount, 10.80);
      expect(pricing.itemTaxBreakdowns[2].source, 'product_wise');
      expect(pricing.itemTaxBreakdowns[2].totalTaxAmount, 0.0);

      // Apply before_gst coupon (30.00 off) + after_gst voucher (20.00 off)
      final withCoupons = OrderPricing.computeTotals(
        subtotal: 300.0,
        normalDiscountType: 'percentage',
        normalDiscountValue: 10.0,
        taxPercentage: 5.0,
        taxGroup: gstGroup,
        coupons: [
          AppliedCouponEntry(
            coupon: _makeCoupon(type: 'Discount', value: 30.0),
            quantity: 1,
          ),
          AppliedCouponEntry(
            coupon: _makeCoupon(type: 'Voucher', value: 20.0),
            quantity: 1,
          ),
        ],
        items: items,
        productBasedTaxEnabled: true,
      );
      // Taxable = 300 - 30 - 30 = 240 -> 80 each
      // Burger 5% on 80 = 4.00; Soda 12% on 80 = 9.60; Fruit 0% = 0.00 -> total tax 13.60
      // Total incl GST = 253.60 -> minus 20 voucher = 233.60
      expect(withCoupons.taxableSubtotal, 240.0);
      expect(withCoupons.taxAmount, 13.60);
      expect(withCoupons.grandTotal, 233.60);
    });

    test('Config 4 (Overall Tax + Product-Based Tax) isolates fallback Overall Tax', () {
      // Burger 100 (fallback Overall 8% = 8.00) + Drink 200 (VAT 18% = 36.00)
      final items = [
        OrderPricingItem.fromProduct(
          fallbackProduct,
          lineSubtotal: 100.0,
          productBasedTaxEnabled: true,
          availableTaxes: [vatTax],
        ),
        OrderPricingItem.fromProduct(
          taxLinkedProduct,
          lineSubtotal: 200.0,
          productBasedTaxEnabled: true,
          availableTaxes: [vatTax],
        ),
      ];

      final cfg4 = OrderPricing.computeTotals(
        subtotal: 300.0,
        taxPercentage: 8.0,
        taxGroup: null,
        items: items,
        productBasedTaxEnabled: true,
      );
      expect(cfg4.taxAmount, 44.0);
      expect(cfg4.grandTotal, 344.0);
      expect(cfg4.itemTaxBreakdowns[0].source, 'overall');
      expect(cfg4.itemTaxBreakdowns[0].totalTaxAmount, 8.0);
      expect(cfg4.itemTaxBreakdowns[1].source, 'product_wise');
      expect(cfg4.itemTaxBreakdowns[1].totalTaxAmount, 36.0);
    });

    test('ReceiptOrder detects Product-Wise 0% Exempt receipts cleanly', () {
      const ro = ReceiptOrder(
        orderNumber: 'ORD-99',
        subtotal: 100.0,
        taxAmount: 0.0,
        total: 100.0,
        taxBreakdown: [
          OrderTaxBreakdownItem(
            name: 'Exempt',
            percentage: 0.0,
            taxAmount: 0.0,
            taxSource: 'product_wise',
          ),
        ],
      );
      expect(ro.hasProductWiseTax, isTrue);
      expect(ro.hasDetailedTaxBreakdown, isTrue);
    });
  });

  group('RefundCalculator Mixed-Cart & 0% Exempt Refunds', () {
    test('Partial refunds refund each item exact applied tax without leaking', () {
      // Order:
      // 1) Burger (id=10, qty=1, price=100) -> Tax Group 5% (CGST 2.50 + SGST 2.50)
      // 2) Soda (id=11, qty=2, price=50 -> 100) -> Product Tax 12% (12.00)
      // 3) Fruit (id=12, qty=1, price=100) -> Exempt 0% (0.00)
      // Subtotal=300, Tax=17.00, Grand=317.00
      final orderItems = [
        {
          'id': 10,
          'product_id': 1,
          'product_name': 'Burger',
          'quantity': 1,
          'price': 100.0,
          'total': 100.0,
          'tax_breakdown': {
            'source': 'tax_group',
            'product_tax_enabled': false,
            'taxable_amount': 100.0,
            'total_tax_amount': 5.0,
            'taxes': [
              {'tax_id': 1, 'name': 'CGST', 'percentage': 2.5, 'tax_amount': 2.5, 'tax_source': 'tax_group'},
              {'tax_id': 2, 'name': 'SGST', 'percentage': 2.5, 'tax_amount': 2.5, 'tax_source': 'tax_group'},
            ],
          },
        },
        {
          'id': 11,
          'product_id': 2,
          'product_name': 'Soda',
          'quantity': 2,
          'price': 50.0,
          'total': 100.0,
          'tax_breakdown': {
            'source': 'product_wise',
            'product_tax_enabled': true,
            'taxable_amount': 100.0,
            'total_tax_amount': 12.0,
            'taxes': [
              {'name': 'Beverage Tax', 'percentage': 12.0, 'tax_amount': 12.0, 'tax_source': 'product_wise'},
            ],
          },
        },
        {
          'id': 12,
          'product_id': 3,
          'product_name': 'Fruit',
          'quantity': 1,
          'price': 100.0,
          'total': 100.0,
          'tax_breakdown': {
            'source': 'product_wise',
            'product_tax_enabled': true,
            'taxable_amount': 100.0,
            'total_tax_amount': 0.0,
            'taxes': [
              {'name': 'Exempt', 'percentage': 0.0, 'tax_amount': 0.0, 'tax_source': 'product_wise'},
            ],
          },
        },
      ];

      final baseOrder = <String, dynamic>{
        'id': 501,
        'subtotal': 300.0,
        'discount_amount': 0.0,
        'coupon_discount_amount': 0.0,
        'tax_amount': 17.0,
        'grand_total': 317.0,
        'round_off_amount': 0.0,
        'refunded_amount': 0.0,
        'refunded_subtotal': 0.0,
        'refunded_discount_amount': 0.0,
        'refunded_coupon_amount': 0.0,
        'refunded_tax_amount': 0.0,
        'tax_breakdown': [
          {'tax_id': 1, 'name': 'CGST', 'percentage': 2.5, 'tax_amount': 2.5, 'tax_source': 'tax_group'},
          {'tax_id': 2, 'name': 'SGST', 'percentage': 2.5, 'tax_amount': 2.5, 'tax_source': 'tax_group'},
          {'name': 'Beverage Tax', 'percentage': 12.0, 'tax_amount': 12.0, 'tax_source': 'product_wise'},
          {'name': 'Exempt', 'percentage': 0.0, 'tax_amount': 0.0, 'tax_source': 'product_wise'},
        ],
      };

      // Step 1: Refund 0% Exempt Fruit ONLY (100.00) -> 0.00 tax refunded!
      final step1 = RefundCalculator.computeSnapshot(
        baseOrder,
        currentRefundSubtotal: 100.0,
        isAllRefunded: false,
        refundItems: const [
          {'order_item_id': 12, 'refund_quantity': 1},
        ],
        orderItems: orderItems,
      );
      expect(step1.currentReduction.taxAmount, 0.0);
      expect(step1.currentReduction.finalTotal, 100.0);
      expect(step1.newRemaining.taxAmount, 17.0);

      // Step 2: Refund 1 of 2 Sodas (50.00) -> 6.00 Beverage Tax refunded!
      final afterStep1Order = {
        ...baseOrder,
        'refunded_subtotal': 100.0,
        'total_refunded_amount': 100.0,
        'refunded_tax_amount': 0.0,
        'refunded_tax_breakdown': step1.cumulativeRefundedTaxBreakdown
            .map((e) => e.toJson())
            .toList(),
      };
      final step2 = RefundCalculator.computeSnapshot(
        afterStep1Order,
        currentRefundSubtotal: 50.0,
        isAllRefunded: false,
        refundItems: const [
          {'order_item_id': 11, 'refund_quantity': 1},
        ],
        orderItems: orderItems,
      );
      expect(step2.currentReduction.taxAmount, 6.0);
      expect(step2.currentReduction.finalTotal, 56.0);
      expect(step2.newRemaining.taxAmount, 11.0);

      // Step 3: Refund remaining Burger + 2nd Soda (final refund) -> 11.00 tax (5.00 GST + 6.00 Beverage Tax)
      final afterStep2Order = {
        ...baseOrder,
        'refunded_subtotal': 150.0,
        'total_refunded_amount': 156.0,
        'refunded_tax_amount': 6.0,
        'refunded_tax_breakdown': step2.cumulativeRefundedTaxBreakdown
            .map((e) => e.toJson())
            .toList(),
      };
      final step3 = RefundCalculator.computeSnapshot(
        afterStep2Order,
        currentRefundSubtotal: 150.0,
        isAllRefunded: true,
        refundItems: const [
          {'order_item_id': 10, 'refund_quantity': 1},
          {'order_item_id': 11, 'refund_quantity': 1},
        ],
        orderItems: orderItems,
      );
      expect(step3.currentReduction.taxAmount, 11.0);
      expect(step3.currentReduction.finalTotal, 161.0);
      expect(step3.newRemaining.taxAmount, 0.0);
      expect(step3.newRemaining.payableAmount, 0.0);
    });
  });
}
