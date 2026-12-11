import 'dart:convert';
import 'package:http/http.dart' as http;
import '../constants/app_constants.dart';
import '../data/order_sqlite.dart';
import '../utils/api_error_helper.dart';
import '../utils/kitchen_delta.dart';
import 'auth_service.dart';
import 'cash_float_service.dart';
import 'receipt_auto_print.dart';
import 'settings_service.dart';
import 'terminal_service.dart';
import '../models/coupon_model.dart';
import '../models/tax_model.dart';

/// A kitchen print this terminal has claimed and now owes an answer for.
///
/// Held between the claim and the settle so the caller cannot lose track of a
/// batch it has taken — every one of these must end in
/// [OrderService.settleKitchenBatch], or the lines sit unprintable on the
/// server until the claim ages out.
class KitchenBatch {
  final int orderId;
  final int batchId;
  final KitchenDelta delta;

  const KitchenBatch({
    required this.orderId,
    required this.batchId,
    required this.delta,
  });
}

class OrderService {
  OrderService._();
  static final OrderService instance = OrderService._();

  /// Overridable for tests; defaults to a plain client.
  http.Client client = http.Client();

  /// Headers that identify who is placing the order.
  ///
  /// The backend reads the user from this token rather than from the body, so
  /// an order cannot claim to have been rung up by someone else. It stays
  /// optional: the order still saves without a token, just unattributed.
  Future<Map<String, String>> _authedJsonHeaders() async {
    return await AuthService.instance.getAuthHeaders(isJson: true);
  }

  // ── Valid statuses ────────────────────────────────────────────
  static const String statusPending   = 'Pending';
  static const String statusKitchenIn = 'KitchenIn';
  static const String statusCompleted = 'Completed';
  static const String statusCancelled = 'Cancelled';

  // ── Valid types ───────────────────────────────────────────────
  static const String typeQuickSale = 'QuickSale';
  static const String typeDineIn    = 'DineIn';

  // Which station rang an order — mirrors terminals.terminal_type.
  static const String terminalTypePrimary = 'Primary';
  static const String terminalTypeSub     = 'Sub';

  /// Create an order in backend MySQL database.
  ///
  /// For Quick Sale: orderType = 'QuickSale', orderStatus = 'Pending'.
  ///                 floor/table params must be null.
  ///
  /// For Dine-In Kitchen In: orderType = 'DineIn', orderStatus = 'KitchenIn'.
  ///                         floor/table params required.
  ///
  /// For Dine-In Complete:   orderType = 'DineIn', orderStatus = 'Completed'.
  ///                         floor/table params required.
  /// The tenant this device belongs to.
  ///
  /// Every call site used to hardcode '100'. business_id is a random 3-digit
  /// key assigned at registration, so for any business that is not literally
  /// 100 that value matched no terminal and no socket room — the order saved,
  /// but nothing else in the business heard about it. The server now prefers
  /// the session's id over whatever is sent, and this stops sending a wrong one
  /// for the anonymous paths where it is still read.
  ///
  /// Falls back to the old constant rather than an empty string when no user is
  /// stored, so a session-less caller behaves exactly as it did before.
  Future<String> _resolveBusinessId() async {
    try {
      final biz = await SettingsService.resolveCurrentBusinessId();
      if (biz.isNotEmpty) return biz;
    } catch (_) {}
    return await AuthService.instance.getBusinessId() ?? '';
  }

  Future<Map<String, dynamic>> placeOrder({
    String? businessId,
    required List<Map<String, dynamic>> items,
    required double subtotal,
    required String discountType,
    required double discountValue,
    required double discountAmount,
    required double taxPercentage,
    required double taxAmount,
    int? taxGroupId,
    String? taxGroupName,
    List<OrderTaxBreakdownItem>? taxBreakdown,
    required double grandTotal,
    String orderStatus = statusPending,
    int? floorId,
    String? floorName,
    int? tableId,
    String? tableName,
    int? pax,
    String orderType = typeQuickSale,
    int? customerId,
    String? customerName,
    String? customerPhone,
    String paymentMethod = 'Cash',
    List<Map<String, dynamic>>? splitPayments,
    int? couponId,
    String? couponCode,
    List<AppliedCouponEntry>? coupons,
    int? shiftId,
  }) async {
    final isLocalQuickSaleCompletion =
        orderType == typeQuickSale &&
        orderStatus == statusCompleted &&
        (TerminalService.instance.current?.isPrimary ?? false);
    final quickSalePrintToken = isLocalQuickSaleCompletion
        ? ReceiptAutoPrint.instance.beginLocalQuickSaleCheckout()
        : null;

    try {
      final uri      = Uri.parse('${AppConstants.baseUrl}/api/orders');
      // Only the id is sent; the backend looks the name and type up in the
      // terminals table so an order cannot mislabel which station rang it.
      final terminalId = TerminalService.instance.current?.id;
      final locId = await AuthService.instance.getLocationId();
      final resolvedBusinessId = businessId ?? await _resolveBusinessId();
      final activeShiftId = shiftId ??
          CashFloatService.instance.currentShift.value?.id ??
          await SettingsService.instance.getLastSyncedShiftId();
      final effectiveCoupons = coupons != null && coupons.isNotEmpty
          ? coupons
          : null;
      final effectivePrimaryId = effectiveCoupons != null
          ? (effectiveCoupons.first.id > 0 ? effectiveCoupons.first.id : couponId)
          : couponId;
      final effectivePrimaryCode = effectiveCoupons != null
          ? effectiveCoupons.first.couponCode
          : couponCode;
      final salesCommissionEnabled =
          await SettingsService.instance.getSalesCommissionEnabled();
      final response = await client
          .post(
            uri,
            headers: await _authedJsonHeaders(),
            body: jsonEncode({
              'business_id':    resolvedBusinessId,
              if (locId != null && locId > 0) 'location_id': locId,
              'terminal_id':    terminalId,
              if (activeShiftId != null && activeShiftId > 0)
                'shift_id':     activeShiftId,
              'items':          items,
              'subtotal':       subtotal,
              'discount_type':  discountType,
              'discount_value': discountValue,
              'discount_amount': discountAmount,
              'tax_percentage': taxPercentage,
              'tax_amount':     taxAmount,
              if (taxGroupId != null && taxGroupId > 0)
                'tax_group_id': taxGroupId,
              'grand_total':    grandTotal,
              'order_status':   orderStatus,
              'floor_id':       floorId,
              'floor_name':     floorName,
              'table_id':       tableId,
              'table_name':     tableName,
              if (pax != null && pax > 0) 'pax': pax,
              'order_type':     orderType,
              if (customerId != null && customerId > 0)
                'customer_id':   customerId,
              'customer_name':  customerName,
              if (customerPhone != null && customerPhone.trim().isNotEmpty)
                'customer_phone': customerPhone.trim(),
              'payment_method': paymentMethod,
              if (splitPayments != null && splitPayments.isNotEmpty)
                'split_payments': splitPayments,
              if (effectivePrimaryId != null && effectivePrimaryId > 0)
                'coupon_id': effectivePrimaryId,
              if (effectivePrimaryCode != null && effectivePrimaryCode.trim().isNotEmpty)
                'coupon_code': effectivePrimaryCode.trim().toUpperCase(),
              if (effectiveCoupons != null)
                'coupons': effectiveCoupons.map((c) => c.toOrderJson()).toList(),
              'sales_commission_enabled': salesCommissionEnabled,
            }),
          )
          .timeout(const Duration(seconds: 15));

      final body = ApiErrorHelper.fromHttpResponse(response);
      if (body['success'] == true) {
        final savedOrderId = AppConstants.parseInt(body['order_id'] ?? body['id']);
        // Mark printed before SQLite save and before releasing quickSalePrintToken
        // so socket order.created events never trigger a duplicate auto-print.
        if (isLocalQuickSaleCompletion && savedOrderId > 0) {
          ReceiptAutoPrint.instance.markAsPrinted(savedOrderId);
        }
        if (savedOrderId > 0) {
          final serverOrder = body['order'] is Map
              ? Map<String, dynamic>.from(body['order'] as Map)
              : const <String, dynamic>{};
          final resolvedOrderLocId =
              body['location_id'] ?? serverOrder['location_id'] ?? locId;
          await OrderSqlite.instance.saveOrderFromMap({
            ...body,
            ...serverOrder,
            'id': savedOrderId,
            'order_id': savedOrderId,
            'business_id': body['business_id'] ??
                serverOrder['business_id'] ??
                (resolvedBusinessId.isNotEmpty ? resolvedBusinessId : null),
            'location_id': ?resolvedOrderLocId,
            'order_number': body['order_number'] ?? serverOrder['order_number'],
            'table_id': tableId,
            'table_name': tableName,
            'floor_id': floorId,
            'floor_name': floorName,
            'pax': pax ?? (orderType == typeDineIn ? 1 : 0),
            'order_status': orderStatus,
            'order_type': orderType,
            'subtotal': subtotal,
            'discount_type': body['discount_type'] ?? discountType,
            'discount_value': body['discount_value'] ?? discountValue,
            'discount_amount': body['discount_amount'] ?? discountAmount,
            'tax_percentage': body['tax_percentage'] ?? serverOrder['tax_percentage'] ?? taxPercentage,
            'tax_amount': body['tax_amount'] ?? serverOrder['tax_amount'] ?? taxAmount,
            if ((serverOrder['tax_group_id'] ?? body['tax_group_id'] ?? taxGroupId) != null)
              'tax_group_id': serverOrder['tax_group_id'] ?? body['tax_group_id'] ?? taxGroupId,
            if ((serverOrder['tax_group_name'] ?? body['tax_group_name'] ?? taxGroupName) != null)
              'tax_group_name': serverOrder['tax_group_name'] ?? body['tax_group_name'] ?? taxGroupName,
            if ((serverOrder['tax_breakdown'] ?? body['tax_breakdown']) != null)
              'tax_breakdown': serverOrder['tax_breakdown'] ?? body['tax_breakdown']
            else if (taxBreakdown != null && taxBreakdown.isNotEmpty)
              'tax_breakdown': taxBreakdown.map((t) => t.toJson()).toList(),
            'grand_total': body['grand_total'] ?? grandTotal,
            if (customerId != null && customerId > 0)
              'customer_id': body['customer_id'] ?? customerId,
            if (customerName != null)
              'customer_name': body['customer_name'] ?? customerName,
            if (customerPhone != null)
              'customer_phone': body['customer_phone'] ?? customerPhone,
            if (couponId != null && couponId > 0)
              'applied_coupon_id': body['applied_coupon_id'] ?? couponId,
            if (couponCode != null)
              'applied_coupon_code': body['applied_coupon_code'] ?? couponCode,
            'items': (serverOrder['items'] is List && (serverOrder['items'] as List).isNotEmpty)
                ? serverOrder['items']
                : items,
          });
        }
      }
      return body;
    } catch (e) {
      return ApiErrorHelper.fromException(e);
    } finally {
      if (quickSalePrintToken != null) {
        ReceiptAutoPrint.instance.endLocalQuickSaleCheckout(quickSalePrintToken);
      }
    }
  }

  /// Get order list from backend.
  ///
  /// [status]    Optional filter: 'Pending', 'KitchenIn', 'Completed', 'Cancelled'.
  /// [orderType] Optional filter: 'QuickSale' or 'DineIn'.
  /// [startDate] Optional filter: 'YYYY-MM-DD'.
  /// [endDate]   Optional filter: 'YYYY-MM-DD'.
  Future<Map<String, dynamic>> getOrders({
    int page       = 1,
    int limit      = 40,
    String status  = '',
    int? floorId,
    int? tableId,
    String orderType = '',
    String startDate = '',
    String endDate   = '',
    String terminalType = '',
    String? businessId,
  }) async {
    try {
      final resolvedBusinessId = businessId ?? await _resolveBusinessId();
      final locId = await AuthService.instance.getLocationId();
      final qParams = <String>[
        'page=$page',
        'limit=$limit',
        if (resolvedBusinessId.isNotEmpty) 'business_id=$resolvedBusinessId',
        if (locId != null && locId > 0) 'location_id=$locId',
        if (status.isNotEmpty)    'status=$status',
        if (floorId != null)      'floor_id=$floorId',
        if (tableId != null)      'table_id=$tableId',
        if (orderType.isNotEmpty) 'order_type=$orderType',
        if (startDate.isNotEmpty) 'start_date=$startDate',
        if (endDate.isNotEmpty)   'end_date=$endDate',
        if (terminalType.isNotEmpty) 'terminal_type=$terminalType',
      ];
      final uri      = Uri.parse('${AppConstants.baseUrl}/api/orders?${qParams.join("&")}');
      final response = await client.get(uri, headers: await _authedApiHeaders()).timeout(const Duration(seconds: 15));
      final body = ApiErrorHelper.fromHttpResponse(response);
      if (body['success'] != true && !body.containsKey('orders')) {
        body['orders'] = const <dynamic>[];
      }
      return body;
    } catch (e) {
      return ApiErrorHelper.fromException(e, extra: {'orders': const <dynamic>[]});
    }
  }

  /// Get one full order (including its items and every money column) by id.
  ///
  /// Receipt printing needs `subtotal`, `discount_amount`, `tax_amount`,
  /// `tax_percentage` and `grand_total` — the list endpoint is not guaranteed
  /// to carry all of them, so the detail endpoint is preferred and the caller
  /// falls back to the list row when it is unavailable.
  Future<Map<String, dynamic>> getOrderById(int orderId) async {
    try {
      final bId = await _resolveBusinessId();
      final q = bId.isNotEmpty ? '?business_id=${Uri.encodeComponent(bId)}' : '';
      final uri      = Uri.parse('${AppConstants.baseUrl}/api/orders/$orderId$q');
      final response = await client.get(uri, headers: await _authedApiHeaders()).timeout(const Duration(seconds: 15));
      final body = ApiErrorHelper.fromHttpResponse(response);
      if (body['success'] == true && body['order'] is Map) {
        final orderMap = Map<String, dynamic>.from(body['order'] as Map);
        await OrderSqlite.instance.saveOrderFromMap(orderMap);
      }
      return body;
    } catch (e) {
      final cached = await OrderSqlite.instance.getOrderById(orderId);
      if (cached != null) {
        return {'success': true, 'order': cached};
      }
      return ApiErrorHelper.fromException(e);
    }
  }

  /// Headers with optional Bearer token for authenticated GET/DELETE calls.
  Future<Map<String, String>> _authedApiHeaders() async {
    return await AuthService.instance.getAuthHeaders();
  }

  /// Get order with refundable items, remaining quantities, and refund history.
  Future<Map<String, dynamic>> getRefundableOrder(int orderId) async {
    try {
      final bId = await _resolveBusinessId();
      final q = bId.isNotEmpty ? '?business_id=${Uri.encodeComponent(bId)}' : '';
      final uri      = Uri.parse('${AppConstants.baseUrl}/api/orders/$orderId/refundable$q');
      final response = await client.get(uri, headers: await _authedApiHeaders()).timeout(const Duration(seconds: 15));
      return ApiErrorHelper.fromHttpResponse(response);
    } catch (e) {
      return ApiErrorHelper.fromException(e);
    }
  }

  /// Process a Partial or Full Refund on a completed order.
  Future<Map<String, dynamic>> processRefund({
    required int orderId,
    required String refundType, // 'Partial' | 'Full'
    required List<Map<String, dynamic>> items,
    required String refundReason,
    String refundPaymentMethod = 'Cash',
    String? notes,
    int? terminalId,
  }) async {
    try {
      final uri = Uri.parse('${AppConstants.baseUrl}/api/orders/$orderId/refund');
      final resolvedTerminalId =
          terminalId ?? TerminalService.instance.current?.id;
      final bId = await _resolveBusinessId();
      final locId = await AuthService.instance.getLocationId();
      final payload = <String, dynamic>{
        if (bId.isNotEmpty) 'business_id': bId,
        if (locId != null && locId > 0) 'location_id': locId,
        'refund_type': refundType,
        'items': items,
        'refund_reason': refundReason,
        'refund_payment_method': refundPaymentMethod,
        if (notes != null && notes.trim().isNotEmpty) 'notes': notes.trim(),
        'terminal_id': ?resolvedTerminalId,
      };

      final response = await client
          .post(
            uri,
            headers: await _authedJsonHeaders(),
            body: jsonEncode(payload),
          )
          .timeout(const Duration(seconds: 15));

      return ApiErrorHelper.fromHttpResponse(response);
    } catch (e) {
      return ApiErrorHelper.fromException(e);
    }
  }

  /// Get all past refund records for an order.
  Future<Map<String, dynamic>> getOrderRefunds(int orderId) async {
    try {
      final uri      = Uri.parse('${AppConstants.baseUrl}/api/orders/$orderId/refunds');
      final response = await client.get(uri, headers: await _authedApiHeaders()).timeout(const Duration(seconds: 15));
      return ApiErrorHelper.fromHttpResponse(response);
    } catch (e) {
      return ApiErrorHelper.fromException(e);
    }
  }

  /// Get summary order counts (All, Completed, Pending, Canceled).
  Future<Map<String, dynamic>> getOrderStats({String? businessId}) async {
    try {
      final resolvedBusinessId = businessId ?? await _resolveBusinessId();
      final uri      = Uri.parse('${AppConstants.baseUrl}/api/orders/stats?business_id=$resolvedBusinessId');
      final response = await client.get(uri, headers: await _authedApiHeaders()).timeout(const Duration(seconds: 15));
      final body = ApiErrorHelper.fromHttpResponse(response);
      if (body['success'] != true && !body.containsKey('stats')) {
        body['stats'] = const {'all': 0, 'completed': 0, 'pending': 0, 'cancelled': 0};
      }
      return body;
    } catch (e) {
      return ApiErrorHelper.fromException(
        e,
        extra: {
          'stats': const {'all': 0, 'completed': 0, 'pending': 0, 'cancelled': 0},
        },
      );
    }
  }

  /// Permanently delete all canceled orders from database.
  Future<Map<String, dynamic>> deleteCancelledOrders({String? businessId}) async {
    try {
      final resolvedBusinessId = businessId ?? await _resolveBusinessId();
      final uri      = Uri.parse('${AppConstants.baseUrl}/api/orders/cancelled?business_id=$resolvedBusinessId');
      final response = await client.delete(uri, headers: await _authedApiHeaders()).timeout(const Duration(seconds: 15));
      return ApiErrorHelper.fromHttpResponse(response);
    } catch (e) {
      return ApiErrorHelper.fromException(e);
    }
  }

  /// Permanently delete an individual order by ID (e.g. on Void).
  Future<Map<String, dynamic>> deleteOrder(
    int orderId, {
    String? businessId,
  }) async {
    try {
      final effectiveBizId = (businessId != null && businessId.trim().isNotEmpty)
          ? businessId.trim()
          : await _resolveBusinessId();
      final uri = Uri.parse(
        '${AppConstants.baseUrl}/api/orders/$orderId?business_id=${Uri.encodeComponent(effectiveBizId)}',
      );
      final headers = await _authedApiHeaders();
      if (effectiveBizId.isNotEmpty) {
        headers['x-business-id'] = effectiveBizId;
      }
      final response = await client
          .delete(uri, headers: headers)
          .timeout(const Duration(seconds: 15));
      final body = ApiErrorHelper.fromHttpResponse(response);
      if (body['success'] == true) {
        await OrderSqlite.instance.deleteOrder(orderId);
      }
      return body;
    } catch (e) {
      return ApiErrorHelper.fromException(e);
    }
  }

  /// Convenience: get all orders with status 'KitchenIn' and type 'DineIn'.
  Future<Map<String, dynamic>> getKitchenInOrders() async {
    return getOrders(status: statusKitchenIn, orderType: typeDineIn);
  }

  /// Quick Sales awaiting the kitchen, for the Kitchen In (T) board.
  ///
  /// Not filtered by terminal: a ticket is a ticket whether a waiter rang it on
  /// a handheld or the cashier parked it as Pending at the counter, and the
  /// kitchen has to cook both. Pass a [status] to get one column of the board —
  /// Pending is a new ticket, KitchenIn is one the kitchen has already started.
  /// Completed Quick Sales are never requested, so they drop off the board.
  Future<Map<String, dynamic>> getQuickSaleOrders({String status = ''}) async {
    return getOrders(status: status, orderType: typeQuickSale);
  }

  /// Convenience: get Dine-In completed orders.
  Future<Map<String, dynamic>> getDineInCompletedOrders() async {
    return getOrders(status: statusCompleted, orderType: typeDineIn);
  }

  /// Check if a given table has an active KitchenIn order.
  /// Returns the order map (with items) or null.
  ///
  /// Always fetches the latest active order from the backend API first and caches
  /// it in [OrderSqlite]. If the API explicitly returns an empty order list,
  /// clears any stale local active rows for that table and returns null.
  /// Falls back to [OrderSqlite] only when offline or when the API request fails.
  Future<Map<String, dynamic>?> getActiveOrderForTable(
    int tableId, {
    String? businessId,
  }) async {
    final resolvedBizId = (businessId != null && businessId.trim().isNotEmpty)
        ? businessId.trim()
        : await _resolveBusinessId();
    try {
      final res = await getOrders(
        tableId: tableId,
        status: statusKitchenIn,
        orderType: typeDineIn,
        limit: 1,
        businessId: resolvedBizId,
      );
      if (res['success'] == true) {
        final orders = res['orders'] as List<dynamic>? ?? [];
        if (orders.isNotEmpty) {
          final orderMap = Map<String, dynamic>.from(orders.first as Map);
          final responseTableId = orderMap['table_id'] != null
              ? AppConstants.parseInt(orderMap['table_id'])
              : null;
          if (responseTableId == null || responseTableId == tableId) {
            if ((orderMap['business_id'] == null ||
                    orderMap['business_id'].toString().trim().isEmpty) &&
                resolvedBizId.isNotEmpty) {
              orderMap['business_id'] = resolvedBizId;
            }
            await OrderSqlite.instance.saveOrderFromMap(orderMap);
            return orderMap;
          }
          return null;
        }
        await OrderSqlite.instance.clearActiveOrdersForTable(
          tableId,
          businessId: resolvedBizId,
        );
        return null;
      }
      return await OrderSqlite.instance.getActiveOrderForTable(
        tableId,
        businessId: resolvedBizId,
      );
    } catch (_) {
      return await OrderSqlite.instance.getActiveOrderForTable(
        tableId,
        businessId: resolvedBizId,
      );
    }
  }

  /// Claims the right to print this order's kitchen copy.
  ///
  /// Returns true only for the caller that won the claim; every later call for
  /// the same order returns false. The kitchen must receive exactly one ticket
  /// per order, and there are four routes to a printer — auto-print on arrival
  /// from a sub terminal, Kitchen In on the Dine-In screen, Kitchen In on a
  /// board, and Complete pressed with none of the above. Rather than teach each
  /// of them about the others, they all ask this first and print only on true.
  ///
  /// Fails closed. A server that cannot be reached returns false, so a network
  /// blip produces a missing ticket rather than a duplicate one: the operator
  /// can see an order with no paper and reprint it, but nobody can un-cook the
  /// second copy of an order the kitchen made twice.
  Future<bool> claimKitchenPrint(int orderId) async {
    try {
      final bId = await _resolveBusinessId();
      final uri =
          Uri.parse('${AppConstants.baseUrl}/api/orders/$orderId/kitchen-print');
      final response = await client
          .post(
            uri,
            headers: await _authedJsonHeaders(),
            body: jsonEncode({
              if (bId.isNotEmpty) 'business_id': bId,
            }),
          )
          .timeout(const Duration(seconds: 15));
      final body = jsonDecode(response.body) as Map<String, dynamic>;
      return body['claimed'] == true;
    } catch (_) {
      return false;
    }
  }

  // ── INCREMENTAL KITCHEN IN ────────────────────────────────────
  //
  // [claimKitchenPrint] above is the one-shot claim: an order's kitchen copy
  // prints once, ever. That is right for a Quick Sale, which is rung and gone.
  // A Dine-In table is added to for as long as the party sits there, and the
  // kitchen needs each round — but only each round, not the whole table again.
  //
  // The three calls below are that exchange: claim what is outstanding, print
  // it, then report whether it printed. The kitchen's memory only advances on
  // a settle that says yes, so a dead printer costs an attempt rather than the
  // order.

  /// Claims the next kitchen print for [orderId] and returns what to print.
  ///
  /// Returns null when there is nothing outstanding, when another terminal is
  /// already printing this order, or when the server could not be reached —
  /// all three mean "do not print anything here", which is the only decision
  /// the caller has to make. On success the claim is held until
  /// [settleKitchenBatch] is called, so every claimed batch must be settled.
  Future<KitchenBatch?> claimKitchenBatch(int orderId) async {
    if (orderId <= 0) return null;
    try {
      final uri =
          Uri.parse('${AppConstants.baseUrl}/api/orders/$orderId/kitchen-batch');
      final locId = await AuthService.instance.getLocationId();
      final response = await client
          .post(
            uri,
            headers: await _authedJsonHeaders(),
            body: jsonEncode({
              if ((await _resolveBusinessId()).isNotEmpty) 'business_id': await _resolveBusinessId(),
              if (locId != null && locId > 0) 'location_id': locId,
              'terminal_id': TerminalService.instance.current?.id,
            }),
          )
          .timeout(const Duration(seconds: 15));

      final body = jsonDecode(response.body) as Map<String, dynamic>;
      if (body['claimed'] != true) return null;

      final batchId = AppConstants.parseInt(body['batch_id']);
      if (batchId <= 0) return null;

      return KitchenBatch(
        orderId: orderId,
        batchId: batchId,
        delta: KitchenDelta.fromResponse(body),
      );
    } catch (_) {
      return null;
    }
  }

  /// Reports the outcome of a claimed batch.
  ///
  /// [printed] false releases the claim without moving the kitchen's state, so
  /// the same lines are offered again on the next press. Failing to reach the
  /// server has the same effect a moment later: the claim ages out on its own
  /// and nothing was ever committed.
  Future<bool> settleKitchenBatch(
    int orderId,
    int batchId, {
    required bool printed,
  }) async {
    if (orderId <= 0 || batchId <= 0) return false;
    try {
      final uri = Uri.parse(
          '${AppConstants.baseUrl}/api/orders/$orderId/kitchen-batch/$batchId/settle');
      final response = await client
          .post(
            uri,
            headers: await _authedJsonHeaders(),
            body: jsonEncode({if ((await _resolveBusinessId()).isNotEmpty) 'business_id': await _resolveBusinessId(), 'printed': printed}),
          )
          .timeout(const Duration(seconds: 15));

      final body = jsonDecode(response.body) as Map<String, dynamic>;
      return body['success'] == true;
    } catch (_) {
      return false;
    }
  }

  /// What [orderId] still owes the kitchen, without claiming it.
  ///
  /// Read to colour a Kitchen In button when the local cart cannot answer on
  /// its own. Returns an empty delta on any failure — a button that wrongly
  /// looks settled is recoverable by pressing it, which recomputes on the
  /// server anyway.
  Future<KitchenDelta> getKitchenPending(int orderId) async {
    if (orderId <= 0) return KitchenDelta.empty;
    try {
      final bId = await _resolveBusinessId();
      final q = bId.isNotEmpty ? '?business_id=${Uri.encodeComponent(bId)}' : '';
      final uri = Uri.parse(
          '${AppConstants.baseUrl}/api/orders/$orderId/kitchen-pending$q');
      final response = await client
          .get(uri, headers: await _authedApiHeaders())
          .timeout(const Duration(seconds: 15));

      final body = jsonDecode(response.body) as Map<String, dynamic>;
      if (body['success'] != true) return KitchenDelta.empty;
      return KitchenDelta.fromResponse(body);
    } catch (_) {
      return KitchenDelta.empty;
    }
  }

  /// What the kitchen has been told about [orderId], by local item key.
  ///
  /// Returns null when the answer could not be obtained, which callers use to
  /// leave the state they already have alone. An empty map is a real answer —
  /// "the kitchen knows nothing about this order" — and overwriting a good
  /// state with it because the wifi dropped would offer to reprint the table.
  Future<Map<String, int>?> getKitchenSentQuantities(int orderId) async {
    if (orderId <= 0) return null;
    try {
      final bId = await _resolveBusinessId();
      final q = bId.isNotEmpty ? '?business_id=${Uri.encodeComponent(bId)}' : '';
      final uri = Uri.parse(
          '${AppConstants.baseUrl}/api/orders/$orderId/kitchen-pending$q');
      final response = await client
          .get(uri, headers: await _authedApiHeaders())
          .timeout(const Duration(seconds: 15));

      final body = jsonDecode(response.body) as Map<String, dynamic>;
      if (body['success'] != true) return null;
      return kitchenSentFromOrder(body);
    } catch (_) {
      return null;
    }
  }

  /// Update order status.
  ///
  /// Valid statuses: 'Pending', 'KitchenIn', 'Completed', 'Cancelled'.
  Future<Map<String, dynamic>> updateOrderStatus(
    int orderId,
    String newStatus, {
    int? pax,
    String? paymentMethod,
    List<Map<String, dynamic>>? splitPayments,
    String? discountType,
    double? discountValue,
    int? couponId,
    String? couponCode,
    List<AppliedCouponEntry>? coupons,
    bool removeCoupon = false,
    int? shiftId,
    int? customerId,
    String? customerName,
    String? customerPhone,
  }) async {
    // If Primary POS is completing this order, pre-mark as printed to prevent socket race duplicates
    if (newStatus == statusCompleted &&
        (TerminalService.instance.current?.isPrimary ?? false) &&
        orderId > 0) {
      ReceiptAutoPrint.instance.markAsPrinted(orderId);
    }

    try {
      final uri = Uri.parse('${AppConstants.baseUrl}/api/orders/$orderId/status');
      final currentTerminal = TerminalService.instance.current;
      final activeShiftId = shiftId ??
          CashFloatService.instance.currentShift.value?.id ??
          await SettingsService.instance.getLastSyncedShiftId();
      final hasCouponsList = coupons != null;
      final effectivePrimaryId = hasCouponsList && coupons.isNotEmpty
          ? (coupons.first.id > 0 ? coupons.first.id : couponId)
          : couponId;
      final effectivePrimaryCode = hasCouponsList && coupons.isNotEmpty
          ? coupons.first.couponCode
          : couponCode;
      final effectiveRemoveCoupon = removeCoupon || (hasCouponsList && coupons.isEmpty);
      final salesCommissionEnabled =
          await SettingsService.instance.getSalesCommissionEnabled();
      final locId = await AuthService.instance.getLocationId();
      final response = await client
          .put(
            uri,
            headers: await _authedJsonHeaders(),
            body: jsonEncode({
              if ((await _resolveBusinessId()).isNotEmpty) 'business_id': await _resolveBusinessId(),
              if (locId != null && locId > 0) 'location_id': locId,
              'order_status': newStatus,
              if (pax != null && pax > 0) 'pax': pax,
              if (activeShiftId != null && activeShiftId > 0)
                'shift_id': activeShiftId,
              if (paymentMethod != null && paymentMethod.trim().isNotEmpty)
                'payment_method': paymentMethod.trim(),
              if (splitPayments != null && splitPayments.isNotEmpty)
                'split_payments': splitPayments,
              if (currentTerminal != null) 'terminal_id': currentTerminal.id,
              'discount_type': ?discountType,
              'discount_value': ?discountValue,
              if (!effectiveRemoveCoupon && effectivePrimaryId != null && effectivePrimaryId > 0)
                'coupon_id': effectivePrimaryId,
              if (!effectiveRemoveCoupon && effectivePrimaryCode != null && effectivePrimaryCode.trim().isNotEmpty)
                'coupon_code': effectivePrimaryCode.trim().toUpperCase(),
              if (!effectiveRemoveCoupon && hasCouponsList && coupons.isNotEmpty)
                'coupons': coupons.map((c) => c.toOrderJson()).toList(),
              if (effectiveRemoveCoupon) 'remove_coupon': true,
              if (effectiveRemoveCoupon && hasCouponsList) 'coupons': const [],
              if (customerId != null && customerId > 0)
                'customer_id': customerId,
              if (customerName != null && customerName.trim().isNotEmpty)
                'customer_name': customerName.trim(),
              if (customerPhone != null && customerPhone.trim().isNotEmpty)
                'customer_phone': customerPhone.trim(),
              'sales_commission_enabled': salesCommissionEnabled,
            }),
          )
          .timeout(const Duration(seconds: 15));
      final body = ApiErrorHelper.fromHttpResponse(response);
      if (body['success'] == true) {
        await OrderSqlite.instance.updateOrderStatus(orderId, newStatus, pax: pax);
      }
      return body;
    } catch (e) {
      return ApiErrorHelper.fromException(e);
    }
  }

  // ── Kitchen Ticket API ────────────────────────────────────────
  //
  // These methods call the separate /api/kitchen-tickets endpoints
  // and NEVER touch orders.order_status, payment_status, or table
  // status — the POS order lifecycle is unchanged.

  /// Returns all non-Closed kitchen tickets.
  ///
  /// [status]    Optional: 'KitchenIn' | 'Ready'
  /// [orderType] Optional: 'DineIn' | 'QuickSale'
  /// [businessId] Optional override; if omitted or empty, resolves dynamically.
  Future<Map<String, dynamic>> getKitchenTickets({
    String status    = '',
    String orderType = '',
    String? businessId,
  }) async {
    try {
      final effectiveBizId = (businessId != null && businessId.trim().isNotEmpty)
          ? businessId.trim()
          : await _resolveBusinessId();
      final locId = await AuthService.instance.getLocationId();

      final qParams = <String>[
        if (effectiveBizId.isNotEmpty) 'business_id=${Uri.encodeComponent(effectiveBizId)}',
        if (locId != null && locId > 0) 'location_id=$locId',
        if (status.isNotEmpty)    'status=$status',
        if (orderType.isNotEmpty) 'order_type=$orderType',
      ];
      final uri = Uri.parse(
        '${AppConstants.baseUrl}/api/kitchen-tickets'
        '${qParams.isNotEmpty ? '?${qParams.join('&')}' : ''}',
      );
      final headers = await _authedApiHeaders();
      if (effectiveBizId.isNotEmpty) {
        headers['X-Business-Id'] = effectiveBizId;
      }
      final response = await client
          .get(uri, headers: headers)
          .timeout(const Duration(seconds: 15));
      final body = ApiErrorHelper.fromHttpResponse(response);
      if (body['success'] != true && !body.containsKey('tickets')) {
        body['tickets'] = const <dynamic>[];
      }
      return body;
    } catch (e) {
      return ApiErrorHelper.fromException(e, extra: {'tickets': const <dynamic>[]});
    }
  }

  /// Advances a kitchen ticket from KitchenIn → Ready.
  ///
  /// Does NOT change the POS order_status.
  Future<Map<String, dynamic>> markTicketReady(int ticketId, {String? businessId}) async {
    try {
      final effectiveBizId = (businessId != null && businessId.trim().isNotEmpty)
          ? businessId.trim()
          : await _resolveBusinessId();
      final qParam = effectiveBizId.isNotEmpty ? '?business_id=${Uri.encodeComponent(effectiveBizId)}' : '';
      final uri = Uri.parse(
        '${AppConstants.baseUrl}/api/kitchen-tickets/$ticketId/ready$qParam',
      );
      final headers = await _authedJsonHeaders();
      if (effectiveBizId.isNotEmpty) {
        headers['X-Business-Id'] = effectiveBizId;
      }
      final response = await client
          .post(
            uri,
            headers: headers,
            body: jsonEncode({
              if (effectiveBizId.isNotEmpty) 'business_id': effectiveBizId,
            }),
          )
          .timeout(const Duration(seconds: 15));
      return ApiErrorHelper.fromHttpResponse(response);
    } catch (e) {
      return ApiErrorHelper.fromException(e);
    }
  }

  /// Closes a kitchen ticket (any → Closed). Removes it from KDS/ODS.
  ///
  /// Does NOT change the POS order_status, payment status, or table status.
  Future<Map<String, dynamic>> closeTicket(int ticketId, {String? businessId}) async {
    try {
      final effectiveBizId = (businessId != null && businessId.trim().isNotEmpty)
          ? businessId.trim()
          : await _resolveBusinessId();
      final qParam = effectiveBizId.isNotEmpty ? '?business_id=${Uri.encodeComponent(effectiveBizId)}' : '';
      final uri = Uri.parse(
        '${AppConstants.baseUrl}/api/kitchen-tickets/$ticketId/close$qParam',
      );
      final headers = await _authedJsonHeaders();
      if (effectiveBizId.isNotEmpty) {
        headers['X-Business-Id'] = effectiveBizId;
      }
      final response = await client
          .post(
            uri,
            headers: headers,
            body: jsonEncode({
              if (effectiveBizId.isNotEmpty) 'business_id': effectiveBizId,
            }),
          )
          .timeout(const Duration(seconds: 15));
      return ApiErrorHelper.fromHttpResponse(response);
    } catch (e) {
      return ApiErrorHelper.fromException(e);
    }
  }

  /// Fetches ongoing orders placed via Smart Ordering.
  Future<Map<String, dynamic>> getOngoingSmartOrders({
    required String businessId,
  }) async {
    try {
      final locId = await AuthService.instance.getLocationId();
      final queryParams = <String, String>{
        'status': 'ongoing',
        'order_source': 'Smart Ordering',
        if (businessId.isNotEmpty) 'business_id': businessId,
        if (locId != null && locId > 0) 'location_id': '$locId',
      };
      final uri = Uri.parse('${AppConstants.baseUrl}/api/orders')
          .replace(queryParameters: queryParams);
      final response = await client
          .get(uri, headers: await _authedApiHeaders())
          .timeout(const Duration(seconds: 15));
      final body = ApiErrorHelper.fromHttpResponse(response);
      if (body['success'] != true && !body.containsKey('orders')) {
        body['orders'] = const <dynamic>[];
      }
      return body;
    } catch (e) {
      return ApiErrorHelper.fromException(e, extra: {'orders': const <dynamic>[]});
    }
  }

  /// Fetches completed orders placed via Smart Ordering within the specified cash register time window.
  Future<Map<String, dynamic>> getCompletedSmartOrders({
    required String businessId,
    required String startTime,
    required String endTime,
  }) async {
    try {
      final locId = await AuthService.instance.getLocationId();
      final queryParams = <String, String>{
        'status': 'completed',
        'order_source': 'Smart Ordering',
        if (businessId.isNotEmpty) 'business_id': businessId,
        if (locId != null && locId > 0) 'location_id': '$locId',
        'start_time': startTime,
        'end_time': endTime,
      };
      final uri = Uri.parse('${AppConstants.baseUrl}/api/orders')
          .replace(queryParameters: queryParams);
      final response = await client
          .get(uri, headers: await _authedApiHeaders())
          .timeout(const Duration(seconds: 15));
      final body = ApiErrorHelper.fromHttpResponse(response);
      if (body['success'] != true && !body.containsKey('orders')) {
        body['orders'] = const <dynamic>[];
      }
      return body;
    } catch (e) {
      return ApiErrorHelper.fromException(e, extra: {'orders': const <dynamic>[]});
    }
  }
}
