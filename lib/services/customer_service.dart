import 'dart:convert';
import 'package:http/http.dart' as http;
import '../constants/app_constants.dart';
import '../utils/api_error_helper.dart';
import 'app_mode_controller.dart';
import 'auth_service.dart';

/// Service to handle POS customer lookups and quick-add customer registration.
class CustomerService {
  CustomerService._();
  static final CustomerService instance = CustomerService._();

  http.Client client = http.Client();

  Future<Map<String, String>> _headers({bool isJson = false}) async {
    return await AuthService.instance.getAuthHeaders(isJson: isJson);
  }

  /// Fast lookup of customer by phone number using backend index.
  /// Returns a map with { 'success': bool, 'found': bool, 'customer': { 'name': ..., 'phone': ... } }
  Future<Map<String, dynamic>> lookupCustomer(String phone) async {
    if (AppModeController.instance.isOfflineMode) {
      return {
        'success': false,
        'found': false,
        'offline_mode': true,
        'message': 'Customer lookup is unavailable in Offline Mode.',
      };
    }
    final cleanPhone = phone.trim();
    if (cleanPhone.isEmpty) {
      return {'success': false, 'found': false, 'message': 'Phone number is required.'};
    }
    try {
      final bizId = await AuthService.instance.getBusinessId();
      final locId = await AuthService.instance.getLocationId();
      final uri = Uri.parse('${AppConstants.baseUrl}/api/customer/lookup')
          .replace(queryParameters: {
            'phone': cleanPhone,
            if (bizId != null && bizId.isNotEmpty) 'business_id': bizId,
            if (locId != null && locId > 0) 'location_id': '$locId',
          });
      final res = await client.get(uri, headers: await _headers()).timeout(const Duration(seconds: 10));
      final body = ApiErrorHelper.fromHttpResponse(
        res,
        requireSuccessFlag: false,
      );
      if (res.statusCode == 200 && body['success'] != false) {
        return body;
      }
      return {
        ...body,
        'success': false,
        'found': false,
      };
    } catch (e) {
      return ApiErrorHelper.fromException(e, extra: {'found': false});
    }
  }

  /// Quick add or register a customer from POS.
  Future<Map<String, dynamic>> addCustomer({required String name, required String phone}) async {
    if (AppModeController.instance.isOfflineMode) {
      return {
        'success': false,
        'offline_mode': true,
        'message': 'Customer registration is unavailable in Offline Mode.',
      };
    }
    final cleanPhone = phone.trim();
    final cleanName = name.trim();
    if (cleanPhone.isEmpty) {
      return {'success': false, 'message': 'Phone number is required.'};
    }
    try {
      final bizId = await AuthService.instance.getBusinessId();
      final locId = await AuthService.instance.getLocationId();
      final uri = Uri.parse('${AppConstants.baseUrl}/api/customer/add');
      final res = await client
          .post(
            uri,
            headers: await _headers(isJson: true),
            body: jsonEncode({
              if (bizId != null && bizId.isNotEmpty) 'business_id': bizId,
              if (locId != null && locId > 0) 'location_id': locId,
              'name': cleanName.isEmpty ? 'Customer' : cleanName,
              'phone': cleanPhone,
            }),
          )
          .timeout(const Duration(seconds: 10));

      return ApiErrorHelper.fromHttpResponse(res);
    } catch (e) {
      return ApiErrorHelper.fromException(e);
    }
  }

  /// Top up customer credits
  Future<Map<String, dynamic>> topupCredits({
    required int customerId,
    required double amount,
    required String paymentMethod,
  }) async {
    if (AppModeController.instance.isOfflineMode) {
      return {
        'success': false,
        'offline_mode': true,
        'message': 'Customer credit top-up is unavailable in Offline Mode.',
      };
    }
    try {
      final bizId = await AuthService.instance.getBusinessId();
      final locId = await AuthService.instance.getLocationId();
      final uri = Uri.parse('${AppConstants.baseUrl}/api/customer/credits/topup');
      final res = await client
          .post(
            uri,
            headers: await _headers(isJson: true),
            body: jsonEncode({
              if (bizId != null && bizId.isNotEmpty) 'business_id': bizId,
              if (locId != null && locId > 0) 'location_id': locId,
              'customer_id': customerId,
              'amount': amount,
              'payment_method': paymentMethod,
            }),
          )
          .timeout(const Duration(seconds: 10));

      return ApiErrorHelper.fromHttpResponse(res);
    } catch (e) {
      return ApiErrorHelper.fromException(e);
    }
  }

  /// Get credit top-up transactions for a customer
  Future<Map<String, dynamic>> getCreditTransactions(int customerId) async {
    if (AppModeController.instance.isOfflineMode) {
      return {
        'success': false,
        'offline_mode': true,
        'transactions': const <dynamic>[],
        'message': 'Customer credit history is unavailable in Offline Mode.',
      };
    }
    try {
      final bizId = await AuthService.instance.getBusinessId();
      final locId = await AuthService.instance.getLocationId();
      final qParams = <String>[
        if (bizId != null && bizId.isNotEmpty)
          'business_id=${Uri.encodeComponent(bizId)}',
        if (locId != null && locId > 0) 'location_id=$locId',
      ];
      final q = qParams.isNotEmpty ? '?${qParams.join('&')}' : '';
      final uri = Uri.parse('${AppConstants.baseUrl}/api/customer/credits/transactions/$customerId$q');
      final res = await client.get(uri, headers: await _headers()).timeout(const Duration(seconds: 10));
      final body = ApiErrorHelper.fromHttpResponse(
        res,
        requireSuccessFlag: false,
      );
      if (res.statusCode == 200 && body['success'] != false) {
        return body;
      }
      return {
        ...body,
        'success': false,
      };
    } catch (e) {
      return ApiErrorHelper.fromException(e);
    }
  }
}
