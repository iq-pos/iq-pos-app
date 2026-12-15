import 'dart:async';
import 'dart:convert';
import 'package:http/http.dart' as http;
import '../constants/app_constants.dart';
import '../data/order_sqlite.dart';
import '../data/product_repository.dart';
import '../state/floor_plan_state.dart';
import '../state/product_catalog.dart';
import '../utils/api_error_helper.dart';
import '../utils/kitchen_delta.dart';
import 'app_mode_controller.dart';
import 'auth_service.dart';
import 'cash_float_service.dart';
import 'receipt_auto_print.dart';
import 'settings_service.dart';
import 'terminal_service.dart';
import '../models/coupon_model.dart';
import '../models/product_model.dart';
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
  static const String typeDelivery  = 'Delivery';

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

  static List<Map<String, dynamic>> _attachItemTaxBreakdowns(
    List<Map<String, dynamic>> items,
    List<ItemTaxBreakdown>? itemTaxBreakdowns,
  ) {
    if (itemTaxBreakdowns == null || itemTaxBreakdowns.isEmpty) {
      return items;
    }
    return List<Map<String, dynamic>>.generate(items.length, (i) {
      final copy = Map<String, dynamic>.from(items[i]);
      if (i < itemTaxBreakdowns.length && copy['tax_breakdown'] == null) {
        final tb = itemTaxBreakdowns[i];
        copy['tax_breakdown'] = tb.toJson();
        if (tb.productTaxEnabled) {
          copy['product_tax_enabled'] = true;
        }
      }
      return copy;
    });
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
    List<ItemTaxBreakdown>? itemTaxBreakdowns,
    bool? productBasedTaxEnabled,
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
    final effectiveProductTaxEnabled =
        productBasedTaxEnabled ?? SettingsService.instance.productBasedTaxEnabledSync;
    final itemsWithTax = _attachItemTaxBreakdowns(items, itemTaxBreakdowns);
    if (AppModeController.instance.isOfflineMode) {
      return _placeOfflineOrder(
        businessId: businessId,
        items: itemsWithTax,
        subtotal: subtotal,
        discountType: discountType,
        discountValue: discountValue,
        discountAmount: discountAmount,
        taxPercentage: taxPercentage,
        taxAmount: taxAmount,
        taxGroupId: taxGroupId,
        taxGroupName: taxGroupName,
        taxBreakdown: taxBreakdown,
        itemTaxBreakdowns: itemTaxBreakdowns,
        productBasedTaxEnabled: effectiveProductTaxEnabled,
        grandTotal: grandTotal,
        orderStatus: orderStatus,
        floorId: floorId,
        floorName: floorName,
        tableId: tableId,
        tableName: tableName,
        pax: pax,
        orderType: orderType,
        customerId: customerId,
        customerName: customerName,
        customerPhone: customerPhone,
        paymentMethod: paymentMethod,
        splitPayments: splitPayments,
        couponId: couponId,
        couponCode: couponCode,
        coupons: coupons,
        shiftId: shiftId,
      );
    }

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
              'product_based_tax_enabled': effectiveProductTaxEnabled,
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
                : itemsWithTax,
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
    if (AppModeController.instance.isOfflineMode) {
      final resolvedBusinessId = businessId ?? await _resolveBusinessId();
      final locId = await AuthService.instance.getLocationId();
      final res = await OrderSqlite.instance.queryLocalOrders(
        businessId: resolvedBusinessId,
        locationId: locId,
        orderStatus: status.isNotEmpty ? status : null,
        orderType: orderType.isNotEmpty ? orderType : null,
        page: page,
        limit: limit,
      );
      final rawList = (res['orders'] as List<Map<String, dynamic>>? ?? const [])
          .where((o) {
        if (tableId != null && AppConstants.parseInt(o['table_id']) != tableId) {
          return false;
        }
        if (floorId != null && AppConstants.parseInt(o['floor_id']) != floorId) {
          return false;
        }
        return true;
      }).toList();
      return {
        'success': true,
        'offline': true,
        'orders': rawList,
        'total': res['total'] ?? rawList.length,
        'page': page,
        'limit': limit,
      };
    }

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
    if (AppModeController.instance.isOfflineMode || orderId < 0) {
      final cached = await OrderSqlite.instance.getOrderById(orderId);
      if (cached != null) {
        return {'success': true, 'offline': true, 'order': cached};
      }
      return {
        'success': false,
        'message': 'Offline order #$orderId not found locally.',
      };
    }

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
      return ApiErrorHelper.fromException(e);
    }
  }

  /// Headers with optional Bearer token for authenticated GET/DELETE calls.
  Future<Map<String, String>> _authedApiHeaders() async {
    return await AuthService.instance.getAuthHeaders();
  }

  /// Get order with refundable items, remaining quantities, and refund history.
  Future<Map<String, dynamic>> getRefundableOrder(int orderId) async {
    if (AppModeController.instance.isOfflineMode || orderId < 0) {
      return {
        'success': false,
        'offline_mode': true,
        'message': 'Refund lookup is unavailable in Offline Mode. Switch to Online Mode to process refunds.',
      };
    }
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
    if (AppModeController.instance.isOfflineMode || orderId < 0) {
      return {
        'success': false,
        'offline_mode': true,
        'message': 'Refund processing is unavailable in Offline Mode. Switch to Online Mode to process refunds.',
      };
    }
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
    if (AppModeController.instance.isOfflineMode || orderId < 0) {
      return {'success': true, 'offline': true, 'refunds': const <dynamic>[]};
    }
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
    if (AppModeController.instance.isOfflineMode) {
      return {
        'success': true,
        'offline': true,
        'stats': const {'all': 0, 'completed': 0, 'pending': 0, 'cancelled': 0},
      };
    }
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
    if (AppModeController.instance.isOfflineMode) {
      return {
        'success': false,
        'offline_mode': true,
        'message': 'Server order cleanup is unavailable in Offline Mode.',
      };
    }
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
    if (AppModeController.instance.isOfflineMode || orderId < 0) {
      final existing = await OrderSqlite.instance.getOrderById(orderId);
      if (existing != null) {
        final rawItems = existing['items'];
        if (rawItems is List) {
          final restoreDeltas = <int, int>{};
          final restoreVarDeltas = <int, int>{};
          for (final it in rawItems) {
            if (it is! Map) continue;
            final pid = AppConstants.parseInt(it['product_id']);
            final vid = AppConstants.parseInt(it['variation_id']);
            final qty = AppConstants.parseInt(it['quantity']);
            if (vid > 0 && qty > 0) {
              restoreVarDeltas[vid] = (restoreVarDeltas[vid] ?? 0) - qty;
            } else if (pid > 0 && qty > 0) {
              restoreDeltas[pid] = (restoreDeltas[pid] ?? 0) - qty;
            }
          }
          if (restoreDeltas.isNotEmpty || restoreVarDeltas.isNotEmpty) {
            final resolvedBizId =
                existing['business_id']?.toString() ?? await _resolveBusinessId();
            await _applyLocalStockDelta(
              resolvedBizId,
              restoreDeltas,
              qtyDeltaByVariationId: restoreVarDeltas,
            );
          }
        }
      }
      await OrderSqlite.instance.deleteOrder(orderId);
      unawaited(OrderSqlite.instance.refreshAppModeQueueCounts());
      return {'success': true, 'offline': true};
    }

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

  /// Check if a given table has an active KitchenIn order, returning a structured
  /// `{ 'success': bool, 'order': Map? , ... }` result so Online Mode callers can
  /// distinguish "no open order on server" from "internet/API failure" without
  /// ever falling back to local SQLite in Online Mode.
  Future<Map<String, dynamic>> getActiveOrderForTableResult(
    int tableId, {
    String? businessId,
  }) async {
    final resolvedBizId = (businessId != null && businessId.trim().isNotEmpty)
        ? businessId.trim()
        : await _resolveBusinessId();
    if (AppModeController.instance.isOfflineMode) {
      final offlineOrder = await OrderSqlite.instance.getActiveOrderForTable(
        tableId,
        businessId: resolvedBizId,
      );
      return {
        'success': true,
        'offline': true,
        'order': offlineOrder,
      };
    }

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
            return {'success': true, 'order': orderMap};
          }
          return {'success': true, 'order': null};
        }
        await OrderSqlite.instance.clearActiveOrdersForTable(
          tableId,
          businessId: resolvedBizId,
        );
        return {'success': true, 'order': null};
      }
      return res;
    } catch (e) {
      return ApiErrorHelper.fromException(e);
    }
  }

  /// Compatibility wrapper returning the active KitchenIn order map or null.
  ///
  /// Strict Mode-Based Execution: in Online Mode, NEVER falls back to local
  /// SQLite when the API fails or the device is offline.
  Future<Map<String, dynamic>?> getActiveOrderForTable(
    int tableId, {
    String? businessId,
  }) async {
    final res = await getActiveOrderForTableResult(
      tableId,
      businessId: businessId,
    );
    if (res['success'] == true && res['order'] is Map) {
      return Map<String, dynamic>.from(res['order'] as Map);
    }
    return null;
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
    if (AppModeController.instance.isOfflineMode || orderId < 0) {
      return false;
    }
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
    if (AppModeController.instance.isOfflineMode || orderId <= 0) return null;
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
    if (AppModeController.instance.isOfflineMode || orderId <= 0 || batchId <= 0) {
      return false;
    }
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
    if (orderId == 0) return KitchenDelta.empty;
    if (AppModeController.instance.isOfflineMode || orderId < 0) {
      final cached = await OrderSqlite.instance.getOrderById(orderId);
      if (cached == null) return KitchenDelta.empty;
      return computeOfflineKitchenDelta(cached);
    }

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
    if (orderId == 0) return null;
    if (AppModeController.instance.isOfflineMode || orderId < 0) {
      final cached = await OrderSqlite.instance.getOrderById(orderId);
      if (cached == null) return const {};
      final raw = cached['kitchen_sent_items'];
      if (raw is! List || raw.isEmpty) return const {};
      final out = <String, int>{};
      for (final entry in raw) {
        if (entry is! Map) continue;
        final line = KitchenLine.fromJson(Map<String, dynamic>.from(entry));
        final key = kitchenItemKey(line.productId, line.productName, line.price);
        out[key] = (out[key] ?? 0) + line.quantity;
      }
      return out;
    }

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
    double? subtotal,
    double? discountAmount,
    double? taxPercentage,
    double? taxAmount,
    int? taxGroupId,
    String? taxGroupName,
    List<OrderTaxBreakdownItem>? taxBreakdown,
    List<ItemTaxBreakdown>? itemTaxBreakdowns,
    double? grandTotal,
    bool? productBasedTaxEnabled,
    int? couponId,
    String? couponCode,
    List<AppliedCouponEntry>? coupons,
    bool removeCoupon = false,
    int? shiftId,
    int? customerId,
    String? customerName,
    String? customerPhone,
  }) async {
    if (AppModeController.instance.isOfflineMode || orderId < 0) {
      return _updateOfflineOrderStatus(
        orderId,
        newStatus,
        pax: pax,
        paymentMethod: paymentMethod,
        splitPayments: splitPayments,
        discountType: discountType,
        discountValue: discountValue,
        subtotal: subtotal,
        discountAmount: discountAmount,
        taxPercentage: taxPercentage,
        taxAmount: taxAmount,
        taxGroupId: taxGroupId,
        taxGroupName: taxGroupName,
        taxBreakdown: taxBreakdown,
        itemTaxBreakdowns: itemTaxBreakdowns,
        grandTotal: grandTotal,
        productBasedTaxEnabled: productBasedTaxEnabled,
        couponId: couponId,
        couponCode: couponCode,
        coupons: coupons,
        removeCoupon: removeCoupon,
        shiftId: shiftId,
        customerId: customerId,
        customerName: customerName,
        customerPhone: customerPhone,
      );
    }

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
              if (productBasedTaxEnabled != null)
                'product_based_tax_enabled': productBasedTaxEnabled,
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
    int page = 1,
    int limit = 50,
  }) async {
    if (AppModeController.instance.isOfflineMode) {
      return {
        'success': true,
        'offline': true,
        'tickets': const <dynamic>[],
        'has_more': false,
        'counts': const {'dine_in': 0, 'quick_sale': 0, 'total': 0},
      };
    }
    try {
      final effectiveBizId = (businessId != null && businessId.trim().isNotEmpty)
          ? businessId.trim()
          : await _resolveBusinessId();
      final locId = await AuthService.instance.getLocationId();
      final safePage = page < 1 ? 1 : page;
      final safeLimit = limit.clamp(1, 100);

      final qParams = <String>[
        if (effectiveBizId.isNotEmpty) 'business_id=${Uri.encodeComponent(effectiveBizId)}',
        if (locId != null && locId > 0) 'location_id=$locId',
        if (status.isNotEmpty)    'status=$status',
        if (orderType.isNotEmpty) 'order_type=$orderType',
        'page=$safePage',
        'limit=$safeLimit',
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
    if (AppModeController.instance.isOfflineMode) {
      return {
        'success': false,
        'offline_mode': true,
        'message': 'Kitchen server ticket status updates are unavailable in Offline Mode.',
      };
    }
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
    if (AppModeController.instance.isOfflineMode) {
      return {
        'success': false,
        'offline_mode': true,
        'message': 'Kitchen server ticket closing is unavailable in Offline Mode.',
      };
    }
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
    if (AppModeController.instance.isOfflineMode) {
      return {
        'success': true,
        'offline': true,
        'orders': const <dynamic>[],
      };
    }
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
    if (AppModeController.instance.isOfflineMode) {
      return {
        'success': true,
        'offline': true,
        'orders': const <dynamic>[],
      };
    }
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

  // ── Offline Mode Order Operations & Local Kitchen Delta ────────────────

  /// Computes pending kitchen delta for a local offline order map by comparing
  /// current `items` against `kitchen_sent_items`.
  static KitchenDelta computeOfflineKitchenDelta(Map<String, dynamic> order) {
    final sentRaw = order['kitchen_sent_items'];
    final itemsRaw = order['items'];

    final sentMap = <String, KitchenLine>{};
    if (sentRaw is List) {
      for (final entry in sentRaw) {
        if (entry is! Map) continue;
        final line = KitchenLine.fromJson(Map<String, dynamic>.from(entry));
        final k = kitchenItemKey(line.productId, line.productName, line.price);
        final prev = sentMap[k];
        sentMap[k] = prev == null
            ? line
            : line.copyWithQuantity(prev.quantity + line.quantity);
      }
    }

    final currMap = <String, KitchenLine>{};
    if (itemsRaw is List) {
      for (final entry in itemsRaw) {
        if (entry is! Map) continue;
        final line = KitchenLine.fromJson(Map<String, dynamic>.from(entry));
        final k = kitchenItemKey(line.productId, line.productName, line.price);
        final prev = currMap[k];
        currMap[k] = prev == null
            ? line
            : line.copyWithQuantity(prev.quantity + line.quantity);
      }
    }

    final newItems = <KitchenLine>[];
    final voidItems = <KitchenLine>[];
    for (final e in currMap.entries) {
      final prevQty = sentMap[e.key]?.quantity ?? 0;
      final diff = e.value.quantity - prevQty;
      if (diff > 0) {
        newItems.add(e.value.copyWithQuantity(diff));
      }
    }
    for (final e in sentMap.entries) {
      final currQty = currMap[e.key]?.quantity ?? 0;
      final diff = e.value.quantity - currQty;
      if (diff > 0) {
        voidItems.add(e.value.copyWithQuantity(diff));
      }
    }

    return KitchenDelta(
      newItems: newItems,
      voidItems: voidItems,
      isFirstSend: sentMap.isEmpty,
    );
  }

  Future<void> _applyLocalStockDelta(
    String businessId,
    Map<int, int> qtyDeltaByProductId, {
    Map<int, int> qtyDeltaByVariationId = const {},
  }) async {
    if ((qtyDeltaByProductId.isEmpty && qtyDeltaByVariationId.isEmpty) ||
        businessId.trim().isEmpty) {
      return;
    }
    final catalogUpdates = <Map<String, dynamic>>[];
    final fallbackOnlySql = <int, int>{};
    final fallbackVarSql = <int, int>{};
    final byId = {for (final p in ProductCatalog.instance.products) p.id: p};

    qtyDeltaByProductId.forEach((productId, qtyDelta) {
      if (qtyDelta == 0) return;
      final prod = byId[productId];
      if (prod != null) {
        if (prod.trackStock) {
          final currentStock = prod.stock ?? 0;
          final nextStock = (currentStock - qtyDelta).clamp(0, 9999999);
          catalogUpdates.add({
            'product_id': productId,
            'stock': nextStock,
            'track_stock': true,
            'stock_status': nextStock <= 0 ? 'OutOfStock' : 'InStock',
          });
        }
      } else {
        fallbackOnlySql[productId] = qtyDelta;
      }
    });

    if (qtyDeltaByVariationId.isNotEmpty) {
      final varParentMap = <int, ProductModel>{};
      for (final p in ProductCatalog.instance.products) {
        for (final v in p.variations) {
          varParentMap[v.id] = p;
        }
      }
      qtyDeltaByVariationId.forEach((variationId, qtyDelta) {
        if (qtyDelta == 0) return;
        final parent = varParentMap[variationId];
        final v = parent?.findVariationById(variationId);
        if (parent != null && v != null) {
          if (v.trackStock) {
            final currentStock = v.stock ?? 0;
            final nextStock = (currentStock - qtyDelta).clamp(0, 9999999);
            catalogUpdates.add({
              'product_id': parent.id,
              'variation_id': variationId,
              'stock': nextStock,
              'track_stock': true,
              'stock_status': nextStock <= 0 ? 'OutOfStock' : 'InStock',
            });
          }
        } else {
          fallbackVarSql[variationId] = qtyDelta;
        }
      });
    }

    if (catalogUpdates.isNotEmpty) {
      await ProductCatalog.instance.applyStockUpdates(catalogUpdates);
    }
    if (fallbackOnlySql.isNotEmpty || fallbackVarSql.isNotEmpty) {
      await ProductRepository.instance.adjustLocalStockDelta(
        businessId,
        fallbackOnlySql,
        qtyDeltaByVariationId: fallbackVarSql,
      );
    }
  }

  ({Map<int, int> products, Map<int, int> variations}) _itemAndVarQtyMaps(
    dynamic rawItems,
  ) {
    final pMap = <int, int>{};
    final vMap = <int, int>{};
    if (rawItems is! List) return (products: pMap, variations: vMap);
    for (final it in rawItems) {
      if (it is! Map) continue;
      final pid = AppConstants.parseInt(it['product_id']);
      final vid = AppConstants.parseInt(it['variation_id']);
      final qty = AppConstants.parseInt(it['quantity']);
      if (qty <= 0) continue;
      if (vid > 0) {
        vMap[vid] = (vMap[vid] ?? 0) + qty;
      } else if (pid > 0) {
        pMap[pid] = (pMap[pid] ?? 0) + qty;
      }
    }
    return (products: pMap, variations: vMap);
  }

  static String _canonicalItemKey(Map it) {
    final pid = AppConstants.parseInt(it['product_id']);
    final vid = AppConstants.parseInt(it['variation_id']);
    final pName = (it['product_name'] ?? '').toString().trim().toLowerCase();
    final price = AppConstants.parseDouble(it['price']).toStringAsFixed(2);
    final notes = (it['notes'] ?? '').toString().trim();
    final rawMods = it['modifiers'] is List ? (it['modifiers'] as List) : const [];
    final modSigs = rawMods
        .whereType<Map>()
        .map((m) {
          final mid = m['modifier_id'] ?? m['id'] ?? '';
          final mname = (m['modifier_name'] ?? m['name'] ?? '').toString().trim().toLowerCase();
          final mq = AppConstants.parseInt(m['quantity'], 1);
          return '$mid:$mname:${mq < 1 ? 1 : mq}';
        })
        .toList()
      ..sort();
    return '$pid|$vid|$pName|$price|$notes|${modSigs.join(',')}';
  }

  static List<Map<String, dynamic>> _computeOfflineAddedItems(
    dynamic baseItemsRaw,
    List<Map<String, dynamic>> currentItems,
  ) {
    if (baseItemsRaw is! List) {
      return currentItems.map((e) => Map<String, dynamic>.from(e)).toList();
    }
    final remainingBase = <String, int>{};
    for (final raw in baseItemsRaw) {
      if (raw is! Map) continue;
      final key = _canonicalItemKey(raw);
      final qty = AppConstants.parseInt(raw['quantity'], 1);
      remainingBase[key] = (remainingBase[key] ?? 0) + (qty < 1 ? 1 : qty);
    }
    final added = <Map<String, dynamic>>[];
    for (final item in currentItems) {
      final key = _canonicalItemKey(item);
      final qty = AppConstants.parseInt(item['quantity'], 1);
      final safeQty = qty < 1 ? 1 : qty;
      final baseQty = remainingBase[key] ?? 0;
      if (baseQty >= safeQty) {
        remainingBase[key] = baseQty - safeQty;
      } else {
        remainingBase[key] = 0;
        final deltaQty = safeQty - baseQty;
        final copy = Map<String, dynamic>.from(item);
        copy['quantity'] = deltaQty;
        added.add(copy);
      }
    }
    return added;
  }

  Future<Map<String, dynamic>> _placeOfflineOrder({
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
    List<ItemTaxBreakdown>? itemTaxBreakdowns,
    bool? productBasedTaxEnabled,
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
    final terminal = TerminalService.instance.current;
    final terminalId = terminal?.id ?? 1;
    final locId = await AuthService.instance.getLocationId() ?? 0;
    final resolvedBusinessId = businessId ?? await _resolveBusinessId();
    final user = await AuthService.instance.getStoredUser();
    final activeShiftId = shiftId ??
        CashFloatService.instance.currentShift.value?.id ??
        await SettingsService.instance.getLastSyncedShiftId();
    final activeLocalShift = await OrderSqlite.instance.getActiveLocalCashShift(
      businessId: resolvedBusinessId,
      locationId: locId > 0 ? locId : null,
    );
    final clientShiftUuid = activeLocalShift?['client_shift_uuid']?.toString();

    final isLocalQuickSaleCompletion =
        orderType == typeQuickSale &&
        orderStatus == statusCompleted &&
        (terminal?.isPrimary ?? false);
    final quickSalePrintToken = isLocalQuickSaleCompletion
        ? ReceiptAutoPrint.instance.beginLocalQuickSaleCheckout()
        : null;

    try {
      Map<String, dynamic>? existingActive;
      if (orderType == typeDineIn && tableId != null && tableId > 0) {
        existingActive = await OrderSqlite.instance.getActiveOrderForTable(
          tableId,
          businessId: resolvedBusinessId,
        );
      }

      final existingId = existingActive != null
          ? AppConstants.parseInt(existingActive['id'])
          : 0;
      final orderId = existingId != 0
          ? existingId
          : await OrderSqlite.instance.allocateLocalNegativeOrderId();
      final existingServerId = existingActive?['server_order_id'] != null
          ? AppConstants.parseInt(existingActive!['server_order_id'])
          : (existingId > 0 ? existingId : null);
      final baseRev = existingActive != null
          ? AppConstants.parseInt(
              existingActive['base_revision_number'] ?? existingActive['revision_number'],
              1,
            )
          : 1;
      final baseItems = existingActive?['base_items'];
      final offlineAddedItems = _computeOfflineAddedItems(baseItems, items);
      final orderNumber = existingActive != null &&
              (existingActive['order_number']?.toString().isNotEmpty ?? false)
          ? existingActive['order_number'].toString()
          : await OrderSqlite.instance.allocateOfflineOrderNumber(
              businessId: resolvedBusinessId,
              terminalId: terminalId,
            );
      final clientOrderUuid = existingActive != null &&
              (existingActive['client_order_uuid']?.toString().isNotEmpty ?? false)
          ? existingActive['client_order_uuid'].toString()
          : AppModeController.generateUuidV4();
      final offlineCreatedAt = existingActive?['offline_created_at']?.toString() ??
          existingActive?['created_at']?.toString() ??
          DateTime.now().toUtc().toIso8601String();
      final nowIso = DateTime.now().toUtc().toIso8601String();

      final effectiveCoupons =
          coupons != null && coupons.isNotEmpty ? coupons : null;
      final effectivePrimaryId = effectiveCoupons != null
          ? (effectiveCoupons.first.id > 0 ? effectiveCoupons.first.id : couponId)
          : couponId;
      final effectivePrimaryCode = effectiveCoupons != null
          ? effectiveCoupons.first.couponCode
          : couponCode;

      final isDineInOrder = orderType == typeDineIn;
      final directCloseTicket = isDineInOrder
          ? await SettingsService.instance.getDirectCloseTicket()
          : false;
      final String offlineKitchenStatus;
      if (orderStatus == statusCompleted) {
        offlineKitchenStatus = isDineInOrder
            ? (directCloseTicket
                ? 'Closed'
                : (existingActive?['offline_kitchen_status']?.toString() ?? 'KitchenIn'))
            : 'KitchenIn';
      } else if (orderStatus == statusKitchenIn) {
        offlineKitchenStatus = 'KitchenIn';
      } else {
        offlineKitchenStatus = 'Pending';
      }

      final effectiveProductTaxEnabled = productBasedTaxEnabled ??
          SettingsService.instance.productBasedTaxEnabledSync;
      final itemsWithTax = _attachItemTaxBreakdowns(items, itemTaxBreakdowns);
      final taxBreakdownJson = taxBreakdown != null && taxBreakdown.isNotEmpty
          ? taxBreakdown.map((t) => t.toJson()).toList()
          : const <Map<String, dynamic>>[];

      final effectivePayments = (splitPayments != null && splitPayments.isNotEmpty)
          ? splitPayments
          : (orderStatus == statusCompleted
              ? [
                  {'payment_method': paymentMethod, 'amount': grandTotal}
                ]
              : const <Map<String, dynamic>>[]);

      final syncPayload = <String, dynamic>{
        'client_order_uuid': clientOrderUuid,
        if (existingServerId != null && existingServerId > 0)
          'server_order_id': existingServerId,
        'base_revision_number': baseRev,
        'revision_number': baseRev,
        if (baseItems != null) 'base_items': baseItems,
        'offline_added_items': offlineAddedItems,
        'offline_order_number': orderNumber,
        'order_number': orderNumber,
        'offline_created_at': offlineCreatedAt,
        'updated_at': nowIso,
        'business_id': resolvedBusinessId,
        if (locId > 0) 'location_id': locId,
        'terminal_id': terminalId,
        if (terminal != null) 'terminal_name': terminal.terminalName,
        if (terminal != null) 'terminal_type': terminal.terminalType,
        if (activeShiftId != null && activeShiftId > 0) 'shift_id': activeShiftId,
        if (clientShiftUuid != null && clientShiftUuid.isNotEmpty)
          'client_shift_uuid': clientShiftUuid,
        if (user != null) 'created_by_user_id': user.id,
        if (user != null) 'created_by_username': user.username,
        'items': itemsWithTax,
        'product_based_tax_enabled': effectiveProductTaxEnabled,
        'subtotal': subtotal,
        'discount_type': discountType,
        'discount_value': discountValue,
        'discount_amount': discountAmount,
        'tax_percentage': taxPercentage,
        'tax_amount': taxAmount,
        if (taxGroupId != null && taxGroupId > 0) 'tax_group_id': taxGroupId,
        if (taxGroupName != null) 'tax_group_name': taxGroupName,
        if (taxBreakdownJson.isNotEmpty) 'tax_breakdown': taxBreakdownJson,
        'grand_total': grandTotal,
        'total_amount': grandTotal,
        'order_status': orderStatus,
        'offline_kitchen_status': offlineKitchenStatus,
        'requires_kitchen_prep': !(isDineInOrder && orderStatus == statusCompleted && directCloseTicket),
        if (isDineInOrder) 'direct_close_ticket': directCloseTicket,
        'floor_id': floorId,
        'floor_name': floorName,
        'table_id': tableId,
        'table_name': tableName,
        if (pax != null && pax > 0) 'pax': pax,
        'order_type': orderType,
        if (customerId != null && customerId > 0) 'customer_id': customerId,
        if (customerName != null) 'customer_name': customerName,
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
        'kitchen_sent_items': existingActive?['kitchen_sent_items'] ?? const <dynamic>[],
        'void_items': existingActive?['void_items'] ?? const <dynamic>[],
      };

      final localOrder = <String, dynamic>{
        ...syncPayload,
        'id': orderId,
        'order_id': orderId,
        'total_amount': grandTotal,
        'created_at': offlineCreatedAt,
        'updated_at': DateTime.now().toUtc().toIso8601String(),
        if (effectivePrimaryId != null && effectivePrimaryId > 0)
          'applied_coupon_id': effectivePrimaryId,
        if (effectivePrimaryCode != null && effectivePrimaryCode.trim().isNotEmpty)
          'applied_coupon_code': effectivePrimaryCode.trim().toUpperCase(),
        if (effectivePayments.isNotEmpty) 'payments': effectivePayments,
        'kitchen_already_printed': existingActive?['kitchen_already_printed'] == true,
        'sync_status': 'pending',
        'is_offline_order': true,
      };

      final saved = await OrderSqlite.instance.saveOfflineOrder(
        localOrder,
        syncStatus: 'pending',
        syncPayload: syncPayload,
      );

      // Update local stock delta (diff between previous items and current items).
      final oldMaps = _itemAndVarQtyMaps(existingActive?['items']);
      final newMaps = _itemAndVarQtyMaps(items);
      final netDeltas = <int, int>{};
      for (final pid in <int>{...oldMaps.products.keys, ...newMaps.products.keys}) {
        final d = (newMaps.products[pid] ?? 0) - (oldMaps.products[pid] ?? 0);
        if (d != 0) netDeltas[pid] = d;
      }
      final netVarDeltas = <int, int>{};
      for (final vid in <int>{...oldMaps.variations.keys, ...newMaps.variations.keys}) {
        final d = (newMaps.variations[vid] ?? 0) - (oldMaps.variations[vid] ?? 0);
        if (d != 0) netVarDeltas[vid] = d;
      }
      if (netDeltas.isNotEmpty || netVarDeltas.isNotEmpty) {
        await _applyLocalStockDelta(
          resolvedBusinessId,
          netDeltas,
          qtyDeltaByVariationId: netVarDeltas,
        );
      }

      if (isLocalQuickSaleCompletion && orderId != 0) {
        ReceiptAutoPrint.instance.markAsPrinted(orderId);
      }

      if (orderStatus == statusCompleted) {
        await CashFloatService.instance.recordOfflineOrderSale(saved);
      }

      if (orderType == typeDineIn &&
          tableId != null &&
          tableId > 0 &&
          orderStatus == statusKitchenIn) {
        await FloorPlanState.instance.onTableOrderPlaced(
          tableId: tableId,
          orderId: orderId,
          orderNumber: orderNumber,
        );
      }

      unawaited(OrderSqlite.instance.refreshAppModeQueueCounts());
      return {
        'success': true,
        'offline': true,
        'order_id': orderId,
        'id': orderId,
        'order_number': orderNumber,
        'client_order_uuid': clientOrderUuid,
        'grand_total': grandTotal,
        'order': saved,
      };
    } finally {
      if (quickSalePrintToken != null) {
        ReceiptAutoPrint.instance.endLocalQuickSaleCheckout(quickSalePrintToken);
      }
    }
  }

  Future<Map<String, dynamic>> _updateOfflineOrderStatus(
    int orderId,
    String newStatus, {
    int? pax,
    String? paymentMethod,
    List<Map<String, dynamic>>? splitPayments,
    String? discountType,
    double? discountValue,
    double? subtotal,
    double? discountAmount,
    double? taxPercentage,
    double? taxAmount,
    int? taxGroupId,
    String? taxGroupName,
    List<OrderTaxBreakdownItem>? taxBreakdown,
    List<ItemTaxBreakdown>? itemTaxBreakdowns,
    double? grandTotal,
    bool? productBasedTaxEnabled,
    int? couponId,
    String? couponCode,
    List<AppliedCouponEntry>? coupons,
    bool removeCoupon = false,
    int? shiftId,
    int? customerId,
    String? customerName,
    String? customerPhone,
  }) async {
    final existing = await OrderSqlite.instance.getOrderById(orderId);
    if (existing == null) {
      return {
        'success': false,
        'message': 'Offline order #$orderId not found locally.',
      };
    }

    if (newStatus == statusCompleted &&
        (TerminalService.instance.current?.isPrimary ?? false) &&
        orderId != 0) {
      ReceiptAutoPrint.instance.markAsPrinted(orderId);
    }

    final updated = Map<String, dynamic>.from(existing);
    updated['order_status'] = newStatus;
    if (pax != null && pax > 0) updated['pax'] = pax;
    if (paymentMethod != null && paymentMethod.trim().isNotEmpty) {
      updated['payment_method'] = paymentMethod.trim();
    }
    if (splitPayments != null && splitPayments.isNotEmpty) {
      updated['split_payments'] = splitPayments;
      updated['payments'] = splitPayments;
    } else if (newStatus == statusCompleted && paymentMethod != null) {
      updated['payments'] = [
        {
          'payment_method': paymentMethod.trim(),
          'amount': AppConstants.parseDouble(updated['grand_total']),
        }
      ];
    }
    if (discountType != null) updated['discount_type'] = discountType;
    if (discountValue != null) updated['discount_value'] = discountValue;
    if (subtotal != null) updated['subtotal'] = subtotal;
    if (discountAmount != null) updated['discount_amount'] = discountAmount;
    if (taxPercentage != null) updated['tax_percentage'] = taxPercentage;
    if (taxAmount != null) updated['tax_amount'] = taxAmount;
    if (taxGroupId != null && taxGroupId > 0) {
      updated['tax_group_id'] = taxGroupId;
    }
    if (taxGroupName != null) updated['tax_group_name'] = taxGroupName;
    if (taxBreakdown != null) {
      updated['tax_breakdown'] = taxBreakdown.map((t) => t.toJson()).toList();
    }
    if (itemTaxBreakdowns != null && updated['items'] is List) {
      final rawList = (updated['items'] as List)
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .toList();
      updated['items'] = _attachItemTaxBreakdowns(rawList, itemTaxBreakdowns);
    }
    if (grandTotal != null) {
      updated['grand_total'] = grandTotal;
      updated['total_amount'] = grandTotal;
    }
    updated['product_based_tax_enabled'] = productBasedTaxEnabled ??
        SettingsService.instance.productBasedTaxEnabledSync;
    if (customerId != null && customerId > 0) updated['customer_id'] = customerId;
    if (customerName != null && customerName.trim().isNotEmpty) {
      updated['customer_name'] = customerName.trim();
    }
    if (customerPhone != null && customerPhone.trim().isNotEmpty) {
      updated['customer_phone'] = customerPhone.trim();
    }

    final hasCouponsList = coupons != null;
    final effectiveRemove = removeCoupon || (hasCouponsList && coupons.isEmpty);
    if (effectiveRemove) {
      updated.remove('applied_coupon_id');
      updated.remove('applied_coupon_code');
      updated.remove('coupon_id');
      updated.remove('coupon_code');
      updated['coupons'] = const [];
    } else if (hasCouponsList && coupons.isNotEmpty) {
      updated['applied_coupon_id'] =
          coupons.first.id > 0 ? coupons.first.id : couponId;
      updated['applied_coupon_code'] = coupons.first.couponCode;
      updated['coupon_id'] = updated['applied_coupon_id'];
      updated['coupon_code'] = coupons.first.couponCode;
      updated['coupons'] = coupons.map((c) => c.toOrderJson()).toList();
    } else {
      if (couponId != null && couponId > 0) {
        updated['applied_coupon_id'] = couponId;
        updated['coupon_id'] = couponId;
      }
      if (couponCode != null && couponCode.trim().isNotEmpty) {
        updated['applied_coupon_code'] = couponCode.trim().toUpperCase();
        updated['coupon_code'] = updated['applied_coupon_code'];
      }
    }

    final isDineInUpdate =
        (updated['order_type']?.toString() ?? typeDineIn) == typeDineIn;
    final directCloseTicket = isDineInUpdate
        ? await SettingsService.instance.getDirectCloseTicket()
        : false;
    if (isDineInUpdate) {
      updated['direct_close_ticket'] = directCloseTicket;
    } else {
      updated.remove('direct_close_ticket');
    }
    if (updated['server_order_id'] == null && orderId > 0) {
      updated['server_order_id'] = orderId;
    }
    updated['updated_at'] = DateTime.now().toUtc().toIso8601String();
    if (newStatus == statusCompleted) {
      updated['offline_kitchen_status'] = isDineInUpdate
          ? (directCloseTicket
              ? 'Closed'
              : (existing['offline_kitchen_status']?.toString() ?? 'KitchenIn'))
          : 'KitchenIn';
      updated['requires_kitchen_prep'] = !(isDineInUpdate && directCloseTicket);
      updated['completed_at'] = DateTime.now().toUtc().toIso8601String();
    } else if (newStatus == statusKitchenIn) {
      updated['offline_kitchen_status'] = 'KitchenIn';
    } else if (newStatus == statusCancelled) {
      updated['offline_kitchen_status'] = 'Closed';
    }

    final activeShiftId = shiftId ??
        CashFloatService.instance.currentShift.value?.id ??
        await SettingsService.instance.getLastSyncedShiftId();
    if (activeShiftId != null && activeShiftId > 0) {
      updated['shift_id'] = activeShiftId;
    }

    final saved = await OrderSqlite.instance.saveOfflineOrder(
      updated,
      syncStatus: 'pending',
      syncPayload: updated,
    );

    if (newStatus == statusCompleted) {
      await CashFloatService.instance.recordOfflineOrderSale(saved);
    }

    final tId = AppConstants.parseInt(updated['table_id']);
    if (tId > 0 && (newStatus == statusCompleted || newStatus == statusCancelled)) {
      await FloorPlanState.instance.onTableReleased(tableId: tId);
    }

    unawaited(OrderSqlite.instance.refreshAppModeQueueCounts());
    return {'success': true, 'offline': true, 'order': saved};
  }
}
