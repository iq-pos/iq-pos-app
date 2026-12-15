import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import '../constants/app_constants.dart';
import '../models/dashboard_model.dart';
import '../utils/api_error_helper.dart';
import 'app_mode_controller.dart';
import 'auth_service.dart';

/// Raised when a dashboard endpoint is unreachable or answers with an error.
///
/// The screen catches this to render its error state, so every failure mode
/// (network down, 500, malformed body) arrives through one channel.
class DashboardException implements Exception {
  final String message;
  const DashboardException(this.message);

  @override
  String toString() => message;
}

/// One page of the Recent Orders table plus its pagination metadata.
class RecentOrdersPage {
  final List<RecentOrder> orders;
  final PaginationMeta pagination;

  const RecentOrdersPage({required this.orders, required this.pagination});
}

class DashboardService {
  DashboardService._();
  static final DashboardService instance = DashboardService._();

  static const Duration _timeout = Duration(seconds: 15);

  /// HTTP client used for every call. Swappable so widget tests can serve
  /// canned payloads without a running backend.
  @visibleForTesting
  http.Client client = http.Client();

  Future<Map<String, dynamic>> _get(String path, Map<String, String> query) async {
    if (AppModeController.instance.isOfflineMode) {
      throw const DashboardException(
        'Dashboard server metrics are unavailable in Offline Mode.',
      );
    }
    final bizId = await AuthService.instance.getBusinessId();
    final locId = await AuthService.instance.getLocationId();
    final effectiveQuery = <String, String>{
      ...query,
      if (bizId != null && bizId.isNotEmpty) 'business_id': bizId,
      if (locId != null && locId > 0) 'location_id': '$locId',
    };
    final uri = Uri.parse('${AppConstants.baseUrl}$path').replace(
      queryParameters: effectiveQuery.isEmpty ? null : effectiveQuery,
    );

    late final http.Response response;
    try {
      final headers = await AuthService.instance.getAuthHeaders();
      response = await client.get(uri, headers: headers).timeout(_timeout);
    } catch (e) {
      final err = ApiErrorHelper.fromException(e);
      throw DashboardException(
        err['message']?.toString() ?? ApiErrorHelper.standardErrorMessage,
      );
    }

    final body = ApiErrorHelper.fromHttpResponse(response);
    if (response.statusCode != 200 || body['success'] != true) {
      throw DashboardException(
        body['message']?.toString() ?? ApiErrorHelper.standardErrorMessage,
      );
    }

    return body;
  }

  /// Summary metrics for [date] (defaults to today on the server).
  Future<DashboardSummary> getSummary({String? date}) async {
    final body = await _get('/api/dashboard/summary', {
      if (date != null && date.isNotEmpty) 'date': date,
    });
    return DashboardSummary.fromJson(body);
  }

  /// Revenue series for the chart.
  ///
  /// [mode] is `daily` (one point per day) or `weekly` (one point per week).
  Future<List<SalesTrendPoint>> getSalesTrend({
    String mode = 'daily',
    int points = 7,
  }) async {
    final body = await _get('/api/dashboard/sales-trend', {
      'mode': mode,
      'points': '$points',
    });

    return (body['series'] as List<dynamic>? ?? [])
        .map((e) => SalesTrendPoint.fromJson(Map<String, dynamic>.from(e as Map)))
        .toList();
  }

  /// Best sellers by units sold.
  ///
  /// [period] is `today`, `week`, `month` or `all`.
  Future<List<TopProduct>> getTopProducts({
    int limit = 5,
    String period = 'today',
  }) async {
    final body = await _get('/api/dashboard/top-products', {
      'limit': '$limit',
      'period': period,
    });

    return (body['products'] as List<dynamic>? ?? [])
        .map((e) => TopProduct.fromJson(Map<String, dynamic>.from(e as Map)))
        .toList();
  }

  /// One server-side page of recent orders, newest first.
  Future<RecentOrdersPage> getRecentOrders({
    int page = 1,
    int limit = 10,
  }) async {
    final body = await _get('/api/dashboard/recent-orders', {
      'page': '$page',
      'limit': '$limit',
    });

    return RecentOrdersPage(
      orders: (body['orders'] as List<dynamic>? ?? [])
          .map((e) => RecentOrder.fromJson(Map<String, dynamic>.from(e as Map)))
          .toList(),
      pagination: PaginationMeta.fromJson(
        (body['pagination'] as Map?)?.cast<String, dynamic>() ?? const {},
      ),
    );
  }

  /// Category-wise sales contribution for [date] (defaults to today on the server).
  Future<CategorySalesData> getCategorySales({String? date}) async {
    final body = await _get('/api/dashboard/category-sales', {
      if (date != null && date.isNotEmpty) 'date': date,
    });

    return CategorySalesData.fromJson(body);
  }
}

