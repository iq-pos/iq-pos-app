import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import '../constants/app_constants.dart';
import '../utils/api_error_helper.dart';
import 'app_mode_controller.dart';
import 'auth_service.dart';

class AnalyticsService {
  AnalyticsService._();
  static final AnalyticsService instance = AnalyticsService._();

  @visibleForTesting
  http.Client client = http.Client();

  /// Fetch analytics data for given date range.
  /// [startDate] format: YYYY-MM-DD
  /// [endDate] format: YYYY-MM-DD
  Future<Map<String, dynamic>> getAnalytics({
    String? startDate,
    String? endDate,
  }) async {
    if (AppModeController.instance.isOfflineMode) {
      return {
        'success': false,
        'offline_mode': true,
        'message': 'Analytics are unavailable in Offline Mode.',
      };
    }
    try {
      final bizId = await AuthService.instance.getBusinessId();
      final locId = await AuthService.instance.getLocationId();
      final queryParams = <String>[];
      if (bizId != null && bizId.isNotEmpty) {
        queryParams.add('business_id=${Uri.encodeComponent(bizId)}');
      }
      if (locId != null && locId > 0) {
        queryParams.add('location_id=$locId');
      }
      if (startDate != null && startDate.isNotEmpty) {
        queryParams.add('start_date=$startDate');
      }
      if (endDate != null && endDate.isNotEmpty) {
        queryParams.add('end_date=$endDate');
      }

      final queryString = queryParams.isNotEmpty ? '?${queryParams.join('&')}' : '';
      final uri = Uri.parse('${AppConstants.baseUrl}/api/analytics$queryString');

      final headers = await AuthService.instance.getAuthHeaders();
      final response = await client.get(uri, headers: headers).timeout(const Duration(seconds: 15));

      final parsed = ApiErrorHelper.fromHttpResponse(
        response,
        requireSuccessFlag: false,
      );
      if (response.statusCode == 200 && parsed['success'] != false) {
        return parsed;
      }
      return {
        ...parsed,
        'success': false,
        'message': parsed['message'] ?? ApiErrorHelper.standardErrorMessage,
      };
    } catch (e) {
      return ApiErrorHelper.fromException(e);
    }
  }

  /// Fetch product analysis data for given date range.
  /// [fromDate] format: YYYY-MM-DD
  /// [toDate] format: YYYY-MM-DD
  Future<Map<String, dynamic>> getProductAnalysis({
    String? fromDate,
    String? toDate,
    String? businessId,
  }) async {
    if (AppModeController.instance.isOfflineMode) {
      return {
        'success': false,
        'offline_mode': true,
        'message': 'Product analytics are unavailable in Offline Mode.',
      };
    }
    try {
      final bizId = (businessId != null && businessId.isNotEmpty)
          ? businessId
          : await AuthService.instance.getBusinessId();
      final locId = await AuthService.instance.getLocationId();
      final queryParams = <String>[];
      if (bizId != null && bizId.isNotEmpty) {
        queryParams.add('business_id=${Uri.encodeComponent(bizId)}');
      }
      if (locId != null && locId > 0) {
        queryParams.add('location_id=$locId');
      }
      if (fromDate != null && fromDate.isNotEmpty) {
        queryParams.add('from_date=$fromDate');
      }
      if (toDate != null && toDate.isNotEmpty) {
        queryParams.add('to_date=$toDate');
      }

      final queryString = queryParams.isNotEmpty ? '?${queryParams.join('&')}' : '';
      final uri = Uri.parse('${AppConstants.baseUrl}/api/analytics/product-analysis$queryString');

      final headers = await AuthService.instance.getAuthHeaders();
      final response = await client.get(uri, headers: headers).timeout(const Duration(seconds: 15));

      final parsed = ApiErrorHelper.fromHttpResponse(
        response,
        requireSuccessFlag: false,
      );
      if (response.statusCode == 200 && parsed['success'] != false) {
        return parsed;
      }
      return {
        ...parsed,
        'success': false,
        'message': parsed['message'] ?? ApiErrorHelper.standardErrorMessage,
      };
    } catch (e) {
      return ApiErrorHelper.fromException(e);
    }
  }

  /// Fetch category analysis data for given date range.
  /// [fromDate] format: YYYY-MM-DD
  /// [toDate] format: YYYY-MM-DD
  Future<Map<String, dynamic>> getCategoryAnalysis({
    String? fromDate,
    String? toDate,
    String? businessId,
  }) async {
    if (AppModeController.instance.isOfflineMode) {
      return {
        'success': false,
        'offline_mode': true,
        'message': 'Category analytics are unavailable in Offline Mode.',
      };
    }
    try {
      final bizId = (businessId != null && businessId.isNotEmpty)
          ? businessId
          : await AuthService.instance.getBusinessId();
      final locId = await AuthService.instance.getLocationId();
      final queryParams = <String>[];
      if (bizId != null && bizId.isNotEmpty) {
        queryParams.add('business_id=${Uri.encodeComponent(bizId)}');
      }
      if (locId != null && locId > 0) {
        queryParams.add('location_id=$locId');
      }
      if (fromDate != null && fromDate.isNotEmpty) {
        queryParams.add('from_date=$fromDate');
      }
      if (toDate != null && toDate.isNotEmpty) {
        queryParams.add('to_date=$toDate');
      }

      final queryString = queryParams.isNotEmpty ? '?${queryParams.join('&')}' : '';
      final uri = Uri.parse('${AppConstants.baseUrl}/api/analytics/category-analysis$queryString');

      final headers = await AuthService.instance.getAuthHeaders();
      final response = await client.get(uri, headers: headers).timeout(const Duration(seconds: 15));

      final parsed = ApiErrorHelper.fromHttpResponse(
        response,
        requireSuccessFlag: false,
      );
      if (response.statusCode == 200 && parsed['success'] != false) {
        return parsed;
      }
      return {
        ...parsed,
        'success': false,
        'message': parsed['message'] ?? ApiErrorHelper.standardErrorMessage,
      };
    } catch (e) {
      return ApiErrorHelper.fromException(e);
    }
  }

  /// Seed sample data if database is empty
  Future<Map<String, dynamic>> seedSampleData() async {
    if (AppModeController.instance.isOfflineMode) {
      return {
        'success': false,
        'offline_mode': true,
        'message': 'Sample data seeding is unavailable in Offline Mode.',
      };
    }
    try {
      final bizId = await AuthService.instance.getBusinessId();
      final locId = await AuthService.instance.getLocationId();
      final seedParams = <String>[
        if (bizId != null && bizId.isNotEmpty)
          'business_id=${Uri.encodeComponent(bizId)}',
        if (locId != null && locId > 0) 'location_id=$locId',
      ];
      final q = seedParams.isNotEmpty ? '?${seedParams.join('&')}' : '';
      final uri = Uri.parse('${AppConstants.baseUrl}/api/analytics/seed$q');
      final headers = await AuthService.instance.getAuthHeaders(isJson: true);
      final response = await client.post(
        uri,
        headers: headers,
        body: jsonEncode({
          if (bizId != null && bizId.isNotEmpty) 'business_id': bizId,
          if (locId != null && locId > 0) 'location_id': locId,
        }),
      ).timeout(const Duration(seconds: 30));
      return ApiErrorHelper.fromHttpResponse(
        response,
        requireSuccessFlag: false,
      );
    } catch (e) {
      return ApiErrorHelper.fromException(e);
    }
  }

  // ── Report Job Methods ──────────────────────────────────────────

  /// Create a background report job. Returns immediately with a job_id.
  Future<Map<String, dynamic>> createReportJob({
    required String startDate,
    required String endDate,
  }) async {
    if (AppModeController.instance.isOfflineMode) {
      return {
        'success': false,
        'offline_mode': true,
        'message': 'Server report generation is unavailable in Offline Mode.',
      };
    }
    try {
      final bizId = await AuthService.instance.getBusinessId();
      final locId = await AuthService.instance.getLocationId();
      final uri = Uri.parse('${AppConstants.baseUrl}/api/analytics/report-jobs');
      final headers = await AuthService.instance.getAuthHeaders(isJson: true);
      final response = await client.post(
        uri,
        headers: headers,
        body: jsonEncode({
          if (bizId != null && bizId.isNotEmpty) 'business_id': bizId,
          if (locId != null && locId > 0) 'location_id': locId,
          'start_date': startDate,
          'end_date': endDate,
        }),
      ).timeout(const Duration(seconds: 10));

      return ApiErrorHelper.fromHttpResponse(response);
    } catch (e) {
      return ApiErrorHelper.fromException(e);
    }
  }

  /// Poll the status of a specific report job.
  Future<Map<String, dynamic>> getReportJobStatus(String jobId) async {
    if (AppModeController.instance.isOfflineMode) {
      return {
        'success': false,
        'offline_mode': true,
        'message': 'Server report status is unavailable in Offline Mode.',
      };
    }
    try {
      final bizId = await AuthService.instance.getBusinessId();
      final q = (bizId != null && bizId.isNotEmpty) ? '?business_id=${Uri.encodeComponent(bizId)}' : '';
      final uri = Uri.parse(
        '${AppConstants.baseUrl}/api/analytics/report-jobs/$jobId$q',
      );
      final headers = await AuthService.instance.getAuthHeaders();
      final response = await client.get(uri, headers: headers)
          .timeout(const Duration(seconds: 10));

      return ApiErrorHelper.fromHttpResponse(response);
    } catch (e) {
      return ApiErrorHelper.fromException(e);
    }
  }

  /// Get the most recent report job (for app reopen state restoration).
  Future<Map<String, dynamic>> getLatestReportJob() async {
    if (AppModeController.instance.isOfflineMode) {
      return {
        'success': false,
        'offline_mode': true,
        'message': 'Server report status is unavailable in Offline Mode.',
      };
    }
    try {
      final bizId = await AuthService.instance.getBusinessId();
      final locId = await AuthService.instance.getLocationId();
      final latestParams = <String>[
        if (bizId != null && bizId.isNotEmpty)
          'business_id=${Uri.encodeComponent(bizId)}',
        if (locId != null && locId > 0) 'location_id=$locId',
      ];
      final q = latestParams.isNotEmpty ? '?${latestParams.join('&')}' : '';
      final uri = Uri.parse(
        '${AppConstants.baseUrl}/api/analytics/report-jobs/latest$q',
      );
      final headers = await AuthService.instance.getAuthHeaders();
      final response = await client.get(uri, headers: headers)
          .timeout(const Duration(seconds: 10));

      return ApiErrorHelper.fromHttpResponse(response);
    } catch (e) {
      return ApiErrorHelper.fromException(e);
    }
  }

  /// Download the report PDF as raw bytes.
  Future<List<int>?> downloadReportPdfBytes(String jobId) async {
    if (AppModeController.instance.isOfflineMode) return null;
    try {
      final bizId = await AuthService.instance.getBusinessId();
      final locId = await AuthService.instance.getLocationId();
      final dlParams = <String>[
        if (bizId != null && bizId.isNotEmpty)
          'business_id=${Uri.encodeComponent(bizId)}',
        if (locId != null && locId > 0) 'location_id=$locId',
      ];
      final q = dlParams.isNotEmpty ? '?${dlParams.join('&')}' : '';
      final uri = Uri.parse(
        '${AppConstants.baseUrl}/api/analytics/report-jobs/$jobId/download$q',
      );
      final headers = await AuthService.instance.getAuthHeaders();
      final response = await client.get(uri, headers: headers)
          .timeout(const Duration(seconds: 60));

      if (response.statusCode == 200) {
        return response.bodyBytes;
      }
      return null;
    } catch (e) {
      return null;
    }
  }

  /// The full download URL for a report job's PDF.
  String getReportPdfDownloadUrl(String jobId) {
    return '${AppConstants.baseUrl}/api/analytics/report-jobs/$jobId/download';
  }
}
