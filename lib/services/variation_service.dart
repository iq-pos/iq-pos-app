import 'dart:convert';
import 'package:http/http.dart' as http;

import '../constants/app_constants.dart';
import '../models/product_variation_model.dart';
import '../utils/api_error_helper.dart';
import 'auth_service.dart';

/// Client for `/api/variations` attributes, options, product matrices, and codes.
class VariationService {
  VariationService._();
  static final VariationService instance = VariationService._();

  Future<Map<String, String>> _headers() async {
    return AuthService.instance.getAuthHeaders();
  }

  Future<List<VariationAttributeModel>> getAttributes({
    bool includeInactive = false,
    String? search,
  }) async {
    final headers = await _headers();
    final params = <String>[
      if (includeInactive) 'include_inactive=true',
      if (search != null && search.trim().isNotEmpty)
        'search=${Uri.encodeComponent(search.trim())}',
    ];
    final q = params.isEmpty ? '' : '?${params.join('&')}';
    final uri = Uri.parse('${AppConstants.baseUrl}/api/variations/attributes$q');
    final resp = await http.get(uri, headers: headers).timeout(const Duration(seconds: 15));
    final body = ApiErrorHelper.fromHttpResponse(resp);
    if (body['success'] != true) {
      throw Exception(body['message'] ?? ApiErrorHelper.standardErrorMessage);
    }
    final list = body['attributes'];
    if (list is! List) return const [];
    return list
        .whereType<Map>()
        .map((a) => VariationAttributeModel.fromJson(Map<String, dynamic>.from(a)))
        .toList(growable: false);
  }

  Future<VariationAttributeModel> createAttribute({
    required String name,
    List<String> options = const [],
  }) async {
    final headers = await _headers();
    final uri = Uri.parse('${AppConstants.baseUrl}/api/variations/attributes');
    final resp = await http
        .post(
          uri,
          headers: headers,
          body: jsonEncode({
            'name': name.trim(),
            'options': [
              for (var i = 0; i < options.length; i++)
                {'name': options[i].trim(), 'display_order': i},
            ],
          }),
        )
        .timeout(const Duration(seconds: 15));
    final body = ApiErrorHelper.fromHttpResponse(resp);
    if (body['success'] != true || body['attribute'] is! Map) {
      throw Exception(body['message'] ?? ApiErrorHelper.standardErrorMessage);
    }
    return VariationAttributeModel.fromJson(
      Map<String, dynamic>.from(body['attribute'] as Map),
    );
  }

  Future<VariationOptionModel> createOption({
    required int attributeId,
    required String name,
    String? colorHex,
  }) async {
    final headers = await _headers();
    final uri = Uri.parse(
      '${AppConstants.baseUrl}/api/variations/attributes/$attributeId/options',
    );
    final resp = await http
        .post(
          uri,
          headers: headers,
          body: jsonEncode({
            'name': name.trim(),
            if (colorHex != null && colorHex.trim().isNotEmpty)
              'color_hex': colorHex.trim(),
          }),
        )
        .timeout(const Duration(seconds: 15));
    final body = ApiErrorHelper.fromHttpResponse(resp);
    if (body['success'] != true || body['option'] is! Map) {
      throw Exception(body['message'] ?? ApiErrorHelper.standardErrorMessage);
    }
    return VariationOptionModel.fromJson(
      Map<String, dynamic>.from(body['option'] as Map),
    );
  }

  Future<List<Map<String, dynamic>>> generateCodes({
    int? productId,
    required List<ProductVariationModel> combinations,
  }) async {
    final headers = await _headers();
    final uri = Uri.parse('${AppConstants.baseUrl}/api/variations/generate-codes');
    final resp = await http
        .post(
          uri,
          headers: headers,
          body: jsonEncode({
            if (productId != null && productId > 0) 'product_id': productId,
            'combinations': combinations
                .map((v) => {
                      'variation_key': v.variationKey,
                      'sku': v.sku.trim().isEmpty ? null : v.sku.trim(),
                      'barcode': (v.barcode ?? '').trim().isEmpty
                          ? null
                          : v.barcode!.trim(),
                      'options': v.options.map((o) => o.toJson()).toList(),
                    })
                .toList(),
          }),
        )
        .timeout(const Duration(seconds: 15));
    final body = ApiErrorHelper.fromHttpResponse(resp);
    if (body['success'] != true) {
      throw Exception(body['message'] ?? ApiErrorHelper.standardErrorMessage);
    }
    final list = body['codes'];
    if (list is! List) return const [];
    return list
        .whereType<Map>()
        .map((m) => Map<String, dynamic>.from(m))
        .toList(growable: false);
  }

  Future<Map<String, dynamic>> adjustVariationStock({
    required int variationId,
    required int stock,
    int? locationId,
    String? notes,
  }) async {
    final headers = await _headers();
    final uri = Uri.parse(
      '${AppConstants.baseUrl}/api/variations/$variationId/adjust-stock',
    );
    final resp = await http
        .patch(
          uri,
          headers: headers,
          body: jsonEncode({
            'stock': stock,
            if (locationId != null && locationId > 0) 'location_id': locationId,
            if (notes != null && notes.trim().isNotEmpty) 'notes': notes.trim(),
          }),
        )
        .timeout(const Duration(seconds: 15));
    final body = ApiErrorHelper.fromHttpResponse(resp);
    if (body['success'] != true) {
      throw Exception(body['message'] ?? ApiErrorHelper.standardErrorMessage);
    }
    return body;
  }

  Future<Map<String, dynamic>> updateVariationStockStatus({
    required int variationId,
    required String stockStatus,
    int? locationId,
  }) async {
    final headers = await _headers();
    final uri = Uri.parse(
      '${AppConstants.baseUrl}/api/variations/$variationId/stock-status',
    );
    final resp = await http
        .patch(
          uri,
          headers: headers,
          body: jsonEncode({
            'stock_status': stockStatus,
            if (locationId != null && locationId > 0) 'location_id': locationId,
          }),
        )
        .timeout(const Duration(seconds: 15));
    final body = ApiErrorHelper.fromHttpResponse(resp);
    if (body['success'] != true) {
      throw Exception(body['message'] ?? ApiErrorHelper.standardErrorMessage);
    }
    return body;
  }
}
