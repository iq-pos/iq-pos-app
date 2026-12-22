import 'dart:convert';
import 'package:http/http.dart' as http;
import '../constants/app_constants.dart';
import 'auth_service.dart';

/// Pure REST HTTP service for POS Food Delivery order management.
/// Deliberately uses no Socket.IO / WebSockets per module specification.
class DeliveryService {
  DeliveryService._();
  static final DeliveryService instance = DeliveryService._();

  http.Client client = http.Client();

  Future<List<Map<String, dynamic>>> fetchDeliveryOrders({String search = ''}) async {
    final headers = await AuthService.instance.getAuthHeaders(isJson: true);
    final locId = await AuthService.instance.getLocationId();
    final bizId = await AuthService.instance.getBusinessId();

    final q = <String>[];
    if (bizId != null && bizId.isNotEmpty) {
      q.add('business_id=${Uri.encodeComponent(bizId)}');
    }
    if (locId != null && locId > 0) {
      q.add('location_id=$locId');
    }
    if (search.trim().isNotEmpty) {
      q.add('search=${Uri.encodeComponent(search.trim())}');
    }
    final qs = q.isEmpty ? '' : '?${q.join('&')}';
    final uri = Uri.parse('${AppConstants.baseUrl}/api/delivery/orders$qs');

    final res = await client.get(uri, headers: headers).timeout(const Duration(seconds: 20));
    final body = jsonDecode(res.body) as Map<String, dynamic>;
    if (res.statusCode >= 200 && res.statusCode < 300 && body['success'] == true) {
      final raw = body['orders'];
      if (raw is List) {
        return raw.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
      }
      return const [];
    }
    throw Exception(body['message']?.toString() ?? 'Failed to fetch delivery orders.');
  }

  Future<Map<String, dynamic>> fetchDeliveryOrderById(int orderId) async {
    final headers = await AuthService.instance.getAuthHeaders(isJson: true);
    final locId = await AuthService.instance.getLocationId();
    final qs = (locId != null && locId > 0) ? '?location_id=$locId' : '';
    final uri = Uri.parse('${AppConstants.baseUrl}/api/delivery/orders/$orderId$qs');

    final res = await client.get(uri, headers: headers).timeout(const Duration(seconds: 20));
    final body = jsonDecode(res.body) as Map<String, dynamic>;
    if (res.statusCode >= 200 && res.statusCode < 300 && body['success'] == true && body['order'] is Map) {
      return Map<String, dynamic>.from(body['order'] as Map);
    }
    throw Exception(body['message']?.toString() ?? 'Failed to load delivery order details.');
  }

  Future<List<Map<String, dynamic>>> fetchDeliveryPartners({String status = 'Active'}) async {
    final headers = await AuthService.instance.getAuthHeaders(isJson: true);
    final locId = await AuthService.instance.getLocationId();
    final bizId = await AuthService.instance.getBusinessId();

    final q = <String>[];
    if (bizId != null && bizId.isNotEmpty) {
      q.add('business_id=${Uri.encodeComponent(bizId)}');
    }
    if (locId != null && locId > 0) {
      q.add('location_id=$locId');
    }
    if (status.isNotEmpty) {
      q.add('status=${Uri.encodeComponent(status)}');
    }
    final qs = q.isEmpty ? '' : '?${q.join('&')}';
    final uri = Uri.parse('${AppConstants.baseUrl}/api/delivery/partners$qs');

    final res = await client.get(uri, headers: headers).timeout(const Duration(seconds: 20));
    final body = jsonDecode(res.body) as Map<String, dynamic>;
    if (res.statusCode >= 200 && res.statusCode < 300 && body['success'] == true) {
      final raw = body['partners'];
      if (raw is List) {
        return raw.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
      }
      return const [];
    }
    throw Exception(body['message']?.toString() ?? 'Failed to load delivery partners.');
  }

  Future<Map<String, dynamic>> assignDeliveryPartner({
    required int orderId,
    required int partnerId,
  }) async {
    final headers = await AuthService.instance.getAuthHeaders(isJson: true);
    final locId = await AuthService.instance.getLocationId();
    final uri = Uri.parse('${AppConstants.baseUrl}/api/delivery/orders/$orderId/partner');

    final res = await client
        .patch(
          uri,
          headers: headers,
          body: jsonEncode({
            'delivery_partner_id': partnerId,
            if (locId != null && locId > 0) 'location_id': locId,
          }),
        )
        .timeout(const Duration(seconds: 20));
    final body = jsonDecode(res.body) as Map<String, dynamic>;
    if (res.statusCode >= 200 && res.statusCode < 300 && body['success'] == true && body['order'] is Map) {
      return Map<String, dynamic>.from(body['order'] as Map);
    }
    throw Exception(body['message']?.toString() ?? 'Failed to assign delivery partner.');
  }

  Future<Map<String, dynamic>> updateDeliveryStatus({
    required int orderId,
    required String deliveryStatus,
  }) async {
    final headers = await AuthService.instance.getAuthHeaders(isJson: true);
    final locId = await AuthService.instance.getLocationId();
    final uri = Uri.parse('${AppConstants.baseUrl}/api/delivery/orders/$orderId/status');

    final res = await client
        .patch(
          uri,
          headers: headers,
          body: jsonEncode({
            'delivery_status': deliveryStatus,
            if (locId != null && locId > 0) 'location_id': locId,
          }),
        )
        .timeout(const Duration(seconds: 25));
    final body = jsonDecode(res.body) as Map<String, dynamic>;
    if (res.statusCode >= 200 && res.statusCode < 300 && body['success'] == true && body['order'] is Map) {
      return Map<String, dynamic>.from(body['order'] as Map);
    }
    throw Exception(body['message']?.toString() ?? 'Failed to update delivery status.');
  }

  Future<Map<String, dynamic>> fetchDeliveryOrderRoute(
    int orderId, {
    bool refresh = false,
  }) async {
    final headers = await AuthService.instance.getAuthHeaders(isJson: true);
    final locId = await AuthService.instance.getLocationId();
    final q = <String>[
      if (locId != null && locId > 0) 'location_id=$locId',
      if (refresh) 'refresh=true',
    ];
    final qs = q.isEmpty ? '' : '?${q.join('&')}';
    final uri = Uri.parse('${AppConstants.baseUrl}/api/delivery/orders/$orderId/route$qs');

    final res = await client.get(uri, headers: headers).timeout(const Duration(seconds: 25));
    final body = jsonDecode(res.body) as Map<String, dynamic>;
    return {
      ...body,
      '_statusCode': res.statusCode,
    };
  }

  Future<void> deleteDeliveryOrder(int orderId) async {
    final headers = await AuthService.instance.getAuthHeaders(isJson: true);
    final locId = await AuthService.instance.getLocationId();
    final qs = (locId != null && locId > 0) ? '?location_id=$locId' : '';
    final uri = Uri.parse('${AppConstants.baseUrl}/api/delivery/orders/$orderId$qs');

    final res = await client.delete(uri, headers: headers).timeout(const Duration(seconds: 20));
    final body = jsonDecode(res.body) as Map<String, dynamic>;
    if (res.statusCode >= 200 && res.statusCode < 300 && body['success'] == true) {
      return;
    }
    throw Exception(body['message']?.toString() ?? 'Failed to delete delivery order.');
  }
}
