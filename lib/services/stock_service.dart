import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../constants/app_constants.dart';
import '../models/product_model.dart';
import '../models/product_variation_model.dart';
import '../models/stock_record_model.dart';
import '../utils/api_error_helper.dart';
import 'auth_service.dart';
import 'order_service.dart';
import 'terminal_service.dart';

/// Client API wrapper for centralized `/api/stocks` endpoints.
class StockService {
  StockService._();
  static final StockService instance = StockService._();

  @visibleForTesting
  http.Client client = http.Client();

  Future<Map<String, String>> _authedHeaders({
    bool isJson = false,
    int? locationIdOverride,
  }) async {
    final headers = await AuthService.instance.getAuthHeaders(
      isJson: isJson,
      locationIdOverride: locationIdOverride,
    );
    final term = TerminalService.instance.current;
    if (term != null && term.id > 0) {
      headers['X-Terminal-Id'] = term.id.toString();
    }
    return headers;
  }

  /// Fetches live stock quantities strictly from backend `stocks` table.
  Future<Map<String, dynamic>> fetchStocks({
    int? locationId,
    String? search,
    String? category,
  }) async {
    try {
      final params = <String, String>{};
      if (locationId != null && locationId > 0) {
        params['location_id'] = locationId.toString();
      }
      if (search != null && search.trim().isNotEmpty) {
        params['search'] = search.trim();
      }
      if (category != null && category.trim().isNotEmpty && category != 'All') {
        params['category'] = category.trim();
      }

      final uri = Uri.parse('${AppConstants.baseUrl}/api/stocks')
          .replace(queryParameters: params.isEmpty ? null : params);
      final response = await client
          .get(uri, headers: await _authedHeaders(locationIdOverride: locationId))
          .timeout(const Duration(seconds: 15));

      final data = jsonDecode(response.body) as Map<String, dynamic>;
      if (response.statusCode == 200 && data['success'] == true) {
        final rawList = data['stocks'] as List? ?? const [];
        final list = rawList
            .whereType<Map>()
            .map((m) => StockRecord.fromJson(Map<String, dynamic>.from(m)))
            .toList(growable: false);
        return {
          'success': true,
          'stocks': list,
          'location_id': data['location_id'],
          'summary': data['summary'],
        };
      }
      return {
        'success': false,
        'message': data['message']?.toString() ?? 'Failed to fetch stocks.',
      };
    } catch (e) {
      return ApiErrorHelper.fromException(e);
    }
  }

  /// Creates/updates stock quantity strictly inside the `stocks` table
  /// (never mutating `products` or `product_locations` stock quantities).
  Future<Map<String, dynamic>> upsertStock({
    required int productId,
    int? variationId,
    int? locationId,
    int? stock,
    int? adjustment,
    bool? trackStock,
    String? stockStatus,
    String? notes,
  }) async {
    try {
      final resolvedLoc = locationId ?? await AuthService.instance.getLocationId();
      final body = <String, dynamic>{
        'product_id': productId,
        if (variationId != null && variationId > 0) 'variation_id': variationId,
        if (resolvedLoc != null && resolvedLoc > 0) 'location_id': resolvedLoc,
        if (stock != null) 'stock': stock,
        if (adjustment != null) 'adjustment': adjustment,
        if (trackStock != null) 'track_stock': trackStock,
        if (stockStatus != null && stockStatus.isNotEmpty) 'stock_status': stockStatus,
        if (notes != null && notes.isNotEmpty) 'notes': notes,
      };
      final uri = Uri.parse('${AppConstants.baseUrl}/api/stocks');
      final response = await client
          .put(
            uri,
            headers: await _authedHeaders(
              isJson: true,
              locationIdOverride: resolvedLoc,
            ),
            body: jsonEncode(body),
          )
          .timeout(const Duration(seconds: 12));

      final data = jsonDecode(response.body) as Map<String, dynamic>;
      if (response.statusCode == 200 && data['success'] == true) {
        final rawRec = data['data'];
        return {
          'success': true,
          'message': data['message']?.toString() ?? 'Stock updated successfully.',
          'stock': rawRec is Map
              ? StockRecord.fromJson(Map<String, dynamic>.from(rawRec))
              : null,
        };
      }
      return {
        'success': false,
        'message': data['message']?.toString() ?? 'Failed to update stock.',
      };
    } catch (e) {
      return ApiErrorHelper.fromException(e);
    }
  }

  /// Calls `POST /api/stocks/validate` with ONLY Track-Stock-enabled items.
  /// `items` entries must carry `{ product_id, variation_id?, stock }` where
  /// `stock` is the requested quantity (NOT a stock record ID).
  /// When [items] is empty, skips the network call cleanly.
  Future<StockValidationResult> validateTrackedItems({
    required List<Map<String, dynamic>> items,
    int? locationId,
    int? excludeOrderId,
  }) async {
    if (items.isEmpty) {
      return const StockValidationResult(valid: true, apiSkipped: true);
    }

    try {
      final resolvedLoc = locationId ?? await AuthService.instance.getLocationId();
      final uri = Uri.parse('${AppConstants.baseUrl}/api/stocks/validate');
      final body = <String, dynamic>{
        if (resolvedLoc != null && resolvedLoc > 0) 'location_id': resolvedLoc,
        if (excludeOrderId != null && excludeOrderId > 0)
          'exclude_order_id': excludeOrderId,
        'items': items,
      };

      final response = await client
          .post(
            uri,
            headers: await _authedHeaders(
              isJson: true,
              locationIdOverride: resolvedLoc,
            ),
            body: jsonEncode(body),
          )
          .timeout(const Duration(seconds: 12));

      final decoded = jsonDecode(response.body);
      if (decoded is! Map) {
        return StockValidationResult(
          valid: false,
          message: 'Unexpected response from stock validation API.',
        );
      }
      final data = Map<String, dynamic>.from(decoded);
      if (response.statusCode == 200 && data['valid'] == true) {
        return const StockValidationResult(valid: true, apiSkipped: false);
      }

      final rawInsufficient = data['insufficient_items'] as List? ?? const [];
      final insufficient = rawInsufficient
          .whereType<Map>()
          .map(
            (e) => StockValidationInsufficientItem.fromJson(
              Map<String, dynamic>.from(e),
            ),
          )
          .toList(growable: false);

      return StockValidationResult(
        valid: false,
        apiSkipped: false,
        code: data['code']?.toString() ?? 'OUT_OF_STOCK',
        message: data['message']?.toString() ??
            'Some items are out of stock or have insufficient quantity.',
        insufficientItems: insufficient,
      );
    } catch (e) {
      final err = ApiErrorHelper.fromException(e);
      return StockValidationResult(
        valid: false,
        apiSkipped: false,
        code: 'VALIDATION_NETWORK_ERROR',
        message: err['message']?.toString() ??
            'Unable to validate stock availability. Please try again.',
      );
    }
  }

  /// Helper building the exact validation payload for cart lines, strictly
  /// including ONLY items with Track Stock enabled and aggregating quantities
  /// by `(product_id, variation_id)`.
  ///
  /// When [existingSentByScopeKey] is passed (for active Dine-In table edits),
  /// only incremental additions (`requested - alreadySent > 0`) are sent.
  static List<Map<String, dynamic>> buildTrackedValidationPayload(
    Iterable<({
      ProductModel product,
      ProductVariationModel? variation,
      int quantity,
    })> lines, {
    Map<String, int> existingSentByScopeKey = const {},
  }) {
    final qtyByScopeKey = <String, ({int productId, int? variationId, int qty})>{};

    for (final line in lines) {
      if (line.quantity <= 0) continue;
      final bool isTracked = line.variation != null
          ? line.variation!.trackStock
          : line.product.trackStock;
      if (!isTracked) continue;

      final varId = line.variation?.id;
      final scopeKey = StockRecord.scopeKey(line.product.id, variationId: varId);
      final prev = qtyByScopeKey[scopeKey];
      qtyByScopeKey[scopeKey] = (
        productId: line.product.id,
        variationId: (varId != null && varId > 0) ? varId : null,
        qty: (prev?.qty ?? 0) + line.quantity,
      );
    }

    final payload = <Map<String, dynamic>>[];
    for (final entry in qtyByScopeKey.entries) {
      final netQty = entry.value.qty - (existingSentByScopeKey[entry.key] ?? 0);
      if (netQty <= 0) continue;
      payload.add({
        'product_id': entry.value.productId,
        if (entry.value.variationId != null)
          'variation_id': entry.value.variationId,
        'stock': netQty,
      });
    }
    return payload;
  }

  /// Extracts ONLY the net-new items requiring stock validation before offline -> online sync:
  /// - Cancelled orders require no stock validation.
  /// - Existing online Dine-In orders (`server_order_id > 0`) validate ONLY newly added
  ///   offline items (`offline_added_items` or `items - base_items`), excluding items
  ///   already kitchened-in in Online Mode.
  /// - New Offline Dine-In and Quick Sale orders validate all their items.
  static List<Map<String, dynamic>> extractItemsRequiringOfflineSyncValidation(
    Map<String, dynamic> orderMap,
  ) {
    final status = orderMap['order_status']?.toString().trim() ?? '';
    if (status == 'Cancelled' || status == 'Canceled') {
      return const [];
    }

    final rawItems = (orderMap['items'] as List?)
            ?.whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .toList() ??
        const <Map<String, dynamic>>[];
    final serverOrderId = AppConstants.parseInt(
      orderMap['server_order_id'] ?? orderMap['base_server_order_id'],
    );
    if (serverOrderId > 0) {
      if (orderMap['offline_added_items'] is List) {
        return (orderMap['offline_added_items'] as List)
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .toList();
      }
      if (orderMap['base_items'] is List) {
        return OrderService.computeOfflineAddedItemsPublic(
          orderMap['base_items'],
          rawItems,
        );
      }
      return const [];
    }
    return rawItems;
  }

  /// Calls `POST /api/stocks/validate-offline-sync` to validate pending offline orders
  /// individually against the latest live `stocks` table before synchronization.
  Future<OfflineSyncBatchStockValidationResult> validateOfflineSyncOrders(
    List<Map<String, dynamic>> orders, {
    int? locationId,
    http.Client? httpClient,
  }) async {
    if (orders.isEmpty) {
      return const OfflineSyncBatchStockValidationResult(
        success: true,
        resultsByUuid: {},
      );
    }

    final user = await AuthService.instance.getStoredUser();
    final businessId = user?.businessId ?? '';
    final resolvedLocId =
        locationId ?? await AuthService.instance.getLocationId();
    if (businessId.isEmpty || resolvedLocId == null || resolvedLocId <= 0) {
      return const OfflineSyncBatchStockValidationResult(
        success: true,
        apiSkipped: true,
        resultsByUuid: {},
      );
    }

    final compactOrders = <Map<String, dynamic>>[];
    for (final ord in orders) {
      final uuid = ord['client_order_uuid']?.toString().trim() ?? '';
      if (uuid.isEmpty) continue;
      final itemsToCheck = extractItemsRequiringOfflineSyncValidation(ord);
      compactOrders.add({
        'client_order_uuid': uuid,
        'order_number':
            ord['offline_order_number'] ?? ord['order_number'] ?? '',
        'order_status': ord['order_status'] ?? 'Completed',
        if (ord['server_order_id'] != null)
          'server_order_id': ord['server_order_id'],
        if (ord['location_id'] != null) 'location_id': ord['location_id'],
        'validation_items': itemsToCheck
            .map((it) => {
                  'product_id': it['product_id'],
                  if (it['variation_id'] != null)
                    'variation_id': it['variation_id'],
                  'quantity': AppConstants.parseInt(it['quantity'], 1),
                  if (it['product_name'] != null)
                    'product_name': it['product_name'],
                  if (it['variation_label'] != null)
                    'variation_label': it['variation_label'],
                })
            .toList(),
      });
    }

    if (compactOrders.isEmpty) {
      return const OfflineSyncBatchStockValidationResult(
        success: true,
        resultsByUuid: {},
      );
    }

    final activeClient = httpClient ?? client;
    try {
      final headers = await AuthService.instance.getAuthHeaders(isJson: true);
      final uri = Uri.parse(
        '${AppConstants.baseUrl}${AppConstants.validateOfflineSyncStocksEndpoint}',
      );
      final response = await activeClient
          .post(
            uri,
            headers: headers,
            body: jsonEncode({
              'business_id': businessId,
              'location_id': resolvedLocId,
              'orders': compactOrders,
            }),
          )
          .timeout(const Duration(seconds: 30));

      final body = ApiErrorHelper.fromHttpResponse(response);
      if (response.statusCode == 404 || response.statusCode == 405) {
        return const OfflineSyncBatchStockValidationResult(
          success: true,
          apiSkipped: true,
          resultsByUuid: {},
        );
      }
      if (response.statusCode >= 200 &&
          response.statusCode < 300 &&
          body['success'] == true) {
        if (body['results'] is! List) {
          return const OfflineSyncBatchStockValidationResult(
            success: true,
            apiSkipped: true,
            resultsByUuid: {},
          );
        }
        final byUuid = <String, OfflineSyncOrderStockStatus>{};
        for (final raw in (body['results'] as List)) {
          if (raw is! Map) continue;
          final parsed = OfflineSyncOrderStockStatus.fromJson(
            Map<String, dynamic>.from(raw),
          );
          if (parsed.clientOrderUuid.isNotEmpty) {
            byUuid[parsed.clientOrderUuid] = parsed;
          }
        }
        return OfflineSyncBatchStockValidationResult(
          success: true,
          resultsByUuid: byUuid,
        );
      }

      return OfflineSyncBatchStockValidationResult(
        success: false,
        networkError: response.statusCode >= 500,
        statusCode: response.statusCode,
        message: body['message']?.toString() ??
            'Stock validation failed before synchronization.',
        resultsByUuid: const {},
      );
    } catch (e) {
      final err = ApiErrorHelper.fromException(e);
      return OfflineSyncBatchStockValidationResult(
        success: false,
        networkError: true,
        message: err['message']?.toString() ??
            'Unable to validate stock availability. Please check your connection.',
        resultsByUuid: const {},
      );
    }
  }
}

class OfflineSyncOrderStockStatus {
  final String clientOrderUuid;
  final bool valid;
  final String status;
  final List<StockValidationInsufficientItem> insufficientItems;
  final String? message;

  const OfflineSyncOrderStockStatus({
    required this.clientOrderUuid,
    required this.valid,
    required this.status,
    this.insufficientItems = const [],
    this.message,
  });

  factory OfflineSyncOrderStockStatus.fromJson(Map<String, dynamic> json) {
    final rawIns = json['insufficient_items'];
    final items = <StockValidationInsufficientItem>[];
    if (rawIns is List) {
      for (final r in rawIns) {
        if (r is Map) {
          items.add(
            StockValidationInsufficientItem.fromJson(
              Map<String, dynamic>.from(r),
            ),
          );
        }
      }
    }
    return OfflineSyncOrderStockStatus(
      clientOrderUuid: json['client_order_uuid']?.toString() ?? '',
      valid: json['valid'] == true,
      status: json['status']?.toString() ?? (json['valid'] == true ? 'valid' : 'out_of_stock'),
      insufficientItems: items,
      message: json['message']?.toString(),
    );
  }
}

class OfflineSyncBatchStockValidationResult {
  final bool success;
  final bool apiSkipped;
  final bool networkError;
  final int? statusCode;
  final String? message;
  final Map<String, OfflineSyncOrderStockStatus> resultsByUuid;

  const OfflineSyncBatchStockValidationResult({
    required this.success,
    this.apiSkipped = false,
    this.networkError = false,
    this.statusCode,
    this.message,
    required this.resultsByUuid,
  });
}
