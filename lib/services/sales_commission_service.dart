import 'dart:convert';
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:http/http.dart' as http;
import '../constants/app_constants.dart';
import '../utils/api_error_helper.dart';
import 'app_mode_controller.dart';
import 'auth_service.dart';

class StaffCommissionSummary {
  final int userId;
  final String username;
  final String role;
  final String status;
  final double? salesCommissionPercentage;
  final int orderCount;
  final double productBasedCommissionEarned;
  final double fixedAmountCommissionEarned;
  final double percentageBasedCommissionEarned;
  final double totalCommissionAmount;

  const StaffCommissionSummary({
    required this.userId,
    required this.username,
    required this.role,
    required this.status,
    this.salesCommissionPercentage,
    required this.orderCount,
    required this.productBasedCommissionEarned,
    required this.fixedAmountCommissionEarned,
    required this.percentageBasedCommissionEarned,
    required this.totalCommissionAmount,
  });

  factory StaffCommissionSummary.fromJson(Map<String, dynamic> json) {
    return StaffCommissionSummary(
      userId: AppConstants.parseInt(json['user_id']),
      username: json['username']?.toString() ?? 'Unknown',
      role: json['role']?.toString() ?? 'Staff',
      status: json['status']?.toString() ?? 'Active',
      salesCommissionPercentage: json['sales_commission_percentage'] == null
          ? null
          : AppConstants.parseDouble(json['sales_commission_percentage']),
      orderCount: AppConstants.parseInt(json['order_count']),
      productBasedCommissionEarned:
          AppConstants.parseDouble(json['product_based_commission_earned']),
      fixedAmountCommissionEarned:
          AppConstants.parseDouble(json['fixed_amount_commission_earned']),
      percentageBasedCommissionEarned:
          AppConstants.parseDouble(json['percentage_based_commission_earned']),
      totalCommissionAmount:
          AppConstants.parseDouble(json['total_commission_amount']),
    );
  }
}

class CommissionLedgerEntry {
  final int id;
  final int orderId;
  final String orderNumber;
  final String orderType;
  final double orderGrandTotal;
  final String? productName;
  final String? categoryName;
  final String? groupName;
  final String ruleSource;
  final String commissionType;
  final double configuredValue;
  final double eligibleAmount;
  final double commissionAmount;
  final String? createdAt;

  const CommissionLedgerEntry({
    required this.id,
    required this.orderId,
    required this.orderNumber,
    required this.orderType,
    required this.orderGrandTotal,
    this.productName,
    this.categoryName,
    this.groupName,
    required this.ruleSource,
    required this.commissionType,
    required this.configuredValue,
    required this.eligibleAmount,
    required this.commissionAmount,
    this.createdAt,
  });

  factory CommissionLedgerEntry.fromJson(Map<String, dynamic> json) {
    return CommissionLedgerEntry(
      id: AppConstants.parseInt(json['id']),
      orderId: AppConstants.parseInt(json['order_id']),
      orderNumber: json['order_number']?.toString() ?? '',
      orderType: json['order_type']?.toString() ?? '',
      orderGrandTotal: AppConstants.parseDouble(json['order_grand_total']),
      productName: json['product_name']?.toString(),
      categoryName: json['category_name']?.toString(),
      groupName: json['group_name']?.toString(),
      ruleSource: json['rule_source']?.toString() ?? '',
      commissionType: json['commission_type']?.toString() ?? 'Fixed',
      configuredValue: AppConstants.parseDouble(json['configured_value']),
      eligibleAmount: AppConstants.parseDouble(json['eligible_amount']),
      commissionAmount: AppConstants.parseDouble(json['commission_amount']),
      createdAt: json['created_at']?.toString(),
    );
  }
}

class StaffCommissionDetailsResult {
  final StaffCommissionSummary staff;
  final double productBasedCommissionEarned;
  final double fixedAmountCommissionEarned;
  final double percentageBasedCommissionEarned;
  final double totalCommissionEarned;
  final int orderCount;
  final List<CommissionLedgerEntry> entries;

  const StaffCommissionDetailsResult({
    required this.staff,
    required this.productBasedCommissionEarned,
    required this.fixedAmountCommissionEarned,
    required this.percentageBasedCommissionEarned,
    required this.totalCommissionEarned,
    required this.orderCount,
    required this.entries,
  });
}

/// REST client for POS Sales Commission summary & details.
/// Deliberately uses HTTP only (no Socket.IO usage).
class SalesCommissionService {
  SalesCommissionService._();
  static final SalesCommissionService instance = SalesCommissionService._();

  @visibleForTesting
  http.Client client = http.Client();

  String _formatDateParam(DateTime dt) {
    final y = dt.year.toString().padLeft(4, '0');
    final m = dt.month.toString().padLeft(2, '0');
    final d = dt.day.toString().padLeft(2, '0');
    return '$y-$m-$d';
  }

  Future<({double totalCommissionAmount, List<StaffCommissionSummary> staff})>
      fetchStaffSummary({
    DateTime? startDate,
    DateTime? endDate,
  }) async {
    if (AppModeController.instance.isOfflineMode) {
      return (
        totalCommissionAmount: 0.0,
        staff: const <StaffCommissionSummary>[],
      );
    }
    final headers = await AuthService.instance.getAuthHeaders();
    final bizId = await AuthService.instance.getBusinessId();
    final locId = await AuthService.instance.getLocationId();
    final params = <String, String>{};
    if (bizId != null && bizId.isNotEmpty) params['business_id'] = bizId;
    if (locId != null && locId > 0) params['location_id'] = '$locId';
    if (startDate != null) params['start_date'] = _formatDateParam(startDate);
    if (endDate != null) params['end_date'] = _formatDateParam(endDate);

    final uri = Uri.parse('${AppConstants.baseUrl}/api/sales-commission/staff-summary')
        .replace(queryParameters: params.isEmpty ? null : params);

    final res = await client
        .get(uri, headers: headers)
        .timeout(const Duration(seconds: 15));

    final body = jsonDecode(res.body) as Map<String, dynamic>;
    if (res.statusCode < 200 || res.statusCode >= 300 || body['success'] != true) {
      throw Exception(
        ApiErrorHelper.sanitizeFailureMessage(
          body['message']?.toString(),
          statusCode: res.statusCode,
        ),
      );
    }

    final rawStaff = (body['staff'] as List?) ?? const [];
    final staffList = rawStaff
        .whereType<Map>()
        .map((m) => StaffCommissionSummary.fromJson(Map<String, dynamic>.from(m)))
        .toList();

    return (
      totalCommissionAmount:
          AppConstants.parseDouble(body['total_commission_amount']),
      staff: staffList,
    );
  }

  Future<StaffCommissionDetailsResult> fetchStaffDetails(
    int userId, {
    DateTime? startDate,
    DateTime? endDate,
  }) async {
    if (AppModeController.instance.isOfflineMode) {
      throw Exception('Sales commission server details are unavailable in Offline Mode.');
    }
    final headers = await AuthService.instance.getAuthHeaders();
    final bizId = await AuthService.instance.getBusinessId();
    final locId = await AuthService.instance.getLocationId();
    final params = <String, String>{};
    if (bizId != null && bizId.isNotEmpty) params['business_id'] = bizId;
    if (locId != null && locId > 0) params['location_id'] = '$locId';
    if (startDate != null) params['start_date'] = _formatDateParam(startDate);
    if (endDate != null) params['end_date'] = _formatDateParam(endDate);

    final uri = Uri.parse(
      '${AppConstants.baseUrl}/api/sales-commission/staff/$userId/details',
    ).replace(queryParameters: params.isEmpty ? null : params);

    final res = await client
        .get(uri, headers: headers)
        .timeout(const Duration(seconds: 15));

    final body = jsonDecode(res.body) as Map<String, dynamic>;
    if (res.statusCode < 200 || res.statusCode >= 300 || body['success'] != true) {
      throw Exception(
        ApiErrorHelper.sanitizeFailureMessage(
          body['message']?.toString(),
          statusCode: res.statusCode,
        ),
      );
    }

    final staffMap = Map<String, dynamic>.from(body['staff'] as Map);
    final summaryMap = Map<String, dynamic>.from(body['summary'] as Map);
    final rawEntries = (body['entries'] as List?) ?? const [];

    final productEarned =
        AppConstants.parseDouble(summaryMap['product_based_commission_earned']);
    final fixedEarned =
        AppConstants.parseDouble(summaryMap['fixed_amount_commission_earned']);
    final pctEarned =
        AppConstants.parseDouble(summaryMap['percentage_based_commission_earned']);
    final totalEarned =
        AppConstants.parseDouble(summaryMap['total_commission_earned']);

    final staffObj = StaffCommissionSummary(
      userId: AppConstants.parseInt(staffMap['user_id']),
      username: staffMap['username']?.toString() ?? 'Staff',
      role: staffMap['role']?.toString() ?? 'Staff',
      status: staffMap['status']?.toString() ?? 'Active',
      salesCommissionPercentage: staffMap['sales_commission_percentage'] == null
          ? null
          : AppConstants.parseDouble(staffMap['sales_commission_percentage']),
      orderCount: AppConstants.parseInt(summaryMap['order_count']),
      productBasedCommissionEarned: productEarned,
      fixedAmountCommissionEarned: fixedEarned,
      percentageBasedCommissionEarned: pctEarned,
      totalCommissionAmount: totalEarned,
    );

    return StaffCommissionDetailsResult(
      staff: staffObj,
      productBasedCommissionEarned: productEarned,
      fixedAmountCommissionEarned: fixedEarned,
      percentageBasedCommissionEarned: pctEarned,
      totalCommissionEarned: totalEarned,
      orderCount: AppConstants.parseInt(summaryMap['order_count']),
      entries: rawEntries
          .whereType<Map>()
          .map((m) => CommissionLedgerEntry.fromJson(Map<String, dynamic>.from(m)))
          .toList(),
    );
  }
}
