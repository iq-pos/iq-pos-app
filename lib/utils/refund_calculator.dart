import 'dart:convert';

import '../constants/app_constants.dart';
import '../models/tax_model.dart' as tax_model;
import '../models/tax_model.dart' show OrderTaxBreakdownItem;
import 'order_pricing.dart';

class RefundSummaryValues {
  final double subtotal;
  final double discountAmount;
  final double couponAmount;
  final double taxableSubtotal;
  final double taxAmount;
  final double totalInclGst;
  final double originalAmount;
  final double roundOffAmount;
  final double payableAmount;
  final double finalTotal;

  const RefundSummaryValues({
    required this.subtotal,
    required this.discountAmount,
    required this.couponAmount,
    required this.taxableSubtotal,
    required this.taxAmount,
    required this.totalInclGst,
    double? originalAmount,
    this.roundOffAmount = 0.0,
    double? payableAmount,
    required this.finalTotal,
  })  : originalAmount = originalAmount ?? finalTotal,
        payableAmount = payableAmount ?? finalTotal;

  bool get hasRoundOff => roundOffAmount.abs() > 0.0001;

  factory RefundSummaryValues.fromJson(Map<String, dynamic> json) {
    final fin = RefundCalculator.round2(
      AppConstants.parseDouble(json['payable_amount'] ?? json['final_total']),
    );
    final ro = RefundCalculator.round2(
      AppConstants.parseDouble(json['round_off_amount']),
    );
    final orig = json['original_amount'] != null
        ? RefundCalculator.round2(AppConstants.parseDouble(json['original_amount']))
        : RefundCalculator.round2((fin - ro).clamp(0.0, double.infinity));
    return RefundSummaryValues(
      subtotal: RefundCalculator.round2(AppConstants.parseDouble(json['subtotal'])),
      discountAmount: RefundCalculator.round2(AppConstants.parseDouble(json['discount_amount'])),
      couponAmount: RefundCalculator.round2(AppConstants.parseDouble(json['coupon_amount'])),
      taxableSubtotal: RefundCalculator.round2(AppConstants.parseDouble(json['taxable_subtotal'])),
      taxAmount: RefundCalculator.round2(AppConstants.parseDouble(json['tax_amount'])),
      totalInclGst: RefundCalculator.round2(AppConstants.parseDouble(json['total_incl_gst'])),
      originalAmount: orig,
      roundOffAmount: ro,
      payableAmount: fin,
      finalTotal: fin,
    );
  }

  static const zero = RefundSummaryValues(
    subtotal: 0.0,
    discountAmount: 0.0,
    couponAmount: 0.0,
    taxableSubtotal: 0.0,
    taxAmount: 0.0,
    totalInclGst: 0.0,
    originalAmount: 0.0,
    roundOffAmount: 0.0,
    payableAmount: 0.0,
    finalTotal: 0.0,
  );
}

class RefundCalculationSnapshot {
  final String deductionMode;
  final double taxPercentage;
  final bool roundOffEnabled;
  final String? roundOffType;
  final double roundOffValue;
  final RefundSummaryValues original;
  final RefundSummaryValues alreadyRefunded;
  final RefundSummaryValues previousRemaining;
  final RefundSummaryValues currentReduction;
  final RefundSummaryValues newRemaining;
  final RefundSummaryValues cumulativeRefunded;
  final List<OrderTaxBreakdownItem> originalTaxBreakdown;
  final List<OrderTaxBreakdownItem> alreadyRefundedTaxBreakdown;
  final List<OrderTaxBreakdownItem> previousRemainingTaxBreakdown;
  final List<OrderTaxBreakdownItem> currentReductionTaxBreakdown;
  final List<OrderTaxBreakdownItem> newRemainingTaxBreakdown;
  final List<OrderTaxBreakdownItem> cumulativeRefundedTaxBreakdown;

  const RefundCalculationSnapshot({
    required this.deductionMode,
    required this.taxPercentage,
    this.roundOffEnabled = false,
    this.roundOffType,
    this.roundOffValue = 0.05,
    required this.original,
    required this.alreadyRefunded,
    required this.previousRemaining,
    required this.currentReduction,
    required this.newRemaining,
    required this.cumulativeRefunded,
    this.originalTaxBreakdown = const [],
    this.alreadyRefundedTaxBreakdown = const [],
    this.previousRemainingTaxBreakdown = const [],
    this.currentReductionTaxBreakdown = const [],
    this.newRemainingTaxBreakdown = const [],
    this.cumulativeRefundedTaxBreakdown = const [],
  });

  bool get isBeforeGst => deductionMode == 'before_gst';
  bool get isAfterGst => !isBeforeGst;
  bool get hasDetailedTaxBreakdown =>
      tax_model.hasDetailedTaxBreakdown(originalTaxBreakdown);
}

class RefundPaymentDestinationAllocation {
  final String refundMethod;
  final String sourcePaymentMethod;
  final double originalAmount;
  final double alreadyRefunded;
  final double amount;

  const RefundPaymentDestinationAllocation({
    required this.refundMethod,
    required this.sourcePaymentMethod,
    required this.originalAmount,
    required this.alreadyRefunded,
    required this.amount,
  });
}

class RefundDestinationPlan {
  final String mode; // 'credits_only' | 'forced_split' | 'standard'
  final List<RefundPaymentDestinationAllocation> allocations;
  final List<RefundPaymentDestinationAllocation> previewDestinations;
  final String summaryPaymentMethod;
  final double creditsRestored;
  final double cashRefundAmount;

  const RefundDestinationPlan({
    required this.mode,
    required this.allocations,
    required this.previewDestinations,
    required this.summaryPaymentMethod,
    required this.creditsRestored,
    required this.cashRefundAmount,
  });

  bool get isForcedCreditsOnly => mode == 'credits_only';
  bool get isForcedSplit => mode == 'forced_split';
  bool get isStandard => mode == 'standard';
  bool get hasCashRefund => cashRefundAmount > 0.001;
}

class RefundCalculator {
  static double round2(double value) => OrderPricing.round2(value);

  static ({double originalAmount, double roundOffAmount, double payableAmount})
      applyRoundOff(
    double amount, {
    required bool enabled,
    String type = 'Round Up',
    double value = 0.05,
  }) =>
          OrderPricing.computeRoundOff(
            amount: amount,
            enabled: enabled,
            type: type,
            value: value,
          );

  static bool? _parseOptionalBool(dynamic v) {
    if (v == null) return null;
    if (v is bool) return v;
    if (v is num) return v != 0;
    final s = v.toString().trim().toLowerCase();
    if (s.isEmpty) return null;
    if (s == 'true' || s == '1' || s == 'yes') return true;
    if (s == 'false' || s == '0' || s == 'no') return false;
    return null;
  }

  static ({bool enabled, String type, double value}) resolveOrderRoundOffSettings(
    Map<String, dynamic> order, {
    bool? fallbackEnabled,
    String? fallbackType,
    double? fallbackValue,
  }) {
    final rawRo = round2(_parseDouble(order['round_off_amount']));
    final hasNonZeroRo = rawRo.abs() > 0.0001;

    final rawOrig = order['original_amount'] != null ? _parseDouble(order['original_amount']) : 0.0;
    final rawPay = order['payable_amount'] != null ? _parseDouble(order['payable_amount']) : 0.0;
    final rawGrand = order['grand_total'] != null ? _parseDouble(order['grand_total']) : 0.0;
    final origPre = rawOrig > 0
        ? round2(rawOrig)
        : (rawPay > 0
            ? round2((rawPay - rawRo).clamp(0.0, double.infinity))
            : (rawGrand >= 0 ? round2((rawGrand - rawRo).clamp(0.0, double.infinity)) : 0.0));

    final ordEnabled = _parseOptionalBool(order['round_off_enabled']);
    final ordTypeRaw = order['round_off_type']?.toString().trim() ?? '';
    // Never let a global SettingsService default (enabled=true) retroactively force round-off
    // onto an order that has no round_off_enabled flag, no round_off_type, and round_off_amount == 0.
    final enabled = hasNonZeroRo
        ? true
        : (ordEnabled ?? (ordTypeRaw.isNotEmpty));

    final fbTypeRaw = fallbackType?.trim() ?? '';
    final type = ordTypeRaw.isNotEmpty
        ? ordTypeRaw
        : (hasNonZeroRo
            ? (rawRo > 0 ? 'Round Up' : 'Round Down')
            : (fbTypeRaw.isNotEmpty ? fbTypeRaw : 'Round Up'));

    final ordVal = order['round_off_value'] != null ? _parseDouble(order['round_off_value']) : 0.0;
    final fbVal = (fallbackValue != null && fallbackValue > 0) ? fallbackValue : 0.05;
    double step = 0.05;
    if (ordVal > 0) {
      step = ordVal;
    } else if (hasNonZeroRo && origPre > 0) {
      final candidates = <double>[
        if (fallbackValue != null && fallbackValue > 0) fallbackValue,
        for (final c in const [0.05, 0.10, 0.25, 0.50, 1.00]) c,
      ];
      double? matched;
      for (final c in candidates) {
        final trial = applyRoundOff(origPre, enabled: true, type: type, value: c);
        if ((trial.roundOffAmount - rawRo).abs() <= 0.001) {
          matched = c;
          break;
        }
      }
      step = matched ?? fbVal;
    } else {
      step = fbVal;
    }

    return (enabled: enabled, type: type, value: step);
  }

  static double _parseDouble(dynamic v) {
    if (v == null) return 0.0;
    if (v is num) return v.toDouble();
    return double.tryParse(v.toString().trim()) ?? 0.0;
  }

  static String resolveDeductionMode(Map<String, dynamic> order) {
    final couponDetails = order['coupon_details'];
    final detailsMap = couponDetails is Map
        ? Map<String, dynamic>.from(couponDetails)
        : null;

    final explicit =
        (order['coupon_deduction_mode'] ??
                detailsMap?['deduction_mode'] ??
                order['deduction_mode'])
            ?.toString()
            .trim()
            .toLowerCase();
    if (explicit == 'before_gst' || explicit == 'after_gst' || explicit == 'mixed') {
      return explicit!;
    }

    final cType = (order['coupon_type'] ?? detailsMap?['coupon_type'])
        ?.toString()
        .trim()
        .toLowerCase();
    if (cType == 'discount') {
      return 'before_gst';
    }
    return 'after_gst';
  }

  static ({double beforeGst, double afterGst, String mode}) extractCouponSplitAmounts(
    Map<String, dynamic> order,
    double totalCouponAmount,
    String fallbackMode,
  ) {
    final total = round2(totalCouponAmount.clamp(0.0, double.infinity));
    if (total <= 0.0001) {
      return (beforeGst: 0.0, afterGst: 0.0, mode: fallbackMode);
    }
    final hasBefore = order['coupon_before_gst_amount'] != null;
    final hasAfter = order['coupon_after_gst_amount'] != null;
    if (hasBefore || hasAfter) {
      final b = round2(_parseDouble(order['coupon_before_gst_amount']).clamp(0.0, total));
      final a = round2(_parseDouble(order['coupon_after_gst_amount']).clamp(0.0, total));
      if ((b > 0 || a > 0) && ((b + a) - total).abs() <= 0.02) {
        final remA = round2((total - b).clamp(0.0, double.infinity));
        final resolvedMode = (b > 0 && remA > 0)
            ? 'mixed'
            : (b > 0 ? 'before_gst' : 'after_gst');
        return (beforeGst: b, afterGst: remA, mode: resolvedMode);
      }
    }
    final rawList = order['applied_coupons'] ?? order['coupon_details_list'];
    if (rawList is List && rawList.isNotEmpty) {
      var sumB = 0.0;
      var sumA = 0.0;
      for (final rawEntry in rawList) {
        if (rawEntry is! Map) continue;
        final m = Map<String, dynamic>.from(rawEntry);
        final amt = round2(
          _parseDouble(m['actual_discount_amount'] ?? m['coupon_discount_amount'])
              .clamp(0.0, double.infinity),
        );
        final rawMode = m['deduction_mode']?.toString().trim().toLowerCase();
        final cType = m['coupon_type']?.toString().trim().toLowerCase() ?? '';
        final dMode = (rawMode == 'before_gst' || rawMode == 'after_gst')
            ? rawMode!
            : (cType == 'discount' ? 'before_gst' : 'after_gst');
        if (dMode == 'before_gst') {
          sumB = round2(sumB + amt);
        } else {
          sumA = round2(sumA + amt);
        }
      }
      if (sumB > 0 || sumA > 0) {
        final cb = round2(sumB.clamp(0.0, total));
        final ca = round2((total - cb).clamp(0.0, double.infinity));
        final resolvedMode = (cb > 0 && ca > 0)
            ? 'mixed'
            : (cb > 0 ? 'before_gst' : 'after_gst');
        return (beforeGst: cb, afterGst: ca, mode: resolvedMode);
      }
    }
    if (fallbackMode == 'before_gst') {
      return (beforeGst: total, afterGst: 0.0, mode: 'before_gst');
    }
    return (beforeGst: 0.0, afterGst: total, mode: 'after_gst');
  }

  static ({double beforeGst, double afterGst}) splitCouponAmountProportional(
    double couponAmt,
    double origBefore,
    double origAfter,
    String fallbackMode,
  ) {
    final amt = round2(couponAmt.clamp(0.0, double.infinity));
    if (amt <= 0.0001) return (beforeGst: 0.0, afterGst: 0.0);
    final origTotal = round2(origBefore + origAfter);
    if (origTotal <= 0.0001) {
      return fallbackMode == 'before_gst'
          ? (beforeGst: amt, afterGst: 0.0)
          : (beforeGst: 0.0, afterGst: amt);
    }
    if (origAfter <= 0.0001) return (beforeGst: amt, afterGst: 0.0);
    if (origBefore <= 0.0001) return (beforeGst: 0.0, afterGst: amt);
    final b = round2((amt * (origBefore / origTotal)).clamp(0.0, amt));
    return (beforeGst: b, afterGst: round2((amt - b).clamp(0.0, double.infinity)));
  }

  static RefundSummaryValues extractOriginalSummary(
    Map<String, dynamic> order, {
    String? deductionMode,
  }) {
    final rawMode = deductionMode ?? resolveDeductionMode(order);
    final subtotal = round2(_parseDouble(order['subtotal']).clamp(0.0, double.infinity));
    final discount = round2(
      _parseDouble(order['discount_amount']).clamp(0.0, double.infinity),
    );
    final coupon = round2(
      _parseDouble(order['coupon_discount_amount']).clamp(0.0, double.infinity),
    );
    final split = extractCouponSplitAmounts(order, coupon, rawMode);
    final taxAmount = round2(
      _parseDouble(order['tax_amount']).clamp(0.0, double.infinity),
    );

    final taxableSubtotal = round2(
      (subtotal - discount - split.beforeGst).clamp(0.0, double.infinity),
    );

    final totalInclGst = round2(taxableSubtotal + taxAmount);
    final preRoundFallback = round2(
      (totalInclGst - split.afterGst).clamp(0.0, double.infinity),
    );

    final rawRo = round2(_parseDouble(order['round_off_amount']));
    final hasPay = order['payable_amount'] != null && _parseDouble(order['payable_amount']) > 0;
    final rawGrand = order['grand_total'];
    final payableAmount = hasPay
        ? round2(_parseDouble(order['payable_amount']).clamp(0.0, double.infinity))
        : (rawGrand != null
            ? round2(_parseDouble(rawGrand).clamp(0.0, double.infinity))
            : round2((preRoundFallback + rawRo).clamp(0.0, double.infinity)));

    final hasOrig = order['original_amount'] != null && _parseDouble(order['original_amount']) > 0;
    final originalAmount = hasOrig
        ? round2(_parseDouble(order['original_amount']).clamp(0.0, double.infinity))
        : (rawRo.abs() > 0.0001
            ? round2((payableAmount - rawRo).clamp(0.0, double.infinity))
            : preRoundFallback);

    final roundOffAmount =
        rawRo.abs() > 0.0001 ? rawRo : round2(payableAmount - originalAmount);

    return RefundSummaryValues(
      subtotal: subtotal,
      discountAmount: discount,
      couponAmount: coupon,
      taxableSubtotal: taxableSubtotal,
      taxAmount: taxAmount,
      totalInclGst: totalInclGst,
      originalAmount: originalAmount,
      roundOffAmount: roundOffAmount,
      payableAmount: payableAmount,
      finalTotal: payableAmount,
    );
  }

  static RefundSummaryValues computeRemainingAt({
    required RefundSummaryValues original,
    required double taxPercentage,
    required String deductionMode,
    double beforeGstCouponAmount = 0.0,
    double afterGstCouponAmount = 0.0,
    required double refundedSubtotal,
    bool isAllRefunded = false,
    bool roundOffEnabled = false,
    String roundOffType = 'Round Up',
    double roundOffValue = 0.05,
  }) {
    final s0 = original.subtotal;
    final d0 = original.discountAmount;
    final c0 = original.couponAmount;
    final clampedR = round2(refundedSubtotal).clamp(0.0, s0);

    if (isAllRefunded || s0 <= 0 || clampedR >= s0 - 0.001) {
      return RefundSummaryValues.zero;
    }

    if (clampedR <= 0.0001) {
      return original;
    }

    final ratio = clampedR / s0;
    final remSubtotal = round2((s0 - clampedR).clamp(0.0, double.infinity));

    final discReductionCum = d0 > 0 ? round2(ratio * d0) : 0.0;
    final remDiscount = round2((d0 - discReductionCum).clamp(0.0, double.infinity));

    final couponReductionCum = c0 > 0 ? round2(ratio * c0) : 0.0;
    final remCoupon = round2((c0 - couponReductionCum).clamp(0.0, double.infinity));
    final effOrigBefore = (beforeGstCouponAmount == 0.0 && afterGstCouponAmount == 0.0)
        ? (deductionMode == 'before_gst' ? c0 : 0.0)
        : beforeGstCouponAmount;
    final effOrigAfter = (beforeGstCouponAmount == 0.0 && afterGstCouponAmount == 0.0)
        ? (deductionMode == 'before_gst' ? 0.0 : c0)
        : afterGstCouponAmount;
    final remSplit = splitCouponAmountProportional(
      remCoupon,
      effOrigBefore,
      effOrigAfter,
      deductionMode,
    );

    final remTaxable = round2(
      (remSubtotal - remDiscount - remSplit.beforeGst).clamp(0.0, double.infinity),
    );
    final remTax = round2(remTaxable * (taxPercentage / 100.0));
    final remTotalInclGst = round2(remTaxable + remTax);
    final remPreRound = round2(
      (remTotalInclGst - remSplit.afterGst).clamp(0.0, double.infinity),
    );
    final ro = applyRoundOff(
      remPreRound,
      enabled: roundOffEnabled,
      type: roundOffType,
      value: roundOffValue,
    );

    return RefundSummaryValues(
      subtotal: remSubtotal,
      discountAmount: remDiscount,
      couponAmount: remCoupon,
      taxableSubtotal: remTaxable,
      taxAmount: remTax,
      totalInclGst: remTotalInclGst,
      originalAmount: ro.originalAmount,
      roundOffAmount: ro.roundOffAmount,
      payableAmount: ro.payableAmount,
      finalTotal: ro.payableAmount,
    );
  }

  static RefundSummaryValues _diff(
    RefundSummaryValues higher,
    RefundSummaryValues lower,
  ) {
    return RefundSummaryValues(
      subtotal: round2(higher.subtotal - lower.subtotal),
      discountAmount: round2(higher.discountAmount - lower.discountAmount),
      couponAmount: round2(higher.couponAmount - lower.couponAmount),
      taxableSubtotal: round2(higher.taxableSubtotal - lower.taxableSubtotal),
      taxAmount: round2(higher.taxAmount - lower.taxAmount),
      totalInclGst: round2(higher.totalInclGst - lower.totalInclGst),
      originalAmount: round2(higher.originalAmount - lower.originalAmount),
      roundOffAmount: round2(higher.roundOffAmount - lower.roundOffAmount),
      payableAmount: round2(higher.payableAmount - lower.payableAmount),
      finalTotal: round2(higher.finalTotal - lower.finalTotal),
    );
  }

  static List<OrderTaxBreakdownItem> scaleTaxBreakdownProportional(
    List<OrderTaxBreakdownItem> baseBreakdown,
    double ratio, {
    double? targetSumOverride,
  }) {
    if (baseBreakdown.isEmpty) return const [];
    final totalBase = round2(
      baseBreakdown.fold<double>(0.0, (s, c) => s + c.taxAmount),
    );
    final rawTarget = targetSumOverride != null
        ? round2(targetSumOverride.clamp(0.0, double.infinity))
        : round2((totalBase * ratio).clamp(0.0, double.infinity));
    if (rawTarget <= 0 || totalBase <= 0) {
      return baseBreakdown.map((c) => c.copyWith(taxAmount: 0.0)).toList();
    }

    final targetPaise = (rawTarget * 100).round();
    final weightPaise = baseBreakdown
        .map((c) => (round2(c.taxAmount) * 100).round().clamp(0, 1 << 60))
        .toList();
    final totalWeight = weightPaise.fold<int>(0, (s, v) => s + v);
    if (totalWeight <= 0) {
      return baseBreakdown.map((c) => c.copyWith(taxAmount: 0.0)).toList();
    }

    final floors = List<int>.filled(baseBreakdown.length, 0);
    final rems = List<int>.filled(baseBreakdown.length, 0);
    var used = 0;
    for (var i = 0; i < baseBreakdown.length; i++) {
      final prod = targetPaise * weightPaise[i];
      final fl = prod ~/ totalWeight;
      floors[i] = fl;
      rems[i] = prod % totalWeight;
      used += fl;
    }
    final leftover = targetPaise - used;
    if (leftover > 0) {
      final order = List<int>.generate(baseBreakdown.length, (i) => i)
        ..sort((a, b) => rems[b] != rems[a] ? rems[b] - rems[a] : a - b);
      for (var k = 0; k < leftover && k < order.length; k++) {
        floors[order[k]] += 1;
      }
    }
    return List<OrderTaxBreakdownItem>.generate(
      baseBreakdown.length,
      (idx) => baseBreakdown[idx].copyWith(taxAmount: round2(floors[idx] / 100.0)),
    );
  }

  static List<OrderTaxBreakdownItem> subtractTaxBreakdowns(
    List<OrderTaxBreakdownItem> higher,
    List<OrderTaxBreakdownItem> lower,
  ) {
    final lowerMap = <String, double>{};
    for (final item in lower) {
      final key = item.componentKey;
      lowerMap[key] = (lowerMap[key] ?? 0.0) + item.taxAmount;
    }
    return higher.map((item) {
      final sub = round2(lowerMap[item.componentKey] ?? 0.0);
      return item.copyWith(
        taxAmount: round2((item.taxAmount - sub).clamp(0.0, double.infinity)),
      );
    }).toList();
  }

  static _MultiTaxRefundResult? _computeMultiTaxRefundDetails({
    required Map<String, dynamic> order,
    required RefundSummaryValues original,
    required bool prevAlreadyAllRefunded,
    required bool nowAllRefunded,
    required RefundSummaryValues previousRemaining,
    required RefundSummaryValues newRemainingBase,
    List<Map<String, dynamic>>? refundItems,
    List<dynamic>? orderItemsOverride,
  }) {
    final origBreakdown = OrderTaxBreakdownItem.parseList(order['tax_breakdown']);
    if (origBreakdown.isEmpty) return null;

    final storedPrevRef =
        OrderTaxBreakdownItem.parseList(order['refunded_tax_breakdown']);
    final List<OrderTaxBreakdownItem> alreadyRefundedBreakdown;
    if (storedPrevRef.isNotEmpty) {
      final prevMap = <String, double>{
        for (final x in storedPrevRef) x.componentKey: x.taxAmount,
      };
      alreadyRefundedBreakdown = origBreakdown
          .map(
            (orig) => orig.copyWith(
              taxAmount: round2(prevMap[orig.componentKey] ?? 0.0)
                  .clamp(0.0, orig.taxAmount),
            ),
          )
          .toList();
    } else if (prevAlreadyAllRefunded) {
      alreadyRefundedBreakdown = List<OrderTaxBreakdownItem>.from(origBreakdown);
    } else {
      final prevRefTaxTotal =
          round2(_parseDouble(order['refunded_tax_amount'])).clamp(0.0, original.taxAmount);
      alreadyRefundedBreakdown = prevRefTaxTotal > 0
          ? scaleTaxBreakdownProportional(
              origBreakdown,
              0.0,
              targetSumOverride: prevRefTaxTotal,
            )
          : origBreakdown.map((orig) => orig.copyWith(taxAmount: 0.0)).toList();
    }

    final prevRemainingBreakdown =
        subtractTaxBreakdowns(origBreakdown, alreadyRefundedBreakdown);
    final prevRemTaxSum = round2(
      prevRemainingBreakdown.fold<double>(0.0, (s, c) => s + c.taxAmount),
    );

    final reqItems = refundItems ?? const [];
    final rawOrderItems = orderItemsOverride ??
        (order['items'] is List ? order['items'] as List : const []);
    final hasProductWiseSnapshot = origBreakdown.any(
          (x) => x.taxSource == 'product_wise',
        ) ||
        rawOrderItems.any((rawOi) {
          if (rawOi is! Map) return false;
          final dynamic snap = rawOi['tax_breakdown'];
          if (snap is Map) {
            if (snap['source'] == 'product_wise' ||
                snap['product_tax_enabled'] == true) {
              return true;
            }
            if (snap['taxes'] is List) {
              return (snap['taxes'] as List).any(
                (t) => t is Map && t['tax_source'] == 'product_wise',
              );
            }
          } else if (snap is String && snap.trim().startsWith('{')) {
            final dec = jsonDecodeIfPossible(snap);
            if (dec is Map) {
              if (dec['source'] == 'product_wise' ||
                  dec['product_tax_enabled'] == true) {
                return true;
              }
              if (dec['taxes'] is List) {
                return (dec['taxes'] as List).any(
                  (t) => t is Map && t['tax_source'] == 'product_wise',
                );
              }
            }
          }
          return false;
        });

    final hasHeterogeneousItems = () {
      if (origBreakdown.isEmpty || rawOrderItems.isEmpty) return false;
      final origKeys = origBreakdown.map((x) => x.componentKey).toSet();
      for (final rawOi in rawOrderItems) {
        if (rawOi is! Map) continue;
        final snap = rawOi['tax_breakdown'];
        if (snap == null) continue;
        List<OrderTaxBreakdownItem> sTaxes = const [];
        if (snap is Map && snap['taxes'] is List) {
          sTaxes = OrderTaxBreakdownItem.parseList(snap['taxes']);
        } else if (snap is List || snap is String) {
          if (snap is String && snap.trim().startsWith('{')) {
            final dec = jsonDecodeIfPossible(snap);
            if (dec is Map) {
              sTaxes = tax_model.ItemTaxBreakdown.fromJson(
                Map<String, dynamic>.from(dec),
              ).taxes;
            }
          } else {
            sTaxes = OrderTaxBreakdownItem.parseList(snap);
          }
        }
        if (sTaxes.isEmpty) continue;
        final itemKeys = sTaxes.map((t) => t.componentKey).toSet();
        if (itemKeys.length != origKeys.length ||
            !itemKeys.containsAll(origKeys)) {
          return true;
        }
      }
      return false;
    }();

    if ((hasProductWiseSnapshot || hasHeterogeneousItems) &&
        reqItems.isNotEmpty &&
        rawOrderItems.isNotEmpty) {
      final orderItemById = <int, Map<String, dynamic>>{};
      for (final rawOi in rawOrderItems) {
        if (rawOi is Map && rawOi['id'] != null) {
          final id = int.tryParse(rawOi['id'].toString());
          if (id != null) {
            orderItemById[id] = Map<String, dynamic>.from(rawOi);
          }
        }
      }

      final accumCurrentByKey = <String, double>{};
      var allReqHaveSnapshot = true;
      var processedAnyItem = false;

      for (final ri in reqItems) {
        final oiId = int.tryParse('${ri['order_item_id'] ?? ri['id'] ?? ''}');
        final refQty =
            int.tryParse('${ri['refund_quantity'] ?? ri['refund_qty'] ?? ri['quantity'] ?? 0}') ??
                0;
        if (oiId == null || oiId <= 0 || refQty <= 0) continue;
        final oi = orderItemById[oiId];
        if (oi == null || oi['tax_breakdown'] == null) {
          allReqHaveSnapshot = false;
          break;
        }
        final dynamic rawSnap = oi['tax_breakdown'];
        List<OrderTaxBreakdownItem>? snapTaxes;
        if (rawSnap is Map && rawSnap['taxes'] is List) {
          snapTaxes = OrderTaxBreakdownItem.parseList(rawSnap['taxes']);
        } else if (rawSnap is List || rawSnap is String) {
          final parsedList = OrderTaxBreakdownItem.parseList(rawSnap);
          snapTaxes = parsedList.isNotEmpty ? parsedList : null;
          if (rawSnap is String && rawSnap.trim().startsWith('{')) {
            // Item snapshot JSON object; parse via ItemTaxBreakdown if valid.
            snapTaxes = tax_model.ItemTaxBreakdown.fromJson(
              Map<String, dynamic>.from(
                (jsonDecodeIfPossible(rawSnap) as Map?) ?? const {},
              ),
            ).taxes;
          }
        }
        if (snapTaxes == null) {
          allReqHaveSnapshot = false;
          break;
        }

        final origQty = (int.tryParse('${oi['quantity'] ?? 1}') ?? 1).clamp(1, 1 << 30);
        final alreadyRefQty = (int.tryParse('${oi['refunded_quantity'] ?? 0}') ?? 0)
            .clamp(0, origQty);
        final remainingQtyBefore = (origQty - alreadyRefQty).clamp(0, origQty);
        final clampedQty = refQty.clamp(0, remainingQtyBefore);
        if (clampedQty <= 0) continue;
        processedAnyItem = true;

        final prevItemRef =
            OrderTaxBreakdownItem.parseList(oi['refunded_tax_breakdown']);
        final prevItemRefMap = <String, double>{
          for (final p in prevItemRef) p.componentKey: p.taxAmount,
        };
        final isFinalItemUnits = clampedQty >= remainingQtyBefore;

        for (final t in snapTaxes) {
          final key = t.componentKey;
          final origItemTaxAmt = round2(t.taxAmount.clamp(0.0, double.infinity));
          final prevItemTaxAmt =
              round2(prevItemRefMap[key] ?? 0.0).clamp(0.0, origItemTaxAmt);
          final remItemTaxAmt =
              round2((origItemTaxAmt - prevItemTaxAmt).clamp(0.0, double.infinity));
          final refAmt = isFinalItemUnits
              ? remItemTaxAmt
              : round2((origItemTaxAmt * clampedQty) / origQty)
                  .clamp(0.0, remItemTaxAmt);
          accumCurrentByKey[key] = round2((accumCurrentByKey[key] ?? 0.0) + refAmt);
        }
      }

      if (allReqHaveSnapshot && processedAnyItem) {
        final currentReductionBreakdown = List<OrderTaxBreakdownItem>.generate(
          origBreakdown.length,
          (idx) {
            final orig = origBreakdown[idx];
            final remCap = prevRemainingBreakdown[idx].taxAmount;
            final val =
                round2(accumCurrentByKey[orig.componentKey] ?? 0.0).clamp(0.0, remCap);
            return orig.copyWith(taxAmount: val);
          },
        );
        final curTaxSum = round2(
          currentReductionBreakdown.fold<double>(0.0, (s, c) => s + c.taxAmount),
        );
        final newRemainingBreakdown =
            subtractTaxBreakdowns(prevRemainingBreakdown, currentReductionBreakdown);
        final remTaxSum = round2(
          newRemainingBreakdown.fold<double>(0.0, (s, c) => s + c.taxAmount),
        );
        final cumulativeBreakdown = List<OrderTaxBreakdownItem>.generate(
          origBreakdown.length,
          (idx) => origBreakdown[idx].copyWith(
            taxAmount: round2(
              alreadyRefundedBreakdown[idx].taxAmount +
                  currentReductionBreakdown[idx].taxAmount,
            ),
          ),
        );

        return _MultiTaxRefundResult(
          origBreakdown: origBreakdown,
          alreadyRefundedBreakdown: alreadyRefundedBreakdown,
          prevRemainingBreakdown: prevRemainingBreakdown,
          currentReductionBreakdown: currentReductionBreakdown,
          newRemainingBreakdown: newRemainingBreakdown,
          cumulativeBreakdown: cumulativeBreakdown,
          prevRemTaxSum: prevRemTaxSum,
          curTaxSum: curTaxSum,
          remTaxSum: remTaxSum,
        );
      }
    }

    final newRemainingBreakdown = nowAllRefunded
        ? origBreakdown.map((orig) => orig.copyWith(taxAmount: 0.0)).toList()
        : (previousRemaining.subtotal > 0 &&
                newRemainingBase.subtotal < previousRemaining.subtotal)
            ? scaleTaxBreakdownProportional(
                prevRemainingBreakdown,
                newRemainingBase.subtotal / previousRemaining.subtotal,
              )
            : prevRemainingBreakdown.toList();

    final currentReductionBreakdown =
        subtractTaxBreakdowns(prevRemainingBreakdown, newRemainingBreakdown);
    final cumulativeBreakdown =
        subtractTaxBreakdowns(origBreakdown, newRemainingBreakdown);
    final remTaxSum = round2(
      newRemainingBreakdown.fold<double>(0.0, (s, c) => s + c.taxAmount),
    );
    final curTaxSum = round2(
      currentReductionBreakdown.fold<double>(0.0, (s, c) => s + c.taxAmount),
    );

    return _MultiTaxRefundResult(
      origBreakdown: origBreakdown,
      alreadyRefundedBreakdown: alreadyRefundedBreakdown,
      prevRemainingBreakdown: prevRemainingBreakdown,
      currentReductionBreakdown: currentReductionBreakdown,
      newRemainingBreakdown: newRemainingBreakdown,
      cumulativeBreakdown: cumulativeBreakdown,
      prevRemTaxSum: prevRemTaxSum,
      curTaxSum: curTaxSum,
      remTaxSum: remTaxSum,
    );
  }

  static dynamic jsonDecodeIfPossible(String raw) {
    try {
      return jsonDecode(raw);
    } catch (_) {
      return null;
    }
  }

  static RefundSummaryValues _rebuildSummaryWithTax(
    RefundSummaryValues baseSum,
    double taxAmt,
    String deductionMode, {
    double beforeGstCouponAmount = 0.0,
    double afterGstCouponAmount = 0.0,
    bool isZero = false,
    bool roundOffEnabled = false,
    String roundOffType = 'Round Up',
    double roundOffValue = 0.05,
  }) {
    if (isZero) return RefundSummaryValues.zero;
    final inclGst = round2(baseSum.taxableSubtotal + taxAmt);
    final split = splitCouponAmountProportional(
      baseSum.couponAmount,
      beforeGstCouponAmount,
      afterGstCouponAmount,
      deductionMode,
    );
    final preRo = round2((inclGst - split.afterGst).clamp(0.0, double.infinity));
    final ro = applyRoundOff(
      preRo,
      enabled: roundOffEnabled,
      type: roundOffType,
      value: roundOffValue,
    );
    return RefundSummaryValues(
      subtotal: baseSum.subtotal,
      discountAmount: baseSum.discountAmount,
      couponAmount: baseSum.couponAmount,
      taxableSubtotal: baseSum.taxableSubtotal,
      taxAmount: round2(taxAmt),
      totalInclGst: inclGst,
      originalAmount: ro.originalAmount,
      roundOffAmount: ro.roundOffAmount,
      payableAmount: ro.payableAmount,
      finalTotal: ro.payableAmount,
    );
  }

  static RefundCalculationSnapshot computeSnapshot(
    Map<String, dynamic> order, {
    double currentRefundSubtotal = 0.0,
    bool isAllRefunded = false,
    List<Map<String, dynamic>>? refundItems,
    List<dynamic>? orderItems,
    bool? fallbackRoundOffEnabled,
    String? fallbackRoundOffType,
    double? fallbackRoundOffValue,
  }) {
    final deductionMode = resolveDeductionMode(order);
    final taxPct = round2(
      _parseDouble(order['tax_percentage']).clamp(0.0, double.infinity),
    );
    final original = extractOriginalSummary(order, deductionMode: deductionMode);
    final roCfg = resolveOrderRoundOffSettings(
      order,
      fallbackEnabled: fallbackRoundOffEnabled,
      fallbackType: fallbackRoundOffType,
      fallbackValue: fallbackRoundOffValue,
    );

    final prevRefSub = round2(
      _parseDouble(order['refunded_subtotal']).clamp(0.0, original.subtotal),
    );
    final prevAlreadyAllRefunded =
        order['refund_status'] == 'Fully Refunded' ||
        (original.subtotal > 0 && prevRefSub >= original.subtotal - 0.001);

    final origCouponSplit = extractCouponSplitAmounts(order, original.couponAmount, deductionMode);
    final effDeductionMode = origCouponSplit.mode;
    final origBeforeCoupon = origCouponSplit.beforeGst;
    final origAfterCoupon = origCouponSplit.afterGst;

    var formulaPrevRemaining = computeRemainingAt(
      original: original,
      taxPercentage: taxPct,
      deductionMode: effDeductionMode,
      beforeGstCouponAmount: origBeforeCoupon,
      afterGstCouponAmount: origAfterCoupon,
      refundedSubtotal: prevRefSub,
      isAllRefunded: prevAlreadyAllRefunded,
      roundOffEnabled: roCfg.enabled,
      roundOffType: roCfg.type,
      roundOffValue: roCfg.value,
    );

    final prevStoredTotal = _parseDouble(
      order['total_refunded_amount'] ?? order['refunded_amount'],
    );
    final hasPrevRefund = prevRefSub > 0.001 || prevStoredTotal > 0.001;

    final prevStoredDisc = round2(
      _parseDouble(order['refunded_discount_amount'])
          .clamp(0.0, original.discountAmount),
    );
    final prevStoredCoup = round2(
      _parseDouble(order['refunded_coupon_amount'])
          .clamp(0.0, original.couponAmount),
    );
    final prevStoredTax = round2(
      _parseDouble(order['refunded_tax_amount']).clamp(0.0, original.taxAmount),
    );
    final prevStoredFinal = round2(
      prevStoredTotal.clamp(0.0, original.finalTotal),
    );

    final curSub = round2(currentRefundSubtotal.clamp(0.0, double.infinity));
    final cumulativeSubtotal = round2(
      (prevRefSub + curSub).clamp(0.0, original.subtotal),
    );
    final nowAllRefunded =
        isAllRefunded ||
        prevAlreadyAllRefunded ||
        (original.subtotal > 0 && cumulativeSubtotal >= original.subtotal - 0.001);

    final prelimNewRemaining = (curSub <= 0.0001 && !isAllRefunded)
        ? formulaPrevRemaining
        : computeRemainingAt(
            original: original,
            taxPercentage: taxPct,
            deductionMode: effDeductionMode,
            beforeGstCouponAmount: origBeforeCoupon,
            afterGstCouponAmount: origAfterCoupon,
            refundedSubtotal: cumulativeSubtotal,
            isAllRefunded: nowAllRefunded,
            roundOffEnabled: roCfg.enabled,
            roundOffType: roCfg.type,
            roundOffValue: roCfg.value,
          );

    final multiTax = _computeMultiTaxRefundDetails(
      order: order,
      original: original,
      prevAlreadyAllRefunded: prevAlreadyAllRefunded,
      nowAllRefunded: nowAllRefunded,
      previousRemaining: formulaPrevRemaining,
      newRemainingBase: prelimNewRemaining,
      refundItems: refundItems,
      orderItemsOverride: orderItems,
    );

    if (multiTax != null && !prevAlreadyAllRefunded) {
      formulaPrevRemaining = prevRefSub <= 0.0001
          ? original
          : _rebuildSummaryWithTax(
              formulaPrevRemaining,
              multiTax.prevRemTaxSum,
              effDeductionMode,
              beforeGstCouponAmount: origBeforeCoupon,
              afterGstCouponAmount: origAfterCoupon,
              roundOffEnabled: roCfg.enabled,
              roundOffType: roCfg.type,
              roundOffValue: roCfg.value,
            );
    }

    final formulaPrevCum = _diff(original, formulaPrevRemaining);
    final storedMatchesFormula = !hasPrevRefund ||
        ((prevStoredFinal - formulaPrevCum.finalTotal).abs() <= 0.02 &&
            (prevStoredCoup - formulaPrevCum.couponAmount).abs() <= 0.02);

    final RefundSummaryValues previousRemaining;
    if (storedMatchesFormula) {
      previousRemaining = formulaPrevRemaining;
    } else if (prevAlreadyAllRefunded) {
      previousRemaining = RefundSummaryValues.zero;
    } else {
      final remSub = round2(
        (original.subtotal - prevRefSub).clamp(0.0, double.infinity),
      );
      final remDisc = round2(
        (original.discountAmount - prevStoredDisc).clamp(0.0, double.infinity),
      );
      final remCoup = round2(
        (original.couponAmount - prevStoredCoup).clamp(0.0, double.infinity),
      );
      final remCoupSplit = splitCouponAmountProportional(
        remCoup,
        origBeforeCoupon,
        origAfterCoupon,
        effDeductionMode,
      );
      final remTax = multiTax != null
          ? multiTax.prevRemTaxSum
          : round2(
              (original.taxAmount - prevStoredTax).clamp(0.0, double.infinity),
            );
      final remTaxable = round2(
        (remSub - remDisc - remCoupSplit.beforeGst).clamp(0.0, double.infinity),
      );
      final remInclGst = round2(remTaxable + remTax);
      final remPreRo = round2(
        (remInclGst - remCoupSplit.afterGst).clamp(0.0, double.infinity),
      );
      final remRo = applyRoundOff(
        remPreRo,
        enabled: roCfg.enabled,
        type: roCfg.type,
        value: roCfg.value,
      );
      final remFinalFallback = round2(
        (original.finalTotal - prevStoredFinal).clamp(0.0, double.infinity),
      );
      previousRemaining = RefundSummaryValues(
        subtotal: remSub,
        discountAmount: remDisc,
        couponAmount: remCoup,
        taxableSubtotal: remTaxable,
        taxAmount: remTax,
        totalInclGst: remInclGst,
        originalAmount: remRo.originalAmount,
        roundOffAmount: roCfg.enabled ? remRo.roundOffAmount : 0.0,
        payableAmount: roCfg.enabled ? remRo.payableAmount : remFinalFallback,
        finalTotal: roCfg.enabled ? remRo.payableAmount : remFinalFallback,
      );
    }

    final alreadyRefunded = _diff(original, previousRemaining);

    final RefundSummaryValues effectiveNewRemaining;
    if (curSub <= 0.0001 && !isAllRefunded) {
      effectiveNewRemaining = previousRemaining;
    } else if (multiTax != null) {
      effectiveNewRemaining = nowAllRefunded
          ? RefundSummaryValues.zero
          : _rebuildSummaryWithTax(
              prelimNewRemaining,
              multiTax.remTaxSum,
              effDeductionMode,
              beforeGstCouponAmount: origBeforeCoupon,
              afterGstCouponAmount: origAfterCoupon,
              roundOffEnabled: roCfg.enabled,
              roundOffType: roCfg.type,
              roundOffValue: roCfg.value,
            );
    } else {
      effectiveNewRemaining = prelimNewRemaining;
    }

    final effectiveCumulativeRefunded = _diff(original, effectiveNewRemaining);

    final currentReduction = (curSub <= 0.0001 && !isAllRefunded)
        ? RefundSummaryValues.zero
        : RefundSummaryValues(
            subtotal: round2(
              (previousRemaining.subtotal - effectiveNewRemaining.subtotal)
                  .clamp(0.0, double.infinity),
            ),
            discountAmount: round2(
              (previousRemaining.discountAmount -
                      effectiveNewRemaining.discountAmount)
                  .clamp(0.0, double.infinity),
            ),
            couponAmount: round2(
              (previousRemaining.couponAmount -
                      effectiveNewRemaining.couponAmount)
                  .clamp(0.0, double.infinity),
            ),
            taxableSubtotal: round2(
              (previousRemaining.taxableSubtotal -
                      effectiveNewRemaining.taxableSubtotal)
                  .clamp(0.0, double.infinity),
            ),
            taxAmount: round2(
              (previousRemaining.taxAmount - effectiveNewRemaining.taxAmount)
                  .clamp(0.0, double.infinity),
            ),
            totalInclGst: round2(
              (previousRemaining.totalInclGst -
                      effectiveNewRemaining.totalInclGst)
                  .clamp(0.0, double.infinity),
            ),
            originalAmount: round2(
              (previousRemaining.originalAmount -
                      effectiveNewRemaining.originalAmount)
                  .clamp(0.0, double.infinity),
            ),
            roundOffAmount: round2(
              previousRemaining.roundOffAmount -
                  effectiveNewRemaining.roundOffAmount,
            ),
            payableAmount: round2(
              (previousRemaining.payableAmount -
                      effectiveNewRemaining.payableAmount)
                  .clamp(0.0, double.infinity),
            ),
            finalTotal: round2(
              (previousRemaining.payableAmount -
                      effectiveNewRemaining.payableAmount)
                  .clamp(0.0, double.infinity),
            ),
          );

    return RefundCalculationSnapshot(
      deductionMode: deductionMode,
      taxPercentage: taxPct,
      roundOffEnabled: roCfg.enabled,
      roundOffType: roCfg.enabled ? roCfg.type : null,
      roundOffValue: roCfg.value,
      original: original,
      alreadyRefunded: alreadyRefunded,
      previousRemaining: previousRemaining,
      currentReduction: currentReduction,
      newRemaining: effectiveNewRemaining,
      cumulativeRefunded: effectiveCumulativeRefunded,
      originalTaxBreakdown: multiTax?.origBreakdown ?? const [],
      alreadyRefundedTaxBreakdown: multiTax?.alreadyRefundedBreakdown ?? const [],
      previousRemainingTaxBreakdown: multiTax?.prevRemainingBreakdown ?? const [],
      currentReductionTaxBreakdown: multiTax == null
          ? const []
          : ((curSub <= 0.0001 && !isAllRefunded)
              ? multiTax.origBreakdown
                  .map((orig) => orig.copyWith(taxAmount: 0.0))
                  .toList()
              : multiTax.currentReductionBreakdown),
      newRemainingTaxBreakdown: multiTax == null
          ? const []
          : ((curSub <= 0.0001 && !isAllRefunded)
              ? multiTax.prevRemainingBreakdown
              : multiTax.newRemainingBreakdown),
      cumulativeRefundedTaxBreakdown: multiTax == null
          ? const []
          : ((curSub <= 0.0001 && !isAllRefunded)
              ? multiTax.alreadyRefundedBreakdown
              : multiTax.cumulativeBreakdown),
    );
  }

  static bool isCreditsPaymentMethod(String? method) {
    final m = (method ?? '').trim().toLowerCase();
    return m == 'credits' ||
        m == 'credit' ||
        m == 'customer credits' ||
        m == 'credit balance';
  }

  static bool isPointsPaymentMethod(String? method) {
    final m = (method ?? '').trim().toLowerCase();
    return m == 'points' ||
        m == 'point' ||
        m == 'customer points' ||
        m == 'loyalty points';
  }

  static bool isCashPaymentMethod(String? method) {
    return (method ?? '').trim().toLowerCase() == 'cash';
  }

  static String normalizePaymentMethodName(String? method) {
    final raw = (method ?? '').trim();
    if (raw.isEmpty) return 'Cash';
    if (isCreditsPaymentMethod(raw)) return 'Credits';
    if (isPointsPaymentMethod(raw)) return 'Points';
    if (isCashPaymentMethod(raw)) return 'Cash';
    return raw;
  }

  static String mapSourceMethodToRefundMethod(String? sourceMethod) {
    final norm = normalizePaymentMethodName(sourceMethod);
    if (norm == 'Credits' || norm == 'Points') {
      return 'Credits';
    }
    return norm;
  }

  static List<Map<String, dynamic>> extractOriginalPaymentLines(
      Map<String, dynamic> order) {
    final lines = <Map<String, dynamic>>[];

    void parseList(dynamic raw) {
      dynamic decoded = raw;
      if (decoded is String && decoded.trim().isNotEmpty) {
        try {
          decoded = jsonDecode(decoded);
        } catch (_) {
          decoded = null;
        }
      }
      if (decoded is! List) return;
      for (final item in decoded) {
        if (item is! Map) continue;
        final amt = round2(AppConstants.parseDouble(item['amount']));
        if (amt <= 0) continue;
        final m = normalizePaymentMethodName(
          item['payment_method']?.toString() ??
              item['method']?.toString() ??
              'Cash',
        );
        lines.add({'payment_method': m, 'amount': amt});
      }
    }

    parseList(order['original_payments']);
    if (lines.isEmpty) parseList(order['order_payments']);
    if (lines.isEmpty) parseList(order['split_payments']);

    if (lines.isEmpty) {
      final single = normalizePaymentMethodName(order['payment_method']?.toString());
      final payable = round2(
        AppConstants.parseDouble(order['payable_amount']) > 0
            ? AppConstants.parseDouble(order['payable_amount'])
            : AppConstants.parseDouble(order['grand_total']),
      );
      lines.add({
        'payment_method': single == 'Split' ? 'Cash' : single,
        'amount': payable > 0 ? payable : 0.0,
      });
    }

    return lines;
  }

  static Map<String, double> extractPriorRefundsByMethod(
      Map<String, dynamic> order) {
    final map = <String, double>{};

    final rawAlready = order['already_refunded_by_method'];
    if (rawAlready is Map && rawAlready.isNotEmpty) {
      rawAlready.forEach((k, v) {
        final key = normalizePaymentMethodName(k.toString()).toLowerCase();
        final amt = round2(AppConstants.parseDouble(v));
        if (amt > 0) map[key] = round2((map[key] ?? 0.0) + amt);
      });
      return map;
    }

    final rawDestTotals = order['refund_destination_totals'];
    if (rawDestTotals is List && rawDestTotals.isNotEmpty) {
      for (final item in rawDestTotals) {
        if (item is! Map) continue;
        final key = normalizePaymentMethodName(
                item['refund_method']?.toString() ?? item['method']?.toString())
            .toLowerCase();
        final amt = round2(AppConstants.parseDouble(item['amount']));
        if (amt > 0) map[key] = round2((map[key] ?? 0.0) + amt);
      }
      if (map.isNotEmpty) return map;
    }

    final prevRefunds =
        order['previous_refunds'] as List? ?? order['refunds'] as List? ?? const [];
    for (final r in prevRefunds) {
      if (r is! Map) continue;
      if ((r['refund_status']?.toString() ?? 'Completed') == 'Cancelled') continue;
      dynamic bk = r['refund_breakdown'];
      if (bk is String && bk.trim().isNotEmpty) {
        try {
          bk = jsonDecode(bk);
        } catch (_) {
          bk = null;
        }
      }
      if (bk is Map && bk['destinations'] is List && (bk['destinations'] as List).isNotEmpty) {
        for (final d in bk['destinations'] as List) {
          if (d is! Map) continue;
          final key = normalizePaymentMethodName(
                  d['refund_method']?.toString() ?? d['method']?.toString())
              .toLowerCase();
          final amt = round2(AppConstants.parseDouble(d['amount']));
          if (amt > 0) map[key] = round2((map[key] ?? 0.0) + amt);
        }
      } else {
        final legacyDest = mapSourceMethodToRefundMethod(
            r['refund_payment_method']?.toString() ?? 'Cash');
        final key = legacyDest.toLowerCase();
        final amt = round2(AppConstants.parseDouble(r['refund_total_amount']));
        if (amt > 0) map[key] = round2((map[key] ?? 0.0) + amt);
      }
    }
    return map;
  }

  /// Computes live proportional refund destination allocations mirroring backend `refundPaymentAllocator.js`.
  static RefundDestinationPlan allocateRefundDestinations({
    required Map<String, dynamic> order,
    required double currentRefundTotal,
    required bool isAllRefunded,
    String? selectedStandardMethod,
  }) {
    final origLines = extractOriginalPaymentLines(order);
    final destMap = <String, Map<String, dynamic>>{};
    final destOrder = <Map<String, dynamic>>[];

    for (final l in origLines) {
      final src = normalizePaymentMethodName(l['payment_method']?.toString());
      final dest = mapSourceMethodToRefundMethod(src);
      final key = dest.toLowerCase();
      final amt = round2(AppConstants.parseDouble(l['amount']));
      if (!destMap.containsKey(key)) {
        final entry = <String, dynamic>{
          'refund_method': dest,
          'original_amount': 0.0,
          'sources': <String>[],
        };
        destMap[key] = entry;
        destOrder.add(entry);
      }
      final bucket = destMap[key]!;
      bucket['original_amount'] = round2((bucket['original_amount'] as double) + amt);
      final sources = bucket['sources'] as List<String>;
      if (!sources.contains(src)) sources.add(src);
    }

    final hasLoyalty = origLines.any((l) {
      final m = l['payment_method']?.toString();
      return isCreditsPaymentMethod(m) || isPointsPaymentMethod(m);
    });
    final allToCredits = destOrder.length == 1 &&
        (destOrder.first['refund_method'] as String).toLowerCase() == 'credits';

    final String mode;
    if (hasLoyalty && allToCredits) {
      mode = 'credits_only';
    } else if (destOrder.length > 1) {
      mode = 'forced_split';
    } else {
      mode = 'standard';
    }

    final origTotalPaid = round2(
      destOrder.fold<double>(0.0, (s, d) => s + (d['original_amount'] as double)),
    );
    final priorMap = extractPriorRefundsByMethod(order);
    final priorTotalRefunded = round2(
      AppConstants.parseDouble(order['total_refunded_amount']) > 0
          ? AppConstants.parseDouble(order['total_refunded_amount'])
          : priorMap.values.fold<double>(0.0, (s, v) => s + v),
    );
    final refundAmt = round2(currentRefundTotal.clamp(0.0, double.infinity));

    final preview = <RefundPaymentDestinationAllocation>[];

    if (mode == 'standard') {
      final chosen = normalizePaymentMethodName(
        (selectedStandardMethod != null && selectedStandardMethod.trim().isNotEmpty)
            ? selectedStandardMethod
            : (destOrder.isNotEmpty ? destOrder.first['refund_method'] as String : 'Cash'),
      );
      final src = origLines.isNotEmpty
          ? (origLines.first['payment_method']?.toString() ?? chosen)
          : chosen;
      preview.add(
        RefundPaymentDestinationAllocation(
          refundMethod: chosen,
          sourcePaymentMethod: src,
          originalAmount: origTotalPaid,
          alreadyRefunded: priorTotalRefunded,
          amount: refundAmt,
        ),
      );
    } else if (mode == 'credits_only') {
      final d = destOrder.isNotEmpty
          ? destOrder.first
          : <String, dynamic>{
              'refund_method': 'Credits',
              'original_amount': origTotalPaid,
              'sources': <String>['Credits'],
            };
      preview.add(
        RefundPaymentDestinationAllocation(
          refundMethod: 'Credits',
          sourcePaymentMethod: (d['sources'] as List<String>).join(' + '),
          originalAmount: d['original_amount'] as double,
          alreadyRefunded: round2(priorMap['credits'] ?? 0.0),
          amount: refundAmt,
        ),
      );
    } else {
      final cumAfter = round2(priorTotalRefunded + refundAmt);
      final amounts = <double>[];
      final remCaps = <double>[];
      final priors = <double>[];

      for (final d in destOrder) {
        final key = (d['refund_method'] as String).toLowerCase();
        final origAmt = d['original_amount'] as double;
        final prior = round2(priorMap[key] ?? 0.0);
        final remCap = round2((origAmt - prior).clamp(0.0, double.infinity));
        final ratio = origTotalPaid > 0 ? origAmt / origTotalPaid : 0.0;
        final targetCum = isAllRefunded ? origAmt : round2(cumAfter * ratio);
        final curr = round2((targetCum - prior).clamp(0.0, remCap));
        priors.add(prior);
        remCaps.add(remCap);
        amounts.add(curr);
      }

      var delta = round2(
        refundAmt - amounts.fold<double>(0.0, (s, v) => round2(s + v)),
      );
      for (var i = amounts.length - 1; i >= 0 && delta.abs() > 0.0001; i--) {
        if (delta > 0) {
          final room = round2((remCaps[i] - amounts[i]).clamp(0.0, double.infinity));
          final add = delta < room ? delta : room;
          if (add > 0) {
            amounts[i] = round2(amounts[i] + add);
            delta = round2(delta - add);
          }
        } else {
          final sub = delta.abs() < amounts[i] ? delta.abs() : amounts[i];
          if (sub > 0) {
            amounts[i] = round2(amounts[i] - sub);
            delta = round2(delta + sub);
          }
        }
      }
      if (delta > 0.0001 && amounts.isNotEmpty) {
        final idx = destOrder.indexWhere(
          (d) => !isCreditsPaymentMethod(d['refund_method'] as String),
        );
        final targetIdx = idx >= 0 ? idx : amounts.length - 1;
        amounts[targetIdx] = round2(amounts[targetIdx] + delta);
      }

      for (var i = 0; i < destOrder.length; i++) {
        final d = destOrder[i];
        preview.add(
          RefundPaymentDestinationAllocation(
            refundMethod: d['refund_method'] as String,
            sourcePaymentMethod: (d['sources'] as List<String>).join(' + '),
            originalAmount: d['original_amount'] as double,
            alreadyRefunded: priors[i],
            amount: amounts[i],
          ),
        );
      }
    }

    final active = preview.where((a) => a.amount > 0).toList();
    final creditsRestored = round2(
      preview
          .where((a) => isCreditsPaymentMethod(a.refundMethod))
          .fold<double>(0.0, (s, a) => s + a.amount),
    );
    final cashAmt = round2(
      preview
          .where((a) => isCashPaymentMethod(a.refundMethod))
          .fold<double>(0.0, (s, a) => s + a.amount),
    );

    final String summaryMethod;
    if (mode == 'credits_only') {
      summaryMethod = 'Credits';
    } else if (mode == 'standard') {
      summaryMethod = preview.isNotEmpty ? preview.first.refundMethod : 'Cash';
    } else {
      summaryMethod =
          active.length == 1 ? active.first.refundMethod : 'Split';
    }

    return RefundDestinationPlan(
      mode: mode,
      allocations: active,
      previewDestinations: preview,
      summaryPaymentMethod: summaryMethod,
      creditsRestored: creditsRestored,
      cashRefundAmount: cashAmt,
    );
  }

  /// Parses aggregated refunded amounts grouped by destination method for receipts & order summaries.
  static List<Map<String, dynamic>> parseRefundDestinationTotals(
      Map<String, dynamic> rawOrder) {
    final map = <String, Map<String, dynamic>>{};
    final ordered = <Map<String, dynamic>>[];

    void addEntry(String? method, double amt) {
      final cleanAmt = round2(amt);
      if (cleanAmt <= 0) return;
      final cleanName = normalizePaymentMethodName(method);
      final key = cleanName.toLowerCase();
      if (!map.containsKey(key)) {
        final e = <String, dynamic>{'refund_method': cleanName, 'amount': 0.0};
        map[key] = e;
        ordered.add(e);
      }
      map[key]!['amount'] = round2((map[key]!['amount'] as double) + cleanAmt);
    }

    final rawTotals = rawOrder['refund_destination_totals'] ??
        rawOrder['refund_destinations'];
    if (rawTotals is List && rawTotals.isNotEmpty) {
      for (final item in rawTotals) {
        if (item is! Map) continue;
        addEntry(
          item['refund_method']?.toString() ?? item['method']?.toString(),
          AppConstants.parseDouble(item['amount']),
        );
      }
      if (ordered.isNotEmpty) return ordered;
    }

    final refundsList = rawOrder['refunds'] as List? ??
        rawOrder['previous_refunds'] as List? ??
        const [];
    if (refundsList.isNotEmpty) {
      for (final r in refundsList) {
        if (r is! Map) continue;
        if ((r['refund_status']?.toString() ?? 'Completed') == 'Cancelled') {
          continue;
        }
        dynamic bk = r['refund_breakdown'];
        if (bk is String && bk.trim().isNotEmpty) {
          try {
            bk = jsonDecode(bk);
          } catch (_) {
            bk = null;
          }
        }
        if (bk is Map &&
            bk['destinations'] is List &&
            (bk['destinations'] as List).isNotEmpty) {
          for (final d in bk['destinations'] as List) {
            if (d is! Map) continue;
            addEntry(
              d['refund_method']?.toString() ?? d['method']?.toString(),
              AppConstants.parseDouble(d['amount']),
            );
          }
        } else {
          final dest = mapSourceMethodToRefundMethod(
            r['refund_payment_method']?.toString() ?? 'Cash',
          );
          addEntry(dest, AppConstants.parseDouble(r['refund_total_amount']));
        }
      }
      if (ordered.isNotEmpty) return ordered;
    }

    dynamic ownBk = rawOrder['refund_breakdown'];
    if (ownBk is String && ownBk.trim().isNotEmpty) {
      try {
        ownBk = jsonDecode(ownBk);
      } catch (_) {
        ownBk = null;
      }
    }
    if (ownBk is Map &&
        ownBk['destinations'] is List &&
        (ownBk['destinations'] as List).isNotEmpty) {
      for (final d in ownBk['destinations'] as List) {
        if (d is! Map) continue;
        addEntry(
          d['refund_method']?.toString() ?? d['method']?.toString(),
          AppConstants.parseDouble(d['amount']),
        );
      }
    }

    return ordered;
  }
}

class _MultiTaxRefundResult {
  final List<OrderTaxBreakdownItem> origBreakdown;
  final List<OrderTaxBreakdownItem> alreadyRefundedBreakdown;
  final List<OrderTaxBreakdownItem> prevRemainingBreakdown;
  final List<OrderTaxBreakdownItem> currentReductionBreakdown;
  final List<OrderTaxBreakdownItem> newRemainingBreakdown;
  final List<OrderTaxBreakdownItem> cumulativeBreakdown;
  final double prevRemTaxSum;
  final double curTaxSum;
  final double remTaxSum;

  const _MultiTaxRefundResult({
    required this.origBreakdown,
    required this.alreadyRefundedBreakdown,
    required this.prevRemainingBreakdown,
    required this.currentReductionBreakdown,
    required this.newRemainingBreakdown,
    required this.cumulativeBreakdown,
    required this.prevRemTaxSum,
    required this.curTaxSum,
    required this.remTaxSum,
  });
}

