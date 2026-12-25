import 'dart:math' as math;

import '../constants/app_constants.dart';
import '../models/coupon_model.dart';
import '../models/product_model.dart';
import '../models/tax_model.dart';
import '../utils/currency.dart';

/// Complete order financial summary supporting:
/// - Normal manual discount (always Before GST)
/// - `Discount` coupon (`before_gst` -> deducted before GST)
/// - `Voucher` / `Promo Code` coupon (`after_gst` -> deducted after GST)
/// Item input descriptor passed to [OrderPricing.computeTotals] for item-level
/// proportional tax allocation.
class OrderPricingItem {
  final int? productId;
  final double lineSubtotal;
  final bool productTaxEnabled;
  final String? productTaxType;
  final int? productTaxId;
  final int? productTaxGroupId;
  final String? productTaxName;
  final double? productTaxPercentage;
  final List<TaxItemModel>? productTaxComponents;

  const OrderPricingItem({
    this.productId,
    required this.lineSubtotal,
    this.productTaxEnabled = false,
    this.productTaxType,
    this.productTaxId,
    this.productTaxGroupId,
    this.productTaxName,
    this.productTaxPercentage,
    this.productTaxComponents,
  });

  factory OrderPricingItem.fromProduct(
    ProductModel product, {
    required double lineSubtotal,
    bool productBasedTaxEnabled = true,
    List<TaxItemModel> availableTaxes = const [],
    List<TaxGroupModel> availableTaxGroups = const [],
  }) {
    if (!productBasedTaxEnabled || !product.productTaxEnabled) {
      return OrderPricingItem(
        productId: product.id > 0 ? product.id : null,
        lineSubtotal: lineSubtotal,
      );
    }

    final rawType = (product.productTaxType ?? '').trim();
    final typeLower = rawType.toLowerCase();
    final pTid = product.productTaxId;
    final pGid = product.productTaxGroupId;
    List<TaxItemModel> comps = const [];

    if (typeLower == 'tax_group' && pGid != null && pGid > 0) {
      TaxGroupModel? matchedGroup;
      for (final g in availableTaxGroups) {
        if (g.id == pGid) {
          matchedGroup = g;
          break;
        }
      }
      if (matchedGroup != null) {
        final active = matchedGroup.taxes
            .where((t) => t.status != 'Inactive')
            .toList(growable: false);
        comps = active.isNotEmpty
            ? active
            : [
                TaxItemModel(
                  id: null,
                  name: matchedGroup.name,
                  percentage: 0.0,
                ),
              ];
      }
    } else if (typeLower == 'tax' && pTid != null && pTid > 0) {
      TaxItemModel? matchedTax;
      for (final t in availableTaxes) {
        if (t.id == pTid) {
          matchedTax = t;
          break;
        }
      }
      if (matchedTax != null) {
        comps = [matchedTax];
      }
    }

    if (comps.isEmpty) {
      final pct = (product.productTaxPercentage ?? 0.0).clamp(0.0, 100.0);
      final cleanName = product.productTaxName?.trim() ?? '';
      final name = cleanName.isNotEmpty
          ? cleanName
          : (pct <= 0.0 ? 'Exempt (0%)' : 'Product Tax');
      comps = [
        TaxItemModel(
          id: (typeLower == 'tax' && pTid != null && pTid > 0) ? pTid : null,
          name: name,
          percentage: pct,
        ),
      ];
    }

    return OrderPricingItem(
      productId: product.id > 0 ? product.id : null,
      lineSubtotal: lineSubtotal,
      productTaxEnabled: true,
      productTaxType: rawType.isNotEmpty ? rawType : (pGid != null ? 'tax_group' : (pTid != null ? 'tax' : 'custom')),
      productTaxId: pTid,
      productTaxGroupId: pGid,
      productTaxName: product.productTaxName ?? comps.first.name,
      productTaxPercentage: product.productTaxPercentage ??
          comps.fold<double>(0.0, (s, c) => s + c.percentage),
      productTaxComponents: comps,
    );
  }

  Map<String, dynamic> toJson() => {
        if (productId != null) 'product_id': productId,
        'line_subtotal': lineSubtotal,
        if (productTaxEnabled) 'product_tax_enabled': true,
        if (productTaxEnabled && productTaxType != null)
          'product_tax_type': productTaxType,
        if (productTaxEnabled && productTaxId != null)
          'product_tax_id': productTaxId,
        if (productTaxEnabled && productTaxGroupId != null)
          'product_tax_group_id': productTaxGroupId,
        if (productTaxEnabled && productTaxName != null)
          'product_tax_name': productTaxName,
        if (productTaxEnabled && productTaxPercentage != null)
          'product_tax_percentage': productTaxPercentage,
      };
}

class AppliedCouponLineBreakdown {
  final CouponModel coupon;
  final int quantity;
  final double unitDiscountAmount;
  final double totalDiscountAmount;
  final String deductionMode;

  const AppliedCouponLineBreakdown({
    required this.coupon,
    required this.quantity,
    required this.unitDiscountAmount,
    required this.totalDiscountAmount,
    required this.deductionMode,
  });

  bool get isBeforeGst => deductionMode == 'before_gst';
  bool get isAfterGst => deductionMode != 'before_gst';
}

class OrderPricingBreakdown {
  final double subtotal;
  final double normalDiscountAmount;
  final double remainingEligibleAmount;
  final double couponDiscountAmount;
  final double beforeGstCouponDiscount;
  final double afterGstCouponDiscount;
  final String? deductionMode; // 'before_gst' | 'after_gst' | 'mixed' | null
  final List<AppliedCouponLineBreakdown> appliedCoupons;
  final double taxableSubtotal;
  final double taxPercentage;
  final double taxAmount;
  final double totalIncludingGst;
  final double grandTotal;
  final double originalAmount;
  final double roundOffAmount;
  final double payableAmount;
  final int? taxGroupId;
  final String? taxGroupName;
  final List<OrderTaxBreakdownItem> taxBreakdown;
  final List<ItemTaxBreakdown> itemTaxBreakdowns;

  const OrderPricingBreakdown({
    required this.subtotal,
    required this.normalDiscountAmount,
    required this.remainingEligibleAmount,
    required this.couponDiscountAmount,
    double? beforeGstCouponDiscount,
    double? afterGstCouponDiscount,
    required this.deductionMode,
    this.appliedCoupons = const [],
    required this.taxableSubtotal,
    required this.taxPercentage,
    required this.taxAmount,
    required this.totalIncludingGst,
    required this.grandTotal,
    double? originalAmount,
    double? roundOffAmount,
    double? payableAmount,
    this.taxGroupId,
    this.taxGroupName,
    this.taxBreakdown = const [],
    this.itemTaxBreakdowns = const [],
  })  : beforeGstCouponDiscount = beforeGstCouponDiscount ??
            (deductionMode == 'before_gst' ? couponDiscountAmount : 0.0),
        afterGstCouponDiscount = afterGstCouponDiscount ??
            (deductionMode == 'after_gst' ? couponDiscountAmount : 0.0),
        originalAmount = originalAmount ?? grandTotal,
        roundOffAmount = roundOffAmount ?? 0.0,
        payableAmount = payableAmount ?? grandTotal;

  bool get isBeforeGst => deductionMode == 'before_gst';
  bool get isAfterGst => deductionMode == 'after_gst';
  bool get isMixedCoupon => deductionMode == 'mixed';
  bool get hasBeforeGstCoupon => beforeGstCouponDiscount > 0;
  bool get hasAfterGstCoupon => afterGstCouponDiscount > 0;
  bool get hasCoupon => deductionMode != null && couponDiscountAmount > 0;
  bool get hasRoundOff => roundOffAmount.abs() > 0.0001;
  bool get hasDetailedTaxes => hasDetailedTaxBreakdown(taxBreakdown);
  bool get hasTaxGroup =>
      taxGroupId != null &&
      taxGroupId! > 0 &&
      taxGroupName != null &&
      taxGroupName!.isNotEmpty;

  OrderPricingBreakdown withRoundOff({
    required bool enabled,
    required String type,
    required double value,
  }) {
    final ro = OrderPricing.computeRoundOff(
      amount: originalAmount,
      enabled: enabled,
      type: type,
      value: value,
    );
    return OrderPricingBreakdown(
      subtotal: subtotal,
      normalDiscountAmount: normalDiscountAmount,
      remainingEligibleAmount: remainingEligibleAmount,
      couponDiscountAmount: couponDiscountAmount,
      beforeGstCouponDiscount: beforeGstCouponDiscount,
      afterGstCouponDiscount: afterGstCouponDiscount,
      deductionMode: deductionMode,
      appliedCoupons: appliedCoupons,
      taxableSubtotal: taxableSubtotal,
      taxPercentage: taxPercentage,
      taxAmount: taxAmount,
      totalIncludingGst: totalIncludingGst,
      grandTotal: ro.payableAmount,
      originalAmount: ro.originalAmount,
      roundOffAmount: ro.roundOffAmount,
      payableAmount: ro.payableAmount,
      taxGroupId: taxGroupId,
      taxGroupName: taxGroupName,
      taxBreakdown: taxBreakdown,
      itemTaxBreakdowns: itemTaxBreakdowns,
    );
  }

  factory OrderPricingBreakdown.fromJson(Map<String, dynamic> json) {
    final gt = AppConstants.parseDouble(json['grand_total']);
    final orig = json['original_amount'] != null
        ? AppConstants.parseDouble(json['original_amount'])
        : gt;
    final ro = json['round_off_amount'] != null
        ? AppConstants.parseDouble(json['round_off_amount'])
        : 0.0;
    final payable = json['payable_amount'] != null
        ? AppConstants.parseDouble(json['payable_amount'])
        : gt;
    final rawTaxBk = json['tax_breakdown'] as List<dynamic>? ?? const [];
    final parsedTaxBk = rawTaxBk
        .whereType<Map>()
        .map((e) => OrderTaxBreakdownItem.fromJson(Map<String, dynamic>.from(e)))
        .toList();
    final rawItemBk = json['item_tax_breakdowns'] as List<dynamic>? ?? const [];
    final parsedItemBk = rawItemBk
        .whereType<Map>()
        .map((e) => ItemTaxBreakdown.fromJson(Map<String, dynamic>.from(e)))
        .toList();
    final rawGroupId = json['tax_group_id'] != null
        ? int.tryParse(json['tax_group_id'].toString())
        : null;
    final couponTotal = AppConstants.parseDouble(json['coupon_discount_amount']);
    final dMode = json['deduction_mode']?.toString();
    final beforeGst = json['coupon_before_gst_amount'] != null
        ? AppConstants.parseDouble(json['coupon_before_gst_amount'])
        : (dMode == 'before_gst' ? couponTotal : 0.0);
    final afterGst = json['coupon_after_gst_amount'] != null
        ? AppConstants.parseDouble(json['coupon_after_gst_amount'])
        : (dMode == 'after_gst' ? couponTotal : 0.0);

    return OrderPricingBreakdown(
      subtotal: AppConstants.parseDouble(json['subtotal']),
      normalDiscountAmount:
          AppConstants.parseDouble(json['normal_discount_amount']),
      remainingEligibleAmount:
          AppConstants.parseDouble(json['remaining_eligible_amount']),
      couponDiscountAmount: couponTotal,
      beforeGstCouponDiscount: beforeGst,
      afterGstCouponDiscount: afterGst,
      deductionMode: dMode,
      taxableSubtotal: AppConstants.parseDouble(json['taxable_subtotal']),
      taxPercentage: AppConstants.parseDouble(json['tax_percentage']),
      taxAmount: AppConstants.parseDouble(json['tax_amount']),
      totalIncludingGst: AppConstants.parseDouble(json['total_including_gst']),
      grandTotal: gt,
      originalAmount: orig,
      roundOffAmount: ro,
      payableAmount: payable,
      taxGroupId: (rawGroupId != null && rawGroupId > 0) ? rawGroupId : null,
      taxGroupName: json['tax_group_name']?.toString(),
      taxBreakdown: parsedTaxBk,
      itemTaxBreakdowns: parsedItemBk,
    );
  }
}

/// Structured result of validating a coupon locally or against the server.
class CouponValidationResult {
  final bool ok;
  final String? errorCode;
  final String title;
  final String message;
  final CouponModel? coupon;
  final OrderPricingBreakdown? pricing;
  final double? remainingEligibleAmount;
  final double? existingDiscountAmount;
  final double? couponDiscountAmount;

  const CouponValidationResult({
    required this.ok,
    this.errorCode,
    required this.title,
    required this.message,
    this.coupon,
    this.pricing,
    this.remainingEligibleAmount,
    this.existingDiscountAmount,
    this.couponDiscountAmount,
  });

  bool get isExceedsRemainingDiscount =>
      errorCode == 'EXCEEDS_REMAINING_AFTER_DISCOUNT';
}

/// Pure pricing & eligibility utilities matching `pos_backend/utils/couponValidator.js`.
class OrderPricing {
  OrderPricing._();

  static const String exceededDiscountTitle = 'Unable to Apply Coupon';
  static const String exceededDiscountMessage =
      'The coupon discount exceeds the remaining eligible amount after the existing discount.\n\nPlease reduce the normal discount or select another coupon.';

  static double _roundPct(double n) => double.parse(n.toStringAsFixed(4));

  /// Deterministic largest-remainder allocator in integer paise so the allocated
  /// item shares sum to [targetAmount] with zero penny drift (identical to JS).
  static List<double> allocateProportionalPaise(
    double targetAmount,
    List<double> weights,
  ) {
    final n = weights.length;
    if (n == 0) return const [];
    final targetPaise = math.max(0, (round2(targetAmount) * 100).round());
    if (targetPaise == 0) return List<double>.filled(n, 0.0);

    final weightPaise = weights
        .map((w) => math.max(0, (round2(w) * 100).round()))
        .toList();
    final totalWeight = weightPaise.fold<int>(0, (s, v) => s + v);
    if (totalWeight <= 0) {
      final base = targetPaise ~/ n;
      final rem = targetPaise % n;
      return List<double>.generate(
        n,
        (idx) => round2((base + (idx < rem ? 1 : 0)) / 100.0),
      );
    }

    final floors = List<int>.filled(n, 0);
    final rems = List<int>.filled(n, 0);
    int used = 0;
    for (int i = 0; i < n; i++) {
      final prod = targetPaise * weightPaise[i];
      final fl = prod ~/ totalWeight;
      floors[i] = fl;
      rems[i] = prod % totalWeight;
      used += fl;
    }

    final leftover = targetPaise - used;
    if (leftover > 0) {
      final order = List<int>.generate(n, (i) => i)
        ..sort((a, b) {
          if (rems[b] != rems[a]) return rems[b].compareTo(rems[a]);
          return a.compareTo(b);
        });
      for (int k = 0; k < leftover && k < n; k++) {
        floors[order[k]] += 1;
      }
    }

    return floors.map((p) => round2(p / 100.0)).toList();
  }

  static List<TaxItemModel> _resolveItemComponents(OrderPricingItem it) {
    if (it.productTaxComponents != null && it.productTaxComponents!.isNotEmpty) {
      return it.productTaxComponents!;
    }
    final pct = _roundPct(math.max(0.0, it.productTaxPercentage ?? 0.0));
    final cleanName = it.productTaxName?.trim() ?? '';
    final fallbackName = cleanName.isNotEmpty
        ? cleanName
        : (pct <= 0.0 ? 'Exempt (0%)' : 'Product Tax');
    final isLinkedTax =
        (it.productTaxType ?? '').toLowerCase() == 'tax' &&
        (it.productTaxId ?? 0) > 0;
    return [
      TaxItemModel(
        id: isLinkedTax ? it.productTaxId : null,
        name: fallbackName,
        percentage: pct,
      ),
    ];
  }

  static ({
    double taxAmount,
    List<OrderTaxBreakdownItem> taxBreakdown,
    List<ItemTaxBreakdown> itemBreakdowns,
    double effectiveTaxPercentage,
    int? taxGroupId,
    String? taxGroupName,
  }) computeMultiTaxBreakdown({
    TaxGroupModel? taxGroup,
    List<OrderPricingItem>? items,
    required double taxableSubtotal,
    required double fallbackTaxPercentage,
    bool? productBasedTaxEnabled,
  }) {
    final tSub = round2(math.max(0.0, taxableSubtotal));
    final tPct = _roundPct(math.max(0.0, fallbackTaxPercentage));

    final activeGroupTaxes = taxGroup != null && taxGroup.status != 'Inactive'
        ? taxGroup.taxes
            .where((t) => t.status != 'Inactive')
            .toList(growable: false)
        : const <TaxItemModel>[];
    final hasGroup = taxGroup != null && activeGroupTaxes.isNotEmpty;

    final rawList = hasGroup
        ? activeGroupTaxes
        : (tPct > 0
            ? [
                TaxItemModel(
                  id: null,
                  name: 'Tax',
                  percentage: tPct,
                  isDefault: true,
                ),
              ]
            : const <TaxItemModel>[]);

    final seenKeys = <String>{};
    final compList = <({int? taxId, String name, double percentage, bool isDefault})>[];
    for (final rawTax in rawList) {
      final pct = _roundPct(math.max(0.0, rawTax.percentage));
      final tid = (rawTax.id != null && rawTax.id! > 0) ? rawTax.id : null;
      final tName = rawTax.name.trim().isNotEmpty ? rawTax.name.trim() : 'Tax';
      final isDef = rawTax.isDefault || (tid == null && !hasGroup);
      final key = tid != null
          ? 'id:$tid'
          : (isDef ? 'default:$pct' : 'custom:${tName.toLowerCase()}:$pct');
      if (!seenKeys.add(key)) continue;
      compList.add((taxId: tid, name: tName, percentage: pct, isDefault: isDef));
    }

    final resolvedGroupId = hasGroup && taxGroup.id > 0 ? taxGroup.id : null;
    final resolvedGroupName =
        hasGroup && taxGroup.name.trim().isNotEmpty ? taxGroup.name.trim() : null;

    final allowProductTax = productBasedTaxEnabled != false;
    final hasAnyProductWiseItem =
        allowProductTax &&
        items != null &&
        items.any((it) => it.productTaxEnabled);

    if (!hasAnyProductWiseItem) {
      final taxBreakdown = <OrderTaxBreakdownItem>[];
      int totalTaxPaise = 0;
      double rateSum = 0.0;

      for (final comp in compList) {
        rateSum = _roundPct(rateSum + comp.percentage);
        final compTaxAmt = round2(tSub * (comp.percentage / 100.0));
        totalTaxPaise += (compTaxAmt * 100).round();
        taxBreakdown.add(
          OrderTaxBreakdownItem(
            taxId: comp.taxId,
            name: comp.name,
            percentage: comp.percentage,
            taxableAmount: tSub,
            taxAmount: compTaxAmt,
            isDefault: comp.isDefault,
          ),
        );
      }

      final totalTax = round2(totalTaxPaise / 100.0);
      final effectivePct = hasGroup ? rateSum : tPct;

      var itemBreakdowns = const <ItemTaxBreakdown>[];
      if (items != null && items.isNotEmpty) {
        final lineTotals = items
            .map((it) => round2(math.max(0.0, it.lineSubtotal)))
            .toList();
        final itemTaxables = allocateProportionalPaise(tSub, lineTotals);
        final perItemBuckets = List<List<OrderTaxBreakdownItem>>.generate(
          items.length,
          (_) => <OrderTaxBreakdownItem>[],
        );

        for (final comp in taxBreakdown) {
          final allocated =
              allocateProportionalPaise(comp.taxAmount, itemTaxables);
          for (int idx = 0; idx < items.length; idx++) {
            perItemBuckets[idx].add(
              OrderTaxBreakdownItem(
                taxId: comp.taxId,
                name: comp.name,
                percentage: comp.percentage,
                taxableAmount: itemTaxables[idx],
                taxAmount: allocated[idx],
                isDefault: comp.isDefault,
              ),
            );
          }
        }

        itemBreakdowns = List<ItemTaxBreakdown>.generate(items.length, (idx) {
          final bucket = perItemBuckets[idx];
          final itemTaxSum =
              round2(bucket.fold<double>(0.0, (s, x) => s + x.taxAmount));
          return ItemTaxBreakdown(
            taxGroupId: resolvedGroupId,
            taxGroupName: resolvedGroupName,
            taxableAmount: itemTaxables[idx],
            totalTaxAmount: itemTaxSum,
            taxes: bucket,
          );
        });
      }

      return (
        taxAmount: totalTax,
        taxBreakdown: taxBreakdown,
        itemBreakdowns: itemBreakdowns,
        effectiveTaxPercentage: effectivePct,
        taxGroupId: resolvedGroupId,
        taxGroupName: resolvedGroupName,
      );
    }

    // Mixed / Product-Wise Cart Path (Configs 3 & 4)
    final itemList = items;
    final lineTotals = itemList
        .map((it) => round2(math.max(0.0, it.lineSubtotal)))
        .toList();
    final itemTaxables = allocateProportionalPaise(tSub, lineTotals);
    final perItemBuckets = List<List<OrderTaxBreakdownItem>>.generate(
      itemList.length,
      (_) => <OrderTaxBreakdownItem>[],
    );

    final pwIndices = <int>[];
    final fallbackIndices = <int>[];
    final pwResolvedByIdx = <int, List<TaxItemModel>>{};
    for (int i = 0; i < itemList.length; i++) {
      if (itemList[i].productTaxEnabled) {
        pwIndices.add(i);
        pwResolvedByIdx[i] = _resolveItemComponents(itemList[i]);
      } else {
        fallbackIndices.add(i);
      }
    }

    final bucketMap = <String, OrderTaxBreakdownItem>{};
    void addBucket(String key, OrderTaxBreakdownItem entry) {
      final ex = bucketMap[key];
      if (ex == null) {
        bucketMap[key] = entry;
      } else {
        bucketMap[key] = ex.copyWith(
          taxableAmount: round2(ex.taxableAmount + entry.taxableAmount),
          taxAmount: round2(ex.taxAmount + entry.taxAmount),
        );
      }
    }

    final fallbackSource = hasGroup ? 'tax_group' : 'overall';
    if (fallbackIndices.isNotEmpty) {
      final fbItemTaxables = fallbackIndices.map((idx) => itemTaxables[idx]).toList();
      final fbPoolTaxable = round2(fbItemTaxables.fold<double>(0.0, (s, x) => s + x));
      if (compList.isNotEmpty) {
        for (final comp in compList) {
          final poolCompTax = round2(fbPoolTaxable * (comp.percentage / 100.0));
          final allocPerFb = allocateProportionalPaise(poolCompTax, fbItemTaxables);
          for (int j = 0; j < fallbackIndices.length; j++) {
            final itemIdx = fallbackIndices[j];
            perItemBuckets[itemIdx].add(
              OrderTaxBreakdownItem(
                taxId: comp.taxId,
                name: comp.name,
                percentage: comp.percentage,
                taxableAmount: itemTaxables[itemIdx],
                taxAmount: allocPerFb[j],
                isDefault: comp.isDefault,
                taxSource: fallbackSource,
              ),
            );
          }
          final gKey = comp.taxId != null
              ? 'id:${comp.taxId}'
              : 'name:${comp.name.trim().toLowerCase()}:${comp.percentage}';
          addBucket(
            gKey,
            OrderTaxBreakdownItem(
              taxId: comp.taxId,
              name: comp.name,
              percentage: comp.percentage,
              taxableAmount: fbPoolTaxable,
              taxAmount: poolCompTax,
              isDefault: comp.isDefault,
              taxSource: fallbackSource,
            ),
          );
        }
      } else {
        for (final itemIdx in fallbackIndices) {
          perItemBuckets[itemIdx].add(
            OrderTaxBreakdownItem(
              taxId: null,
              name: 'Tax',
              percentage: 0.0,
              taxableAmount: itemTaxables[itemIdx],
              taxAmount: 0.0,
              isDefault: true,
              taxSource: 'overall',
            ),
          );
        }
      }
    }

    for (final itemIdx in pwIndices) {
      final pwComps = pwResolvedByIdx[itemIdx] ?? const <TaxItemModel>[];
      final itemTaxable = itemTaxables[itemIdx];
      for (final comp in pwComps) {
        final pct = _roundPct(math.max(0.0, comp.percentage));
        final tid = (comp.id != null && comp.id! > 0) ? comp.id : null;
        final cName = comp.name.trim().isNotEmpty ? comp.name.trim() : 'Product Tax';
        final compTaxAmt = round2(itemTaxable * (pct / 100.0));
        perItemBuckets[itemIdx].add(
          OrderTaxBreakdownItem(
            taxId: tid,
            name: cName,
            percentage: pct,
            taxableAmount: itemTaxable,
            taxAmount: compTaxAmt,
            taxSource: 'product_wise',
          ),
        );
        final pwKey = tid != null
            ? 'pw:id:$tid'
            : 'pw:name:${cName.toLowerCase()}:$pct';
        addBucket(
          pwKey,
          OrderTaxBreakdownItem(
            taxId: tid,
            name: cName,
            percentage: pct,
            taxableAmount: itemTaxable,
            taxAmount: compTaxAmt,
            taxSource: 'product_wise',
          ),
        );
      }
    }

    final taxBreakdown = bucketMap.values.toList(growable: false);
    final totalTax = round2(taxBreakdown.fold<double>(0.0, (s, b) => s + b.taxAmount));

    final itemBreakdowns = List<ItemTaxBreakdown>.generate(itemList.length, (idx) {
      final it = itemList[idx];
      final isPw = it.productTaxEnabled;
      final bucket = perItemBuckets[idx];
      final itemTaxSum = round2(bucket.fold<double>(0.0, (s, x) => s + x.taxAmount));
      final pwComps = pwResolvedByIdx[idx] ?? const <TaxItemModel>[];
      return ItemTaxBreakdown(
        source: isPw ? 'product_wise' : fallbackSource,
        productTaxEnabled: isPw,
        productTaxType: isPw ? it.productTaxType : null,
        productTaxId: isPw ? it.productTaxId : null,
        productTaxGroupId: isPw ? it.productTaxGroupId : null,
        productTaxName: isPw ? it.productTaxName : null,
        productTaxPercentage: isPw
            ? _roundPct(pwComps.fold<double>(0.0, (s, c) => s + c.percentage))
            : null,
        taxGroupId: isPw ? it.productTaxGroupId : resolvedGroupId,
        taxGroupName: isPw ? it.productTaxName : resolvedGroupName,
        taxableAmount: itemTaxables[idx],
        totalTaxAmount: itemTaxSum,
        taxes: bucket,
      );
    });

    double effectivePct = 0.0;
    if (tSub > 0) {
      effectivePct = _roundPct((totalTax / tSub) * 100.0);
    } else {
      final totalLines = lineTotals.fold<double>(0.0, (s, v) => s + v);
      if (totalLines > 0) {
        double weightedSum = 0.0;
        for (int i = 0; i < itemList.length; i++) {
          final rate = itemList[i].productTaxEnabled
              ? (pwResolvedByIdx[i] ?? const <TaxItemModel>[])
                  .fold<double>(0.0, (s, c) => s + c.percentage)
              : (hasGroup
                  ? compList.fold<double>(0.0, (s, c) => s + c.percentage)
                  : tPct);
          weightedSum += lineTotals[i] * rate;
        }
        effectivePct = _roundPct(weightedSum / totalLines);
      }
    }

    return (
      taxAmount: totalTax,
      taxBreakdown: taxBreakdown,
      itemBreakdowns: itemBreakdowns,
      effectiveTaxPercentage: effectivePct,
      taxGroupId: resolvedGroupId,
      taxGroupName: resolvedGroupName,
    );
  }

  static double round2(double value) {
    if (!value.isFinite) return 0.0;
    final adjusted = value + (value >= 0 ? 1e-9 : -1e-9);
    final r = (adjusted * 100.0).roundToDouble() / 100.0;
    return r == 0.0 ? 0.0 : r;
  }

  static double computeNormalDiscount({
    required double subtotal,
    required String discountType,
    required double discountValue,
  }) {
    final s = round2(math.max(0.0, subtotal));
    final val = math.max(0.0, discountValue);
    if (discountType == 'fixed') {
      return round2(math.min(s, val));
    }
    if (discountType == 'percentage') {
      return round2(math.min(s, s * (val / 100.0)));
    }
    return 0.0;
  }

  /// Raw coupon discount derived from the cart subtotal.
  ///
  /// Intentionally NOT clamped to [remainingEligibleAmount], so exceeding
  /// combined discounts are rejected explicitly rather than silently capped.
  static double computeCouponDiscountAmount({
    required double subtotal,
    required CouponModel? coupon,
    int quantity = 1,
  }) {
    if (coupon == null) return 0.0;
    final s = round2(math.max(0.0, subtotal));
    final qty = quantity < 1 ? 1 : quantity;
    final val = math.max(0.0, coupon.discountValue);
    var unit = 0.0;
    if (coupon.isFixed) {
      unit = round2(val);
    } else if (coupon.isPercentage) {
      unit = round2(s * (val / 100.0));
    }
    return round2(unit * qty);
  }

  /// Compute integer-cents exact round-off matching backend rule.
  static ({double originalAmount, double roundOffAmount, double payableAmount}) computeRoundOff({
    required double amount,
    required bool enabled,
    required String type,
    required double value,
  }) {
    if (!amount.isFinite || amount <= 0) {
      return (originalAmount: 0.0, roundOffAmount: 0.0, payableAmount: 0.0);
    }
    final orig = round2(amount);
    if (!enabled) {
      return (originalAmount: orig, roundOffAmount: 0.0, payableAmount: orig);
    }

    final step = value > 0 ? value : 0.05;
    final amountCents = (orig * 100).round();
    final stepCents = (step * 100).round();

    int roundedCents;
    if (type.toLowerCase().contains('down')) {
      roundedCents = (amountCents / stepCents).floor() * stepCents;
    } else {
      roundedCents = (amountCents / stepCents).ceil() * stepCents;
    }

    final diffCents = roundedCents - amountCents;
    return (
      originalAmount: amountCents / 100.0,
      roundOffAmount: diffCents / 100.0,
      payableAmount: roundedCents / 100.0,
    );
  }

  static OrderPricingBreakdown computeTotals({
    required double subtotal,
    String normalDiscountType = 'none',
    double normalDiscountValue = 0.0,
    double? normalDiscountAmountOverride,
    double taxPercentage = 0.0,
    TaxGroupModel? taxGroup,
    CouponModel? coupon,
    List<AppliedCouponEntry>? coupons,
    bool roundOffEnabled = false,
    String roundOffType = 'Round Up',
    double roundOffValue = 0.05,
    List<OrderPricingItem>? items,
    bool? productBasedTaxEnabled,
  }) {
    final s = round2(math.max(0.0, subtotal));
    final dNorm = normalDiscountAmountOverride != null
        ? round2(math.min(s, math.max(0.0, normalDiscountAmountOverride)))
        : computeNormalDiscount(
            subtotal: s,
            discountType: normalDiscountType,
            discountValue: normalDiscountValue,
          );
    final remainingEligible = round2(math.max(0.0, s - dNorm));
    final tPct = round2(math.max(0.0, taxPercentage));

    final effectiveEntries = <AppliedCouponEntry>[];
    if (coupons != null && coupons.isNotEmpty) {
      effectiveEntries.addAll(coupons);
    } else if (coupon != null) {
      effectiveEntries.add(AppliedCouponEntry(coupon: coupon, quantity: 1));
    }

    if (effectiveEntries.isEmpty) {
      final taxableSubtotal = remainingEligible;
      final taxCalc = computeMultiTaxBreakdown(
        taxGroup: taxGroup,
        items: items,
        taxableSubtotal: taxableSubtotal,
        fallbackTaxPercentage: tPct,
        productBasedTaxEnabled: productBasedTaxEnabled,
      );
      final taxAmount = taxCalc.taxAmount;
      final totalIncludingGst = round2(taxableSubtotal + taxAmount);
      final ro = computeRoundOff(
        amount: totalIncludingGst,
        enabled: roundOffEnabled,
        type: roundOffType,
        value: roundOffValue,
      );
      return OrderPricingBreakdown(
        subtotal: s,
        normalDiscountAmount: dNorm,
        remainingEligibleAmount: remainingEligible,
        couponDiscountAmount: 0.0,
        beforeGstCouponDiscount: 0.0,
        afterGstCouponDiscount: 0.0,
        deductionMode: null,
        appliedCoupons: const [],
        taxableSubtotal: taxableSubtotal,
        taxPercentage: taxCalc.effectiveTaxPercentage,
        taxAmount: taxAmount,
        totalIncludingGst: totalIncludingGst,
        grandTotal: ro.payableAmount,
        originalAmount: ro.originalAmount,
        roundOffAmount: ro.roundOffAmount,
        payableAmount: ro.payableAmount,
        taxGroupId: taxCalc.taxGroupId,
        taxGroupName: taxCalc.taxGroupName,
        taxBreakdown: taxCalc.taxBreakdown,
        itemTaxBreakdowns: taxCalc.itemBreakdowns,
      );
    }

    var beforeGstCoupon = 0.0;
    var afterGstCoupon = 0.0;
    var hasBefore = false;
    var hasAfter = false;
    final lineBreakdowns = <AppliedCouponLineBreakdown>[];

    for (final entry in effectiveEntries) {
      final qty = entry.quantity < 1 ? 1 : entry.quantity;
      final unitAmt = entry.unitDiscountForSubtotal(s);
      final totalAmt = round2(unitAmt * qty);
      final entryMode = entry.deductionMode;
      if (entryMode == 'before_gst') {
        hasBefore = true;
        beforeGstCoupon = round2(beforeGstCoupon + totalAmt);
      } else {
        hasAfter = true;
        afterGstCoupon = round2(afterGstCoupon + totalAmt);
      }
      lineBreakdowns.add(AppliedCouponLineBreakdown(
        coupon: entry.coupon,
        quantity: qty,
        unitDiscountAmount: unitAmt,
        totalDiscountAmount: totalAmt,
        deductionMode: entryMode,
      ));
    }

    final dCoupon = round2(beforeGstCoupon + afterGstCoupon);
    final mode = (hasBefore && hasAfter)
        ? 'mixed'
        : (hasBefore ? 'before_gst' : 'after_gst');

    final taxableSubtotal = round2(math.max(0.0, s - dNorm - beforeGstCoupon));
    final taxCalc = computeMultiTaxBreakdown(
      taxGroup: taxGroup,
      items: items,
      taxableSubtotal: taxableSubtotal,
      fallbackTaxPercentage: tPct,
      productBasedTaxEnabled: productBasedTaxEnabled,
    );
    final taxAmount = taxCalc.taxAmount;
    final totalIncludingGst = round2(taxableSubtotal + taxAmount);
    final rawGrandTotal = round2(math.max(0.0, totalIncludingGst - afterGstCoupon));
    final ro = computeRoundOff(
      amount: rawGrandTotal,
      enabled: roundOffEnabled,
      type: roundOffType,
      value: roundOffValue,
    );
    return OrderPricingBreakdown(
      subtotal: s,
      normalDiscountAmount: dNorm,
      remainingEligibleAmount: remainingEligible,
      couponDiscountAmount: dCoupon,
      beforeGstCouponDiscount: beforeGstCoupon,
      afterGstCouponDiscount: afterGstCoupon,
      deductionMode: mode,
      appliedCoupons: lineBreakdowns,
      taxableSubtotal: taxableSubtotal,
      taxPercentage: taxCalc.effectiveTaxPercentage,
      taxAmount: taxAmount,
      totalIncludingGst: totalIncludingGst,
      grandTotal: ro.payableAmount,
      originalAmount: ro.originalAmount,
      roundOffAmount: ro.roundOffAmount,
      payableAmount: ro.payableAmount,
      taxGroupId: taxCalc.taxGroupId,
      taxGroupName: taxCalc.taxGroupName,
      taxBreakdown: taxCalc.taxBreakdown,
      itemTaxBreakdowns: taxCalc.itemBreakdowns,
    );
  }

  static _ParsedTime? _parseTimeToSeconds(String raw) {
    final str = raw.trim();
    if (str.isEmpty) return null;
    final match = RegExp(r'^(\d{1,2}):(\d{2})(?::(\d{2}))?$').firstMatch(str);
    if (match == null) return null;
    final hh = int.parse(match.group(1)!);
    final mm = int.parse(match.group(2)!);
    final ss = match.group(3) != null ? int.parse(match.group(3)!) : 0;
    if (hh < 0 || hh > 23 || mm < 0 || mm > 59 || ss < 0 || ss > 59) {
      return null;
    }
    return _ParsedTime(
      seconds: hh * 3600 + mm * 60 + ss,
      hm: '${hh.toString().padLeft(2, '0')}:${mm.toString().padLeft(2, '0')}',
    );
  }

  static String _formatYmd(DateTime dt) =>
      '${dt.year.toString().padLeft(4, '0')}-'
      '${dt.month.toString().padLeft(2, '0')}-'
      '${dt.day.toString().padLeft(2, '0')}';

  /// Validates all 8 coupon conditions and combined normal-discount cap locally
  /// for instant feedback, mirroring backend `evaluateCouponEligibility`.
  static CouponValidationResult validateCouponLocally({
    required CouponModel coupon,
    String? enteredCode,
    required double subtotal,
    required int totalQuantity,
    String normalDiscountType = 'none',
    double normalDiscountValue = 0.0,
    double? normalDiscountAmountOverride,
    List<AppliedCouponEntry> existingCoupons = const [],
    int? targetQuantity,
    double taxPercentage = 0.0,
    TaxGroupModel? taxGroup,
    List<OrderPricingItem>? items,
    bool? productBasedTaxEnabled,
    DateTime? now,
  }) {
    // Check 7: Code match (when manually typed)
    if (enteredCode != null) {
      final cleanEntered = CouponModel.normalizeCouponCode(enteredCode);
      final cleanConfig = CouponModel.normalizeCouponCode(coupon.couponCode);
      if (cleanEntered.isEmpty || cleanEntered != cleanConfig) {
        return const CouponValidationResult(
          ok: false,
          errorCode: 'COUPON_CODE_MISMATCH',
          title: 'Invalid Coupon Code',
          message: 'Entered coupon code does not match the configured coupon code.',
        );
      }
    }

    // Check 1 & 8: Status Active
    if (!coupon.isActive) {
      return CouponValidationResult(
        ok: false,
        errorCode: 'COUPON_INACTIVE',
        title: 'Coupon Unavailable',
        message: 'Coupon "${coupon.couponName}" is currently inactive or disabled.',
      );
    }

    final current = now ?? DateTime.now();
    final todayYmd = _formatYmd(current);

    // Check 2 & 8: Date window
    if (coupon.startDate.isNotEmpty &&
        todayYmd.compareTo(coupon.startDate) < 0) {
      return CouponValidationResult(
        ok: false,
        errorCode: 'COUPON_NOT_STARTED',
        title: 'Coupon Not Active Yet',
        message:
            'Coupon "${coupon.couponName}" becomes active on ${coupon.startDate}.',
      );
    }
    if (coupon.endDate.isNotEmpty && todayYmd.compareTo(coupon.endDate) > 0) {
      return CouponValidationResult(
        ok: false,
        errorCode: 'COUPON_EXPIRED',
        title: 'Coupon Expired',
        message: 'Coupon "${coupon.couponName}" expired on ${coupon.endDate}.',
      );
    }

    // Check 3: Daily time window
    final startParsed = _parseTimeToSeconds(coupon.startTime);
    final endParsed = _parseTimeToSeconds(coupon.endTime);
    if (startParsed != null && endParsed != null) {
      final nowSecs =
          current.hour * 3600 + current.minute * 60 + current.second;
      final inWindow = startParsed.seconds <= endParsed.seconds
          ? (nowSecs >= startParsed.seconds && nowSecs <= endParsed.seconds)
          : (nowSecs >= startParsed.seconds || nowSecs <= endParsed.seconds);
      if (!inWindow) {
        return CouponValidationResult(
          ok: false,
          errorCode: 'COUPON_TIME_INVALID',
          title: 'Coupon Outside Valid Hours',
          message:
              'Coupon "${coupon.couponName}" is valid only between ${startParsed.hm} and ${endParsed.hm}.',
        );
      }
    }

    final targetKey = AppliedCouponEntry.keyForCoupon(coupon);
    var existingSameQty = 0;
    var otherCouponsDiscount = 0.0;
    final otherEntries = <AppliedCouponEntry>[];
    for (final entry in existingCoupons) {
      if (entry.uniqueKey == targetKey) {
        existingSameQty += entry.quantity;
      } else {
        otherEntries.add(entry);
      }
    }
    final reqQty = (targetQuantity ?? (existingSameQty > 0 ? existingSameQty + 1 : 1))
        .clamp(1, 999999);

    // Check 6: Remaining quantity available (>= requested quantity)
    if (coupon.remainingQuantity <= 0) {
      return CouponValidationResult(
        ok: false,
        errorCode: 'COUPON_OUT_OF_STOCK',
        title: 'Coupon Limit Reached',
        message:
            'Coupon "${coupon.couponName}" has no remaining redemptions available.',
      );
    }
    if (reqQty > coupon.remainingQuantity) {
      return CouponValidationResult(
        ok: false,
        errorCode: 'COUPON_QUANTITY_EXCEEDED',
        title: 'Coupon Limit Reached',
        message:
            'Coupon "${coupon.couponName}" only has ${coupon.remainingQuantity} redemption(s) remaining (requested $reqQty).',
      );
    }

    // Check 4: Minimum purchase amount
    final s = round2(math.max(0.0, subtotal));
    final minPurchase = round2(math.max(0.0, coupon.minPurchaseAmount));
    if (s < minPurchase) {
      return CouponValidationResult(
        ok: false,
        errorCode: 'MIN_PURCHASE_NOT_MET',
        title: 'Minimum Purchase Required',
        message:
            'Minimum cart subtotal of ${formatCurrency(minPurchase)} is required for coupon "${coupon.couponName}" (current subtotal: ${formatCurrency(s)}).',
      );
    }

    // Check 5: Minimum quantity
    if (totalQuantity < coupon.minQuantity) {
      return CouponValidationResult(
        ok: false,
        errorCode: 'MIN_QUANTITY_NOT_MET',
        title: 'Minimum Quantity Required',
        message:
            'At least ${coupon.minQuantity} product(s) are required in the cart for coupon "${coupon.couponName}" (current quantity: $totalQuantity).',
      );
    }

    // Combined discount check against existing normal discount + other applied coupons
    final dNorm = normalDiscountAmountOverride != null
        ? round2(math.min(s, math.max(0.0, normalDiscountAmountOverride)))
        : computeNormalDiscount(
            subtotal: s,
            discountType: normalDiscountType,
            discountValue: normalDiscountValue,
          );
    for (final o in otherEntries) {
      otherCouponsDiscount = round2(otherCouponsDiscount + o.totalDiscountForSubtotal(s));
    }
    final remainingEligible = round2(math.max(0.0, s - dNorm - otherCouponsDiscount));
    final unitDiscount = computeCouponDiscountAmount(subtotal: s, coupon: coupon);
    final couponDiscountAmount = round2(unitDiscount * reqQty);

    if (couponDiscountAmount <= 0) {
      return const CouponValidationResult(
        ok: false,
        errorCode: 'INVALID_DISCOUNT_AMOUNT',
        title: exceededDiscountTitle,
        message: 'This coupon yields a ₹0.00 discount for the current cart.',
      );
    }

    if (couponDiscountAmount > remainingEligible) {
      return CouponValidationResult(
        ok: false,
        errorCode: 'EXCEEDS_REMAINING_AFTER_DISCOUNT',
        title: exceededDiscountTitle,
        message: otherCouponsDiscount > 0
            ? 'The combined coupon discounts exceed the remaining eligible cart amount after the existing discount.\n\nPlease reduce coupon quantity, remove a coupon, or adjust the normal discount.'
            : exceededDiscountMessage,
        remainingEligibleAmount: remainingEligible,
        existingDiscountAmount: round2(dNorm + otherCouponsDiscount),
        couponDiscountAmount: couponDiscountAmount,
      );
    }

    final combinedEntries = <AppliedCouponEntry>[
      ...otherEntries,
      AppliedCouponEntry(coupon: coupon, quantity: reqQty),
    ];

    final breakdown = computeTotals(
      subtotal: s,
      normalDiscountType: normalDiscountType,
      normalDiscountValue: normalDiscountValue,
      normalDiscountAmountOverride: dNorm,
      taxPercentage: taxPercentage,
      taxGroup: taxGroup,
      coupons: combinedEntries,
      items: items,
      productBasedTaxEnabled: productBasedTaxEnabled,
    );

    return CouponValidationResult(
      ok: true,
      title: 'Coupon Applied',
      message: 'Coupon "${coupon.couponName}" applied successfully.',
      coupon: coupon,
      pricing: breakdown,
      remainingEligibleAmount: remainingEligible,
      existingDiscountAmount: round2(dNorm + otherCouponsDiscount),
      couponDiscountAmount: couponDiscountAmount,
    );
  }
}

class _ParsedTime {
  final int seconds;
  final String hm;
  const _ParsedTime({required this.seconds, required this.hm});
}

