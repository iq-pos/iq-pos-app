import 'dart:convert';
import 'dart:typed_data';

import '../constants/app_constants.dart';
import '../models/tax_model.dart';
import '../state/product_catalog.dart';
import '../utils/currency.dart';
import '../utils/refund_calculator.dart';

// ══════════════════════════════════════════════════════
//  RECEIPT MODELS
//
//  Mirrors the `{ businessName, storeLogo, order, items }` payload the
//  JavaScript renderer hands to `printers:printReceipt`, plus the per-printer
//  fields the Electron main process merges in (logo, address lines, phone).
// ══════════════════════════════════════════════════════

/// Which document a print job is asking for.
///
/// Both are built from the same [ReceiptData]; only the ESC/POS layout differs.
/// A kitchen ticket carries no money at all — the line cook needs the dish and
/// the count, and printing prices there just invites the wrong paper reaching
/// the customer.
enum PrintDocument { receipt, kitchenTicket, voidTicket }

/// A combo component or modifier line printed under its parent item.
class ReceiptSubItem {
  final int id;
  final String name;
  final double price;
  final int quantity;
  final List<ReceiptSubItem> modifiers;

  const ReceiptSubItem({
    required this.id,
    required this.name,
    this.price = 0.0,
    this.quantity = 1,
    this.modifiers = const [],
  });
}

/// One printed line item. `lineTotal` is the extended price (unit × qty),
/// exactly like the JS `item.lineTotal`.
class ReceiptItem {
  final int cartItemId;
  final int? productId;
  final int? categoryId;
  final bool? labelPrinterEnabled;
  final String name;
  final int quantity;
  final double lineTotal;
  final int refundedQuantity;
  final bool isRefunded;
  final List<ReceiptSubItem> comboItems;
  final List<ReceiptSubItem> selectedModifiers;
  final List<String> rawSubLines;
  final String? notes;
  final double productTaxAmount;
  final bool hasProductBasedTax;

  bool get hasNotes => notes != null && notes!.trim().isNotEmpty;

  const ReceiptItem({
    required this.cartItemId,
    this.productId,
    this.categoryId,
    this.labelPrinterEnabled,
    required this.name,
    required this.quantity,
    required this.lineTotal,
    this.refundedQuantity = 0,
    this.isRefunded = false,
    this.comboItems = const [],
    this.selectedModifiers = const [],
    this.rawSubLines = const [],
    this.notes,
    this.productTaxAmount = 0.0,
    this.hasProductBasedTax = false,
  });

  bool get shouldShowProductTax => hasProductBasedTax && productTaxAmount > 0;

  ReceiptItem copyWith({
    int? cartItemId,
    int? productId,
    int? categoryId,
    bool? labelPrinterEnabled,
    String? name,
    int? quantity,
    double? lineTotal,
    int? refundedQuantity,
    bool? isRefunded,
    List<ReceiptSubItem>? comboItems,
    List<ReceiptSubItem>? selectedModifiers,
    List<String>? rawSubLines,
    String? notes,
    double? productTaxAmount,
    bool? hasProductBasedTax,
  }) {
    return ReceiptItem(
      cartItemId: cartItemId ?? this.cartItemId,
      productId: productId ?? this.productId,
      categoryId: categoryId ?? this.categoryId,
      labelPrinterEnabled: labelPrinterEnabled ?? this.labelPrinterEnabled,
      name: name ?? this.name,
      quantity: quantity ?? this.quantity,
      lineTotal: lineTotal ?? this.lineTotal,
      refundedQuantity: refundedQuantity ?? this.refundedQuantity,
      isRefunded: isRefunded ?? this.isRefunded,
      comboItems: comboItems ?? this.comboItems,
      selectedModifiers: selectedModifiers ?? this.selectedModifiers,
      rawSubLines: rawSubLines ?? this.rawSubLines,
      notes: notes ?? this.notes,
      productTaxAmount: productTaxAmount ?? this.productTaxAmount,
      hasProductBasedTax: hasProductBasedTax ?? this.hasProductBasedTax,
    );
  }

  /// Builds a receipt line from a backend order item.
  ///
  /// The Flutter backend stores combo components / modifiers inline in
  /// `product_name` as extra lines prefixed with `>` (combo) or `•`
  /// (modifier). They are split back out here so the printed receipt renders
  /// them as separate `  > name` rows just like the JavaScript version.
  static String _formatOrderModifierLabel(Map<dynamic, dynamic> rawMod) {
    final name =
        (rawMod['modifier_name'] ?? rawMod['name'] ?? '').toString().trim();
    final qty = AppConstants.parseInt(rawMod['quantity'], 1);
    final unitPrice = AppConstants.parseDouble(
      rawMod['unit_price'] ?? rawMod['price'],
    );
    final total = unitPrice * qty;
    final qtySuffix = qty > 1 ? ' (x$qty)' : '';
    final priceSuffix = total > 0 ? ' (+${formatCurrency(total)})' : '';
    return '$name$qtySuffix$priceSuffix';
  }

  static ({
    String mainName,
    List<ReceiptSubItem> combos,
    List<ReceiptSubItem> modifiers,
    List<String> subLines,
  }) _parseOrderItemCustomizationLines(Map<String, dynamic> raw) {
    final rawName = raw['product_name'] as String? ?? 'Product';
    final lines = rawName.split('\n');
    final mainName = lines.isEmpty ? rawName : lines.first.trim();

    final combos = <ReceiptSubItem>[];
    final comboModBuffers = <List<ReceiptSubItem>>[];
    final modifiers = <ReceiptSubItem>[];
    final subLines = <String>[];

    final rawComboItems = raw['combo_items'];
    final hasStructuredCombos =
        rawComboItems is List && rawComboItems.isNotEmpty;
    if (hasStructuredCombos) {
      for (final entry in rawComboItems) {
        if (entry is! Map) continue;
        final comboName = (entry['included_product_name'] ??
                entry['name'] ??
                entry['product_name'] ??
                'Item')
            .toString()
            .trim();
        final entryProductId = AppConstants.parseInt(
          entry['included_product_id'] ?? entry['product_id'],
          0,
        );
        final ciMods = <ReceiptSubItem>[];
        var rawCiMods = entry['modifiers'];
        if ((rawCiMods is! List || rawCiMods.isEmpty) &&
            entryProductId > 0 &&
            raw['modifiers'] is List) {
          rawCiMods = (raw['modifiers'] as List)
              .where((m) =>
                  m is Map &&
                  AppConstants.parseInt(m['included_product_id'], 0) ==
                      entryProductId)
              .toList(growable: false);
        }
        if (rawCiMods is List) {
          for (final m in rawCiMods) {
            if (m is! Map) continue;
            final label = _formatOrderModifierLabel(m);
            final qty = AppConstants.parseInt(m['quantity'], 1);
            final unitPrice = AppConstants.parseDouble(
              m['unit_price'] ?? m['price'],
            );
            if (label.isNotEmpty) {
              ciMods.add(
                ReceiptSubItem(
                  id: ciMods.length,
                  name: label,
                  price: unitPrice * qty,
                  quantity: qty < 1 ? 1 : qty,
                ),
              );
            }
          }
        }
        combos.add(ReceiptSubItem(
          id: combos.length,
          name: comboName,
          modifiers: ciMods,
        ));
      }
    }

    final rawMods = raw['modifiers'];
    final structuredNormalMods = <ReceiptSubItem>[];
    if (!hasStructuredCombos && rawMods is List) {
      for (final m in rawMods) {
        if (m is! Map) continue;
        if (m['included_product_id'] != null) continue;
        final label = _formatOrderModifierLabel(m);
        final qty = AppConstants.parseInt(m['quantity'], 1);
        final unitPrice = AppConstants.parseDouble(
          m['unit_price'] ?? m['price'],
        );
        if (label.isNotEmpty) {
          structuredNormalMods.add(
            ReceiptSubItem(
              id: structuredNormalMods.length,
              name: label,
              price: unitPrice * qty,
              quantity: qty < 1 ? 1 : qty,
            ),
          );
        }
      }
    }
    final hasStructuredNormalMods = structuredNormalMods.isNotEmpty;

    if (hasStructuredCombos) {
      for (final ci in combos) {
        subLines.add('> ${ci.name}');
        for (final m in ci.modifiers) {
          subLines.add('  • ${m.name}');
        }
      }
    } else if (hasStructuredNormalMods) {
      modifiers.addAll(structuredNormalMods);
      for (final m in modifiers) {
        subLines.add('• ${m.name}');
      }
    } else {
      for (var i = 1; i < lines.length; i++) {
        final preserved = lines[i].trimRight();
        final trimmed = preserved.trim();
        if (trimmed.isEmpty) continue;
        subLines.add(preserved);

        if (trimmed.startsWith('>')) {
          combos.add(ReceiptSubItem(
            id: combos.length,
            name: trimmed.substring(1).trim(),
          ));
          comboModBuffers.add(<ReceiptSubItem>[]);
        } else {
          final cleaned = (trimmed.startsWith('•') || trimmed.startsWith('*'))
              ? trimmed.substring(1).trim()
              : trimmed;
          if (preserved.startsWith('  ') && comboModBuffers.isNotEmpty) {
            final target = comboModBuffers.last;
            target.add(ReceiptSubItem(id: target.length, name: cleaned));
          } else {
            modifiers.add(ReceiptSubItem(id: modifiers.length, name: cleaned));
          }
        }
      }

      if (comboModBuffers.isNotEmpty) {
        for (var i = 0; i < combos.length && i < comboModBuffers.length; i++) {
          if (comboModBuffers[i].isNotEmpty) {
            combos[i] = ReceiptSubItem(
              id: combos[i].id,
              name: combos[i].name,
              modifiers: comboModBuffers[i],
            );
          }
        }
      }
    }

    return (
      mainName: mainName,
      combos: combos,
      modifiers: modifiers,
      subLines: subLines,
    );
  }

  /// Extracts display sub-lines (combo components and modifiers) from a raw
  /// order/ticket item map, preserving indentation and synthesizing lines from
  /// structured `combo_items` / `modifiers` when `product_name` is single-line.
  static List<String> buildOrderItemSubLines(Map<String, dynamic> raw) =>
      _parseOrderItemCustomizationLines(raw).subLines;

  factory ReceiptItem.fromOrderItem(Map<String, dynamic> raw, int index) {
    final quantity = AppConstants.parseInt(raw['quantity'], 1);
    final rawRefunded = AppConstants.parseInt(raw['refunded_quantity'], 0);
    final refundedQty = rawRefunded.clamp(0, quantity < 0 ? 0 : quantity);
    final unitPrice = AppConstants.parseDouble(raw['price']);

    // `line_total` is used when the backend provides it, otherwise it is
    // derived the same way the order-details screen derives it.
    final lineTotal = raw['line_total'] != null
        ? AppConstants.parseDouble(raw['line_total'])
        : unitPrice * quantity;

    final parsed = _parseOrderItemCustomizationLines(raw);

    final pId = raw['product_id'] != null ? AppConstants.parseInt(raw['product_id'], 0) : null;
    final productId = (pId != null && pId > 0) ? pId : null;
    final cId = raw['category_id'] != null ? AppConstants.parseInt(raw['category_id'], 0) : null;
    final categoryId = (cId != null && cId > 0)
        ? cId
        : (productId != null ? ProductCatalog.instance.productById(productId)?.categoryId : null);
    final rawLabelFlag = raw['label_printer_enabled'];
    final bool? parsedLabelFlag =
        raw.containsKey('label_printer_enabled') && rawLabelFlag != null
            ? (rawLabelFlag == true ||
                rawLabelFlag == 1 ||
                rawLabelFlag == '1' ||
                (rawLabelFlag is String &&
                    const {'true', '1', 'enable', 'enabled'}
                        .contains(rawLabelFlag.trim().toLowerCase())))
            : null;
    final bool? labelEnabled = parsedLabelFlag ??
        (productId != null
            ? ProductCatalog.instance.productById(productId)?.labelPrinterEnabled
            : null);

    final rawNotes = raw['notes']?.toString().trim();
    final itemNotes = (rawNotes != null && rawNotes.isNotEmpty) ? rawNotes : null;

    final parsedItemTax = ItemTaxBreakdown.tryParse(raw['tax_breakdown']);
    final bool hasProdTax = parsedItemTax != null
        ? (parsedItemTax.source == 'product_wise' &&
            parsedItemTax.productTaxEnabled &&
            parsedItemTax.totalTaxAmount > 0)
        : (raw['has_product_based_tax'] == true &&
            AppConstants.parseDouble(raw['product_tax_amount']) > 0);
    final double prodTaxAmt = parsedItemTax != null && hasProdTax
        ? parsedItemTax.totalTaxAmount
        : (hasProdTax ? AppConstants.parseDouble(raw['product_tax_amount']) : 0.0);

    return ReceiptItem(
      cartItemId: AppConstants.parseInt(raw['id'], index),
      productId: productId,
      categoryId: categoryId,
      labelPrinterEnabled: labelEnabled,
      name: parsed.mainName,
      quantity: quantity,
      lineTotal: lineTotal,
      refundedQuantity: refundedQty,
      comboItems: parsed.combos,
      selectedModifiers: parsed.modifiers,
      rawSubLines: parsed.subLines,
      notes: itemNotes,
      productTaxAmount: prodTaxAmt,
      hasProductBasedTax: hasProdTax,
    );
  }
}

class ReceiptCouponEntry {
  final int? couponId;
  final String couponName;
  final String? couponCode;
  final String? couponType;
  final String deductionMode; // 'before_gst' | 'after_gst'
  final int quantity;
  final double unitDiscountAmount;
  final double actualDiscountAmount;

  const ReceiptCouponEntry({
    this.couponId,
    required this.couponName,
    this.couponCode,
    this.couponType,
    required this.deductionMode,
    this.quantity = 1,
    double? unitDiscountAmount,
    required this.actualDiscountAmount,
  }) : unitDiscountAmount = unitDiscountAmount ?? actualDiscountAmount;

  bool get isBeforeGst => deductionMode == 'before_gst';
  bool get isAfterGst => deductionMode != 'before_gst';

  /// Expands quantity > 1 into separate entries so every applied coupon instance
  /// renders its own line on printed, previewed, and PDF receipts.
  List<ReceiptCouponEntry> expandSingleApplications() {
    final qty = quantity < 1 ? 1 : quantity;
    if (qty == 1) return [this];
    final unit = unitDiscountAmount > 0
        ? unitDiscountAmount
        : double.parse((actualDiscountAmount / qty).toStringAsFixed(2));
    final out = <ReceiptCouponEntry>[];
    var rem = double.parse(actualDiscountAmount.toStringAsFixed(2));
    for (var i = 0; i < qty; i++) {
      final isLast = i == qty - 1;
      final amt = isLast
          ? double.parse((rem < 0 ? 0.0 : rem).toStringAsFixed(2))
          : double.parse((unit > rem ? rem : unit).toStringAsFixed(2));
      rem = double.parse((rem - amt).toStringAsFixed(2));
      out.add(ReceiptCouponEntry(
        couponId: couponId,
        couponName: couponName,
        couponCode: couponCode,
        couponType: couponType,
        deductionMode: deductionMode,
        quantity: 1,
        unitDiscountAmount: amt,
        actualDiscountAmount: amt,
      ));
    }
    return out;
  }

  static List<ReceiptCouponEntry> listFromOrderMap(Map<String, dynamic> raw) {
    dynamic rawList = raw['applied_coupons'] ?? raw['coupon_details_list'];
    if (rawList == null && raw['applied_coupons_json'] != null) {
      final j = raw['applied_coupons_json'];
      if (j is List) {
        rawList = j;
      } else if (j is String && j.trim().isNotEmpty) {
        try {
          rawList = jsonDecode(j);
        } catch (_) {}
      }
    }
    if (rawList is List && rawList.isNotEmpty) {
      final out = <ReceiptCouponEntry>[];
      for (final item in rawList) {
        if (item is! Map) continue;
        final m = Map<String, dynamic>.from(item);
        final nested = m['coupon'] is Map ? Map<String, dynamic>.from(m['coupon'] as Map) : null;
        final qty = AppConstants.parseInt(m['quantity'] ?? 1, 1).clamp(1, 999999);
        final cType = (m['coupon_type'] ?? nested?['coupon_type'] ?? 'Discount').toString().trim();
        final rawMode = m['deduction_mode']?.toString().trim().toLowerCase();
        final dMode = (rawMode == 'before_gst' || rawMode == 'after_gst')
            ? rawMode!
            : (cType.toLowerCase() == 'discount' ? 'before_gst' : 'after_gst');
        final rawName = (m['coupon_name'] ?? nested?['coupon_name'] ?? '').toString().trim();
        final name = rawName.isNotEmpty ? rawName : 'Coupon Discount';
        final code = (m['coupon_code'] ?? nested?['coupon_code'])?.toString().trim();
        final actualDisc = AppConstants.parseDouble(
          m['actual_discount_amount'] ?? m['coupon_discount_amount'],
        );
        final unitDisc = AppConstants.parseDouble(m['unit_discount_amount']);
        out.add(ReceiptCouponEntry(
          couponId: m['coupon_id'] != null ? AppConstants.parseInt(m['coupon_id'], 0) : null,
          couponName: name,
          couponCode: code,
          couponType: cType,
          deductionMode: dMode,
          quantity: qty,
          unitDiscountAmount: unitDisc > 0 ? unitDisc : null,
          actualDiscountAmount: actualDisc,
        ));
      }
      if (out.isNotEmpty) return out;
    }

    final cDetails = raw['coupon_details'] is Map
        ? Map<String, dynamic>.from(raw['coupon_details'] as Map)
        : null;
    final cDiscount = AppConstants.parseDouble(
      raw['coupon_discount_amount'] ?? cDetails?['actual_discount_amount'],
    );
    final rawName = (cDetails?['coupon_name'] ?? raw['coupon_name'] ?? '').toString().trim();
    if (cDiscount > 0 || rawName.isNotEmpty || raw['applied_coupon_code'] != null) {
      final cType = (cDetails?['coupon_type'] ?? raw['coupon_type'] ?? '').toString().trim();
      final rawMode = (cDetails?['deduction_mode'] ?? raw['coupon_deduction_mode'])
          ?.toString()
          .trim()
          .toLowerCase();
      final dMode = (rawMode == 'before_gst' || rawMode == 'after_gst')
          ? rawMode!
          : (cType.toLowerCase() == 'discount' ? 'before_gst' : 'after_gst');
      final qty = AppConstants.parseInt(cDetails?['quantity'] ?? 1, 1).clamp(1, 999999);
      final unitDisc = AppConstants.parseDouble(cDetails?['unit_discount_amount']);
      return [
        ReceiptCouponEntry(
          couponId: raw['applied_coupon_id'] != null
              ? AppConstants.parseInt(raw['applied_coupon_id'], 0)
              : null,
          couponName: rawName.isNotEmpty ? rawName : 'Coupon Discount',
          couponCode: (cDetails?['coupon_code'] ?? raw['applied_coupon_code'])?.toString().trim(),
          couponType: cType.isNotEmpty ? cType : null,
          deductionMode: dMode,
          quantity: qty,
          unitDiscountAmount: unitDisc > 0 ? unitDisc : null,
          actualDiscountAmount: cDiscount,
        ),
      ];
    }
    return const [];
  }
}

/// Order-level totals printed in the receipt footer.
class ReceiptOrder {
  final String? orderNumber;
  final String? status;
  final double? subtotal;
  final double? discount;
  final double? taxAmount;
  final double? taxPercentage;
  final double? total;
  final double? originalAmount;
  final double? roundOffAmount;
  final double? payableAmount;
  final String? roundOffType;
  final bool roundOffEnabled;
  final double? roundOffValue;
  final RefundSummaryValues? remainingSummaryData;
  final double totalRefundedAmount;
  final double refundedSubtotal;
  final double refundedDiscountAmount;
  final double refundedCouponAmount;
  final double refundedTaxAmount;
  final String? refundStatus;
  final DateTime? createdAt;

  /// Multi-tax breakdown for the order (empty list when single-tax / legacy).
  final List<OrderTaxBreakdownItem> taxBreakdown;

  /// Remaining tax breakdown after partial refunds.
  final List<OrderTaxBreakdownItem> remainingTaxBreakdown;

  /// Refunded tax breakdown (cumulative across all refunds).
  final List<OrderTaxBreakdownItem> refundedTaxBreakdown;

  /// Context the kitchen ticket prints instead of the money columns: what kind
  /// of order it is, where it goes, and which station rang it. All optional —
  /// the customer receipt ignores them.
  final String? orderType;
  final String? tableName;
  final int? pax;
  final String? customerName;
  final String? customerPhone;
  final String? deliveryAddress;
  final String? deliveryPartnerName;
  final String? deliveryPartnerPhone;
  final double deliveryFee;
  final String? terminalName;
  final String? paymentMethod;
  final List<Map<String, dynamic>>? splitPayments;
  final int pointsEarned;
  final int pointsRedeemed;
  final List<Map<String, dynamic>> refundDestinationTotals;

  /// Coupon snapshot fields (populated from `sales_coupon_details` or active
  /// order checkout snapshot). Supports both single legacy fields and multi-coupon `coupons`.
  final String? couponName;
  final String? couponCode;
  final String? couponType;
  final double couponDiscount;
  final String? couponDeductionMode;
  final String? couponAppliedAt;
  final List<ReceiptCouponEntry> coupons;
  final double? couponBeforeGstDiscountOverride;
  final double? couponAfterGstDiscountOverride;

  const ReceiptOrder({
    this.orderNumber,
    this.status,
    this.subtotal,
    this.discount,
    this.taxAmount,
    this.taxPercentage,
    this.total,
    this.originalAmount,
    this.roundOffAmount,
    this.payableAmount,
    this.roundOffType,
    this.roundOffEnabled = false,
    this.roundOffValue,
    this.remainingSummaryData,
    this.totalRefundedAmount = 0.0,
    this.refundedSubtotal = 0.0,
    this.refundedDiscountAmount = 0.0,
    this.refundedCouponAmount = 0.0,
    this.refundedTaxAmount = 0.0,
    this.refundStatus,
    this.createdAt,
    this.taxBreakdown = const [],
    this.remainingTaxBreakdown = const [],
    this.refundedTaxBreakdown = const [],
    this.orderType,
    this.tableName,
    this.pax,
    this.customerName,
    this.customerPhone,
    this.deliveryAddress,
    this.deliveryPartnerName,
    this.deliveryPartnerPhone,
    this.deliveryFee = 0.0,
    this.terminalName,
    this.paymentMethod,
    this.splitPayments,
    this.pointsEarned = 0,
    this.pointsRedeemed = 0,
    this.refundDestinationTotals = const [],
    this.couponName,
    this.couponCode,
    this.couponType,
    this.couponDiscount = 0.0,
    this.couponDeductionMode,
    this.couponAppliedAt,
    this.coupons = const [],
    this.couponBeforeGstDiscountOverride,
    this.couponAfterGstDiscountOverride,
  });

  /// Returns a copy with updated loyalty points values (used when the async
  /// points settings read finishes after the receipt preview is already open).
  ReceiptOrder copyWithPoints({
    int? pointsEarned,
    int? pointsRedeemed,
  }) {
    return ReceiptOrder(
      orderNumber: orderNumber,
      status: status,
      subtotal: subtotal,
      discount: discount,
      taxAmount: taxAmount,
      taxPercentage: taxPercentage,
      total: total,
      originalAmount: originalAmount,
      roundOffAmount: roundOffAmount,
      payableAmount: payableAmount,
      roundOffType: roundOffType,
      roundOffEnabled: roundOffEnabled,
      roundOffValue: roundOffValue,
      remainingSummaryData: remainingSummaryData,
      totalRefundedAmount: totalRefundedAmount,
      refundedSubtotal: refundedSubtotal,
      refundedDiscountAmount: refundedDiscountAmount,
      refundedCouponAmount: refundedCouponAmount,
      refundedTaxAmount: refundedTaxAmount,
      refundStatus: refundStatus,
      createdAt: createdAt,
      taxBreakdown: taxBreakdown,
      remainingTaxBreakdown: remainingTaxBreakdown,
      refundedTaxBreakdown: refundedTaxBreakdown,
      orderType: orderType,
      tableName: tableName,
      pax: pax,
      customerName: customerName,
      customerPhone: customerPhone,
      deliveryAddress: deliveryAddress,
      deliveryPartnerName: deliveryPartnerName,
      deliveryPartnerPhone: deliveryPartnerPhone,
      deliveryFee: deliveryFee,
      terminalName: terminalName,
      paymentMethod: paymentMethod,
      splitPayments: splitPayments,
      pointsEarned: pointsEarned ?? this.pointsEarned,
      pointsRedeemed: pointsRedeemed ?? this.pointsRedeemed,
      refundDestinationTotals: refundDestinationTotals,
      couponName: couponName,
      couponCode: couponCode,
      couponType: couponType,
      couponDiscount: couponDiscount,
      couponDeductionMode: couponDeductionMode,
      couponAppliedAt: couponAppliedAt,
      coupons: coupons,
      couponBeforeGstDiscountOverride: couponBeforeGstDiscountOverride,
      couponAfterGstDiscountOverride: couponAfterGstDiscountOverride,
    );
  }

  bool get isSplitPayment =>
      paymentMethod?.trim().toLowerCase() == 'split' ||
      (splitPayments != null && splitPayments!.length > 1);

  bool get hasRefund => totalRefundedAmount > 0;

  bool get hasProportionalRefundDetails =>
      hasRefund &&
      (refundedSubtotal > 0 ||
          refundedDiscountAmount > 0 ||
          refundedCouponAmount > 0 ||
          refundedTaxAmount > 0);

  RefundSummaryValues get remainingSummary {
    if (remainingSummaryData != null) return remainingSummaryData!;
    final s0 = RefundCalculator.round2((subtotal ?? 0.0).clamp(0.0, double.infinity));
    final d0 = RefundCalculator.round2((discount ?? 0.0).clamp(0.0, double.infinity));
    final c0 = RefundCalculator.round2(effectiveCouponDiscount.clamp(0.0, double.infinity));
    final tax0 = RefundCalculator.round2((taxAmount ?? 0.0).clamp(0.0, double.infinity));
    final g0 = RefundCalculator.round2(effectivePayableAmount.clamp(0.0, double.infinity));

    final isAllRefunded =
        refundStatus == 'Fully Refunded' || (s0 > 0 && refundedSubtotal >= s0 - 0.001);
    if (isAllRefunded) return RefundSummaryValues.zero;

    final remSub = RefundCalculator.round2((s0 - refundedSubtotal).clamp(0.0, double.infinity));
    final remDisc = RefundCalculator.round2((d0 - refundedDiscountAmount).clamp(0.0, double.infinity));
    final remCoup = RefundCalculator.round2((c0 - refundedCouponAmount).clamp(0.0, double.infinity));
    final remTax = RefundCalculator.round2((tax0 - refundedTaxAmount).clamp(0.0, double.infinity));
    final remSplit = RefundCalculator.splitCouponAmountProportional(
      remCoup,
      beforeGstCouponDiscount,
      afterGstCouponDiscount,
      couponDeductionMode ?? 'after_gst',
    );
    final remTaxable = RefundCalculator.round2(
      (remSub - remDisc - remSplit.beforeGst).clamp(0.0, double.infinity),
    );
    final remTotalIncl = RefundCalculator.round2(remTaxable + remTax);
    final remPreRound = RefundCalculator.round2(
      (remTotalIncl - remSplit.afterGst).clamp(0.0, double.infinity),
    );

    final roCfg = RefundCalculator.resolveOrderRoundOffSettings({
      'original_amount': originalAmount ?? effectiveOriginalAmount,
      'round_off_amount': roundOffAmount ?? 0.0,
      'payable_amount': g0,
      'grand_total': total ?? g0,
      'round_off_enabled': roundOffEnabled || hasRoundOff,
      'round_off_type': roundOffType,
      'round_off_value': roundOffValue,
    });

    if (roCfg.enabled) {
      final ro = RefundCalculator.applyRoundOff(
        remPreRound,
        enabled: true,
        type: roCfg.type,
        value: roCfg.value,
      );
      return RefundSummaryValues(
        subtotal: remSub,
        discountAmount: remDisc,
        couponAmount: remCoup,
        taxableSubtotal: remTaxable,
        taxAmount: remTax,
        totalInclGst: remTotalIncl,
        originalAmount: ro.originalAmount,
        roundOffAmount: ro.roundOffAmount,
        payableAmount: ro.payableAmount,
        finalTotal: ro.payableAmount,
      );
    }

    final remFinal = RefundCalculator.round2((g0 - totalRefundedAmount).clamp(0.0, double.infinity));

    return RefundSummaryValues(
      subtotal: remSub,
      discountAmount: remDisc,
      couponAmount: remCoup,
      taxableSubtotal: remTaxable,
      taxAmount: remTax,
      totalInclGst: remTotalIncl,
      originalAmount: remPreRound,
      roundOffAmount: 0.0,
      payableAmount: remFinal,
      finalTotal: remFinal,
    );
  }

  bool get hasProductWiseTax =>
      taxBreakdown.any((t) => t.taxSource == 'product_wise');

  double computeProductBasedTaxTotal([List<ReceiptItem>? fallbackItems]) {
    final fromTb = taxBreakdown
        .where((t) => t.taxSource == 'product_wise')
        .fold<double>(0.0, (sum, t) => sum + t.taxAmount);
    if (fromTb > 0) return RefundCalculator.round2(fromTb);
    if (fallbackItems != null && fallbackItems.isNotEmpty) {
      return RefundCalculator.round2(
        fallbackItems
            .where((it) => it.shouldShowProductTax)
            .fold<double>(0.0, (sum, it) => sum + it.productTaxAmount),
      );
    }
    return 0.0;
  }

  List<({String label, double amount})> summaryTaxDisplayRows({
    bool consolidateProductTax = false,
    String fallbackTaxLabel = 'Tax',
    List<ReceiptItem>? fallbackItems,
  }) {
    final prodTax = computeProductBasedTaxTotal(fallbackItems);
    if (consolidateProductTax && prodTax > 0) {
      final rows = <({String label, double amount})>[];
      final nonProduct =
          taxBreakdown.where((t) => t.taxSource != 'product_wise').toList();
      if (nonProduct.isNotEmpty) {
        for (final t in nonProduct) {
          rows.add((label: t.displayLabel, amount: t.taxAmount));
        }
      } else {
        final nonProdFallback = RefundCalculator.round2(
          ((taxAmount ?? 0) - prodTax).clamp(0.0, double.infinity),
        );
        if (nonProdFallback > 0.009) {
          rows.add((label: fallbackTaxLabel, amount: nonProdFallback));
        }
      }
      rows.add((label: 'Product Based Tax', amount: prodTax));
      return rows;
    }

    final totalTax = taxAmount ?? 0;
    if (totalTax <= 0 && !hasProductWiseTax) return const [];
    if (hasDetailedTaxBreakdown) {
      return taxBreakdown
          .map((t) => (label: t.displayLabel, amount: t.taxAmount))
          .toList();
    }
    return [(label: fallbackTaxLabel, amount: totalTax)];
  }

  List<({String label, double amount})> remainingSummaryTaxDisplayRows({
    bool consolidateProductTax = false,
    String fallbackTaxLabel = 'Rem. Tax',
  }) {
    final remList = effectiveRemainingTaxBreakdown;
    final remProdTax = RefundCalculator.round2(
      remList
          .where((t) => t.taxSource == 'product_wise')
          .fold<double>(0.0, (sum, t) => sum + t.taxAmount),
    );
    if (consolidateProductTax && remProdTax > 0) {
      final rows = <({String label, double amount})>[];
      final nonProd = remList.where((t) => t.taxSource != 'product_wise');
      for (final t in nonProd) {
        rows.add((label: 'Rem. ${t.displayLabel}', amount: t.taxAmount));
      }
      rows.add((label: 'Rem. Product Based Tax', amount: remProdTax));
      return rows;
    }
    if ((taxAmount ?? 0) <= 0 && !hasProductWiseTax) return const [];
    if (hasDetailedTaxBreakdown) {
      return remList
          .map((t) => (label: 'Rem. ${t.displayLabel}', amount: t.taxAmount))
          .toList();
    }
    return [(label: fallbackTaxLabel, amount: remainingSummary.taxAmount)];
  }

  bool get hasDetailedTaxBreakdown =>
      taxBreakdown.length > 1 ||
      (taxBreakdown.isNotEmpty &&
          (!taxBreakdown.first.isDefault ||
              taxBreakdown.first.taxSource == 'product_wise'));

  List<OrderTaxBreakdownItem> get effectiveRemainingTaxBreakdown {
    if (remainingTaxBreakdown.isNotEmpty) return remainingTaxBreakdown;
    if (taxBreakdown.isEmpty) return const [];
    final s0 = (subtotal ?? 0.0).clamp(0.0, double.infinity);
    final isAllRefunded = refundStatus == 'Fully Refunded' ||
        (s0 > 0 && refundedSubtotal >= s0 - 0.001);
    if (isAllRefunded) {
      return taxBreakdown.map((t) => t.copyWith(taxAmount: 0.0)).toList();
    }
    if (refundedTaxBreakdown.isNotEmpty) {
      return RefundCalculator.subtractTaxBreakdowns(
        taxBreakdown,
        refundedTaxBreakdown,
      );
    }
    if (refundedTaxAmount > 0.0001) {
      return RefundCalculator.scaleTaxBreakdownProportional(
        taxBreakdown,
        0.0,
        targetSumOverride: remainingSummary.taxAmount,
      );
    }
    return taxBreakdown;
  }

  double get effectiveCouponDiscount {
    if (couponDiscount > 0) return couponDiscount;
    return RefundCalculator.round2(
      coupons.fold<double>(0.0, (s, c) => s + c.actualDiscountAmount),
    );
  }

  /// Expanded per-application list: e.g. 3 coupons (distinct or qty=3) yields 3 separate entries.
  List<ReceiptCouponEntry> get expandedCoupons {
    if (coupons.isNotEmpty) {
      return [
        for (final entry in coupons) ...entry.expandSingleApplications(),
      ];
    }
    if (hasCoupon) {
      final mode = isAfterGstCoupon ? 'after_gst' : 'before_gst';
      final fallbackName = (couponName != null && couponName!.trim().isNotEmpty)
          ? couponName!.trim()
          : 'Coupon Discount';
      return [
        ReceiptCouponEntry(
          couponName: fallbackName,
          couponCode: couponCode,
          couponType: couponType,
          deductionMode: mode,
          actualDiscountAmount: couponDiscount,
        ),
      ];
    }
    return const [];
  }

  List<ReceiptCouponEntry> get beforeGstExpandedCoupons =>
      expandedCoupons.where((c) => c.isBeforeGst).toList();

  List<ReceiptCouponEntry> get afterGstExpandedCoupons =>
      expandedCoupons.where((c) => c.isAfterGst).toList();

  double get beforeGstCouponDiscount {
    if (couponBeforeGstDiscountOverride != null) {
      return couponBeforeGstDiscountOverride!;
    }
    if (coupons.isEmpty) {
      return isBeforeGstCoupon ? couponDiscount : 0.0;
    }
    return RefundCalculator.round2(
      coupons.where((c) => c.isBeforeGst).fold<double>(0.0, (s, c) => s + c.actualDiscountAmount),
    );
  }

  double get afterGstCouponDiscount {
    if (couponAfterGstDiscountOverride != null) {
      return couponAfterGstDiscountOverride!;
    }
    if (coupons.isEmpty) {
      return isAfterGstCoupon ? couponDiscount : 0.0;
    }
    return RefundCalculator.round2(
      coupons.where((c) => c.isAfterGst).fold<double>(0.0, (s, c) => s + c.actualDiscountAmount),
    );
  }

  bool get hasBeforeGstCoupon => beforeGstExpandedCoupons.isNotEmpty;

  bool get hasAfterGstCoupon => afterGstExpandedCoupons.isNotEmpty;

  bool get hasCoupon =>
      coupons.isNotEmpty ||
      couponDiscount > 0 ||
      (couponCode != null && couponCode!.trim().isNotEmpty) ||
      (couponName != null && couponName!.trim().isNotEmpty);

  bool get isAfterGstCoupon {
    if (coupons.isNotEmpty) {
      return coupons.every((c) => c.isAfterGst);
    }
    final mode = couponDeductionMode?.trim().toLowerCase();
    if (mode == 'after_gst') return true;
    if (mode == 'before_gst') return false;
    final type = couponType?.trim().toLowerCase();
    return type == 'voucher' || type == 'promo code' || type == 'promo_code' || type == 'promocode';
  }

  bool get isBeforeGstCoupon =>
      coupons.isNotEmpty ? coupons.every((c) => c.isBeforeGst) : (hasCoupon && !isAfterGstCoupon);

  double get netAmount =>
      ((total ?? 0.0) - totalRefundedAmount).clamp(0.0, double.infinity);

  bool get hasRoundOff =>
      roundOffAmount != null && roundOffAmount!.abs() > 0.0001;

  double get effectiveOriginalAmount {
    if (originalAmount != null && originalAmount! > 0) {
      return originalAmount!;
    }
    if (hasRoundOff) {
      return RefundCalculator.round2((total ?? 0.0) - (roundOffAmount ?? 0.0));
    }
    return total ?? 0.0;
  }

  double get effectivePayableAmount =>
      payableAmount ?? (total ?? 0.0);

  String get effectiveRoundOffType {
    if (roundOffType != null && roundOffType!.trim().isNotEmpty) {
      return roundOffType!.trim();
    }
    return (roundOffAmount ?? 0.0) > 0 ? 'Round Up' : 'Round Down';
  }

  static String? _nonEmptyString(dynamic v) {
    if (v == null) return null;
    final s = v.toString().trim();
    return s.isEmpty ? null : s;
  }

  static List<Map<String, dynamic>>? _parseSplitPayments(dynamic raw) {
    if (raw == null) return null;
    if (raw is List) {
      final list = <Map<String, dynamic>>[];
      for (final item in raw) {
        if (item is Map) {
          list.add(Map<String, dynamic>.from(item));
        }
      }
      return list.isNotEmpty ? list : null;
    }
    if (raw is String && raw.trim().isNotEmpty) {
      try {
        final decoded = jsonDecode(raw);
        if (decoded is List) {
          return _parseSplitPayments(decoded);
        }
      } catch (_) {}
    }
    return null;
  }

  /// Resolves itemized split tender lines only for genuine split payments.
  ///
  /// The backend records every completed order—including single-tender Cash or
  /// Card payments—as a 1-row entry in `order_payments`. Treating a 1-row
  /// `order_payments` fallback as split lines when `payment_method` is not
  /// `'Split'` falsely prints receipts with `Payment: Split` and `Cash`.
  static List<Map<String, dynamic>>? _resolveSplitPayments(
      Map<String, dynamic> raw) {
    final paymentMethod =
        _nonEmptyString(raw['payment_method'])?.toLowerCase();
    final explicitSplit = _parseSplitPayments(raw['split_payments']);
    final orderPayments = _parseSplitPayments(raw['order_payments']);
    final isGenuineSplit = paymentMethod == 'split' ||
        (explicitSplit != null && explicitSplit.length > 1) ||
        (orderPayments != null && orderPayments.length > 1);
    if (!isGenuineSplit) return null;
    if (explicitSplit != null && explicitSplit.isNotEmpty) {
      return explicitSplit;
    }
    return orderPayments;
  }

  /// Maps a backend order row (`/api/orders`) onto the receipt fields the
  /// JavaScript printer expects.
  factory ReceiptOrder.fromOrderMap(Map<String, dynamic> raw) {
    DateTime? created;
    final rawCreated = raw['created_at'];
    if (rawCreated is String && rawCreated.isNotEmpty) {
      created = DateTime.tryParse(rawCreated)?.toLocal();
    } else if (rawCreated is DateTime) {
      created = rawCreated.toLocal();
    }

    final parsedCoupons = ReceiptCouponEntry.listFromOrderMap(raw);
    final rawDetails = raw['coupon_details'];
    final details = rawDetails is Map ? Map<String, dynamic>.from(rawDetails) : null;

    final cName = parsedCoupons.isNotEmpty
        ? parsedCoupons.map((c) => c.couponName).join(', ')
        : (_nonEmptyString(details?['coupon_name']) ??
            _nonEmptyString(raw['coupon_name']) ??
            _nonEmptyString(raw['applied_coupon_name']));
    final cCode = _nonEmptyString(details?['coupon_code']) ??
        _nonEmptyString(raw['applied_coupon_code']) ??
        _nonEmptyString(raw['coupon_code']);
    final cType = (parsedCoupons.length == 1 ? parsedCoupons.first.couponType : null) ??
        _nonEmptyString(details?['coupon_type']) ??
        _nonEmptyString(raw['coupon_type']);
    final cDiscount = raw['coupon_discount_amount'] != null
        ? AppConstants.parseDouble(raw['coupon_discount_amount'])
        : (details?['actual_discount_amount'] != null
            ? AppConstants.parseDouble(details!['actual_discount_amount'])
            : parsedCoupons.fold<double>(0.0, (s, c) => s + c.actualDiscountAmount));
    var cMode = _nonEmptyString(raw['coupon_deduction_mode']) ??
        _nonEmptyString(details?['deduction_mode']);
    if (cMode == null && parsedCoupons.isNotEmpty) {
      final hasB = parsedCoupons.any((c) => c.isBeforeGst);
      final hasA = parsedCoupons.any((c) => c.isAfterGst);
      cMode = (hasB && hasA) ? 'mixed' : (hasB ? 'before_gst' : 'after_gst');
    } else if (cMode == null && cType != null) {
      final lower = cType.toLowerCase();
      cMode = (lower == 'voucher' ||
              lower == 'promo code' ||
              lower == 'promo_code' ||
              lower == 'promocode')
          ? 'after_gst'
          : 'before_gst';
    }
    final cBeforeOverride = raw['coupon_before_gst_amount'] != null
        ? AppConstants.parseDouble(raw['coupon_before_gst_amount'])
        : null;
    final cAfterOverride = raw['coupon_after_gst_amount'] != null
        ? AppConstants.parseDouble(raw['coupon_after_gst_amount'])
        : null;
    final cAppliedAt = _nonEmptyString(details?['applied_at']) ??
        _nonEmptyString(raw['applied_at']);

    final parsedRoAmt = raw['round_off_amount'] != null
        ? AppConstants.parseDouble(raw['round_off_amount'])
        : 0.0;
    final hasRo = parsedRoAmt.abs() > 0.0001;

    double? origAmt;
    if (raw['original_amount'] != null) {
      final v = AppConstants.parseDouble(raw['original_amount']);
      if (v > 0) origAmt = v;
    }

    double? payAmt;
    if (raw['payable_amount'] != null) {
      final v = AppConstants.parseDouble(raw['payable_amount']);
      if (v > 0) payAmt = v;
    }

    final roType = _nonEmptyString(raw['round_off_type']) ??
        _nonEmptyString(raw['round_off_direction']) ??
        (hasRo ? (parsedRoAmt > 0 ? 'Round Up' : 'Round Down') : null);
    final rawRoEnabled = raw['round_off_enabled'];
    final parsedRoEnabled = hasRo ||
        rawRoEnabled == true ||
        rawRoEnabled == 1 ||
        rawRoEnabled?.toString().trim().toLowerCase() == 'true' ||
        rawRoEnabled?.toString().trim() == '1';
    final parsedRoVal = raw['round_off_value'] != null
        ? AppConstants.parseDouble(raw['round_off_value'])
        : null;
    final rawRemSum = raw['remaining_summary'];
    final RefundSummaryValues? parsedRemSum = rawRemSum is Map
        ? RefundSummaryValues.fromJson(Map<String, dynamic>.from(rawRemSum))
        : null;

    return ReceiptOrder(
      orderNumber: raw['order_number'] as String?,
      status: raw['order_status'] as String?,
      subtotal: raw['subtotal'] != null
          ? AppConstants.parseDouble(raw['subtotal'])
          : null,
      discount: AppConstants.parseDouble(raw['discount_amount']),
      taxAmount: AppConstants.parseDouble(raw['tax_amount']),
      taxPercentage: AppConstants.parseDouble(raw['tax_percentage']),
      total: AppConstants.parseDouble(raw['grand_total']),
      taxBreakdown: OrderTaxBreakdownItem.parseList(raw['tax_breakdown']),
      remainingTaxBreakdown: OrderTaxBreakdownItem.parseList(raw['remaining_tax_breakdown']),
      refundedTaxBreakdown: OrderTaxBreakdownItem.parseList(raw['refunded_tax_breakdown']),
      originalAmount: origAmt,
      roundOffAmount: hasRo ? parsedRoAmt : 0.0,
      payableAmount: payAmt,
      roundOffType: roType,
      roundOffEnabled: parsedRoEnabled,
      roundOffValue: (parsedRoVal != null && parsedRoVal > 0) ? parsedRoVal : null,
      remainingSummaryData: parsedRemSum,
      totalRefundedAmount:
          AppConstants.parseDouble(raw['total_refunded_amount']),
      refundedSubtotal:
          AppConstants.parseDouble(raw['refunded_subtotal']),
      refundedDiscountAmount:
          AppConstants.parseDouble(raw['refunded_discount_amount']),
      refundedCouponAmount:
          AppConstants.parseDouble(raw['refunded_coupon_amount']),
      refundedTaxAmount:
          AppConstants.parseDouble(raw['refunded_tax_amount']),
      refundStatus: raw['refund_status'] as String?,
      createdAt: created,
      orderType: raw['order_type'] as String?,
      tableName: raw['table_name'] as String?,
      pax: raw['pax'] != null
          ? (AppConstants.parseInt(raw['pax']) > 0
              ? AppConstants.parseInt(raw['pax'])
              : null)
          : null,
      customerName: raw['customer_name'] as String?,
      customerPhone: raw['customer_phone'] as String?,
      deliveryAddress: _nonEmptyString(raw['delivery_address']),
      deliveryPartnerName: _nonEmptyString(raw['delivery_partner_name'] ?? raw['partner_name']),
      deliveryPartnerPhone: _nonEmptyString(raw['delivery_partner_phone'] ?? raw['partner_phone']),
      deliveryFee: raw['delivery_fee'] != null
          ? AppConstants.parseDouble(raw['delivery_fee'])
          : 0.0,
      terminalName: raw['terminal_name'] as String?,
      paymentMethod: raw['payment_method'] as String?,
      splitPayments: _resolveSplitPayments(raw),
      pointsEarned: raw['points_earned'] != null
          ? AppConstants.parseInt(raw['points_earned'])
          : 0,
      pointsRedeemed: raw['points_redeemed'] != null
          ? AppConstants.parseInt(raw['points_redeemed'])
          : 0,
      refundDestinationTotals: RefundCalculator.parseRefundDestinationTotals(raw),
      couponName: cName,
      couponCode: cCode,
      couponType: cType,
      couponDiscount: cDiscount,
      couponDeductionMode: cMode,
      couponAppliedAt: cAppliedAt,
      coupons: parsedCoupons,
      couponBeforeGstDiscountOverride: cBeforeOverride,
      couponAfterGstDiscountOverride: cAfterOverride,
    );
  }
}

/// Everything one print job needs. `logoBytes` holds the raw image file the
/// selected printer is configured with — the Dart equivalent of the
/// `logoDataUri` the Electron main process attaches per printer.
class ReceiptData {
  final String? businessName;
  final Uint8List? logoBytes;
  final String? addrLine1;
  final String? addrLine2;
  final String? addrLine3;
  final String? addrLine4;
  final String? phoneNumber;
  final ReceiptOrder order;
  final List<ReceiptItem> items;
  final String paperSize;

  /// Which layout the ESC/POS builder should emit for this job.
  final PrintDocument document;

  /// Lines the table has cancelled — a quantity reduced, or a dish deleted
  /// outright — printed under a VOID heading on a kitchen ticket.
  ///
  /// Separate from [items] rather than mixed into it with a sign, because the
  /// two mean opposite things to a cook and share dish names. One ticket
  /// carries both, in sections, so a single piece of paper is the whole truth
  /// about what changed. Ignored by the customer receipt.
  final List<ReceiptItem> voidedItems;

  /// Whether this kitchen ticket amends an order the kitchen already holds.
  ///
  /// False for the first ticket, which is the whole order: it prints exactly as
  /// it always has, with no section headings to explain something that needs no
  /// explanation. True afterwards, which is what turns [voidedItems] and
  /// [items] into the VOID and NEW PRODUCTS sections.
  final bool kitchenAmendment;

  /// Optional Printer Group header displayed at the top of kitchen receipts.
  final String? printerGroupName;

  /// Optional Order Receipt header display settings (resolved per terminal).
  final bool? showUserNameOnReceipt;
  final bool? showUserRoleOnReceipt;
  final bool? showCustomerDetailsOnReceipt;
  final String? receiptUserName;
  final String? receiptUserRole;
  final bool? showProductTaxInSummary;
  final bool? productWiseTaxPrint;

  const ReceiptData({
    this.businessName,
    this.logoBytes,
    this.addrLine1,
    this.addrLine2,
    this.addrLine3,
    this.addrLine4,
    this.phoneNumber,
    required this.order,
    required this.items,
    this.paperSize = 'mm80',
    this.document = PrintDocument.receipt,
    this.voidedItems = const [],
    this.kitchenAmendment = false,
    this.printerGroupName,
    this.showUserNameOnReceipt,
    this.showUserRoleOnReceipt,
    this.showCustomerDetailsOnReceipt,
    this.receiptUserName,
    this.receiptUserRole,
    this.showProductTaxInSummary,
    this.productWiseTaxPrint,
  });

  bool get effectiveShowProductTaxInSummary =>
      (showProductTaxInSummary ?? false) || (productWiseTaxPrint ?? false);

  ReceiptData copyWith({
    String? businessName,
    Uint8List? logoBytes,
    String? addrLine1,
    String? addrLine2,
    String? addrLine3,
    String? addrLine4,
    String? phoneNumber,
    ReceiptOrder? order,
    List<ReceiptItem>? items,
    String? paperSize,
    PrintDocument? document,
    List<ReceiptItem>? voidedItems,
    bool? kitchenAmendment,
    String? printerGroupName,
    bool? showUserNameOnReceipt,
    bool? showUserRoleOnReceipt,
    bool? showCustomerDetailsOnReceipt,
    String? receiptUserName,
    String? receiptUserRole,
    bool? showProductTaxInSummary,
    bool? productWiseTaxPrint,
  }) {
    return ReceiptData(
      businessName: businessName ?? this.businessName,
      logoBytes: logoBytes ?? this.logoBytes,
      addrLine1: addrLine1 ?? this.addrLine1,
      addrLine2: addrLine2 ?? this.addrLine2,
      addrLine3: addrLine3 ?? this.addrLine3,
      addrLine4: addrLine4 ?? this.addrLine4,
      phoneNumber: phoneNumber ?? this.phoneNumber,
      order: order ?? this.order,
      items: items ?? this.items,
      paperSize: paperSize ?? this.paperSize,
      document: document ?? this.document,
      voidedItems: voidedItems ?? this.voidedItems,
      kitchenAmendment: kitchenAmendment ?? this.kitchenAmendment,
      printerGroupName: printerGroupName ?? this.printerGroupName,
      showUserNameOnReceipt:
          showUserNameOnReceipt ?? this.showUserNameOnReceipt,
      showUserRoleOnReceipt:
          showUserRoleOnReceipt ?? this.showUserRoleOnReceipt,
      showCustomerDetailsOnReceipt:
          showCustomerDetailsOnReceipt ?? this.showCustomerDetailsOnReceipt,
      receiptUserName: receiptUserName ?? this.receiptUserName,
      receiptUserRole: receiptUserRole ?? this.receiptUserRole,
      showProductTaxInSummary:
          showProductTaxInSummary ?? this.showProductTaxInSummary,
      productWiseTaxPrint: productWiseTaxPrint ?? this.productWiseTaxPrint,
    );
  }

  /// Builds receipt items from a backend order row's `items` array.
  static List<ReceiptItem> itemsFromOrderMap(Map<String, dynamic> raw) {
    final rawItems = raw['items'] as List<dynamic>? ?? [];
    final out = <ReceiptItem>[];
    for (var i = 0; i < rawItems.length; i++) {
      final entry = rawItems[i];
      if (entry is Map) {
        out.add(ReceiptItem.fromOrderItem(
          Map<String, dynamic>.from(entry),
          i,
        ));
      }
    }
    return out;
  }

  /// Splits [items] so non-refunded quantities appear first in original order,
  /// followed below by any refunded quantities with `isRefunded = true`.
  static List<ReceiptItem> partitionItemsForDisplay(List<ReceiptItem> items) {
    final activeItems = <ReceiptItem>[];
    final refundedItems = <ReceiptItem>[];

    double round2(double v) => double.parse(v.toStringAsFixed(2));

    for (final item in items) {
      if (item.isRefunded) {
        if (item.quantity > 0) refundedItems.add(item);
        continue;
      }

      final clampedRef = item.refundedQuantity.clamp(
        0,
        item.quantity < 0 ? 0 : item.quantity,
      );
      if (clampedRef <= 0) {
        activeItems.add(item);
        continue;
      }

      final activeQty = item.quantity - clampedRef;
      final unitTotal =
          item.quantity > 0 ? (item.lineTotal / item.quantity) : 0.0;
      final refundedTotal = activeQty == 0
          ? round2(item.lineTotal)
          : round2(unitTotal * clampedRef);
      final activeTotal =
          activeQty == 0 ? 0.0 : round2(item.lineTotal - refundedTotal);
      final refundedProdTax = item.shouldShowProductTax
          ? (activeQty == 0
              ? round2(item.productTaxAmount)
              : round2((item.productTaxAmount / item.quantity) * clampedRef))
          : 0.0;
      final activeProdTax = item.shouldShowProductTax
          ? (activeQty == 0
              ? 0.0
              : round2(item.productTaxAmount - refundedProdTax))
          : 0.0;

      if (activeQty > 0) {
        activeItems.add(
          item.copyWith(
            quantity: activeQty,
            lineTotal: activeTotal,
            refundedQuantity: 0,
            isRefunded: false,
            productTaxAmount: activeProdTax,
          ),
        );
      }

      refundedItems.add(
        item.copyWith(
          quantity: clampedRef,
          lineTotal: refundedTotal,
          refundedQuantity: clampedRef,
          isRefunded: true,
          productTaxAmount: refundedProdTax,
        ),
      );
    }

    return [...activeItems, ...refundedItems];
  }

  /// Converts a backend `order['items']` list into ordered non-refunded items
  /// followed by refunded items (`isRefunded = true`).
  static List<ReceiptItem> partitionRawItemsForDisplay(List<dynamic> rawItems) {
    return partitionItemsForDisplay(itemsFromOrderMap({'items': rawItems}));
  }
}
