import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../constants/app_constants.dart';
import '../data/product_repository.dart';
import '../models/product_model.dart';
import '../models/product_variation_model.dart';
import '../utils/api_error_helper.dart';
import 'app_mode_controller.dart';
import 'auth_service.dart';

// ══════════════════════════════════════════════════════
//  PRODUCT LOOKUP SERVICE
//
//  The single answer to "what did that barcode just point at".
//
//      scan barcode
//           ↓
//      local SQLite catalogue, for the signed-in business
//           ↓
//      found? ── yes ──▶ product, no request made
//           └── no  ──▶ products WHERE sku = <scanned>   (the API)
//                            ↓
//                       found? ── yes ──▶ product (name, SKU, price, stock)
//                            └── no  ──▶ Product Not Found
//
//  The device is asked first because it already knows. The catalogue is synced
//  to SQLite and kept up to date by every edit, so the row a scan needs is
//  almost always on disk — and reading it there turns a scan from a round trip
//  into a single indexed query. On a counter whose connection has dropped, it
//  is the difference between ringing an item up and a six-second timeout.
//
//  The API is not removed by that, it is demoted: a product added on another
//  till since this one last synced is not on this device, and the server is the
//  only thing that can say so. Only the server may answer "no such product".
//
//  The scanned value *is* the SKU: a label is generated from the product's SKU
//  and carries nothing else, so the string that comes back off the scanner is
//  the string stored in `sku`. Nothing generates a separate barcode number and
//  nothing rewrites a SKU to make it scannable.
//
//  Deliberately not the product *search* endpoint. Search is a fuzzy match
//  across five columns that can return a list; a scan is an exact hit on one
//  indexed column that returns one product or nothing. Ringing up a near-match
//  because the scanned characters happened to appear inside another product's
//  name is the one mistake a till must never make.
// ══════════════════════════════════════════════════════

/// What a barcode resolved to.
///
/// Three outcomes, not two: a product, a confirmed miss, and "could not ask".
/// The last is kept apart because a network failure must not be shown to a
/// cashier as "this item does not exist" — one means scan it again, the other
/// means go and add the product.
class BarcodeLookupResult {
  final ProductModel? product;
  final ProductVariationModel? matchedVariation;

  /// Set when the lookup could not be completed at all.
  final String? error;

  const BarcodeLookupResult._({
    this.product,
    this.matchedVariation,
    this.error,
  });

  const BarcodeLookupResult.found(
    ProductModel product, {
    ProductVariationModel? matchedVariation,
  }) : this._(
          product: product,
          matchedVariation: matchedVariation,
        );

  const BarcodeLookupResult.notFound() : this._();

  const BarcodeLookupResult.failed(String message) : this._(error: message);

  bool get isFound => product != null;
  bool get isVariationMatch => product != null && matchedVariation != null;
  bool get isNotFound => product == null && error == null;
  bool get hasError => error != null;
}

class ProductLookupService {
  ProductLookupService._();
  static final ProductLookupService instance = ProductLookupService._();

  /// Overridable for tests; defaults to a plain client.
  @visibleForTesting
  http.Client client = http.Client();

  /// The local catalogue a scan is resolved against before the network.
  @visibleForTesting
  ProductRepository repository = ProductRepository.instance;

  /// Whose catalogue to search — the business signed in on this till.
  ///
  /// Resolved the same way the product catalogue resolves it, so a scan reads
  /// the rows that sync wrote rather than a bucket of its own. An empty string
  /// is a valid key: it is what a device that has not signed in yet stores
  /// under.
  ///
  /// Overridable so a test can name a business without a signed-in session.
  @visibleForTesting
  Future<String> Function() resolveBusinessId = () async {
    try {
      final user = await AuthService.instance.getStoredUser();
      return user?.businessId.trim() ?? '';
    } catch (_) {
      return '';
    }
  };

  /// Barcodes resolved during this session.
  ///
  /// A cashier scanning six of the same bottle should cost one request, not
  /// six. Only hits are cached: a miss is the case an operator fixes by adding
  /// the product, and caching it would keep the till saying "not found" after
  /// they had.
  final Map<String, ProductScanMatch> _cache = {};

  /// Short, because a scan sits between the cashier's hand and the bag.
  ///
  /// A slower answer than this is worse than no answer — the cashier has
  /// already scanned again by then.
  static const Duration _timeout = Duration(seconds: 6);

  /// Resolves a scanned barcode to the product (and matched variation, if any).
  Future<BarcodeLookupResult> findByBarcode(String barcode) async {
    final code = barcode.trim();
    if (code.isEmpty) return const BarcodeLookupResult.notFound();

    final cached = _cache[code];
    if (cached != null) {
      return BarcodeLookupResult.found(
        cached.product,
        matchedVariation: cached.matchedVariation,
      );
    }

    // The device first. A synced till holds the product already, and reading it
    // from SQLite is what keeps a scan instant — and what keeps it working at
    // all when the counter's connection is down.
    final local = await _findLocally(code);
    if (local != null) {
      _cache[code] = local;
      return BarcodeLookupResult.found(
        local.product,
        matchedVariation: local.matchedVariation,
      );
    }

    if (AppModeController.instance.isOfflineMode) {
      return const BarcodeLookupResult.notFound();
    }

    try {
      var bId = '';
      try {
        bId = (await resolveBusinessId()).trim();
      } catch (_) {}
      final headers = await AuthService.instance.getAuthHeaders();
      if (bId.isNotEmpty) {
        headers['X-Business-Id'] = bId;
      }
      final locId = await AuthService.instance.getLocationId();
      final qParams = <String>[
        if (bId.isNotEmpty) 'business_id=${Uri.encodeComponent(bId)}',
        if (locId != null && locId > 0) 'location_id=$locId',
      ];
      final qStr = qParams.isNotEmpty ? '?${qParams.join('&')}' : '';
      final uri = Uri.parse(
        '${AppConstants.baseUrl}/api/products/barcode/${Uri.encodeComponent(code)}$qStr',
      );
      final response = await client
          .get(uri, headers: headers)
          .timeout(_timeout);

      // 404 is the documented "no such barcode" answer, not a transport
      // failure, so it is checked before treating missing fields as errors.
      if (response.statusCode == 404) {
        return const BarcodeLookupResult.notFound();
      }

      final body = ApiErrorHelper.fromHttpResponse(
        response,
        requireSuccessFlag: false,
      );
      if (body['isStandardError'] == true ||
          response.statusCode >= 500 ||
          (body['success'] == false && body['found'] != false)) {
        return BarcodeLookupResult.failed(
          body['message']?.toString() ?? ApiErrorHelper.standardErrorMessage,
        );
      }

      if (body['found'] != true) {
        return const BarcodeLookupResult.notFound();
      }

      final raw = body['product'];
      if (raw is! Map) return const BarcodeLookupResult.notFound();

      final product = ProductModel.fromJson(Map<String, dynamic>.from(raw));
      ProductVariationModel? matchedVar;
      final rawMatchedVar = body['matched_variation'];
      if (rawMatchedVar is Map) {
        matchedVar = ProductVariationModel.fromJson(
          Map<String, dynamic>.from(rawMatchedVar),
        );
      } else if (body['match_type']?.toString() == 'variation') {
        matchedVar = product.findVariationByScanCode(code);
      }

      _cache[code] = ProductScanMatch(
        product: product,
        matchedVariation: matchedVar,
      );
      return BarcodeLookupResult.found(
        product,
        matchedVariation: matchedVar,
      );
    } catch (e) {
      final errMap = ApiErrorHelper.fromException(e);
      return BarcodeLookupResult.failed(
        errMap['message']?.toString() ?? ApiErrorHelper.standardErrorMessage,
      );
    }
  }

  /// The signed-in business's stored catalogue, asked for one code.
  ///
  /// Never throws and never blocks the scan: anything that goes wrong here —
  /// unreadable credentials, a cache that cannot open, a platform with no
  /// SQLite at all — comes back null, and the lookup carries on to the API
  /// exactly as it did before this step existed.
  Future<ProductScanMatch?> _findLocally(String code) async {
    try {
      final businessId = await resolveBusinessId();
      return await repository.findCachedScanMatchByCode(businessId, code);
    } catch (error) {
      debugPrint('Local barcode lookup unavailable: $error');
      return null;
    }
  }

  /// Drops cached lookups.
  ///
  /// Called after the catalogue is edited, so a price change or a re-pointed
  /// barcode is not served from a copy taken before the edit.
  void clearCache() => _cache.clear();

  /// Drops one barcode from the cache.
  void invalidate(String barcode) => _cache.remove(barcode.trim());
}
