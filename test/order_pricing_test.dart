import 'package:flutter_test/flutter_test.dart';

import 'package:flutter_frontend/models/coupon_model.dart';
import 'package:flutter_frontend/utils/order_pricing.dart';

CouponModel _makeCoupon({
  int id = 1,
  String name = 'Test Coupon',
  String code = 'TEST100',
  String couponType = 'Discount',
  String discountType = 'fixed',
  double discountValue = 100.0,
  double minPurchaseAmount = 0.0,
  int minQuantity = 1,
  int totalQuantity = 10,
  int redeemedQuantity = 0,
  String? deductionMode,
  String startDate = '2026-01-01',
  String endDate = '2026-12-31',
  String startTime = '00:00:00',
  String endTime = '23:59:59',
  String status = 'Active',
}) {
  return CouponModel(
    id: id,
    couponName: name,
    couponCode: code,
    couponType: couponType,
    discountType: discountType,
    discountValue: discountValue,
    minPurchaseAmount: minPurchaseAmount,
    minQuantity: minQuantity,
    totalQuantity: totalQuantity,
    redeemedQuantity: redeemedQuantity,
    deductionMode: deductionMode,
    startDate: startDate,
    endDate: endDate,
    startTime: startTime,
    endTime: endTime,
    status: status,
  );
}

void main() {
  group('OrderPricing.computeTotals', () {
    test('Discount coupon deducts BEFORE GST (₹1,000 - ₹100, 5% GST -> ₹945)', () {
      final coupon = _makeCoupon(
        couponType: 'Discount',
        discountType: 'fixed',
        discountValue: 100.0,
      );

      final p = OrderPricing.computeTotals(
        subtotal: 1000.0,
        taxPercentage: 5.0,
        coupon: coupon,
      );

      expect(p.deductionMode, 'before_gst');
      expect(p.isBeforeGst, isTrue);
      expect(p.normalDiscountAmount, 0.0);
      expect(p.couponDiscountAmount, 100.0);
      expect(p.taxableSubtotal, 900.0);
      expect(p.taxAmount, 45.0);
      expect(p.totalIncludingGst, 945.0);
      expect(p.grandTotal, 945.0);
    });

    test('Voucher coupon deducts AFTER GST (₹1,000 + ₹50 GST - ₹100 -> ₹950)', () {
      final coupon = _makeCoupon(
        couponType: 'Voucher',
        discountType: 'fixed',
        discountValue: 100.0,
      );

      final p = OrderPricing.computeTotals(
        subtotal: 1000.0,
        taxPercentage: 5.0,
        coupon: coupon,
      );

      expect(p.deductionMode, 'after_gst');
      expect(p.isAfterGst, isTrue);
      expect(p.taxableSubtotal, 1000.0);
      expect(p.taxAmount, 50.0);
      expect(p.totalIncludingGst, 1050.0);
      expect(p.couponDiscountAmount, 100.0);
      expect(p.grandTotal, 950.0);
    });

    test('Promo Code coupon deducts AFTER GST (₹1,000 + ₹50 GST - ₹100 -> ₹950)', () {
      final coupon = _makeCoupon(
        couponType: 'Promo Code',
        discountType: 'fixed',
        discountValue: 100.0,
      );

      final p = OrderPricing.computeTotals(
        subtotal: 1000.0,
        taxPercentage: 5.0,
        coupon: coupon,
      );

      expect(p.deductionMode, 'after_gst');
      expect(p.taxableSubtotal, 1000.0);
      expect(p.taxAmount, 50.0);
      expect(p.totalIncludingGst, 1050.0);
      expect(p.couponDiscountAmount, 100.0);
      expect(p.grandTotal, 950.0);
    });

    test('Percentage coupon computes discount on cart subtotal and preserves Before/After GST mode', () {
      final discountPct = _makeCoupon(
        couponType: 'Discount',
        discountType: 'percentage',
        discountValue: 10.0,
      );
      final promoPct = _makeCoupon(
        couponType: 'Promo Code',
        discountType: 'percentage',
        discountValue: 10.0,
      );

      final before = OrderPricing.computeTotals(
        subtotal: 1000.0,
        normalDiscountType: 'fixed',
        normalDiscountValue: 100.0,
        taxPercentage: 5.0,
        coupon: discountPct,
      );
      expect(before.normalDiscountAmount, 100.0);
      expect(before.remainingEligibleAmount, 900.0);
      expect(before.couponDiscountAmount, 100.0);
      expect(before.taxableSubtotal, 800.0);
      expect(before.taxAmount, 40.0);
      expect(before.grandTotal, 840.0);

      final after = OrderPricing.computeTotals(
        subtotal: 1000.0,
        normalDiscountType: 'fixed',
        normalDiscountValue: 100.0,
        taxPercentage: 5.0,
        coupon: promoPct,
      );
      expect(after.normalDiscountAmount, 100.0);
      expect(after.remainingEligibleAmount, 900.0);
      expect(after.taxableSubtotal, 900.0);
      expect(after.taxAmount, 45.0);
      expect(after.totalIncludingGst, 945.0);
      expect(after.couponDiscountAmount, 100.0);
      expect(after.grandTotal, 845.0);
    });

    test('Combined Example 2: ₹30 subtotal, ₹10 normal discount, ₹15 Promo Code, 5% GST -> ₹6.00', () {
      final promo = _makeCoupon(
        couponType: 'Promo Code',
        discountType: 'fixed',
        discountValue: 15.0,
      );

      final p = OrderPricing.computeTotals(
        subtotal: 30.0,
        normalDiscountType: 'fixed',
        normalDiscountValue: 10.0,
        taxPercentage: 5.0,
        coupon: promo,
      );

      expect(p.normalDiscountAmount, 10.0);
      expect(p.remainingEligibleAmount, 20.0);
      expect(p.taxableSubtotal, 20.0);
      expect(p.taxAmount, 1.0);
      expect(p.totalIncludingGst, 21.0);
      expect(p.couponDiscountAmount, 15.0);
      expect(p.grandTotal, 6.0);
    });
  });

  group('OrderPricing.validateCouponLocally', () {
    final baseNow = DateTime(2026, 6, 15, 14, 30, 0);

    test('passes when all 8 conditions and combined discount cap are satisfied', () {
      final coupon = _makeCoupon(
        code: 'DIWALI20',
        couponType: 'Discount',
        discountType: 'fixed',
        discountValue: 20.0,
        minPurchaseAmount: 100.0,
        minQuantity: 2,
      );

      final res = OrderPricing.validateCouponLocally(
        coupon: coupon,
        enteredCode: '  diwali20 ',
        subtotal: 150.0,
        totalQuantity: 2,
        normalDiscountType: 'fixed',
        normalDiscountValue: 130.0,
        taxPercentage: 5.0,
        now: baseNow,
      );

      expect(res.ok, isTrue);
      expect(res.pricing, isNotNull);
      // Remaining eligible = 150 - 130 = 20 == coupon 20 (boundary accepted)
      expect(res.remainingEligibleAmount, 20.0);
      expect(res.couponDiscountAmount, 20.0);
      expect(res.pricing!.taxableSubtotal, 0.0);
      expect(res.pricing!.grandTotal, 0.0);
    });

    test('rejects code mismatch (Check 7)', () {
      final res = OrderPricing.validateCouponLocally(
        coupon: _makeCoupon(code: 'SAVE10'),
        enteredCode: 'WRONG',
        subtotal: 500.0,
        totalQuantity: 2,
        now: baseNow,
      );
      expect(res.ok, isFalse);
      expect(res.errorCode, 'COUPON_CODE_MISMATCH');
    });

    test('rejects inactive/disabled coupon (Checks 1 & 8)', () {
      final res = OrderPricing.validateCouponLocally(
        coupon: _makeCoupon(status: 'Inactive'),
        subtotal: 500.0,
        totalQuantity: 2,
        now: baseNow,
      );
      expect(res.ok, isFalse);
      expect(res.errorCode, 'COUPON_INACTIVE');
    });

    test('rejects before start date and after end date (Checks 2 & 8)', () {
      final notStarted = OrderPricing.validateCouponLocally(
        coupon: _makeCoupon(startDate: '2026-06-20', endDate: '2026-06-30'),
        subtotal: 500.0,
        totalQuantity: 2,
        now: baseNow,
      );
      expect(notStarted.ok, isFalse);
      expect(notStarted.errorCode, 'COUPON_NOT_STARTED');

      final expired = OrderPricing.validateCouponLocally(
        coupon: _makeCoupon(startDate: '2026-05-01', endDate: '2026-06-14'),
        subtotal: 500.0,
        totalQuantity: 2,
        now: baseNow,
      );
      expect(expired.ok, isFalse);
      expect(expired.errorCode, 'COUPON_EXPIRED');
    });

    test('validates daily time window including midnight wrap (Check 3)', () {
      final outside = OrderPricing.validateCouponLocally(
        coupon: _makeCoupon(startTime: '18:00:00', endTime: '22:00:00'),
        subtotal: 500.0,
        totalQuantity: 2,
        now: baseNow, // 14:30
      );
      expect(outside.ok, isFalse);
      expect(outside.errorCode, 'COUPON_TIME_INVALID');

      final midnightWrapValid = OrderPricing.validateCouponLocally(
        coupon: _makeCoupon(startTime: '22:00:00', endTime: '02:00:00'),
        subtotal: 500.0,
        totalQuantity: 2,
        now: DateTime(2026, 6, 15, 23, 30, 0),
      );
      expect(midnightWrapValid.ok, isTrue);
    });

    test('rejects exhausted coupon quantity (Check 6)', () {
      final outOfStock = OrderPricing.validateCouponLocally(
        coupon: _makeCoupon(totalQuantity: 5, redeemedQuantity: 5),
        subtotal: 500.0,
        totalQuantity: 2,
        now: baseNow,
      );
      expect(outOfStock.ok, isFalse);
      expect(outOfStock.errorCode, 'COUPON_OUT_OF_STOCK');
    });

    test('rejects below minimum purchase amount and minimum quantity (Checks 4 & 5)', () {
      final minAmt = OrderPricing.validateCouponLocally(
        coupon: _makeCoupon(minPurchaseAmount: 300.0),
        subtotal: 299.99,
        totalQuantity: 2,
        now: baseNow,
      );
      expect(minAmt.ok, isFalse);
      expect(minAmt.errorCode, 'MIN_PURCHASE_NOT_MET');

      final minQty = OrderPricing.validateCouponLocally(
        coupon: _makeCoupon(minQuantity: 3),
        subtotal: 500.0,
        totalQuantity: 2,
        now: baseNow,
      );
      expect(minQty.ok, isFalse);
      expect(minQty.errorCode, 'MIN_QUANTITY_NOT_MET');
    });

    test('Combined Example 1: rejects ₹20 coupon when ₹30 subtotal has ₹20 normal discount', () {
      final coupon = _makeCoupon(
        couponType: 'Voucher',
        discountType: 'fixed',
        discountValue: 20.0,
        minQuantity: 1,
      );

      final res = OrderPricing.validateCouponLocally(
        coupon: coupon,
        subtotal: 30.0,
        totalQuantity: 1,
        normalDiscountType: 'fixed',
        normalDiscountValue: 20.0,
        now: baseNow,
      );

      expect(res.ok, isFalse);
      expect(res.errorCode, 'EXCEEDS_REMAINING_AFTER_DISCOUNT');
      expect(res.isExceedsRemainingDiscount, isTrue);
      expect(res.title, 'Unable to Apply Coupon');
      expect(
        res.message,
        'The coupon discount exceeds the remaining eligible amount after the existing discount.\n\nPlease reduce the normal discount or select another coupon.',
      );
      expect(res.remainingEligibleAmount, 10.0);
      expect(res.existingDiscountAmount, 20.0);
      expect(res.couponDiscountAmount, 20.0);
    });

    test('rejects percentage coupon when computed discount exceeds remaining eligible after percentage normal discount', () {
      // ₹100 subtotal, 60% normal discount (₹60, remaining ₹40), 50% Promo Code (₹50 > ₹40) -> reject
      final coupon = _makeCoupon(
        couponType: 'Promo Code',
        discountType: 'percentage',
        discountValue: 50.0,
      );

      final res = OrderPricing.validateCouponLocally(
        coupon: coupon,
        subtotal: 100.0,
        totalQuantity: 1,
        normalDiscountType: 'percentage',
        normalDiscountValue: 60.0,
        now: baseNow,
      );

      expect(res.ok, isFalse);
      expect(res.errorCode, 'EXCEEDS_REMAINING_AFTER_DISCOUNT');
      expect(res.remainingEligibleAmount, 40.0);
      expect(res.couponDiscountAmount, 50.0);
    });
  });

  group('CouponModel.tryFromOrderMap', () {
    test('restores nested coupon object from active Dine-In order coupon_details', () {
      final restored = CouponModel.tryFromOrderMap({
        'id': 42,
        'applied_coupon_id': 7,
        'applied_coupon_code': 'DINE15',
        'coupon_details': {
          'coupon_id': 7,
          'coupon_name': 'Dine Special',
          'coupon_code': 'DINE15',
          'coupon_type': 'Promo Code',
          'discount_type': 'fixed',
          'coupon_value': 15.0,
          'actual_discount_amount': 15.0,
          'deduction_mode': 'after_gst',
          'coupon': {
            'id': 7,
            'coupon_name': 'Dine Special',
            'coupon_code': 'DINE15',
            'coupon_type': 'Promo Code',
            'discount_type': 'fixed',
            'discount_value': 15.0,
            'min_purchase_amount': 50.0,
            'min_quantity': 2,
            'total_quantity': 20,
            'redeemed_quantity': 4,
            'remaining_quantity': 16,
            'deduction_mode': 'after_gst',
            'status': 'Active',
          },
        },
      });

      expect(restored, isNotNull);
      expect(restored!.id, 7);
      expect(restored.couponCode, 'DINE15');
      expect(restored.couponType, 'Promo Code');
      expect(restored.deductionMode, 'after_gst');
      expect(restored.minPurchaseAmount, 50.0);
      expect(restored.minQuantity, 2);
      expect(restored.remainingQuantity, 16);
    });

    test('restores from snapshot details or legacy columns when nested coupon map is absent', () {
      final fromSnapshot = CouponModel.tryFromOrderMap({
        'applied_coupon_id': 9,
        'applied_coupon_code': 'SNAP10',
        'coupon_details': {
          'coupon_id': 9,
          'coupon_name': 'Snapshot Deal',
          'coupon_code': 'SNAP10',
          'coupon_type': 'Voucher',
          'discount_type': 'fixed',
          'coupon_value': 10.0,
          'deduction_mode': 'after_gst',
        },
      });
      expect(fromSnapshot, isNotNull);
      expect(fromSnapshot!.couponName, 'Snapshot Deal');
      expect(fromSnapshot.couponType, 'Voucher');
      expect(fromSnapshot.discountValue, 10.0);

      final fromLegacy = CouponModel.tryFromOrderMap({
        'applied_coupon_id': 11,
        'applied_coupon_code': 'LEG25',
        'coupon_discount_amount': 25.0,
        'coupon_deduction_mode': 'before_gst',
      });
      expect(fromLegacy, isNotNull);
      expect(fromLegacy!.id, 11);
      expect(fromLegacy.couponCode, 'LEG25');
      expect(fromLegacy.couponType, 'Discount');
      expect(fromLegacy.discountValue, 25.0);

      expect(CouponModel.tryFromOrderMap({'id': 1, 'grand_total': 100}), isNull);
    });
  });

  group('Multi-Coupon & Quantity Stacking (OrderPricing)', () {
    final baseNow = DateTime(2026, 6, 15, 14, 30, 0);

    test('computes mixed Before-GST + After-GST + quantity > 1 stacked coupons accurately', () {
      // Subtotal ₹1,000, 5% GST:
      // - STACK50 (Discount, Before-GST, ₹50 fixed, qty=2 -> ₹100)
      // - VOUCH40 (Voucher, After-GST, ₹40 fixed, qty=1 -> ₹40)
      // Taxable = 1000 - 100 = 900; Tax 5% = 45; TotalInclGST = 945; Final = 945 - 40 = 905.
      final beforeStack = _makeCoupon(
        id: 101,
        name: 'Stack Offer',
        code: 'STACK50',
        couponType: 'Discount',
        discountType: 'fixed',
        discountValue: 50.0,
        totalQuantity: 10,
      );
      final afterVoucher = _makeCoupon(
        id: 102,
        name: 'Gift Voucher 40',
        code: 'VOUCH40',
        couponType: 'Voucher',
        discountType: 'fixed',
        discountValue: 40.0,
        totalQuantity: 10,
      );

      final pricing = OrderPricing.computeTotals(
        subtotal: 1000.0,
        taxPercentage: 5.0,
        coupons: [
          AppliedCouponEntry(coupon: beforeStack, quantity: 2),
          AppliedCouponEntry(coupon: afterVoucher, quantity: 1),
        ],
      );

      expect(pricing.deductionMode, 'mixed');
      expect(pricing.beforeGstCouponDiscount, 100.0);
      expect(pricing.afterGstCouponDiscount, 40.0);
      expect(pricing.couponDiscountAmount, 140.0);
      expect(pricing.taxableSubtotal, 900.0);
      expect(pricing.taxAmount, 45.0);
      expect(pricing.totalIncludingGst, 945.0);
      expect(pricing.grandTotal, 905.0);
      expect(pricing.appliedCoupons.length, 2);
      expect(pricing.appliedCoupons[0].quantity, 2);
      expect(pricing.appliedCoupons[0].totalDiscountAmount, 100.0);
      expect(pricing.appliedCoupons[1].totalDiscountAmount, 40.0);
    });

    test('validateCouponLocally enforces remainingQuantity and combined cap across existingCoupons', () {
      final stackCoupon = _makeCoupon(
        id: 201,
        code: 'STK30',
        couponType: 'Discount',
        discountType: 'fixed',
        discountValue: 30.0,
        totalQuantity: 5,
        redeemedQuantity: 3, // remainingQuantity = 2
      );
      final otherCoupon = _makeCoupon(
        id: 202,
        code: 'OTHER50',
        couponType: 'Promo Code',
        discountType: 'fixed',
        discountValue: 50.0,
      );

      // Quantity 3 exceeds remainingQuantity 2
      final qtyExceeded = OrderPricing.validateCouponLocally(
        coupon: stackCoupon,
        subtotal: 200.0,
        totalQuantity: 2,
        targetQuantity: 3,
        now: baseNow,
      );
      expect(qtyExceeded.ok, isFalse);
      expect(qtyExceeded.errorCode, 'COUPON_QUANTITY_EXCEEDED');

      // Quantity 2 succeeds when remaining eligible >= 60
      final qtyOk = OrderPricing.validateCouponLocally(
        coupon: stackCoupon,
        subtotal: 200.0,
        totalQuantity: 2,
        targetQuantity: 2,
        now: baseNow,
      );
      expect(qtyOk.ok, isTrue);
      expect(qtyOk.couponDiscountAmount, 60.0);

      // With Normal Discount ₹20 + existing otherCoupon ₹50 on ₹100 subtotal -> remaining eligible = ₹30
      // Trying stackCoupon qty=2 (₹60 > ₹30) rejects with EXCEEDS_REMAINING_AFTER_DISCOUNT
      final exceedsCap = OrderPricing.validateCouponLocally(
        coupon: stackCoupon,
        subtotal: 100.0,
        totalQuantity: 2,
        normalDiscountType: 'fixed',
        normalDiscountValue: 20.0,
        existingCoupons: [AppliedCouponEntry(coupon: otherCoupon, quantity: 1)],
        targetQuantity: 2,
        now: baseNow,
      );
      expect(exceedsCap.ok, isFalse);
      expect(exceedsCap.errorCode, 'EXCEEDS_REMAINING_AFTER_DISCOUNT');
    });
  });
}

