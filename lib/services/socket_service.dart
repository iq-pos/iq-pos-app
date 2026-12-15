import 'dart:async';
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:socket_io_client/socket_io_client.dart' as io;
import '../constants/app_constants.dart';
import '../state/floor_plan_state.dart';
import '../state/product_catalog.dart';
import '../models/product_model.dart';
import 'auth_service.dart';
import 'location_service.dart';
import 'terminal_service.dart';

/// A live order pushed from the backend when another terminal rings one up.
class OrderEvent {
  final String? businessId;
  final int? locationId;
  final int orderId;
  final String orderNumber;
  final int? terminalId;
  final String terminalName;

  /// Which kind of station rang it — 'Primary' or 'Sub', mirroring
  /// `terminals.terminal_type`.
  ///
  /// Null for an order placed before terminals existed, or by a caller with no
  /// terminal selected. Read by the header's notification list, which is about
  /// orders arriving from the floor: an order the counter rang itself is not
  /// news to the counter.
  final String? terminalType;

  final String orderType;

  /// The status that triggered this event (e.g. 'Completed', 'KitchenIn').
  /// Used by [ReceiptAutoPrint] to detect when an order is fully paid.
  final String orderStatus;

  /// Whether the originating terminal has receipt printing enabled.
  /// Forwarded from the backend `print_receipt` column so the Primary Terminal
  /// can decide whether to print a customer receipt without an extra DB lookup.
  final bool printReceipt;

  /// The dine-in table this order is for, when it has one.
  ///
  /// Carried alongside the name because that is what screens actually key on —
  /// two floors may both have a "Table 1", and refreshing the wrong one is
  /// indistinguishable from not refreshing at all.
  final int? tableId;

  final String? tableName;
  final String? customerName;
  final String? customerPhone;
  final String? username;
  final int itemCount;
  final double grandTotal;
  final DateTime receivedAt;
  final String? orderSource;

  const OrderEvent({
    this.businessId,
    this.locationId,
    required this.orderId,
    required this.orderNumber,
    required this.terminalId,
    required this.terminalName,
    required this.terminalType,
    required this.orderType,
    required this.orderStatus,
    this.printReceipt = true,
    required this.tableId,
    required this.tableName,
    required this.customerName,
    this.customerPhone,
    required this.username,
    required this.itemCount,
    required this.grandTotal,
    required this.receivedAt,
    this.orderSource,
  });

  bool get isDineIn => orderType == 'DineIn';

  /// Whether the order is fully completed (paid/closed).
  bool get isCompleted => orderStatus == 'Completed';

  /// Whether the order received a refund update.
  bool get isRefunded => orderStatus.toLowerCase() == 'refunded';

  /// Whether a Sub terminal — a waiter's handheld — rang this order.
  bool get isFromSubTerminal => terminalType == 'Sub';

  /// Whether this order was placed through Smart Ordering.
  bool get isSmartOrdering {
    final src = (orderSource ?? '').trim().toLowerCase();
    final type = (terminalType ?? '').trim().toLowerCase();
    final name = terminalName.trim().toLowerCase();
    return src == 'smart ordering' ||
        src == 'smart_ordering' ||
        type == 'smartordering' ||
        type == 'smart_ordering' ||
        name == 'smart ordering';
  }

  /// "Table 4" for dine-in, the customer's name for a quick sale, and the
  /// order number when neither is known — always something to show.
  String get subjectLabel {
    if (isDineIn && (tableName?.isNotEmpty ?? false)) return tableName!;
    if (customerName?.isNotEmpty ?? false) return customerName!;
    return orderNumber;
  }

  factory OrderEvent.fromJson(Map<String, dynamic> json) {
    // parse print_receipt — backend sends bool or int 0/1
    bool parsePR(dynamic v) {
      if (v == null) return true;
      if (v is bool) return v;
      return v != 0;
    }

    final rawStatus = json['order_status']?.toString() ?? '';
    final resolvedStatus = rawStatus.isNotEmpty
        ? rawStatus
        : ((json.containsKey('refund_id') || json.containsKey('refund_number'))
            ? 'Refunded'
            : '');

    final rawLoc = json['location_id'] ?? json['locationId'];
    final parsedLoc = rawLoc == null
        ? null
        : AppConstants.parseInt(rawLoc);

    return OrderEvent(
      businessId: json['business_id']?.toString(),
      locationId: (parsedLoc != null && parsedLoc > 0) ? parsedLoc : null,
      orderId: AppConstants.parseInt(json['order_id']),
      orderNumber: json['order_number']?.toString() ?? '',
      terminalId: json['terminal_id'] == null
          ? null
          : AppConstants.parseInt(json['terminal_id']),
      terminalName: json['terminal_name']?.toString() ?? 'Unknown terminal',
      terminalType: json['terminal_type']?.toString(),
      orderType: json['order_type']?.toString() ?? 'QuickSale',
      orderStatus: resolvedStatus,
      printReceipt: parsePR(json['print_receipt']),
      tableId: json['table_id'] == null
          ? null
          : AppConstants.parseInt(json['table_id']),
      tableName: json['table_name']?.toString(),
      customerName: json['customer_name']?.toString(),
      customerPhone: json['customer_phone']?.toString(),
      username: json['username']?.toString(),
      itemCount: AppConstants.parseInt(json['item_count']),
      grandTotal: AppConstants.parseDouble(json['grand_total']),
      receivedAt: DateTime.now(),
      orderSource: json['order_source']?.toString(),
    );
  }
}

// ─────────────────────────────────────────────────────────────
//  KITCHEN TICKET EVENT
//  Represents a push from the backend's kitchen_ticket_* events.
//  Lifecycle is independent of POS order_status.
// ─────────────────────────────────────────────────────────────

class KitchenTicketEvent {
  final int ticketId;
  final int orderId;
  final int? deliveryOrderId;
  final String orderNumber;
  final String orderType;      // 'DineIn' | 'QuickSale' | 'Delivery'
  final String? businessId;
  final int? locationId;
  final int? tableId;
  final String? tableName;
  final String? customerName;
  final String? customerPhone;
  final String? deliveryAddress;
  final String? partnerName;
  final String? terminalName;
  final String? orderSource;
  final String? posOrderStatus;
  final double subtotal;
  final double grandTotal;
  final String? createdAt;
  final String? updatedAt;
  final List<dynamic> items;
  final List<dynamic> voidItems;
  final bool hasItemsField;
  final bool hasVoidItemsField;
  final bool isVoided;

  /// 'KitchenIn' | 'Ready' | 'Closed'
  final String kitchenTicketStatus;
  final DateTime receivedAt;

  const KitchenTicketEvent({
    required this.ticketId,
    required this.orderId,
    this.deliveryOrderId,
    required this.orderNumber,
    required this.orderType,
    this.businessId,
    this.locationId,
    required this.tableId,
    required this.tableName,
    required this.customerName,
    this.customerPhone,
    this.deliveryAddress,
    this.partnerName,
    this.terminalName,
    this.orderSource,
    this.posOrderStatus,
    this.subtotal = 0.0,
    this.grandTotal = 0.0,
    this.createdAt,
    this.updatedAt,
    this.items = const [],
    this.voidItems = const [],
    this.hasItemsField = false,
    this.hasVoidItemsField = false,
    this.isVoided = false,
    required this.kitchenTicketStatus,
    required this.receivedAt,
  });

  bool get isDineIn => orderType.toLowerCase() == 'dinein';
  bool get isDelivery =>
      orderType.toLowerCase() == 'delivery' ||
      (deliveryOrderId != null && deliveryOrderId! > 0);

  /// Converts this event into a mutable ticket map matching `/api/kitchen-tickets`.
  Map<String, dynamic> toTicketMap({String? statusOverride}) {
    return <String, dynamic>{
      'ticket_id': ticketId,
      'order_id': orderId,
      if (deliveryOrderId != null && deliveryOrderId! > 0)
        'delivery_order_id': deliveryOrderId,
      'order_number': orderNumber,
      'order_type': orderType,
      if (businessId != null) 'business_id': businessId,
      if (locationId != null) 'location_id': locationId,
      'table_id': tableId,
      'table_name': tableName,
      'customer_name': customerName,
      if (customerPhone != null) 'customer_phone': customerPhone,
      if (deliveryAddress != null) 'delivery_address': deliveryAddress,
      if (partnerName != null) 'partner_name': partnerName,
      if (terminalName != null) 'terminal_name': terminalName,
      if (orderSource != null) 'order_source': orderSource,
      if (posOrderStatus != null) 'pos_order_status': posOrderStatus,
      'subtotal': subtotal,
      'grand_total': grandTotal,
      'kitchen_ticket_status': statusOverride ?? kitchenTicketStatus,
      'created_at': (createdAt != null && createdAt!.isNotEmpty)
          ? createdAt
          : receivedAt.toUtc().toIso8601String(),
      if (updatedAt != null && updatedAt!.isNotEmpty) 'updated_at': updatedAt,
      'items': items
          .map((e) => e is Map ? Map<String, dynamic>.from(e) : e)
          .toList(),
      'void_items': voidItems
          .map((e) => e is Map ? Map<String, dynamic>.from(e) : e)
          .toList(),
    };
  }

  factory KitchenTicketEvent.fromJson(Map<String, dynamic> json) {
    final hasItems = json.containsKey('items') && json['items'] is List;
    final hasVoids =
        json.containsKey('void_items') && json['void_items'] is List;

    final rawLoc = json['location_id'] ?? json['locationId'];
    final parsedLoc = rawLoc == null
        ? null
        : AppConstants.parseInt(rawLoc);
    final rawDelId = json['delivery_order_id'] ?? json['deliveryOrderId'];
    final parsedDelId = rawDelId == null ? null : AppConstants.parseInt(rawDelId);

    return KitchenTicketEvent(
      ticketId:             AppConstants.parseInt(json['ticket_id']),
      orderId:              AppConstants.parseInt(json['order_id']),
      deliveryOrderId:      (parsedDelId != null && parsedDelId > 0) ? parsedDelId : null,
      orderNumber:          json['order_number']?.toString() ?? '',
      orderType:            json['order_type']?.toString() ?? 'QuickSale',
      businessId:           json['business_id']?.toString(),
      locationId:           (parsedLoc != null && parsedLoc > 0) ? parsedLoc : null,
      tableId:              json['table_id'] == null
                              ? null
                              : AppConstants.parseInt(json['table_id']),
      tableName:            json['table_name']?.toString(),
      customerName:         json['customer_name']?.toString(),
      customerPhone:        json['customer_phone']?.toString(),
      deliveryAddress:      json['delivery_address']?.toString(),
      partnerName:          json['partner_name']?.toString(),
      terminalName:         json['terminal_name']?.toString(),
      orderSource:          json['order_source']?.toString(),
      posOrderStatus:       json['pos_order_status']?.toString(),
      subtotal:             AppConstants.parseDouble(json['subtotal']),
      grandTotal:           AppConstants.parseDouble(json['grand_total']),
      createdAt:            json['created_at']?.toString(),
      updatedAt:            json['updated_at']?.toString(),
      items:                hasItems
                              ? (json['items'] as List)
                                  .map((e) => e is Map ? Map<String, dynamic>.from(e) : e)
                                  .toList()
                              : const [],
      voidItems:            hasVoids
                              ? (json['void_items'] as List)
                                  .map((e) => e is Map ? Map<String, dynamic>.from(e) : e)
                                  .toList()
                              : const [],
      hasItemsField:        hasItems,
      hasVoidItemsField:    hasVoids,
      isVoided:             json['is_voided'] == true,
      kitchenTicketStatus:  json['kitchen_ticket_status']?.toString() ?? 'KitchenIn',
      receivedAt:           DateTime.now(),
    );
  }
}

/// Keeps one authenticated Socket.IO connection open for the whole app.
///
/// Only the Primary terminal acts on the order stream, but every terminal
/// connects: the connection is also how a Sub terminal will receive future
/// broadcasts, and joining is cheap. Filtering happens where the events are
/// consumed rather than here, so the stream stays a faithful mirror of what
/// the business is doing.
class SocketService {
  SocketService._();
  static final SocketService instance = SocketService._();

  io.Socket? _socket;

  // ── FloorPlanState subscriptions ─────────────────────
  // Subscriptions that forward live table/order events into in-memory state.
  // Stored here so they can be cancelled if the socket is rebuilt.
  StreamSubscription<Map<String, dynamic>>? _tableUpdateSub;
  StreamSubscription<OrderEvent>? _orderChangedFloorSub;
  StreamSubscription<DateTime?>? _reconnectedFloorSub;
  // ─────────────────────────────────────────────────────

  final _orderCreatedCtrl = StreamController<OrderEvent>.broadcast();
  final _orderChangedCtrl = StreamController<OrderEvent>.broadcast();
  final _connectionCtrl   = StreamController<bool>.broadcast();
  final _reconnectedCtrl  = StreamController<DateTime?>.broadcast();

  // ── Kitchen-ticket & Table streams ───────────────────────
  // Additive — the existing order streams above are untouched.
  final _ticketCreatedCtrl = StreamController<KitchenTicketEvent>.broadcast();
  final _ticketUpdatedCtrl = StreamController<KitchenTicketEvent>.broadcast();
  final _ticketReadyCtrl   = StreamController<KitchenTicketEvent>.broadcast();
  final _ticketClosedCtrl  = StreamController<KitchenTicketEvent>.broadcast();
  final _tableUpdatedCtrl  = StreamController<Map<String, dynamic>>.broadcast();

  // Terminal-level config changes (e.g. print_receipt toggled by the operator).
  final _terminalUpdatedCtrl = StreamController<Map<String, dynamic>>.broadcast();

  // Cash Float / Cash Drawer events
  final _cashFloatCtrl = StreamController<Map<String, dynamic>>.broadcast();

  // Explicitly business-wide configuration/module events (all locations)
  final _businessEventCtrl = StreamController<Map<String, dynamic>>.broadcast();
  final _ticketsBatchSyncedCtrl = StreamController<Map<String, dynamic>>.broadcast();
  final _ordersBatchSyncedCtrl = StreamController<Map<String, dynamic>>.broadcast();

  /// Orders rung up elsewhere in the business. Events from this device's own
  /// terminal are filtered out — the screen that placed the order already knows.
  Stream<OrderEvent> get onOrderCreated => _orderCreatedCtrl.stream;

  /// Every order write in the business: new orders and additions to an already
  /// open one, this terminal's included.
  ///
  /// Separate from [onOrderCreated] because the two answer different questions.
  /// That one asks "should I announce this to the cashier", which is why it
  /// drops your own orders and updates. This one asks "is the list on screen
  /// still true", and the answer is no for a second round of drinks sent to a
  /// table just as much as for a brand-new ticket. Refetching after your own
  /// write is harmless; missing someone else's is a stale board.
  Stream<OrderEvent> get onOrderChanged => _orderChangedCtrl.stream;

  /// Connection state, for the header's live/offline indicator.
  Stream<bool> get onConnectionChange => _connectionCtrl.stream;

  /// Emits when Socket.IO reconnects after a drop, carrying the UTC timestamp
  /// when the connection originally dropped so boards and auto-print can catch up.
  Stream<DateTime?> get onReconnected => _reconnectedCtrl.stream;

  /// Real-time table status updates (Reserved, Available, etc.)
  Stream<Map<String, dynamic>> get onTableUpdated => _tableUpdatedCtrl.stream;

  /// Terminal config changes — e.g. print_receipt toggled on another station.
  Stream<Map<String, dynamic>> get onTerminalUpdated => _terminalUpdatedCtrl.stream;

  /// Live Cash Float / Drawer shift events (opened, transaction, closed)
  Stream<Map<String, dynamic>> get onCashFloatEvent => _cashFloatCtrl.stream;

  /// Explicitly allowlisted business-wide events targeting all locations.
  Stream<Map<String, dynamic>> get onBusinessEvent => _businessEventCtrl.stream;
  Stream<Map<String, dynamic>> get onTicketsBatchSynced => _ticketsBatchSyncedCtrl.stream;
  Stream<Map<String, dynamic>> get onOrdersBatchSynced => _ordersBatchSyncedCtrl.stream;

  // ── Kitchen-ticket streams ────────────────────────────────

  /// A new kitchen ticket was created (fired immediately after an order is
  /// placed). The ticket starts at KitchenIn status.
  Stream<KitchenTicketEvent> get onTicketCreated => _ticketCreatedCtrl.stream;

  /// An existing kitchen ticket was updated (items added/updated/voided or reopened).
  Stream<KitchenTicketEvent> get onTicketUpdated => _ticketUpdatedCtrl.stream;

  /// Kitchen staff tapped Ready — the ticket moved KitchenIn → Ready.
  Stream<KitchenTicketEvent> get onTicketReady => _ticketReadyCtrl.stream;

  /// Kitchen staff closed the ticket — remove it from all KDS/ODS boards.
  Stream<KitchenTicketEvent> get onTicketClosed => _ticketClosedCtrl.stream;

  /// Test seam to skip opening a live Socket.IO network connection during widget tests.
  @visibleForTesting
  bool skipConnectionForTest = false;

  @visibleForTesting
  void setConnectedBusinessIdForTest(String? businessId) {
    final normalized = businessId?.trim() ?? '';
    _connectedBusinessId = normalized.isEmpty ? null : normalized;
  }

  @visibleForTesting
  void setConnectedLocationIdForTest(int? locationId) {
    _connectedLocationId =
        (locationId != null && locationId > 0) ? locationId : null;
  }

  @visibleForTesting
  Future<bool> handleIncomingEventForTest(String eventName, dynamic data) {
    return _handleIncomingEvent(eventName, data);
  }

  @visibleForTesting
  void emitOrderCreatedForTest(OrderEvent event) {
    if (!_isForCurrentBusiness(event.businessId) ||
        !_isForCurrentLocation(event.locationId)) {
      return;
    }
    _orderChangedCtrl.add(event);
    final mine = TerminalService.instance.current?.id;
    if (mine != null && event.terminalId == mine && !event.isSmartOrdering) {
      return;
    }
    _orderCreatedCtrl.add(event);
  }

  @visibleForTesting
  void emitOrderChangedForTest(OrderEvent event) {
    if (!_isForCurrentBusiness(event.businessId) ||
        !_isForCurrentLocation(event.locationId)) {
      return;
    }
    _orderChangedCtrl.add(event);
  }

  @visibleForTesting
  void emitTicketCreatedForTest(KitchenTicketEvent event) {
    if (!_isForCurrentBusiness(event.businessId) ||
        !_isForCurrentLocation(event.locationId)) {
      return;
    }
    _ticketCreatedCtrl.add(event);
  }

  @visibleForTesting
  void emitTicketUpdatedForTest(KitchenTicketEvent event) {
    if (!_isForCurrentBusiness(event.businessId) ||
        !_isForCurrentLocation(event.locationId)) {
      return;
    }
    _ticketUpdatedCtrl.add(event);
  }

  @visibleForTesting
  void emitTicketReadyForTest(KitchenTicketEvent event) {
    if (!_isForCurrentBusiness(event.businessId) ||
        !_isForCurrentLocation(event.locationId)) {
      return;
    }
    _ticketReadyCtrl.add(event);
  }

  @visibleForTesting
  void emitTicketClosedForTest(KitchenTicketEvent event) {
    if (!_isForCurrentBusiness(event.businessId) ||
        !_isForCurrentLocation(event.locationId)) {
      return;
    }
    _ticketClosedCtrl.add(event);
  }

  @visibleForTesting
  void emitConnectionChangeForTest(bool connected) {
    _connected = connected;
    if (!connected) {
      _hasConnectedOnce = true;
      _wasDisconnected = true;
      _lastDisconnectedAt ??= DateTime.now().toUtc();
    } else if (_hasConnectedOnce && _wasDisconnected) {
      _wasDisconnected = false;
      final disconnectedAt = _lastDisconnectedAt;
      _lastDisconnectedAt = null;
      _reconnectedCtrl.add(disconnectedAt);
    } else {
      _hasConnectedOnce = true;
    }
    _connectionCtrl.add(connected);
  }

  @visibleForTesting
  void emitReconnectedForTest({DateTime? disconnectedAt}) {
    _connected = true;
    _hasConnectedOnce = true;
    _wasDisconnected = false;
    final since = disconnectedAt ?? _lastDisconnectedAt;
    _lastDisconnectedAt = null;
    _connectionCtrl.add(true);
    _reconnectedCtrl.add(since);
  }

  bool _connected = false;
  bool get isConnected => _connected;

  bool _hasConnectedOnce = false;
  bool _wasDisconnected = false;
  DateTime? _lastDisconnectedAt;
  String? _connectedBusinessId;
  int? _connectedLocationId;

  // Batches rapid `stock.updated` broadcasts so 15 simultaneous orders do not
  // re-index the entire product catalog 15 times back-to-back.
  final Map<int, Map<String, dynamic>> _pendingStockUpdates = {};
  Timer? _stockBatchTimer;

  static const List<String> _businessScopedEvents = <String>[
    'order.created',
    'order.updated',
    'order.refunded',
    'kitchen_ticket_created',
    'kitchen_ticket_updated',
    'kitchen_ticket_ready',
    'kitchen_ticket_closed',
    'kitchen_tickets.batch_synced',
    'orders.batch_synced',
    'table.updated',
    'terminal.updated',
    'cash_float:opened',
    'cash_float:transaction',
    'cash_float:closed',
    'stock.updated',
    'product.created',
    'product.updated',
    'product.deleted',
    'products.bulk_imported',
    'modifier.created',
    'modifier.updated',
    'modifier.deleted',
    'modifier_set.created',
    'modifier_set.updated',
    'modifier_set.deleted',
  ];

  /// Explicitly allowlisted business-wide events that intentionally apply to
  /// all authorized locations of the currently logged-in business.
  static const Set<String> _businessWideEvents = <String>{
    'business.updated',
    'business_modules.updated',
    'license.updated',
    'settings.updated',
    'user.updated',
    'location.created',
    'location.updated',
    'location.deleted',
  };

  bool _isAuthorizedBusinessPayload(dynamic data) {
    if (data is! Map) return false;
    final current = _connectedBusinessId?.trim() ?? '';
    final rawBiz = data['business_id'] ?? data['businessId'];
    final incoming = rawBiz?.toString().trim() ?? '';
    if (current.isEmpty || incoming.isEmpty) return false;
    return current == incoming;
  }

  static int? _parseLocId(dynamic raw) {
    if (raw == null) return null;
    if (raw is int) return raw > 0 ? raw : null;
    if (raw is double) {
      return (raw.isFinite && raw == raw.truncateToDouble() && raw > 0)
          ? raw.toInt()
          : null;
    }
    if (raw is num) {
      final v = raw.toInt();
      return v > 0 ? v : null;
    }
    final str = raw.toString().trim();
    if (str.isEmpty) return null;
    final parsed = int.tryParse(str);
    return (parsed != null && parsed > 0) ? parsed : null;
  }

  bool _isAuthorizedLocationPayload(Map data, {bool allowBusinessWide = false}) {
    if (allowBusinessWide) return true;

    final currentLoc = _connectedLocationId;
    if (currentLoc == null || currentLoc <= 0) {
      // ignore: avoid_print
      print('[SocketService] Rejecting location-scoped event: no active location selected.');
      return false;
    }

    // Check shared multi-location assignment list first so shared items with
    // both `location_id` (e.g. primary/first id) and `location_ids` are honored
    // for every assigned location.
    final rawLocIds = data['location_ids'] ?? data['locationIds'];
    if (rawLocIds is List) {
      final allowed = rawLocIds.map(_parseLocId).whereType<int>().toSet();
      return allowed.contains(currentLoc);
    }

    final rawLoc = data['location_id'] ?? data['locationId'];
    if (rawLoc != null && rawLoc.toString().trim().isNotEmpty) {
      final incomingLoc = _parseLocId(rawLoc);
      return incomingLoc != null && incomingLoc == currentLoc;
    }

    // Never auto-authorize a location-specific event when location info is missing.
    // ignore: avoid_print
    print('[SocketService] Rejecting location-scoped event: missing location_id/location_ids.');
    return false;
  }

  bool _isForCurrentBusiness(String? eventBusinessId) {
    // Legacy @visibleForTesting emit*ForTest convenience methods construct
    // OrderEvent/KitchenTicketEvent with optional businessId (null when
    // omitted in pre-isolation widget tests). Real Socket.IO events ALWAYS go
    // through _handleIncomingEvent -> _isAuthorizedBusinessPayload, which
    // rejects null, empty, and mismatched business_id values unconditionally.
    if (eventBusinessId == null) return true;
    final current = _connectedBusinessId?.trim() ?? '';
    final incoming = eventBusinessId.trim();
    if (incoming.isEmpty || current.isEmpty) return false;
    return current == incoming;
  }

  bool _isForCurrentLocation(int? eventLocationId) {
    if (eventLocationId == null || _connectedLocationId == null) return true;
    return eventLocationId == _connectedLocationId;
  }

  bool _isOwnTerminalEcho(Map<String, dynamic> payload) {
    final originRaw = payload['origin_terminal_id'];
    final originId = originRaw is int
        ? originRaw
        : int.tryParse(originRaw?.toString() ?? '');
    final mine = TerminalService.instance.current?.id;
    return originId != null && mine != null && originId == mine;
  }

  Future<bool> _handleIncomingEvent(String eventName, dynamic data) async {
    if (!_isAuthorizedBusinessPayload(data)) {
      return false;
    }
    final payload = Map<String, dynamic>.from(data as Map);
    final isBusinessWide = _businessWideEvents.contains(eventName);
    if (!_isAuthorizedLocationPayload(payload, allowBusinessWide: isBusinessWide)) {
      return false;
    }
    if (isBusinessWide) {
      _businessEventCtrl.add({'event': eventName, 'data': payload});
      return true;
    }

    switch (eventName) {
      case 'order.created':
      case 'order.updated':
        final event = _parseOrder(payload);
        if (event == null) return false;
        _orderChangedCtrl.add(event);

        // An order this very terminal just placed comes back through the room
        // broadcast too. Announcing it would tell the cashier about their own
        // keystroke, so it stops here.
        final mine = TerminalService.instance.current?.id;
        if (mine != null && event.terminalId == mine && !event.isSmartOrdering) {
          return true;
        }
        _orderCreatedCtrl.add(event);
        return true;

      case 'order.refunded':
        final event = _parseOrder(payload);
        if (event == null) return false;
        _orderChangedCtrl.add(event);
        return true;

      case 'kitchen_ticket_created':
        final event = _parseTicket(payload);
        if (event == null) return false;
        _ticketCreatedCtrl.add(event);
        return true;

      case 'kitchen_ticket_updated':
        final event = _parseTicket(payload);
        if (event == null) return false;
        _ticketUpdatedCtrl.add(event);
        return true;

      case 'kitchen_ticket_ready':
        final event = _parseTicket(payload);
        if (event == null) return false;
        _ticketReadyCtrl.add(event);
        return true;

      case 'kitchen_ticket_closed':
        final event = _parseTicket(payload);
        if (event == null) return false;
        _ticketClosedCtrl.add(event);
        return true;

      case 'kitchen_tickets.batch_synced':
        _ticketsBatchSyncedCtrl.add(payload);
        return true;

      case 'orders.batch_synced':
        _ordersBatchSyncedCtrl.add(payload);
        return true;

      case 'table.updated':
        _tableUpdatedCtrl.add(payload);
        // Forward directly into FloorPlanState so any terminal's table change
        // is reflected on THIS device's Dine-In without a network call.
        FloorPlanState.instance.handleLiveTableUpdate(payload);
        return true;

      case 'terminal.updated':
        _terminalUpdatedCtrl.add(payload);
        return true;

      case 'cash_float:opened':
        _cashFloatCtrl.add({'event': 'opened', 'data': payload});
        return true;

      case 'cash_float:transaction':
        _cashFloatCtrl.add({'event': 'transaction', 'data': payload});
        return true;

      case 'cash_float:closed':
        _cashFloatCtrl.add({'event': 'closed', 'data': payload});
        return true;

      case 'stock.updated':
        if (payload['updates'] is List) {
          if (_isOwnTerminalEcho(payload)) return true;
          final updates = (payload['updates'] as List)
              .whereType<Map>()
              .map((m) => Map<String, dynamic>.from(m))
              .where((item) {
                final hasItemLoc = item.containsKey('location_id') ||
                    item.containsKey('locationId') ||
                    item.containsKey('location_ids') ||
                    item.containsKey('locationIds');
                return hasItemLoc ? _isAuthorizedLocationPayload(item) : true;
              })
              .toList();
          if (updates.isNotEmpty) {
            _queueStockUpdates(updates);
          }
        }
        return true;

      case 'product.created':
        if (_isOwnTerminalEcho(payload)) return true;
        try {
          final prod = ProductModel.fromJson(payload);
          await ProductCatalog.instance.saveProduct(prod);
          return true;
        } catch (_) {}
        unawaited(ProductCatalog.instance.syncPendingUpdates());
        return true;

      case 'product.updated':
        if (_isOwnTerminalEcho(payload)) return true;
        try {
          final prod = ProductModel.fromJson(payload);
          await ProductCatalog.instance.saveProduct(prod);
        } catch (_) {
          unawaited(ProductCatalog.instance.syncPendingUpdates());
        }
        return true;

      case 'product.deleted':
        if (_isOwnTerminalEcho(payload)) return true;
        if (payload['product_id'] != null) {
          final id = int.tryParse(payload['product_id'].toString());
          if (id != null) {
            await ProductCatalog.instance.removeProduct(id);
          }
        }
        unawaited(ProductCatalog.instance.syncPendingUpdates());
        return true;

      case 'products.bulk_imported':
      case 'modifier.created':
      case 'modifier.updated':
      case 'modifier.deleted':
      case 'modifier_set.created':
      case 'modifier_set.updated':
      case 'modifier_set.deleted':
        if (_isOwnTerminalEcho(payload)) return true;
        unawaited(ProductCatalog.instance.syncPendingUpdates());
        return true;

      default:
        return false;
    }
  }

  void _queueStockUpdates(List<Map<String, dynamic>> updates) {
    for (final raw in updates) {
      final rawId = raw['product_id'];
      final pid = rawId is int ? rawId : int.tryParse(rawId?.toString() ?? '');
      if (pid != null && pid > 0) {
        _pendingStockUpdates[pid] = raw;
      }
    }
    if (_pendingStockUpdates.isEmpty) return;
    _stockBatchTimer ??= Timer(const Duration(milliseconds: 250), () {
      _stockBatchTimer = null;
      if (_pendingStockUpdates.isEmpty) return;
      final batch = _pendingStockUpdates.values.toList(growable: false);
      _pendingStockUpdates.clear();
      unawaited(ProductCatalog.instance.applyStockUpdates(batch));
    });
  }

  /// Opens the connection using the stored session. Safe to call more than
  /// once; a second call while already connected to the same business+location is a no-op.
  Future<void> connect() async {
    final storedBizId = (await AuthService.instance.getBusinessId())?.trim();
    final targetBizId =
        (storedBizId != null && storedBizId.isNotEmpty) ? storedBizId : null;
    final storedLocId = await AuthService.instance.getLocationId();
    final targetLocId =
        (storedLocId != null && storedLocId > 0) ? storedLocId : null;

    if (skipConnectionForTest) {
      await disconnect();
      _connectedBusinessId = targetBizId;
      _connectedLocationId = targetLocId;
      _orderChangedFloorSub = _orderChangedCtrl.stream.listen((event) {
        FloorPlanState.instance.handleLiveOrderEvent(event);
      });
      _reconnectedFloorSub = _reconnectedCtrl.stream.listen((_) {
        unawaited(FloorPlanState.instance.syncTableStatusesAfterReconnect());
      });
      return;
    }

    final token = await AuthService.instance.getToken();
    if (token == null || token.isEmpty || targetBizId == null) {
      await disconnect();
      return;
    }

    if (_socket != null &&
        _socket!.connected &&
        _connectedBusinessId == targetBizId &&
        _connectedLocationId == targetLocId) {
      return;
    }

    final terminal = TerminalService.instance.current;

    // Disposing any half-open or previous business's socket first so business
    // switches and reconnects never retain stale room memberships or listeners.
    await disconnect();
    _connectedBusinessId = targetBizId;
    _connectedLocationId = targetLocId;

    final socket = io.io(
      AppConstants.baseUrl,
      io.OptionBuilder()
          // Allow WebSocket with HTTP long-polling as a fallback.
          // Polling is required when connecting through ngrok or any reverse
          // proxy that strips or does not upgrade the Upgrade header — with
          // only ['websocket'] the handshake fails silently and the client
          // never reconnects.
          .setTransports(['websocket', 'polling'])
          .enableAutoConnect()
          .enableReconnection()
          .setReconnectionDelay(500)
          .setReconnectionDelayMax(2000)
          // Skip the ngrok browser-warning page and the Cloudflare tunnel
          // reminder that would otherwise intercept the initial HTTP request
          // and return HTML instead of a Socket.IO handshake response.
          .setExtraHeaders({
            'ngrok-skip-browser-warning': 'true',
            'bypass-tunnel-reminder': 'true',
          })
          .setAuth({
            'token': token,
            'business_id': targetBizId,
            'location_id': ?targetLocId,
            if (terminal != null)
              'terminal': {
                'id': terminal.id,
                'name': terminal.terminalName,
                'type': terminal.terminalType,
                'business_id': targetBizId,
                'location_id': ?targetLocId,
              },
          })
          .build(),
    );

    socket.onConnect((_) {
      final isReconnect = _hasConnectedOnce && _wasDisconnected;
      final disconnectedAt = _lastDisconnectedAt;
      _hasConnectedOnce = true;
      _wasDisconnected = false;
      _lastDisconnectedAt = null;
      _connected = true;
      _connectionCtrl.add(true);
      // Re-announce on every connect, not just the first. After a dropout the
      // server has forgotten this socket, and the terminal it was acting as.
      final current = TerminalService.instance.current;
      final activeLocId =
          _connectedLocationId ?? LocationService.instance.currentLocationId;
      if (current != null) {
        socket.emit('terminal.register', {
          'id': current.id,
          'name': current.terminalName,
          'type': current.terminalType,
          'business_id': _connectedBusinessId,
          if (activeLocId != null && activeLocId > 0) 'location_id': activeLocId,
        });
      }
      if (isReconnect) {
        _reconnectedCtrl.add(disconnectedAt);
      }
      // ignore: avoid_print
      print('[SocketService] ✅ Connected to ${AppConstants.baseUrl} (business $_connectedBusinessId, location $_connectedLocationId)');
    });

    socket.on('connection.ready', (data) {
      if (data is Map) {
        final serverBiz =
            (data['business_id'] ?? data['businessId'])?.toString().trim() ?? '';
        final expectedBiz = _connectedBusinessId?.trim() ?? '';
        if (serverBiz.isEmpty ||
            (expectedBiz.isNotEmpty && serverBiz != expectedBiz)) {
          // ignore: avoid_print
          print(
            '[SocketService] ⛔ Rejecting session mismatch (expected=$expectedBiz server=$serverBiz)',
          );
          unawaited(disconnect());
          return;
        }
        final serverLoc =
            _parseLocId(data['location_id'] ?? data['locationId']);
        if (serverLoc != null &&
            _connectedLocationId != null &&
            serverLoc != _connectedLocationId) {
          // ignore: avoid_print
          print(
            '[SocketService] ⛔ Rejecting location mismatch (expected=$_connectedLocationId server=$serverLoc)',
          );
          unawaited(disconnect());
          return;
        }
        _connectedBusinessId = serverBiz;
        if (_connectedLocationId == null && serverLoc != null) {
          _connectedLocationId = serverLoc;
        }
      }
    });

    socket.on('terminal.registered', (data) {
      if (data is Map) {
        final regLoc = _parseLocId(data['location_id'] ?? data['locationId']);
        if (_connectedLocationId == null && regLoc != null) {
          _connectedLocationId = regLoc;
        }
      }
    });

    socket.onDisconnect((reason) {
      _connected = false;
      if (_hasConnectedOnce) {
        _wasDisconnected = true;
        _lastDisconnectedAt ??= DateTime.now().toUtc();
      }
      _connectionCtrl.add(false);
      // ignore: avoid_print
      print('[SocketService] 🔌 Disconnected — reason: $reason');
    });

    socket.onConnectError((err) {
      _connected = false;
      if (_hasConnectedOnce) {
        _wasDisconnected = true;
        _lastDisconnectedAt ??= DateTime.now().toUtc();
      }
      _connectionCtrl.add(false);
      // ignore: avoid_print
      print('[SocketService] ❌ Connect error: $err');
    });

    for (final evt in {..._businessScopedEvents, ..._businessWideEvents}) {
      socket.on(evt, (data) {
        unawaited(_handleIncomingEvent(evt, data));
      });
    }

    _socket = socket;

    // ── FloorPlanState subscriptions ──────────────────
    // Subscribe AFTER _socket is set so dispose() during a quick teardown
    // does not leave dangling subscriptions.
    await _tableUpdateSub?.cancel();
    await _orderChangedFloorSub?.cancel();
    await _reconnectedFloorSub?.cancel();

    // order.created / order.updated → update table status on all terminals.
    _orderChangedFloorSub = _orderChangedCtrl.stream.listen((event) {
      FloorPlanState.instance.handleLiveOrderEvent(event);
    });
    _reconnectedFloorSub = _reconnectedCtrl.stream.listen((_) {
      unawaited(FloorPlanState.instance.syncTableStatusesAfterReconnect());
    });
  }

  /// Decodes a broadcast payload, or null when it is not the map we expect.
  static OrderEvent? _parseOrder(dynamic data) {
    if (data is! Map) return null;
    return OrderEvent.fromJson(Map<String, dynamic>.from(data));
  }

  /// Decodes a kitchen-ticket broadcast payload.
  static KitchenTicketEvent? _parseTicket(dynamic data) {
    if (data is! Map) return null;
    return KitchenTicketEvent.fromJson(Map<String, dynamic>.from(data));
  }

  Future<void> disconnect() async {
    _stockBatchTimer?.cancel();
    _stockBatchTimer = null;
    _pendingStockUpdates.clear();
    _hasConnectedOnce = false;
    _wasDisconnected = false;
    _lastDisconnectedAt = null;
    _connectedBusinessId = null;
    _connectedLocationId = null;

    // Cancel FloorPlanState subscriptions first — the stream controllers
    // stay open because they outlive any one socket instance.
    await _tableUpdateSub?.cancel();
    await _orderChangedFloorSub?.cancel();
    await _reconnectedFloorSub?.cancel();
    _tableUpdateSub = null;
    _orderChangedFloorSub = null;
    _reconnectedFloorSub = null;

    final socket = _socket;
    if (socket == null) return;

    socket.clearListeners();
    socket.dispose();
    _socket = null;

    if (_connected) {
      _connected = false;
      _connectionCtrl.add(false);
    }
  }
}
