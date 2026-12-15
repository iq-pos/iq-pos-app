import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import '../constants/app_constants.dart';
import '../models/category_model.dart';
import '../utils/api_error_helper.dart';
import 'app_mode_controller.dart';
import 'auth_service.dart';

class CategoryService {
  CategoryService._();
  static final CategoryService instance = CategoryService._();

  /// Overridable for tests; defaults to a plain client.
  @visibleForTesting
  http.Client client = http.Client();

  Future<String> _resolveBusinessId() async {
    return await AuthService.instance.getBusinessId() ?? '';
  }

  // ── Get Categories (Paginated, 40 per page default) ──
  Future<Map<String, dynamic>> getCategories({
    int page = 1,
    int limit = 40,
    String search = '',
    bool all = false,
  }) async {
    if (AppModeController.instance.isOfflineMode) {
      return {
        'success': false,
        'offline_mode': true,
        'message': 'Category sync is unavailable in Offline Mode.',
        'categories': <CategoryModel>[],
      };
    }
    try {
      final bizId = await _resolveBusinessId();
      final locId = await AuthService.instance.getLocationId();
      final bizParam = bizId.isNotEmpty ? '&business_id=${Uri.encodeComponent(bizId)}' : '';
      final locParam = (locId != null && locId > 0) ? '&location_id=$locId' : '';
      final uri = Uri.parse(
        '${AppConstants.baseUrl}/api/categories?page=$page&limit=$limit&search=${Uri.encodeComponent(search)}&all=$all$bizParam$locParam',
      );

      final headers = await AuthService.instance.getAuthHeaders();
      final response = await client.get(uri, headers: headers).timeout(const Duration(seconds: 15));
      final body = ApiErrorHelper.fromHttpResponse(response);

      if (body['success'] == true) {
        final rawList = body['categories'] as List<dynamic>? ?? [];
        final categories =
            rawList.map((item) => CategoryModel.fromJson(item as Map<String, dynamic>)).toList();

        return {
          'success': true,
          'categories': categories,
          'pagination': body['pagination'] ?? {},
        };
      } else {
        return {
          ...body,
          'categories': <CategoryModel>[],
        };
      }
    } catch (e) {
      return ApiErrorHelper.fromException(
        e,
        extra: {'categories': <CategoryModel>[]},
      );
    }
  }

  // ── Add Category ──
  Future<Map<String, dynamic>> addCategory({
    required String name,
    String? description,
    String status = 'Active',
  }) async {
    if (AppModeController.instance.isOfflineMode) {
      return {
        'success': false,
        'offline_mode': true,
        'message': 'Adding categories is unavailable in Offline Mode.',
      };
    }
    try {
      final bizId = await _resolveBusinessId();
      final locId = await AuthService.instance.getLocationId();
      final uri = Uri.parse('${AppConstants.baseUrl}/api/categories');
      final headers = await AuthService.instance.getAuthHeaders(isJson: true);
      final response = await client
          .post(
            uri,
            headers: headers,
            body: jsonEncode({
              if (bizId.isNotEmpty) 'business_id': bizId,
              if (locId != null && locId > 0) 'location_id': locId,
              'name': name,
              'description': description,
              'status': status,
            }),
          )
          .timeout(const Duration(seconds: 15));

      return ApiErrorHelper.fromHttpResponse(response);
    } catch (e) {
      return ApiErrorHelper.fromException(e);
    }
  }

  // ── Update Category ──
  Future<Map<String, dynamic>> updateCategory({
    required int id,
    required String name,
    String? description,
    String status = 'Active',
  }) async {
    if (AppModeController.instance.isOfflineMode) {
      return {
        'success': false,
        'offline_mode': true,
        'message': 'Updating categories is unavailable in Offline Mode.',
      };
    }
    try {
      final bizId = await _resolveBusinessId();
      final uri = Uri.parse('${AppConstants.baseUrl}/api/categories/$id');
      final headers = await AuthService.instance.getAuthHeaders(isJson: true);
      final response = await client
          .put(
            uri,
            headers: headers,
            body: jsonEncode({
              if (bizId.isNotEmpty) 'business_id': bizId,
              'name': name,
              'description': description,
              'status': status,
            }),
          )
          .timeout(const Duration(seconds: 15));

      return ApiErrorHelper.fromHttpResponse(response);
    } catch (e) {
      return ApiErrorHelper.fromException(e);
    }
  }

  // ── Delete Category ──
  Future<Map<String, dynamic>> deleteCategory(int id) async {
    if (AppModeController.instance.isOfflineMode) {
      return {
        'success': false,
        'offline_mode': true,
        'message': 'Deleting categories is unavailable in Offline Mode.',
      };
    }
    try {
      final bizId = await _resolveBusinessId();
      final bizParam = bizId.isNotEmpty ? '?business_id=${Uri.encodeComponent(bizId)}' : '';
      final uri = Uri.parse('${AppConstants.baseUrl}/api/categories/$id$bizParam');
      final headers = await AuthService.instance.getAuthHeaders();
      final response = await client.delete(uri, headers: headers).timeout(const Duration(seconds: 15));
      return ApiErrorHelper.fromHttpResponse(response);
    } catch (e) {
      return ApiErrorHelper.fromException(e);
    }
  }
}
