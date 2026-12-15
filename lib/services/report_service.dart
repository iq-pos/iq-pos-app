import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../constants/app_constants.dart';
import '../utils/api_error_helper.dart';
import 'app_mode_controller.dart';
import 'auth_service.dart';

/// API client for dedicated Reports Page endpoints (`Today's Report`,
/// `Product Report`, and `Hourly Report`).
class ReportService {
  ReportService._();
  static final ReportService instance = ReportService._();

  /// Overridable HTTP client for widget and unit tests.
  @visibleForTesting
  http.Client client = http.Client();

  /// Formats a local [DateTime] as `YYYY-MM-DD`.
  static String formatLocalDate(DateTime dt) {
    final y = dt.year.toString().padLeft(4, '0');
    final m = dt.month.toString().padLeft(2, '0');
    final d = dt.day.toString().padLeft(2, '0');
    return '$y-$m-$d';
  }

  Future<Map<String, String>> _headers() async {
    return await AuthService.instance.getAuthHeaders();
  }

  Future<Map<String, dynamic>> _get(
    String path, {
    Map<String, String>? queryParameters,
    required String fallbackError,
  }) async {
    if (AppModeController.instance.isOfflineMode) {
      return {
        'success': false,
        'offline_mode': true,
        'message': 'Server reports are unavailable in Offline Mode.',
      };
    }
    try {
      final headers = await _headers();
      final bizId = await AuthService.instance.getBusinessId();
      final locId = await AuthService.instance.getLocationId();
      final effectiveParams = <String, String>{
        ...?queryParameters,
        if (bizId != null && bizId.isNotEmpty) 'business_id': bizId,
        if (locId != null && locId > 0) 'location_id': '$locId',
      };
      final uri = Uri.parse('${AppConstants.baseUrl}$path')
          .replace(queryParameters: effectiveParams.isNotEmpty ? effectiveParams : null);

      final res = await client
          .get(uri, headers: headers)
          .timeout(const Duration(seconds: 15));

      final parsed = ApiErrorHelper.fromHttpResponse(res);
      if (res.statusCode >= 200 && res.statusCode < 300 && parsed['success'] == true) {
        return parsed;
      }

      return {
        ...parsed,
        'success': false,
        'message': parsed['isStandardError'] == true || res.statusCode >= 500
            ? ApiErrorHelper.standardErrorMessage
            : (parsed['message']?.toString().isNotEmpty == true
                ? parsed['message'].toString()
                : ApiErrorHelper.standardErrorMessage),
      };
    } catch (e) {
      debugPrint('[ReportService] GET $path error: $e');
      return ApiErrorHelper.fromException(e);
    }
  }

  /// Fetches Today's Report (Shift Z-Report format aggregated across all
  /// terminals & shifts for [date] or [startDate]..[endDate]).
  Future<Map<String, dynamic>> fetchTodaysReport({
    String? date,
    String? startDate,
    String? endDate,
  }) {
    final query = <String, String>{};
    if (startDate != null && startDate.isNotEmpty) {
      query['startDate'] = startDate;
      if (endDate != null && endDate.isNotEmpty) {
        query['endDate'] = endDate;
      }
    } else if (date != null && date.isNotEmpty) {
      query['date'] = date;
    } else {
      query['date'] = formatLocalDate(DateTime.now());
    }
    return _get(
      '/api/reports/today',
      queryParameters: query,
      fallbackError: "Failed to load Today's Report.",
    );
  }

  /// Fetches Product Report grouped by category with refund adjustments.
  Future<Map<String, dynamic>> fetchProductReport({
    String? date,
    String? startDate,
    String? endDate,
  }) {
    final query = <String, String>{};
    if (startDate != null && startDate.isNotEmpty) {
      query['startDate'] = startDate;
      if (endDate != null && endDate.isNotEmpty) {
        query['endDate'] = endDate;
      }
    } else if (date != null && date.isNotEmpty) {
      query['date'] = date;
    } else {
      query['date'] = formatLocalDate(DateTime.now());
    }
    return _get(
      '/api/reports/products',
      queryParameters: query,
      fallbackError: 'Failed to load Product Report.',
    );
  }

  /// Fetches Hourly Sales Report excluding hours with zero sales.
  Future<Map<String, dynamic>> fetchHourlyReport({
    String? date,
    String? startDate,
    String? endDate,
  }) {
    final query = <String, String>{};
    if (startDate != null && startDate.isNotEmpty) {
      query['startDate'] = startDate;
      if (endDate != null && endDate.isNotEmpty) {
        query['endDate'] = endDate;
      }
    } else if (date != null && date.isNotEmpty) {
      query['date'] = date;
    } else {
      query['date'] = formatLocalDate(DateTime.now());
    }
    return _get(
      '/api/reports/hourly',
      queryParameters: query,
      fallbackError: 'Failed to load Hourly Report.',
    );
  }

  /// Fetches Category Report (products and categories for continuous listing).
  Future<Map<String, dynamic>> fetchCategoryReport({
    String? date,
    String? startDate,
    String? endDate,
  }) {
    final query = <String, String>{};
    if (startDate != null && startDate.isNotEmpty) {
      query['startDate'] = startDate;
      if (endDate != null && endDate.isNotEmpty) {
        query['endDate'] = endDate;
      }
    } else if (date != null && date.isNotEmpty) {
      query['date'] = date;
    } else {
      query['date'] = formatLocalDate(DateTime.now());
    }
    return _get(
      '/api/reports/category',
      queryParameters: query,
      fallbackError: 'Failed to load Category Report.',
    );
  }
}

