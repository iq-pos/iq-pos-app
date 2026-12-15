import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../constants/app_constants.dart';
import '../data/order_sqlite.dart';
import '../models/coupon_model.dart';
import '../models/tax_model.dart';
import '../utils/api_error_helper.dart';
import '../utils/order_pricing.dart';
import 'app_mode_controller.dart';
import 'auth_service.dart';

class CouponFetchResult {
  final bool success;
  final List<CouponModel> coupons;
  final String? message;

  const CouponFetchResult({
    required this.success,
    required this.coupons,
    this.message,
  });
}

/// Service wrapping POS coupon endpoints (`/api/coupons/available` and
/// `/api/coupons/validate`).
class CouponService {
  CouponService._();
  static final CouponService instance = CouponService._();

  @visibleForTesting
  http.Client client = http.Client();

  Future<Map<String, String>> _authedApiHeaders() async {
    return await AuthService.instance.getAuthHeaders();
  }

  Future<Map<String, String>> _authedJsonHeaders() async {
    return await AuthService.instance.getAuthHeaders(isJson: true);
  }

  /// Fetches all currently Active, in-date, in-time, and in-stock coupons
  /// for the logged-in business.
  Future<CouponFetchResult> fetchAvailableCoupons() async {
    final bizId = await AuthService.instance.getBusinessId();
    final locId = await AuthService.instance.getLocationId();

    if (AppModeController.instance.isOfflineMode) {
      final cachedRaw = await OrderSqlite.instance.getCachedCoupons(
        businessId: bizId ?? '',
        locationId: locId ?? 0,
      );
      final cached = cachedRaw
          .map(CouponModel.fromJson)
          .where((c) => c.isActive && c.remainingQuantity > 0)
          .toList();
      return CouponFetchResult(success: true, coupons: cached);
    }

    try {
      final qParams = <String>[
        if (bizId != null && bizId.isNotEmpty)
          'business_id=${Uri.encodeComponent(bizId)}',
        if (locId != null && locId > 0) 'location_id=$locId',
      ];
      final q = qParams.isNotEmpty ? '?${qParams.join('&')}' : '';
      final uri = Uri.parse('${AppConstants.baseUrl}/api/coupons/available$q');
      final response = await client
          .get(uri, headers: await _authedApiHeaders())
          .timeout(const Duration(seconds: 15));

      final decoded = ApiErrorHelper.fromHttpResponse(response);

      if (decoded['success'] == true) {
        final rawList = decoded['coupons'] as List<dynamic>? ?? [];
        final rawMaps = rawList
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .toList();
        if (bizId != null && bizId.isNotEmpty) {
          await OrderSqlite.instance.saveCouponsCache(
            businessId: bizId,
            locationId: locId ?? 0,
            coupons: rawMaps,
          );
        }
        final coupons = rawMaps.map(CouponModel.fromJson).toList();
        return CouponFetchResult(success: true, coupons: coupons);
      }

      return CouponFetchResult(
        success: false,
        coupons: const [],
        message: decoded['message']?.toString() ?? ApiErrorHelper.standardErrorMessage,
      );
    } catch (e) {
      final err = ApiErrorHelper.fromException(e);
      return CouponFetchResult(
        success: false,
        coupons: const [],
        message: err['message']?.toString() ?? ApiErrorHelper.standardErrorMessage,
      );
    }
  }

  /// Validates a coupon authoritatively on the backend, checking all coupon
  /// conditions plus the combined Normal Discount & multi-coupon cap.
  Future<CouponValidationResult> validateCoupon({
    String? couponCode,
    int? couponId,
    int quantity = 1,
    List<AppliedCouponEntry> existingCoupons = const [],
    List<AppliedCouponEntry>? coupons,
    required double subtotal,
    required int totalQuantity,
    required String normalDiscountType,
    required double normalDiscountValue,
    double? normalDiscountAmount,
    required double taxPercentage,
    TaxGroupModel? taxGroup,
    List<OrderPricingItem>? items,
  }) async {
    if (AppModeController.instance.isOfflineMode) {
      return _validateCouponOffline(
        couponCode: couponCode,
        couponId: couponId,
        quantity: quantity,
        existingCoupons: existingCoupons,
        subtotal: subtotal,
        totalQuantity: totalQuantity,
        normalDiscountType: normalDiscountType,
        normalDiscountValue: normalDiscountValue,
        normalDiscountAmount: normalDiscountAmount,
        taxPercentage: taxPercentage,
        taxGroup: taxGroup,
        items: items,
      );
    }

    try {
      final bizId = await AuthService.instance.getBusinessId();
      final locId = await AuthService.instance.getLocationId();
      final uri = Uri.parse('${AppConstants.baseUrl}/api/coupons/validate');
      final payload = <String, dynamic>{
        if (bizId != null && bizId.isNotEmpty) 'business_id': bizId,
        if (locId != null && locId > 0) 'location_id': locId,
        if (couponCode != null && couponCode.trim().isNotEmpty)
          'coupon_code': CouponModel.normalizeCouponCode(couponCode),
        if (couponId != null && couponId > 0) 'coupon_id': couponId,
        'quantity': quantity < 1 ? 1 : quantity,
        if (existingCoupons.isNotEmpty)
          'existing_coupons': existingCoupons.map((e) => e.toOrderJson()).toList(),
        if (coupons != null)
          'coupons': coupons.map((e) => e.toOrderJson()).toList(),
        'subtotal': OrderPricing.round2(subtotal),
        'total_quantity': totalQuantity,
        'normal_discount_type': normalDiscountType,
        'normal_discount_value': normalDiscountValue,
        if (normalDiscountAmount != null)
          'normal_discount_amount': OrderPricing.round2(normalDiscountAmount),
        'tax_percentage': taxPercentage,
        if (taxGroup != null && taxGroup.id > 0) 'tax_group_id': taxGroup.id,
        if (items != null && items.isNotEmpty)
          'items': items.map((it) => it.toJson()).toList(),
      };

      final response = await client
          .post(
            uri,
            headers: await _authedJsonHeaders(),
            body: jsonEncode(payload),
          )
          .timeout(const Duration(seconds: 15));

      final decoded = ApiErrorHelper.fromHttpResponse(response);

      if (decoded['success'] == true &&
          (decoded['coupon'] is Map || decoded['applied_coupons'] is List)) {
        final coupon = decoded['coupon'] is Map
            ? CouponModel.fromJson(
                Map<String, dynamic>.from(decoded['coupon'] as Map),
              )
            : null;
        final combinedForFallback = <AppliedCouponEntry>[
          ...existingCoupons,
          if (coupon != null) AppliedCouponEntry(coupon: coupon, quantity: quantity),
        ];
        final pricing = decoded['pricing'] is Map
            ? OrderPricingBreakdown.fromJson(
                Map<String, dynamic>.from(decoded['pricing'] as Map),
              )
            : OrderPricing.computeTotals(
                subtotal: subtotal,
                normalDiscountType: normalDiscountType,
                normalDiscountValue: normalDiscountValue,
                normalDiscountAmountOverride: normalDiscountAmount,
                taxPercentage: taxPercentage,
                taxGroup: taxGroup,
                coupons: combinedForFallback,
                items: items,
              );

        return CouponValidationResult(
          ok: true,
          title: 'Coupon Applied',
          message: coupon != null
              ? 'Coupon "${coupon.couponName}" applied successfully.'
              : 'Coupons validated successfully.',
          coupon: coupon,
          pricing: pricing,
          remainingEligibleAmount: pricing.remainingEligibleAmount,
          existingDiscountAmount: pricing.normalDiscountAmount,
          couponDiscountAmount: decoded['coupon_discount_amount'] != null
              ? AppConstants.parseDouble(decoded['coupon_discount_amount'])
              : pricing.couponDiscountAmount,
        );
      }

      if (decoded['isStandardError'] == true || response.statusCode >= 500) {
        return CouponValidationResult(
          ok: false,
          errorCode: response.statusCode >= 500 ? 'SERVER_ERROR' : 'INVALID_RESPONSE',
          title: 'Unable to Verify Coupon',
          message: decoded['message']?.toString() ??
              ApiErrorHelper.standardErrorMessage,
        );
      }

      return CouponValidationResult(
        ok: false,
        errorCode: decoded['error_code']?.toString(),
        title: decoded['title']?.toString().isNotEmpty == true
            ? decoded['title'].toString()
            : 'Unable to Apply Coupon',
        message: ApiErrorHelper.sanitizeFailureMessage(
          decoded['message']?.toString().isNotEmpty == true
              ? decoded['message'].toString()
              : 'This coupon cannot be applied to the current cart.',
        ),
        remainingEligibleAmount: decoded['remaining_eligible_amount'] != null
            ? AppConstants.parseDouble(decoded['remaining_eligible_amount'])
            : null,
        existingDiscountAmount: decoded['existing_discount_amount'] != null
            ? AppConstants.parseDouble(decoded['existing_discount_amount'])
            : null,
        couponDiscountAmount: decoded['coupon_discount_amount'] != null
            ? AppConstants.parseDouble(decoded['coupon_discount_amount'])
            : null,
      );
    } catch (e) {
      final err = ApiErrorHelper.fromException(e);
      return CouponValidationResult(
        ok: false,
        errorCode: err['offline'] == true ? 'NETWORK_ERROR' : 'API_ERROR',
        title: 'Unable to Verify Coupon',
        message: err['message']?.toString() ?? ApiErrorHelper.standardErrorMessage,
      );
    }
  }

  Future<CouponValidationResult> _validateCouponOffline({
    String? couponCode,
    int? couponId,
    int quantity = 1,
    List<AppliedCouponEntry> existingCoupons = const [],
    required double subtotal,
    required int totalQuantity,
    required String normalDiscountType,
    required double normalDiscountValue,
    double? normalDiscountAmount,
    required double taxPercentage,
    TaxGroupModel? taxGroup,
    List<OrderPricingItem>? items,
  }) async {
    final bizId = await AuthService.instance.getBusinessId() ?? '';
    final locId = await AuthService.instance.getLocationId() ?? 0;
    final cachedRaw = await OrderSqlite.instance.getCachedCoupons(
      businessId: bizId,
      locationId: locId,
    );
    final normalizedCode = CouponModel.normalizeCouponCode(couponCode);

    CouponModel? match;
    for (final raw in cachedRaw) {
      final candidate = CouponModel.fromJson(raw);
      if (couponId != null && couponId > 0 && candidate.id == couponId) {
        match = candidate;
        break;
      }
      if (normalizedCode.isNotEmpty &&
          CouponModel.normalizeCouponCode(candidate.couponCode) ==
              normalizedCode) {
        match = candidate;
        break;
      }
    }

    if (match == null) {
      return const CouponValidationResult(
        ok: false,
        errorCode: 'COUPON_NOT_FOUND',
        title: 'Coupon Not Found Offline',
        message:
            'This coupon is not in the local offline cache or does not exist.',
      );
    }

    if (!match.isActive) {
      return const CouponValidationResult(
        ok: false,
        errorCode: 'COUPON_INACTIVE',
        title: 'Coupon Inactive',
        message: 'This coupon is currently inactive.',
      );
    }

    final reqQty = quantity < 1 ? 1 : quantity;
    if (match.remainingQuantity < reqQty) {
      return CouponValidationResult(
        ok: false,
        errorCode: 'INSUFFICIENT_COUPON_STOCK',
        title: 'Coupon Limit Reached',
        message:
            'Only ${match.remainingQuantity} unit(s) remaining for ${match.couponName}.',
      );
    }

    if (subtotal + 0.001 < match.minPurchaseAmount) {
      return CouponValidationResult(
        ok: false,
        errorCode: 'MIN_PURCHASE_NOT_MET',
        title: 'Minimum Purchase Required',
        message:
            'Minimum purchase of ${match.minPurchaseAmount.toStringAsFixed(2)} is required.',
      );
    }

    if (totalQuantity < match.minQuantity) {
      return CouponValidationResult(
        ok: false,
        errorCode: 'MIN_QUANTITY_NOT_MET',
        title: 'Minimum Items Required',
        message:
            'At least ${match.minQuantity} item(s) are required for this coupon.',
      );
    }

    final combined = <AppliedCouponEntry>[
      ...existingCoupons,
      AppliedCouponEntry(coupon: match, quantity: reqQty),
    ];
    final pricing = OrderPricing.computeTotals(
      subtotal: subtotal,
      normalDiscountType: normalDiscountType,
      normalDiscountValue: normalDiscountValue,
      normalDiscountAmountOverride: normalDiscountAmount,
      taxPercentage: taxPercentage,
      taxGroup: taxGroup,
      coupons: combined,
      items: items,
    );

    return CouponValidationResult(
      ok: true,
      title: 'Coupon Applied (Offline)',
      message: 'Coupon "${match.couponName}" applied from local offline cache.',
      coupon: match,
      pricing: pricing,
      remainingEligibleAmount: pricing.remainingEligibleAmount,
      existingDiscountAmount: pricing.normalDiscountAmount,
      couponDiscountAmount: pricing.couponDiscountAmount,
    );
  }
}

