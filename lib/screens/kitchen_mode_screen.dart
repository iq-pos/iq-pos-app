import 'dart:async';

import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import '../constants/app_constants.dart';
import '../models/receipt_model.dart';
import '../services/app_mode_controller.dart';
import '../services/auth_service.dart';
import '../services/order_service.dart';
import '../services/settings_service.dart';
import '../services/socket_service.dart';
import '../utils/currency.dart';
import '../widgets/api_error_toaster.dart';

// â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•
//  KITCHEN MODE (FULL-SCREEN KDS)
//
//  Dedicated full-screen Kitchen Display System view providing
//  three switchable tabs:
//    1. Dine In   â€” active Dine-In orders (Kitchen In status)
//    2. Quick Sale â€” active Quick Sale tickets (Pending & Kitchen In)
//    3. Both      â€” unified queue combining Dine In & Quick Sale
// â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•

enum KitchenModeTab {
  dineIn,
  quickSale,
  delivery,
  both,
}

/// Violet accent for pending quick sale orders
const Color _kPendingAccent = Color(0xFF8B5CF6);
const Color _kPendingBg     = Color(0xFFF3E8FF);

/// Amber accent for kitchen-in orders
const Color _kKitchenAccent = Color(0xFFF59E0B);
const Color _kKitchenBg     = Color(0xFFFFF7ED);
const Color _kKitchenBorder = Color(0xFFFFE0A3);
const Color _kKitchenDeep   = Color(0xFF92400E);

/// Green accent for ready tickets
const Color _kReadyAccent   = Color(0xFF10B981);
const Color _kReadyBg       = Color(0xFFECFDF5);
const Color _kReadyBorder   = Color(0xFFA7F3D0);
const Color _kReadyDeep     = Color(0xFF065F46);

/// Indigo accent for Dine In type badges
const Color _kDineInAccent   = Color(0xFF6366F1);
const Color _kDineInBg       = Color(0xFFEEF2FF);

/// Emerald accent for Food Delivery type badges
const Color _kDeliveryAccent = Color(0xFF059669);
const Color _kDeliveryBg     = Color(0xFFECFDF5);

class KitchenModeScreen extends StatefulWidget {
  final KitchenModeTab initialTab;

  const KitchenModeScreen({
    super.key,
    this.initialTab = KitchenModeTab.both,
  });

  @override
  State<KitchenModeScreen> createState() => _KitchenModeScreenState();
}

class _KitchenModeScreenState extends State<KitchenModeScreen> {
  late KitchenModeTab _activeTab;
  bool _isLoading = true;
  int _gridColumns = 1;
  String _orientation = 'Vertical';

  List<dynamic> _dineInOrders    = [];
  List<dynamic> _quickSaleOrders = [];
  List<dynamic> _deliveryOrders  = [];
  final Map<String, Map<String, dynamic>> _ticketsByKey = {};
  String _currentBusinessId = '';
  int? _currentLocationId;

  int _currentPage = 1;
  static const int _pageSize = 50;
  bool _hasMore = false;
  bool _isLoadingMore = false;
  bool _isFetching = false;
  bool _queuedRefetch = false;
  final List<void Function()> _pendingFetchMutations = [];
  int _serverDineInCount = 0;
  int _serverQuickSaleCount = 0;
  int _serverDeliveryCount = 0;
  int _serverTotalCount = 0;

  /// In-flight writes — prevents double-tap on action buttons.
  /// Keyed by ticket_id (not order_id) because tickets are the unit of work.
  final Set<int> _busyIds = {};

  final ScrollController _verticalScrollCtrl = ScrollController();
  final ScrollController _horizontalScrollCtrl = ScrollController();

  StreamSubscription<OrderEvent>? _orderSub;
  StreamSubscription<KitchenTicketEvent>? _createdSub;
  StreamSubscription<KitchenTicketEvent>? _updatedSub;
  StreamSubscription<KitchenTicketEvent>? _readySub;
  StreamSubscription<KitchenTicketEvent>? _closedSub;
  StreamSubscription<bool>? _connSub;
  StreamSubscription<Map<String, dynamic>>? _batchSyncedSub;
  bool _wasDisconnected = false;
  int _fetchSeq = 0;

  @override
  void initState() {
    super.initState();
    _activeTab = widget.initialTab;
    _loadKdsSettings();
    _fetchAllOrders();

    // Receive live ticket updates directly via Socket.IO without reloading all tickets.
    _createdSub = SocketService.instance.onTicketCreated.listen(_onTicketUpserted);
    _updatedSub = SocketService.instance.onTicketUpdated.listen(_onTicketUpserted);
    _readySub   = SocketService.instance.onTicketReady.listen(_onTicketReady);
    _closedSub  = SocketService.instance.onTicketClosed.listen(_onTicketClosed);
    _orderSub   = SocketService.instance.onOrderChanged.listen(_onOrderChanged);
    _connSub    = SocketService.instance.onConnectionChange.listen(_onSocketConnectionChange);
    _batchSyncedSub = SocketService.instance.onTicketsBatchSynced.listen((payload) {
      if (!mounted || AppModeController.instance.isOfflineMode) return;
      if (!_matchesBatchScope(payload)) return;
      if (_isFetching) {
        _queuedRefetch = true;
      } else {
        _fetchAllOrders(showSpinner: false);
      }
    });
    _verticalScrollCtrl.addListener(_handleScrollPagination);
    _horizontalScrollCtrl.addListener(_handleScrollPagination);
  }

  void _handleScrollPagination() {
    if (_isLoadingMore || !_hasMore) return;
    final ctrl = _orientation == 'Horizontal' ? _horizontalScrollCtrl : _verticalScrollCtrl;
    if (!ctrl.hasClients) return;
    if (ctrl.position.pixels >= ctrl.position.maxScrollExtent - 320) {
      unawaited(_loadNextPage());
    }
  }

  Future<void> _loadKdsSettings() async {
    final cols = await SettingsService.instance.getKdsCardGridColumns();
    final ori = await SettingsService.instance.getKdsOrientation();
    if (mounted) {
      setState(() {
        _gridColumns = cols;
        _orientation = ori;
      });
    }
  }

  @override
  void dispose() {
    _orderSub?.cancel();
    _createdSub?.cancel();
    _updatedSub?.cancel();
    _readySub?.cancel();
    _closedSub?.cancel();
    _connSub?.cancel();
    _batchSyncedSub?.cancel();
    _verticalScrollCtrl.removeListener(_handleScrollPagination);
    _horizontalScrollCtrl.removeListener(_handleScrollPagination);
    _verticalScrollCtrl.dispose();
    _horizontalScrollCtrl.dispose();
    super.dispose();
  }

  void _onSocketConnectionChange(bool connected) {
    if (!mounted) return;
    if (AppModeController.instance.isOfflineMode) {
      if (!connected) _wasDisconnected = true;
      return;
    }
    if (!connected) {
      _wasDisconnected = true;
      return;
    }
    if (_wasDisconnected) {
      _wasDisconnected = false;
      _fetchAllOrders(showSpinner: false);
    }
  }

  bool _matchesBusiness(String? eventBusinessId) {
    final evBiz = eventBusinessId?.trim() ?? '';
    if (_currentBusinessId.isEmpty || evBiz.isEmpty) return true;
    return evBiz == _currentBusinessId;
  }

  bool _matchesLocation(int? eventLocationId) {
    if (_currentLocationId == null || _currentLocationId! <= 0) return true;
    if (eventLocationId == null || eventLocationId <= 0) return true;
    return eventLocationId == _currentLocationId;
  }

  bool _matchesBatchScope(Map<String, dynamic> payload) {
    final evBiz = (payload['business_id'] ?? payload['businessId'])?.toString();
    if (!_matchesBusiness(evBiz)) return false;
    final rawLoc = payload['location_id'] ?? payload['locationId'];
    final evLoc = rawLoc == null ? null : AppConstants.parseInt(rawLoc);
    return _matchesLocation((evLoc != null && evLoc > 0) ? evLoc : null);
  }

  static bool _isDeliveryTicket(Map<String, dynamic> ticket) {
    final ot = ticket['order_type']?.toString().toLowerCase() ?? '';
    return ot == 'delivery' || AppConstants.parseInt(ticket['delivery_order_id']) > 0;
  }

  bool _matchesTicketOrOrder(
    Map<String, dynamic> ticket,
    int ticketId,
    int orderId, {
    int deliveryOrderId = 0,
  }) {
    final tId = AppConstants.parseInt(ticket['ticket_id']);
    final oId = AppConstants.parseInt(ticket['order_id']);
    final dId = AppConstants.parseInt(ticket['delivery_order_id']);
    if (ticketId > 0 && tId == ticketId) return true;
    if (deliveryOrderId > 0 && dId == deliveryOrderId) return true;
    if (orderId > 0 && dId == 0 && oId == orderId) return true;
    return false;
  }

  DateTime? _parseTimestamp(dynamic raw) {
    if (raw == null) return null;
    final str = raw.toString().trim();
    if (str.isEmpty) return null;
    return DateTime.tryParse(str)?.toUtc();
  }

  int _compareTicketsDesc(dynamic a, dynamic b) {
    final aMap = a as Map<String, dynamic>;
    final bMap = b as Map<String, dynamic>;
    final aDt = _parseTimestamp(aMap['created_at']);
    final bDt = _parseTimestamp(bMap['created_at']);
    if (aDt != null && bDt != null) {
      final cmp = bDt.compareTo(aDt);
      if (cmp != 0) return cmp;
    } else {
      final aAt = aMap['created_at']?.toString() ?? '';
      final bAt = bMap['created_at']?.toString() ?? '';
      final cmp = bAt.compareTo(aAt);
      if (cmp != 0) return cmp;
    }
    return AppConstants.parseInt(bMap['ticket_id']).compareTo(AppConstants.parseInt(aMap['ticket_id']));
  }

  void _sortTicketList(List<dynamic> list) {
    list.sort(_compareTicketsDesc);
  }

  void _applyTicketUpserted(KitchenTicketEvent event) {
    if (event.isVoided || event.kitchenTicketStatus == 'Closed') {
      _applyTicketClosed(event);
      return;
    }

    final incoming = event.toTicketMap();
    final isDineIn = event.isDineIn;
    final isDelivery = event.isDelivery;
    final evDelId = event.deliveryOrderId ?? 0;

    final dIdx = _dineInOrders.indexWhere(
      (t) => _matchesTicketOrOrder(t as Map<String, dynamic>, event.ticketId, event.orderId, deliveryOrderId: evDelId),
    );
    final qIdx = _quickSaleOrders.indexWhere(
      (t) => _matchesTicketOrOrder(t as Map<String, dynamic>, event.ticketId, event.orderId, deliveryOrderId: evDelId),
    );
    final delIdx = _deliveryOrders.indexWhere(
      (t) => _matchesTicketOrOrder(t as Map<String, dynamic>, event.ticketId, event.orderId, deliveryOrderId: evDelId),
    );

    Map<String, dynamic>? existing;
    if (dIdx >= 0) {
      existing = _dineInOrders[dIdx] as Map<String, dynamic>;
    } else if (qIdx >= 0) {
      existing = _quickSaleOrders[qIdx] as Map<String, dynamic>;
    } else if (delIdx >= 0) {
      existing = _deliveryOrders[delIdx] as Map<String, dynamic>;
    }

    final merged = Map<String, dynamic>.from(existing ?? {});
    merged['ticket_id'] = event.ticketId > 0 ? event.ticketId : AppConstants.parseInt(existing?['ticket_id']);
    if (evDelId > 0) {
      merged['delivery_order_id'] = evDelId;
      merged['order_id'] = 0;
    } else {
      merged['order_id'] = event.orderId > 0 ? event.orderId : AppConstants.parseInt(existing?['order_id']);
    }
    if (event.orderNumber.isNotEmpty) {
      merged['order_number'] = event.orderNumber;
    } else {
      merged['order_number'] = existing?['order_number'] ?? 'ORD-0000';
    }
    merged['order_type'] = event.orderType;
    if (event.businessId != null && event.businessId!.isNotEmpty) {
      merged['business_id'] = event.businessId;
    }
    if (event.locationId != null && event.locationId! > 0) {
      merged['location_id'] = event.locationId;
    }
    if (event.tableId != null) merged['table_id'] = event.tableId;
    if (event.tableName != null) merged['table_name'] = event.tableName;
    if (event.customerName != null) merged['customer_name'] = event.customerName;
    if (event.customerPhone != null) merged['customer_phone'] = event.customerPhone;
    if (event.deliveryAddress != null) merged['delivery_address'] = event.deliveryAddress;
    if (event.partnerName != null) merged['partner_name'] = event.partnerName;
    if (event.terminalName != null && event.terminalName!.isNotEmpty) {
      merged['terminal_name'] = event.terminalName;
    }
    if (event.orderSource != null && event.orderSource!.isNotEmpty) {
      merged['order_source'] = event.orderSource;
    }
    if (event.posOrderStatus != null && event.posOrderStatus!.isNotEmpty) {
      merged['pos_order_status'] = event.posOrderStatus;
    }

    // Preserve original creation timestamp for existing cards so order stays stable.
    final existingCreated = existing?['created_at']?.toString() ?? '';
    if (existingCreated.isNotEmpty) {
      merged['created_at'] = existingCreated;
    } else {
      merged['created_at'] = incoming['created_at'];
    }
    if (event.updatedAt != null && event.updatedAt!.isNotEmpty) {
      merged['updated_at'] = event.updatedAt;
    }

    if (event.hasItemsField || existing == null) {
      merged['items'] = incoming['items'];
      merged['grand_total'] = event.grandTotal;
      merged['subtotal'] = event.subtotal;
    } else if (event.grandTotal > 0) {
      merged['grand_total'] = event.grandTotal;
      merged['subtotal'] = event.subtotal;
    }

    if (event.hasVoidItemsField) {
      merged['void_items'] = incoming['void_items'];
    } else if (existing == null) {
      merged['void_items'] = incoming['void_items'];
    }

    merged['kitchen_ticket_status'] = event.kitchenTicketStatus.isNotEmpty
        ? event.kitchenTicketStatus
        : 'KitchenIn';

    final items = merged['items'] as List<dynamic>? ?? const [];
    _ticketsByKey.removeWhere(
      (_, t) => _matchesTicketOrOrder(t, event.ticketId, event.orderId, deliveryOrderId: evDelId),
    );
    if (items.isEmpty) {
      if (dIdx >= 0) _dineInOrders.removeAt(dIdx);
      if (qIdx >= 0) _quickSaleOrders.removeAt(qIdx);
      if (delIdx >= 0) _deliveryOrders.removeAt(delIdx);
      _busyIds.remove(event.ticketId);
      return;
    }

    _ticketsByKey[_dedupKey(merged)] = merged;
    if (isDineIn) {
      if (qIdx >= 0) _quickSaleOrders.removeAt(qIdx);
      if (delIdx >= 0) _deliveryOrders.removeAt(delIdx);
      if (dIdx >= 0) {
        _dineInOrders[dIdx] = merged;
      } else {
        _dineInOrders.insert(0, merged);
        _sortTicketList(_dineInOrders);
      }
    } else if (isDelivery) {
      if (dIdx >= 0) _dineInOrders.removeAt(dIdx);
      if (qIdx >= 0) _quickSaleOrders.removeAt(qIdx);
      if (delIdx >= 0) {
        _deliveryOrders[delIdx] = merged;
      } else {
        _deliveryOrders.insert(0, merged);
        _sortTicketList(_deliveryOrders);
      }
    } else {
      if (dIdx >= 0) _dineInOrders.removeAt(dIdx);
      if (delIdx >= 0) _deliveryOrders.removeAt(delIdx);
      if (qIdx >= 0) {
        _quickSaleOrders[qIdx] = merged;
      } else {
        _quickSaleOrders.insert(0, merged);
        _sortTicketList(_quickSaleOrders);
      }
    }

    _busyIds.remove(event.ticketId);
  }

  void _onTicketUpserted(KitchenTicketEvent event) {
    if (!mounted || AppModeController.instance.isOfflineMode) return;
    if (!_matchesBusiness(event.businessId) || !_matchesLocation(event.locationId)) return;

    if (_isFetching) {
      _pendingFetchMutations.add(() => _applyTicketUpserted(event));
    }
    setState(() => _applyTicketUpserted(event));
  }

  void _applyTicketReady(KitchenTicketEvent event) {
    final evDelId = event.deliveryOrderId ?? 0;
    final dIdx = _dineInOrders.indexWhere(
      (t) => _matchesTicketOrOrder(t as Map<String, dynamic>, event.ticketId, event.orderId, deliveryOrderId: evDelId),
    );
    final qIdx = _quickSaleOrders.indexWhere(
      (t) => _matchesTicketOrOrder(t as Map<String, dynamic>, event.ticketId, event.orderId, deliveryOrderId: evDelId),
    );
    final delIdx = _deliveryOrders.indexWhere(
      (t) => _matchesTicketOrOrder(t as Map<String, dynamic>, event.ticketId, event.orderId, deliveryOrderId: evDelId),
    );

    if (dIdx < 0 && qIdx < 0 && delIdx < 0) return;

    final existing = (dIdx >= 0
        ? _dineInOrders[dIdx]
        : (qIdx >= 0 ? _quickSaleOrders[qIdx] : _deliveryOrders[delIdx])) as Map<String, dynamic>;
    existing['kitchen_ticket_status'] = 'Ready';
    if (event.orderNumber.isNotEmpty) existing['order_number'] = event.orderNumber;
    if (event.tableName != null && event.tableName!.isNotEmpty) existing['table_name'] = event.tableName;
    if (event.customerName != null && event.customerName!.isNotEmpty) existing['customer_name'] = event.customerName;
    _busyIds.remove(event.ticketId);
  }

  void _onTicketReady(KitchenTicketEvent event) {
    if (!mounted || AppModeController.instance.isOfflineMode) return;
    if (!_matchesBusiness(event.businessId) || !_matchesLocation(event.locationId)) return;

    if (_isFetching) {
      _pendingFetchMutations.add(() => _applyTicketReady(event));
    }

    final evDelId = event.deliveryOrderId ?? 0;
    final dIdx = _dineInOrders.indexWhere(
      (t) => _matchesTicketOrOrder(t as Map<String, dynamic>, event.ticketId, event.orderId, deliveryOrderId: evDelId),
    );
    final qIdx = _quickSaleOrders.indexWhere(
      (t) => _matchesTicketOrOrder(t as Map<String, dynamic>, event.ticketId, event.orderId, deliveryOrderId: evDelId),
    );
    final delIdx = _deliveryOrders.indexWhere(
      (t) => _matchesTicketOrOrder(t as Map<String, dynamic>, event.ticketId, event.orderId, deliveryOrderId: evDelId),
    );

    if (dIdx < 0 && qIdx < 0 && delIdx < 0) return;

    final existing = (dIdx >= 0
        ? _dineInOrders[dIdx]
        : (qIdx >= 0 ? _quickSaleOrders[qIdx] : _deliveryOrders[delIdx])) as Map<String, dynamic>;
    final alreadyReady = existing['kitchen_ticket_status'] == 'Ready';
    if (alreadyReady && !_busyIds.contains(event.ticketId)) return;

    setState(() => _applyTicketReady(event));
  }

  void _applyTicketClosed(KitchenTicketEvent event) {
    final evDelId = event.deliveryOrderId ?? 0;
    _ticketsByKey.removeWhere((_, t) => _matchesTicketOrOrder(t, event.ticketId, event.orderId, deliveryOrderId: evDelId));
    _dineInOrders.removeWhere(
      (t) => _matchesTicketOrOrder(t as Map<String, dynamic>, event.ticketId, event.orderId, deliveryOrderId: evDelId),
    );
    _quickSaleOrders.removeWhere(
      (t) => _matchesTicketOrOrder(t as Map<String, dynamic>, event.ticketId, event.orderId, deliveryOrderId: evDelId),
    );
    _deliveryOrders.removeWhere(
      (t) => _matchesTicketOrOrder(t as Map<String, dynamic>, event.ticketId, event.orderId, deliveryOrderId: evDelId),
    );
    _busyIds.remove(event.ticketId);
  }

  void _onTicketClosed(KitchenTicketEvent event) {
    if (!mounted || AppModeController.instance.isOfflineMode) return;
    if (!_matchesBusiness(event.businessId) || !_matchesLocation(event.locationId)) return;

    if (_isFetching) {
      _pendingFetchMutations.add(() => _applyTicketClosed(event));
    }

    final evDelId = event.deliveryOrderId ?? 0;
    final hasDineIn = _dineInOrders.any(
      (t) => _matchesTicketOrOrder(t as Map<String, dynamic>, event.ticketId, event.orderId, deliveryOrderId: evDelId),
    );
    final hasQuick = _quickSaleOrders.any(
      (t) => _matchesTicketOrOrder(t as Map<String, dynamic>, event.ticketId, event.orderId, deliveryOrderId: evDelId),
    );
    final hasDelivery = _deliveryOrders.any(
      (t) => _matchesTicketOrOrder(t as Map<String, dynamic>, event.ticketId, event.orderId, deliveryOrderId: evDelId),
    );
    if (!hasDineIn && !hasQuick && !hasDelivery && !_busyIds.contains(event.ticketId)) return;

    setState(() => _applyTicketClosed(event));
  }

  void _applyOrderCancelled(int orderId) {
    _ticketsByKey.removeWhere((_, t) => _matchesTicketOrOrder(t, 0, orderId));
    _dineInOrders.removeWhere((t) => _matchesTicketOrOrder(t as Map<String, dynamic>, 0, orderId));
    _quickSaleOrders.removeWhere((t) => _matchesTicketOrOrder(t as Map<String, dynamic>, 0, orderId));
  }

  void _onOrderChanged(OrderEvent event) {
    if (!mounted || AppModeController.instance.isOfflineMode) return;
    if (!_matchesBusiness(event.businessId) || !_matchesLocation(event.locationId)) return;
    if (event.orderStatus != 'Cancelled') return;
    if (_isFetching) {
      _pendingFetchMutations.add(() => _applyOrderCancelled(event.orderId));
    }
    final hasMatch =
        _dineInOrders.any((t) => _matchesTicketOrOrder(t as Map<String, dynamic>, 0, event.orderId)) ||
        _quickSaleOrders.any((t) => _matchesTicketOrOrder(t as Map<String, dynamic>, 0, event.orderId));
    if (!hasMatch) return;
    setState(() => _applyOrderCancelled(event.orderId));
  }

  static String _dedupKey(Map<String, dynamic> ticket) {
    if (_isDeliveryTicket(ticket)) {
      final dId = AppConstants.parseInt(ticket['delivery_order_id']);
      if (dId > 0) return 'del:$dId';
      final tId = AppConstants.parseInt(ticket['ticket_id']);
      return tId > 0 ? 'tkt:$tId' : 'hash:${ticket.hashCode}';
    }
    final oId = AppConstants.parseInt(ticket['order_id']);
    if (oId > 0) return 'ord:$oId';
    final tId = AppConstants.parseInt(ticket['ticket_id']);
    return tId > 0 ? 'tkt:$tId' : 'hash:${ticket.hashCode}';
  }

  void _rebuildSplitListsFromMap() {
    final dineInList = <dynamic>[];
    final qsList = <dynamic>[];
    final deliveryList = <dynamic>[];
    for (final t in _ticketsByKey.values) {
      final orderType = t['order_type']?.toString().toLowerCase() ?? 'quicksale';
      if (orderType == 'dinein') {
        dineInList.add(t);
      } else if (_isDeliveryTicket(t)) {
        deliveryList.add(t);
      } else {
        qsList.add(t);
      }
    }
    _sortTicketList(dineInList);
    _sortTicketList(qsList);
    _sortTicketList(deliveryList);
    _dineInOrders = dineInList;
    _quickSaleOrders = qsList;
    _deliveryOrders = deliveryList;
  }

  /// Loads Page 1 of non-closed kitchen tickets using server-side pagination (50 cards/page).
  Future<void> _fetchAllOrders({bool showSpinner = true}) async {
    final seq = ++_fetchSeq;
    _isFetching = true;
    _pendingFetchMutations.clear();
    if (showSpinner) setState(() => _isLoading = true);

    try {
      final currentBiz = await SettingsService.resolveCurrentBusinessId();
      final currentLoc = await AuthService.instance.getLocationId();
      _currentBusinessId = currentBiz.trim();
      _currentLocationId = (currentLoc != null && currentLoc > 0) ? currentLoc : null;

      final res = await OrderService.instance.getKitchenTickets(
        businessId: currentBiz,
        page: 1,
        limit: _pageSize,
      );

      if (!mounted || seq != _fetchSeq) return;

      final allTickets = res['success'] == true
          ? (res['tickets'] as List<dynamic>? ?? [])
          : <dynamic>[];

      final replay = List<void Function()>.from(_pendingFetchMutations);
      _pendingFetchMutations.clear();
      _ticketsByKey.clear();
      for (final raw in allTickets) {
        if (raw is! Map) continue;
        final ticket = Map<String, dynamic>.from(raw);
        _ticketsByKey[_dedupKey(ticket)] = ticket;
      }

      final counts = res['counts'] is Map ? Map<String, dynamic>.from(res['counts'] as Map) : const {};
      final hasMore = res['has_more'] == true;

      setState(() {
        _currentPage = 1;
        _hasMore = hasMore;
        _isLoadingMore = false;
        _rebuildSplitListsFromMap();
        for (final mut in replay) {
          mut();
        }
        _serverDineInCount = counts.containsKey('dine_in')
            ? AppConstants.parseInt(counts['dine_in'])
            : _dineInOrders.length;
        _serverQuickSaleCount = counts.containsKey('quick_sale')
            ? AppConstants.parseInt(counts['quick_sale'])
            : _quickSaleOrders.length;
        _serverDeliveryCount = counts.containsKey('delivery')
            ? AppConstants.parseInt(counts['delivery'])
            : _deliveryOrders.length;
        _serverTotalCount = counts.containsKey('total')
            ? AppConstants.parseInt(counts['total'])
            : _ticketsByKey.length;
        _isLoading = false;
      });
    } catch (_) {
      if (mounted && seq == _fetchSeq) setState(() => _isLoading = false);
    } finally {
      if (seq == _fetchSeq) {
        _isFetching = false;
        _pendingFetchMutations.clear();
        if (_queuedRefetch && mounted) {
          _queuedRefetch = false;
          unawaited(_fetchAllOrders(showSpinner: false));
        }
      }
    }
  }

  Future<void> _loadNextPage() async {
    if (_isLoadingMore || !_hasMore || _isFetching) return;
    final seq = _fetchSeq;
    final nextPage = _currentPage + 1;
    setState(() => _isLoadingMore = true);

    try {
      final currentBiz = _currentBusinessId.isNotEmpty
          ? _currentBusinessId
          : await SettingsService.resolveCurrentBusinessId();
      final res = await OrderService.instance.getKitchenTickets(
        businessId: currentBiz,
        page: nextPage,
        limit: _pageSize,
      );
      if (!mounted || seq != _fetchSeq) return;
      final moreTickets = res['success'] == true
          ? (res['tickets'] as List<dynamic>? ?? [])
          : <dynamic>[];
      for (final raw in moreTickets) {
        if (raw is! Map) continue;
        final ticket = Map<String, dynamic>.from(raw);
        final key = _dedupKey(ticket);
        _ticketsByKey.putIfAbsent(key, () => ticket);
      }
      setState(() {
        _currentPage = nextPage;
        _hasMore = res['has_more'] == true;
        _isLoadingMore = false;
        _rebuildSplitListsFromMap();
      });
    } catch (_) {
      if (mounted && seq == _fetchSeq) setState(() => _isLoadingMore = false);
    }
  }

  /// Combine Dine In, Quick Sale, and Delivery orders without duplicates, newest first
  List<dynamic> get _bothOrders {
    final seenIds = <int>{};
    final seenOrderIds = <int>{};
    final seenDeliveryIds = <int>{};
    final combined = <dynamic>[];

    for (final order in [..._dineInOrders, ..._quickSaleOrders, ..._deliveryOrders]) {
      final tMap = order as Map<String, dynamic>;
      final tId = AppConstants.parseInt(tMap['ticket_id']);
      final oId = AppConstants.parseInt(tMap['order_id']);
      final dId = AppConstants.parseInt(tMap['delivery_order_id']);
      if (tId != 0 && !seenIds.add(tId)) continue;
      if (dId > 0) {
        if (!seenDeliveryIds.add(dId)) continue;
      } else if (oId > 0 && !seenOrderIds.add(oId)) {
        continue;
      }
      combined.add(order);
    }

    _sortTicketList(combined);
    return combined;
  }

  List<dynamic> _ordersForCurrentTab(List<dynamic> bothOrders) {
    switch (_activeTab) {
      case KitchenModeTab.dineIn:
        return _dineInOrders;
      case KitchenModeTab.quickSale:
        return _quickSaleOrders;
      case KitchenModeTab.delivery:
        return _deliveryOrders;
      case KitchenModeTab.both:
        return bothOrders;
    }
  }

  void _finishBusy(int ticketId) {
    _busyIds.remove(ticketId);
  }

  // ── ACTIONS ──────────────────────────────────────────────────

  /// Marks a kitchen ticket as Ready.
  /// Transitions ticket: KitchenIn → Ready.
  Future<void> _markTicketReady(Map<String, dynamic> ticket) async {
    final ticketId = AppConstants.parseInt(ticket['ticket_id']);
    if (ticketId == 0) {
      _showSnackBar('Ticket ID missing. Try refreshing.', isError: true);
      return;
    }
    if (_busyIds.contains(ticketId)) return;
    setState(() => _busyIds.add(ticketId));

    // Optimistic status update in place
    setState(() {
      final dIdx = _dineInOrders.indexWhere(
        (t) => AppConstants.parseInt((t as Map<String, dynamic>)['ticket_id']) == ticketId,
      );
      if (dIdx >= 0) {
        (_dineInOrders[dIdx] as Map<String, dynamic>)['kitchen_ticket_status'] = 'Ready';
      }
      final qIdx = _quickSaleOrders.indexWhere(
        (t) => AppConstants.parseInt((t as Map<String, dynamic>)['ticket_id']) == ticketId,
      );
      if (qIdx >= 0) {
        (_quickSaleOrders[qIdx] as Map<String, dynamic>)['kitchen_ticket_status'] = 'Ready';
      }
      final delIdx = _deliveryOrders.indexWhere(
        (t) => AppConstants.parseInt((t as Map<String, dynamic>)['ticket_id']) == ticketId,
      );
      if (delIdx >= 0) {
        (_deliveryOrders[delIdx] as Map<String, dynamic>)['kitchen_ticket_status'] = 'Ready';
      }
    });

    final bizId = ticket['business_id']?.toString();
    final res = await OrderService.instance.markTicketReady(ticketId, businessId: bizId);
    if (!mounted) return;

    if (res['success'] != true) {
      // Roll back
      setState(() {
        final dIdx = _dineInOrders.indexWhere(
          (t) => AppConstants.parseInt((t as Map<String, dynamic>)['ticket_id']) == ticketId,
        );
        if (dIdx >= 0) {
          (_dineInOrders[dIdx] as Map<String, dynamic>)['kitchen_ticket_status'] = 'KitchenIn';
        }
        final qIdx = _quickSaleOrders.indexWhere(
          (t) => AppConstants.parseInt((t as Map<String, dynamic>)['ticket_id']) == ticketId,
        );
        if (qIdx >= 0) {
          (_quickSaleOrders[qIdx] as Map<String, dynamic>)['kitchen_ticket_status'] = 'KitchenIn';
        }
        final delIdx = _deliveryOrders.indexWhere(
          (t) => AppConstants.parseInt((t as Map<String, dynamic>)['ticket_id']) == ticketId,
        );
        if (delIdx >= 0) {
          (_deliveryOrders[delIdx] as Map<String, dynamic>)['kitchen_ticket_status'] = 'KitchenIn';
        }
        _busyIds.remove(ticketId);
      });
      _showSnackBar(res['message'] as String? ?? 'Failed to mark as ready.', isError: true);
    } else {
      setState(() => _busyIds.remove(ticketId));
      _showSnackBar('Ticket marked as ready — now visible in ODS.');
      _finishBusy(ticketId);
    }
  }

  /// Closes a kitchen ticket (Ready → Closed).
  /// Removes the ticket from Kitchen Mode & ODS without modifying POS order status.
  Future<void> _closeTicket(Map<String, dynamic> ticket) async {
    final ticketId = AppConstants.parseInt(ticket['ticket_id']);
    if (ticketId == 0) return;
    if (_busyIds.contains(ticketId)) return;
    setState(() => _busyIds.add(ticketId));

    // Optimistic removal from the board.
    setState(() {
      _ticketsByKey.removeWhere(
        (_, t) => AppConstants.parseInt(t['ticket_id']) == ticketId,
      );
      _dineInOrders.removeWhere(
        (t) => AppConstants.parseInt((t as Map<String, dynamic>)['ticket_id']) == ticketId,
      );
      _quickSaleOrders.removeWhere(
        (t) => AppConstants.parseInt((t as Map<String, dynamic>)['ticket_id']) == ticketId,
      );
      _deliveryOrders.removeWhere(
        (t) => AppConstants.parseInt((t as Map<String, dynamic>)['ticket_id']) == ticketId,
      );
    });

    final bizId = ticket['business_id']?.toString();
    final res = await OrderService.instance.closeTicket(ticketId, businessId: bizId);
    if (!mounted) return;

    if (res['success'] != true) {
      // Roll back
      final orderType = ticket['order_type'] as String? ?? '';
      setState(() {
        _ticketsByKey[_dedupKey(ticket)] = ticket;
        if (orderType == 'DineIn') {
          _dineInOrders.insert(0, ticket);
        } else if (_isDeliveryTicket(ticket)) {
          _deliveryOrders.insert(0, ticket);
        } else {
          _quickSaleOrders.insert(0, ticket);
        }
        _busyIds.remove(ticketId);
      });
      _showSnackBar(res['message'] as String? ?? 'Failed to close ticket.', isError: true);
    } else {
      setState(() => _busyIds.remove(ticketId));
      _showSnackBar('Kitchen ticket closed.');
      _finishBusy(ticketId);
    }
  }

  void _showSnackBar(String message, {bool isError = false}) {
    if (!mounted) return;
    if (isError &&
        ApiErrorToaster.showIfStandardFailure(context, message: message)) {
      return;
    }
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content:         Text(message, style: GoogleFonts.inter(color: Colors.white).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil'])),
        backgroundColor: isError ? AppConstants.posRed : AppConstants.posGreen,
        behavior:        SnackBarBehavior.floating,
        shape:           RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
        margin:          const EdgeInsets.all(16),
        duration:        const Duration(seconds: 2),
      ),
    );
  }

  String _formatTime(String? rawTime) {
    if (rawTime == null || rawTime.isEmpty) return 'â€”';
    try {
      final dt    = DateTime.parse(rawTime).toLocal();
      final hour  = dt.hour.toString().padLeft(2, '0');
      final min   = dt.minute.toString().padLeft(2, '0');
      final day   = dt.day.toString().padLeft(2, '0');
      final month = dt.month.toString().padLeft(2, '0');
      return '$day/$month  $hour:$min';
    } catch (_) {
      return rawTime.substring(0, rawTime.length > 16 ? 16 : rawTime.length);
    }
  }

  // â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•
  //  BUILD
  // â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•

  @override
  Widget build(BuildContext context) {
    final bothOrders = _bothOrders;
    final activeOrders = _ordersForCurrentTab(bothOrders);

    return Scaffold(
      backgroundColor: AppConstants.posBackground,
      body: SafeArea(
        child: Column(
          children: [
            _buildTopBar(bothCount: bothOrders.length),
            Expanded(
              child: _isLoading
                  ? const Center(
                      child: CircularProgressIndicator(color: AppConstants.posGreen),
                    )
                  : activeOrders.isEmpty
                      ? _buildEmptyState()
                      : RefreshIndicator(
                          onRefresh: () => _fetchAllOrders(showSpinner: false),
                          color: AppConstants.posGreen,
                          child: _buildOrderList(activeOrders),
                        ),
            ),
            if (_hasMore || _isLoadingMore)
              Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                decoration: const BoxDecoration(
                  color: Colors.white,
                  border: Border(top: BorderSide(color: Color(0xFFE5E7EB))),
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    if (_isLoadingMore) ...[
                      const SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(strokeWidth: 2, color: AppConstants.posGreen),
                      ),
                      const SizedBox(width: 8),
                      Text('Loading more tickets...', style: GoogleFonts.inter(fontSize: 12, fontWeight: FontWeight.w600).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil'])),
                    ] else
                      TextButton.icon(
                        onPressed: _loadNextPage,
                        icon: const Icon(Icons.expand_more_rounded, size: 18, color: AppConstants.posGreen),
                        label: Text(
                          'Load More Tickets (${activeOrders.length} shown)',
                          style: GoogleFonts.inter(fontSize: 12.5, fontWeight: FontWeight.w700, color: AppConstants.posGreen).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                        ),
                      ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }

  // â”€â”€ TOP BAR â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€

  Widget _buildTopBar({required int bothCount}) {
    final dineInCount    = _hasMore && _serverDineInCount > _dineInOrders.length ? _serverDineInCount : _dineInOrders.length;
    final quickSaleCount = _hasMore && _serverQuickSaleCount > _quickSaleOrders.length ? _serverQuickSaleCount : _quickSaleOrders.length;
    final deliveryCount  = _hasMore && _serverDeliveryCount > _deliveryOrders.length ? _serverDeliveryCount : _deliveryOrders.length;
    final effectiveBothCount = _hasMore && _serverTotalCount > bothCount ? _serverTotalCount : bothCount;

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      decoration: const BoxDecoration(
        color: Colors.white,
        border: Border(bottom: BorderSide(color: Color(0xFFE5E7EB))),
        boxShadow: [
          BoxShadow(
            color: Color(0x0A000000),
            blurRadius: 6,
            offset: Offset(0, 2),
          ),
        ],
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final exitBtn = OutlinedButton.icon(
            onPressed: () => Navigator.of(context).pop(),
            icon: const Icon(Icons.fullscreen_exit_rounded, size: 20, color: AppConstants.posTextDark),
            label: Text(
              'Exit Kitchen Mode',
              style: GoogleFonts.inter(
                fontSize: 13,
                fontWeight: FontWeight.w700,
                color: AppConstants.posTextDark,
              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
            ),
            style: OutlinedButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
              side: const BorderSide(color: Color(0xFFE5E7EB)),
              backgroundColor: const Color(0xFFF9FAFB),
            ),
          );

          final brandBadge = Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            decoration: BoxDecoration(
              color: const Color(0xFFFFF7ED),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.soup_kitchen_rounded, size: 20, color: Color(0xFFF59E0B)),
                const SizedBox(width: 6),
                Text(
                  'Kitchen Mode',
                  style: GoogleFonts.inter(
                    fontSize: 16,
                    fontWeight: FontWeight.w800,
                    color: AppConstants.posTextDark,
                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                ),
              ],
            ),
          );

          final centerTabs = Container(
            padding: const EdgeInsets.all(4),
            decoration: BoxDecoration(
              color: const Color(0xFFF3F4F6),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                _buildTabButton(
                  tab: KitchenModeTab.dineIn,
                  label: 'Dine In',
                  count: dineInCount,
                  icon: Icons.table_restaurant_rounded,
                  activeColor: _kDineInAccent,
                ),
                const SizedBox(width: 4),
                _buildTabButton(
                  tab: KitchenModeTab.quickSale,
                  label: 'Quick Sale',
                  count: quickSaleCount,
                  icon: Icons.shopping_bag_rounded,
                  activeColor: _kPendingAccent,
                ),
                const SizedBox(width: 4),
                _buildTabButton(
                  tab: KitchenModeTab.delivery,
                  label: 'Delivery',
                  count: deliveryCount,
                  icon: Icons.delivery_dining_rounded,
                  activeColor: _kDeliveryAccent,
                ),
                const SizedBox(width: 4),
                _buildTabButton(
                  tab: KitchenModeTab.both,
                  label: 'Both',
                  count: effectiveBothCount,
                  icon: Icons.auto_awesome_mosaic_rounded,
                  activeColor: AppConstants.posGreen,
                ),
              ],
            ),
          );

          final liveIndicator = Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            decoration: BoxDecoration(
              color: AppConstants.posGreenLight,
              borderRadius: BorderRadius.circular(20),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 8,
                  height: 8,
                  decoration: const BoxDecoration(
                    color: AppConstants.posGreen,
                    shape: BoxShape.circle,
                  ),
                ),
                const SizedBox(width: 6),
                Text(
                  'Live KDS',
                  style: GoogleFonts.inter(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: AppConstants.posGreen,
                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                ),
              ],
            ),
          );

          final refreshBtn = IconButton(
            onPressed: () => _fetchAllOrders(),
            tooltip: 'Refresh orders',
            icon: const Icon(Icons.refresh_rounded, color: AppConstants.posGreen),
            style: IconButton.styleFrom(
              backgroundColor: Colors.white,
              side: const BorderSide(color: Color(0xFFE5E7EB)),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
            ),
          );

          return SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: ConstrainedBox(
              constraints: BoxConstraints(minWidth: constraints.maxWidth),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      exitBtn,
                      const SizedBox(width: 14),
                      brandBadge,
                    ],
                  ),
                  const SizedBox(width: 16),
                  centerTabs,
                  const SizedBox(width: 16),
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      liveIndicator,
                      const SizedBox(width: 10),
                      refreshBtn,
                    ],
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildTabButton({
    required KitchenModeTab tab,
    required String label,
    required int count,
    required IconData icon,
    required Color activeColor,
  }) {
    final isSelected = _activeTab == tab;

    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: () => setState(() => _activeTab = tab),
        borderRadius: BorderRadius.circular(9),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          decoration: BoxDecoration(
            color: isSelected ? Colors.white : Colors.transparent,
            borderRadius: BorderRadius.circular(9),
            boxShadow: isSelected
                ? [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.06),
                      blurRadius: 4,
                      offset: const Offset(0, 2),
                    ),
                  ]
                : null,
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                icon,
                size: 16,
                color: isSelected ? activeColor : AppConstants.posTextMedium,
              ),
              const SizedBox(width: 6),
              Text(
                label,
                style: GoogleFonts.inter(
                  fontSize: 13,
                  fontWeight: isSelected ? FontWeight.w800 : FontWeight.w600,
                  color: isSelected ? AppConstants.posTextDark : AppConstants.posTextMedium,
                ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
              ),
              const SizedBox(width: 6),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                decoration: BoxDecoration(
                  color: isSelected
                      ? activeColor.withValues(alpha: 0.14)
                      : const Color(0xFFE5E7EB),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text(
                  '$count',
                  style: GoogleFonts.inter(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    color: isSelected ? activeColor : AppConstants.posTextMedium,
                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  // â”€â”€ EMPTY STATE â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€

  Widget _buildEmptyState() {
    String tabTitle = 'No Kitchen Orders';
    String tabSubtitle = 'All caught up! New orders sent to the kitchen will appear here in real-time.';
    Color badgeColor = const Color(0xFFFFF7ED);
    IconData badgeIcon = Icons.kitchen_rounded;
    Color iconColor = const Color(0xFFF59E0B);

    if (_activeTab == KitchenModeTab.dineIn) {
      tabTitle = 'No Dine-In Orders';
      tabSubtitle = 'No active Dine-In orders in the kitchen.';
      badgeColor = _kDineInBg;
      badgeIcon = Icons.table_restaurant_rounded;
      iconColor = _kDineInAccent;
    } else if (_activeTab == KitchenModeTab.quickSale) {
      tabTitle = 'No Quick Sale Tickets';
      tabSubtitle = 'No pending or active Quick Sale tickets in the kitchen.';
      badgeColor = _kPendingBg;
      badgeIcon = Icons.shopping_bag_rounded;
      iconColor = _kPendingAccent;
    } else if (_activeTab == KitchenModeTab.delivery) {
      tabTitle = 'No Delivery Tickets';
      tabSubtitle = 'No active Food Delivery orders in the kitchen right now.';
      badgeColor = _kDeliveryBg;
      badgeIcon = Icons.delivery_dining_rounded;
      iconColor = _kDeliveryAccent;
    }

    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 84,
            height: 84,
            decoration: BoxDecoration(
              color: badgeColor,
              borderRadius: BorderRadius.circular(22),
            ),
            child: Icon(badgeIcon, size: 42, color: iconColor),
          ),
          const SizedBox(height: 18),
          Text(
            tabTitle,
            style: GoogleFonts.inter(
              fontSize: 20,
              fontWeight: FontWeight.w800,
              color: AppConstants.posTextDark,
            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
          ),
          const SizedBox(height: 8),
          Text(
            tabSubtitle,
            textAlign: TextAlign.center,
            style: GoogleFonts.inter(
              fontSize: 14,
              color: AppConstants.posTextLight,
              height: 1.5,
            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
          ),
          const SizedBox(height: 24),
          OutlinedButton.icon(
            onPressed: () => _fetchAllOrders(),
            icon: const Icon(Icons.refresh_rounded, color: AppConstants.posGreen),
            label: Text(
              'Refresh',
              style: GoogleFonts.inter(
                color: AppConstants.posGreen,
                fontWeight: FontWeight.w700,
              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
            ),
            style: OutlinedButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
              side: const BorderSide(color: AppConstants.posGreen),
            ),
          ),
        ],
      ),
    );
  }

  // ── ORDER LIST ────────────────────────────────────────────────────────────

  Widget _buildOrderList(List<dynamic> orders) {
    if (_orientation == 'Horizontal') {
      return _buildHorizontalOrderList(orders);
    }
    return _buildVerticalOrderList(orders);
  }

  ValueKey<String> _ticketKey(Map<String, dynamic> ticket, {String prefix = 'kds'}) {
    final tId = AppConstants.parseInt(ticket['ticket_id']);
    final oId = AppConstants.parseInt(ticket['order_id']);
    return ValueKey<String>('${prefix}_${tId}_$oId');
  }

  Widget _buildVerticalOrderList(List<dynamic> orders) {
    if (_gridColumns <= 1) {
      return ListView.builder(
        key: PageStorageKey<String>('kds_vlist_${_activeTab.name}_1'),
        controller: _verticalScrollCtrl,
        padding: const EdgeInsets.all(20),
        itemCount: orders.length,
        itemBuilder: (_, i) {
          final t = orders[i] as Map<String, dynamic>;
          return KeyedSubtree(
            key: _ticketKey(t, prefix: 'kds_row'),
            child: _buildUnifiedCard(t),
          );
        },
      );
    }

    final rowCount = (orders.length / _gridColumns).ceil();
    return ListView.builder(
      key: PageStorageKey<String>('kds_vlist_${_activeTab.name}_$_gridColumns'),
      controller: _verticalScrollCtrl,
      padding: const EdgeInsets.all(20),
      itemCount: rowCount,
      itemBuilder: (context, rowIndex) {
        final startIndex = rowIndex * _gridColumns;
        return Padding(
          padding: const EdgeInsets.only(bottom: 16),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: List.generate(_gridColumns, (colIndex) {
              final itemIndex = startIndex + colIndex;
              if (itemIndex < orders.length) {
                final t = orders[itemIndex] as Map<String, dynamic>;
                return Expanded(
                  key: _ticketKey(t, prefix: 'kds_grid'),
                  child: Padding(
                    padding: EdgeInsets.only(
                      left: colIndex == 0 ? 0 : 8,
                      right: colIndex == _gridColumns - 1 ? 0 : 8,
                    ),
                    child: _buildUnifiedCard(
                      t,
                      isGridCard: true,
                    ),
                  ),
                );
              } else {
                return const Expanded(child: SizedBox());
              }
            }),
          ),
        );
      },
    );
  }

  Widget _buildHorizontalOrderList(List<dynamic> orders) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final totalWidth = constraints.maxWidth;
        final colCount = _gridColumns.clamp(1, 3);
        const spacing = 16.0;
        const totalHorizontalPadding = 40.0;
        final availableWidth = totalWidth - totalHorizontalPadding - ((colCount - 1) * spacing);
        final dynamicWidth = (availableWidth / colCount).clamp(320.0, 800.0);

        return ListView.builder(
          key: PageStorageKey<String>('kds_hlist_${_activeTab.name}_$_gridColumns'),
          controller: _horizontalScrollCtrl,
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.all(20),
          itemCount: orders.length,
          itemBuilder: (context, index) {
            final t = orders[index] as Map<String, dynamic>;
            return Container(
              key: _ticketKey(t, prefix: 'kds_hcard'),
              width: dynamicWidth,
              margin: EdgeInsets.only(
                right: index == orders.length - 1 ? 0 : spacing,
              ),
              child: SingleChildScrollView(
                child: _buildUnifiedCard(
                  t,
                  isGridCard: true,
                ),
              ),
            );
          },
        );
      },
    );
  }

  // ── UNIFIED ORDER CARD ────────────────────────────────────────────────────

  Widget _buildUnifiedCard(Map<String, dynamic> ticket, {bool isGridCard = false}) {
    // Dine-In, Quick Sale, and Food Delivery tickets are rendered from kitchen_tickets.
    final orderType = ticket['order_type'] as String? ?? 'DineIn';
    final isDineIn = orderType.toLowerCase() == 'dinein';

    if (isDineIn) {
      return _buildDineInCard(ticket, isGridCard: isGridCard);
    } else if (_isDeliveryTicket(ticket)) {
      return _buildDeliveryCard(ticket, isGridCard: isGridCard);
    } else {
      return _buildQuickSaleCard(ticket, isGridCard: isGridCard);
    }
  }

  // ── DINE IN CARD ──────────────────────────────────────────────

  Widget _buildDineInCard(Map<String, dynamic> ticket, {bool isGridCard = false}) {
    final items      = ticket['items']        as List<dynamic>? ?? [];
    if (items.isEmpty) return const SizedBox.shrink();

    final ticketId   = AppConstants.parseInt(ticket['ticket_id']);
    final orderNum   = ticket['order_number'] as String? ?? 'ORD-0000';
    final tableName  = ticket['table_name']   as String? ?? '—';
    final terminal   = ticket['terminal_name'] as String?;
    final orderSource = ticket['order_source'] as String?;
    final grandTotal = AppConstants.parseDouble(ticket['grand_total']);
    final createdAt  = ticket['created_at']   as String?;
    final isCompleting = _busyIds.contains(ticketId);

    final ticketStatus = ticket['kitchen_ticket_status'] as String? ?? 'KitchenIn';
    final isReady      = ticketStatus == 'Ready';

    // Elapsed time calculation
    String elapsed = '';
    int elapsedMinutes = 0;
    if (createdAt != null) {
      try {
        final created = DateTime.parse(createdAt).toLocal();
        final diff    = DateTime.now().difference(created);
        elapsedMinutes = diff.inMinutes < 0 ? 0 : diff.inMinutes;
        if (elapsedMinutes < 60) {
          elapsed = '$elapsedMinutes min ago';
        } else {
          elapsed = '${elapsedMinutes ~/ 60}h ${elapsedMinutes % 60}m ago';
        }
      } catch (_) {}
    }

    final isOverdue = !isReady && elapsedMinutes >= 15;
    final accent    = isReady ? _kReadyAccent : (isOverdue ? AppConstants.posRed : _kKitchenAccent);
    final bg        = isReady ? _kReadyBg     : (isOverdue ? const Color(0xFFFFF1F2) : _kKitchenBg);
    final border    = isReady ? _kReadyBorder : (isOverdue ? const Color(0xFFFCA5A5) : _kKitchenBorder);
    final deep      = isReady ? _kReadyDeep   : (isOverdue ? const Color(0xFFBE123C) : _kKitchenDeep);

    return Container(
      key: _ticketKey(ticket, prefix: 'dinein'),
      margin: EdgeInsets.only(bottom: isGridCard ? 0 : 16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: border,
          width: 1.5,
        ),
        boxShadow: [
          BoxShadow(
            color: accent.withValues(alpha: 0.08),
            blurRadius: 12,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Card Header
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            decoration: BoxDecoration(
              color: bg,
              borderRadius: const BorderRadius.vertical(top: Radius.circular(14)),
            ),
            child: Row(
              children: [
                // Status Badge
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  decoration: BoxDecoration(
                    color: accent,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        isReady ? Icons.check_circle_rounded : Icons.kitchen_rounded,
                        size: 14,
                        color: Colors.white,
                      ),
                      const SizedBox(width: 4),
                      Text(
                        isReady ? 'Ready' : 'Kitchen In',
                        style: GoogleFonts.inter(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: Colors.white,
                        ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 10),

                // Order Number
                Expanded(
                  child: Text(
                    orderNum,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: GoogleFonts.inter(
                      fontSize: 14,
                      fontWeight: FontWeight.w800,
                      color: AppConstants.posTextDark,
                    ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                  ),
                ),

                // Elapsed time badge
                if (elapsed.isNotEmpty)
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                    decoration: BoxDecoration(
                      color: isReady ? _kReadyBorder : (isOverdue ? const Color(0xFFFFE4E6) : const Color(0xFFFFE0A3)),
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Text(
                      elapsed,
                      style: GoogleFonts.inter(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        color: deep,
                      ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                    ),
                  ),
              ],
            ),
          ),

          // Card Body
          Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Channel + Floor & Table row
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    _infoChip(Icons.table_restaurant_rounded, 'Dine In', _kDineInBg, _kDineInAccent),
                    _infoChip(Icons.table_bar_rounded, tableName, AppConstants.posGreenLight, AppConstants.posGreen),
                    if (orderSource == 'Smart Ordering' || terminal == 'Smart Ordering')
                      _infoChip(Icons.qr_code_2_rounded, 'Smart Ordering', _kPendingBg, _kPendingAccent),
                    Text(
                      _formatTime(createdAt),
                      style: GoogleFonts.inter(fontSize: 11.5, color: AppConstants.posTextLight).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                    ),
                  ],
                ),
                const SizedBox(height: 14),

                // Items List Header
                Text(
                  'Items (${items.length})',
                  style: GoogleFonts.inter(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: AppConstants.posTextDark,
                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                ),
                const SizedBox(height: 8),

                // Items list
                ...items.map((item) => _buildItemRow(item as Map<String, dynamic>, accent)),

                // Voided items (strikethrough + "Voided" label)
                ..._buildVoidedItemRows(ticket),

                const SizedBox(height: 14),
                const Divider(height: 1, color: Color(0xFFF3F4F6)),
                const SizedBox(height: 12),

                // Total row + Action button (Ready / Close Ticket)
                Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('Total Amount', style: GoogleFonts.inter(fontSize: 11.5, color: AppConstants.posTextMedium).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil'])),
                          FittedBox(
                            fit: BoxFit.scaleDown,
                            alignment: Alignment.centerLeft,
                            child: Text(
                              formatCurrency(grandTotal),
                              style: GoogleFonts.inter(fontSize: 19, fontWeight: FontWeight.w800, color: AppConstants.posGreen).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    isCompleting
                        ? SizedBox(
                            width: 120,
                            height: 42,
                            child: Center(
                              child: CircularProgressIndicator(color: accent, strokeWidth: 2.5),
                            ),
                          )
                        : (isReady
                            ? ElevatedButton.icon(
                                onPressed: () => _closeTicket(ticket),
                                icon: const Icon(Icons.close_rounded, size: 16, color: Colors.white),
                                label: Text(
                                  'Close Ticket',
                                  style: GoogleFonts.inter(fontSize: 12.5, fontWeight: FontWeight.w700, color: Colors.white).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                ),
                                style: ElevatedButton.styleFrom(
                                  backgroundColor: const Color(0xFFEF4444),
                                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
                                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                                  elevation: 0,
                                ),
                              )
                            : ElevatedButton.icon(
                                onPressed: () => _markTicketReady(ticket),
                                icon: const Icon(Icons.check_rounded, size: 16, color: Colors.white),
                                label: Text(
                                  'Ready',
                                  style: GoogleFonts.inter(fontSize: 12.5, fontWeight: FontWeight.w700, color: Colors.white).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                ),
                                style: ElevatedButton.styleFrom(
                                  backgroundColor: _kKitchenAccent,
                                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
                                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                                  elevation: 0,
                                ),
                              )),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  // ── FOOD DELIVERY CARD ────────────────────────────────────────

  Widget _buildDeliveryCard(Map<String, dynamic> ticket, {bool isGridCard = false}) {
    final items = ticket['items'] as List<dynamic>? ?? [];
    if (items.isEmpty) return const SizedBox.shrink();

    final ticketId = AppConstants.parseInt(ticket['ticket_id']);
    final orderNum = ticket['order_number'] as String? ?? 'DEL-0000';
    final customer = ticket['customer_name']?.toString().trim();
    final customerPhone = ticket['customer_phone']?.toString().trim();
    final deliveryAddr = ticket['delivery_address']?.toString().trim();
    final partnerName = ticket['partner_name']?.toString().trim();
    final orderNotes = ticket['notes']?.toString().trim();
    final grandTotal = AppConstants.parseDouble(ticket['grand_total']);
    final createdAt = ticket['created_at'] as String?;
    final isBusy = _busyIds.contains(ticketId);

    final ticketStatus = ticket['kitchen_ticket_status'] as String? ?? 'KitchenIn';
    final isReady = ticketStatus == 'Ready';
    final accent = isReady ? _kReadyAccent : _kKitchenAccent;
    final bg = isReady ? _kReadyBg : _kKitchenBg;
    final border = isReady ? _kReadyBorder : _kKitchenBorder;
    final deep = isReady ? _kReadyDeep : _kKitchenDeep;

    String elapsed = '';
    if (createdAt != null) {
      try {
        final created = DateTime.parse(createdAt).toLocal();
        final diff = DateTime.now().difference(created);
        final mins = diff.inMinutes < 0 ? 0 : diff.inMinutes;
        if (mins < 60) {
          elapsed = '$mins min ago';
        } else {
          elapsed = '${mins ~/ 60}h ${mins % 60}m ago';
        }
      } catch (_) {}
    }

    return Container(
      key: _ticketKey(ticket, prefix: 'delivery'),
      margin: EdgeInsets.only(bottom: isGridCard ? 0 : 16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: border, width: 1.5),
        boxShadow: [
          BoxShadow(
            color: accent.withValues(alpha: 0.08),
            blurRadius: 12,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            decoration: BoxDecoration(
              color: bg,
              borderRadius: const BorderRadius.vertical(top: Radius.circular(14)),
            ),
            child: Row(
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  decoration: BoxDecoration(
                    color: accent,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        isReady ? Icons.check_circle_rounded : Icons.kitchen_rounded,
                        size: 14,
                        color: Colors.white,
                      ),
                      const SizedBox(width: 4),
                      Text(
                        isReady ? 'Ready' : 'Kitchen In',
                        style: GoogleFonts.inter(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: Colors.white,
                        ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    orderNum,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: GoogleFonts.inter(
                      fontSize: 14,
                      fontWeight: FontWeight.w800,
                      color: AppConstants.posTextDark,
                    ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                  ),
                ),
                if (elapsed.isNotEmpty)
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                    decoration: BoxDecoration(
                      color: border,
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Text(
                      elapsed,
                      style: GoogleFonts.inter(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        color: deep,
                      ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                    ),
                  ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    _infoChip(Icons.delivery_dining_rounded, 'Food Delivery', _kDeliveryBg, _kDeliveryAccent),
                    if (customer != null && customer.isNotEmpty)
                      _infoChip(
                        Icons.person_rounded,
                        customerPhone != null && customerPhone.isNotEmpty
                            ? '$customer · $customerPhone'
                            : customer,
                        const Color(0xFFEEF2FF),
                        const Color(0xFF4F46E5),
                      ),
                    if (partnerName != null && partnerName.isNotEmpty)
                      _infoChip(
                        Icons.two_wheeler_rounded,
                        'Rider: $partnerName',
                        const Color(0xFFF3E8FF),
                        const Color(0xFF7C3AED),
                      ),
                    Text(
                      _formatTime(createdAt),
                      style: GoogleFonts.inter(fontSize: 11.5, color: AppConstants.posTextLight).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                    ),
                  ],
                ),
                if (deliveryAddr != null && deliveryAddr.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Icon(Icons.location_on_outlined, size: 14, color: Color(0xFF64748B)),
                      const SizedBox(width: 4),
                      Expanded(
                        child: Text(
                          deliveryAddr,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: GoogleFonts.inter(
                            fontSize: 11.5,
                            color: AppConstants.posTextMedium,
                            fontWeight: FontWeight.w500,
                          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                        ),
                      ),
                    ],
                  ),
                ],
                if (orderNotes != null && orderNotes.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                    decoration: BoxDecoration(
                      color: const Color(0xFFFFFBEB),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: const Color(0xFFFDE68A)),
                    ),
                    child: Text(
                      'Note: $orderNotes',
                      style: GoogleFonts.inter(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                        color: const Color(0xFF92400E),
                      ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                    ),
                  ),
                ],
                const SizedBox(height: 14),
                Text(
                  'Items (${items.length})',
                  style: GoogleFonts.inter(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: AppConstants.posTextDark,
                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                ),
                const SizedBox(height: 8),
                ...items.map((item) => _buildItemRow(item as Map<String, dynamic>, _kDeliveryAccent)),
                ..._buildVoidedItemRows(ticket),
                const SizedBox(height: 14),
                const Divider(height: 1, color: Color(0xFFF3F4F6)),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Total Amount',
                            style: GoogleFonts.inter(fontSize: 11.5, color: AppConstants.posTextMedium).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                          ),
                          FittedBox(
                            fit: BoxFit.scaleDown,
                            alignment: Alignment.centerLeft,
                            child: Text(
                              formatCurrency(grandTotal),
                              style: GoogleFonts.inter(
                                fontSize: 19,
                                fontWeight: FontWeight.w800,
                                color: AppConstants.posGreen,
                              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    isBusy
                        ? SizedBox(
                            width: 120,
                            height: 42,
                            child: Center(
                              child: CircularProgressIndicator(color: accent, strokeWidth: 2.5),
                            ),
                          )
                        : (isReady
                            ? ElevatedButton.icon(
                                onPressed: () => _closeTicket(ticket),
                                icon: const Icon(Icons.close_rounded, size: 16, color: Colors.white),
                                label: Text(
                                  'Close Ticket',
                                  style: GoogleFonts.inter(
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w700,
                                    color: Colors.white,
                                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                ),
                                style: ElevatedButton.styleFrom(
                                  backgroundColor: const Color(0xFFEF4444),
                                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
                                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                                  elevation: 0,
                                ),
                              )
                            : ElevatedButton.icon(
                                onPressed: () => _markTicketReady(ticket),
                                icon: const Icon(Icons.check_rounded, size: 16, color: Colors.white),
                                label: Text(
                                  'Ready',
                                  style: GoogleFonts.inter(
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w700,
                                    color: Colors.white,
                                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                ),
                                style: ElevatedButton.styleFrom(
                                  backgroundColor: _kKitchenAccent,
                                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
                                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                                  elevation: 0,
                                ),
                              )),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  // ── QUICK SALE CARD ───────────────────────────────────────────

  Widget _buildQuickSaleCard(Map<String, dynamic> ticket, {bool isGridCard = false}) {
    final items      = ticket['items']        as List<dynamic>? ?? [];
    if (items.isEmpty) return const SizedBox.shrink();

    final ticketId   = AppConstants.parseInt(ticket['ticket_id']);
    final orderNum   = ticket['order_number'] as String? ?? 'ORD-0000';
    final customer   = ticket['customer_name'] as String?;
    final terminal   = ticket['terminal_name'] as String?;
    final grandTotal = AppConstants.parseDouble(ticket['grand_total']);
    final createdAt  = ticket['created_at']   as String?;
    final isBusy     = _busyIds.contains(ticketId);

    final ticketStatus = ticket['kitchen_ticket_status'] as String? ?? 'KitchenIn';
    final isReady      = ticketStatus == 'Ready';
    final accent       = isReady ? _kReadyAccent : _kKitchenAccent;
    final bg           = isReady ? _kReadyBg     : _kKitchenBg;
    final border       = isReady ? _kReadyBorder : _kKitchenBorder;
    final deep         = isReady ? _kReadyDeep   : _kKitchenDeep;

    String elapsed = '';
    if (createdAt != null) {
      try {
        final created = DateTime.parse(createdAt).toLocal();
        final diff    = DateTime.now().difference(created);
        final mins    = diff.inMinutes < 0 ? 0 : diff.inMinutes;
        if (mins < 60) {
          elapsed = '$mins min ago';
        } else {
          elapsed = '${mins ~/ 60}h ${mins % 60}m ago';
        }
      } catch (_) {}
    }

    return Container(
      key: _ticketKey(ticket, prefix: 'quicksale'),
      margin: EdgeInsets.only(bottom: isGridCard ? 0 : 16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: border, width: 1.5),
        boxShadow: [
          BoxShadow(
            color: accent.withValues(alpha: 0.08),
            blurRadius: 12,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Header
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            decoration: BoxDecoration(
              color: bg,
              borderRadius: const BorderRadius.vertical(top: Radius.circular(14)),
            ),
            child: Row(
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  decoration: BoxDecoration(
                    color: accent,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        isReady ? Icons.check_circle_rounded : Icons.kitchen_rounded,
                        size: 14,
                        color: Colors.white,
                      ),
                      const SizedBox(width: 4),
                      Text(
                        isReady ? 'Ready' : 'Kitchen In',
                        style: GoogleFonts.inter(fontSize: 12, fontWeight: FontWeight.w700, color: Colors.white).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    orderNum,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: GoogleFonts.inter(fontSize: 14, fontWeight: FontWeight.w800, color: AppConstants.posTextDark).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                  ),
                ),
                if (elapsed.isNotEmpty)
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                    decoration: BoxDecoration(color: border, borderRadius: BorderRadius.circular(6)),
                    child: Text(elapsed, style: GoogleFonts.inter(fontSize: 11, fontWeight: FontWeight.w600, color: deep).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil'])),
                  ),
              ],
            ),
          ),

          // Body
          Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    _infoChip(Icons.shopping_bag_rounded, 'Quick Sale', AppConstants.posGreenLight, AppConstants.posGreen),
                    if (customer != null && customer.isNotEmpty)
                      _infoChip(Icons.person_rounded, customer, const Color(0xFFEEF2FF), const Color(0xFF6366F1)),
                    if (terminal != null && terminal.isNotEmpty)
                      _infoChip(Icons.tablet_mac_rounded, terminal, _kPendingBg, _kPendingAccent),
                    Text(_formatTime(createdAt), style: GoogleFonts.inter(fontSize: 11.5, color: AppConstants.posTextLight).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil'])),
                  ],
                ),
                const SizedBox(height: 14),

                Text('Items (${items.length})', style: GoogleFonts.inter(fontSize: 13, fontWeight: FontWeight.w700, color: AppConstants.posTextDark).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil'])),
                const SizedBox(height: 8),
                ...items.map((item) => _buildItemRow(item as Map<String, dynamic>, accent)),

                // Voided items (strikethrough + "Voided" label)
                ..._buildVoidedItemRows(ticket),

                const SizedBox(height: 14),
                const Divider(height: 1, color: Color(0xFFF3F4F6)),
                const SizedBox(height: 12),

                Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('Total Amount', style: GoogleFonts.inter(fontSize: 11.5, color: AppConstants.posTextMedium).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil'])),
                          FittedBox(
                            fit: BoxFit.scaleDown,
                            alignment: Alignment.centerLeft,
                            child: Text(
                              formatCurrency(grandTotal),
                              style: GoogleFonts.inter(fontSize: 19, fontWeight: FontWeight.w800, color: AppConstants.posGreen).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    isBusy
                        ? SizedBox(
                            width: 120, height: 42,
                            child: Center(child: CircularProgressIndicator(color: accent, strokeWidth: 2.5)),
                          )
                        : (isReady
                            ? ElevatedButton.icon(
                                onPressed: () => _closeTicket(ticket),
                                icon: const Icon(Icons.close_rounded, size: 16, color: Colors.white),
                                label: Text('Close Ticket', style: GoogleFonts.inter(fontSize: 12.5, fontWeight: FontWeight.w700, color: Colors.white).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil'])),
                                style: ElevatedButton.styleFrom(
                                  backgroundColor: const Color(0xFFEF4444),
                                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
                                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                                  elevation: 0,
                                ),
                              )
                            : ElevatedButton.icon(
                                onPressed: () => _markTicketReady(ticket),
                                icon: const Icon(Icons.check_rounded, size: 16, color: Colors.white),
                                label: Text('Ready', style: GoogleFonts.inter(fontSize: 12.5, fontWeight: FontWeight.w700, color: Colors.white).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil'])),
                                style: ElevatedButton.styleFrom(
                                  backgroundColor: _kKitchenAccent,
                                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
                                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                                  elevation: 0,
                                ),
                              )),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// Build section for voided items under the VOIDED title with strikethrough formatting.
  List<Widget> _buildVoidedItemRows(Map<String, dynamic> ticket) {
    final voidItems = ticket['void_items'] as List<dynamic>? ?? [];
    if (voidItems.isEmpty) return const [];

    return [
      const SizedBox(height: 12),
      Container(
        width: double.infinity,
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: const Color(0xFFFEF2F2),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: const Color(0xFFFECACA)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(
                  Icons.remove_shopping_cart_rounded,
                  size: 14,
                  color: Color(0xFFEF4444),
                ),
                const SizedBox(width: 6),
                Text(
                  'VOIDED',
                  style: GoogleFonts.inter(
                    fontSize: 12,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 0.6,
                    color: const Color(0xFFEF4444),
                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                ),
              ],
            ),
            const SizedBox(height: 6),
            const Divider(height: 1, color: Color(0xFFFECACA)),
            const SizedBox(height: 6),
            ...voidItems.map((vi) {
              final item = vi as Map<String, dynamic>;
              final rawName = item['product_name'] as String? ?? 'Product';
              final mainName = rawName.split('\n').first;
              final subLines = ReceiptItem.buildOrderItemSubLines(item);
              final voidNotes = (item['notes'] ?? item['item_notes'])?.toString().trim() ?? '';
              final qty   = AppConstants.parseInt(item['quantity'], 1);
              final price = AppConstants.parseDouble(item['price']);
              final total = price * qty;

              return Padding(
                padding: const EdgeInsets.symmetric(vertical: 3),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Container(
                          margin: const EdgeInsets.only(top: 5),
                          width: 6,
                          height: 6,
                          decoration: const BoxDecoration(
                            shape: BoxShape.circle,
                            color: Color(0xFFEF4444),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            mainName,
                            softWrap: true,
                            style: GoogleFonts.inter(
                              fontSize: 13,
                              fontWeight: FontWeight.w700,
                              color: AppConstants.posTextLight,
                              decoration: TextDecoration.lineThrough,
                              decorationColor: const Color(0xFFEF4444),
                              decorationThickness: 2,
                            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Text(
                          '× $qty',
                          style: GoogleFonts.inter(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            color: AppConstants.posTextLight,
                            decoration: TextDecoration.lineThrough,
                            decorationColor: const Color(0xFFEF4444),
                            decorationThickness: 2,
                          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                        ),
                        const SizedBox(width: 8),
                        Text(
                          formatCurrency(total),
                          style: GoogleFonts.inter(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            color: AppConstants.posTextLight,
                            decoration: TextDecoration.lineThrough,
                            decorationColor: const Color(0xFFEF4444),
                            decorationThickness: 2,
                          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                        ),
                      ],
                    ),
                    if (subLines.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(left: 14, top: 2),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: subLines.map((line) {
                            return Text(
                              line,
                              softWrap: true,
                              style: GoogleFonts.inter(
                                fontSize: 11,
                                fontWeight: FontWeight.w600,
                                color: AppConstants.posTextLight,
                                decoration: TextDecoration.lineThrough,
                                decorationColor: const Color(0xFFEF4444),
                              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                            );
                          }).toList(),
                        ),
                      ),
                    if (voidNotes.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(left: 14, top: 3),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Padding(
                              padding: EdgeInsets.only(top: 1),
                              child: Icon(
                                Icons.sticky_note_2_rounded,
                                size: 12.5,
                                color: Color(0xFFEF4444),
                              ),
                            ),
                            const SizedBox(width: 4),
                            Flexible(
                              child: Text(
                                'Note: $voidNotes',
                                softWrap: true,
                                style: GoogleFonts.inter(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w600,
                                  fontStyle: FontStyle.italic,
                                  color: AppConstants.posTextLight,
                                  decoration: TextDecoration.lineThrough,
                                  decorationColor: const Color(0xFFEF4444),
                                ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                              ),
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
              );
            }),
          ],
        ),
      ),
    ];
  }

  Widget _buildItemRow(Map<String, dynamic> item, Color accent) {
    final rawName = item['product_name'] as String? ?? 'Product';
    final qty     = AppConstants.parseInt(item['quantity'], 1);
    final price   = AppConstants.parseDouble(item['price']);
    final total   = price * qty;

    final nameLines = rawName.split('\n');
    final mainName  = nameLines.first;
    final subLines  = ReceiptItem.buildOrderItemSubLines(item);
    final varLabel  = item['variation_label']?.toString().trim() ?? '';
    final itemNotes = (item['notes'] ?? item['item_notes'])?.toString().trim() ?? '';

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                margin: const EdgeInsets.only(top: 5),
                width: 6,
                height: 6,
                decoration: BoxDecoration(shape: BoxShape.circle, color: accent),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      mainName,
                      softWrap: true,
                      style: GoogleFonts.inter(
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                        color: AppConstants.posTextDark,
                      ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                    ),
                    if (varLabel.isNotEmpty && !mainName.contains(varLabel))
                      Padding(
                        padding: const EdgeInsets.only(top: 2),
                        child: Text(
                          varLabel,
                          style: GoogleFonts.inter(
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                            color: const Color(0xFF0369A1),
                          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Text(
                '× $qty',
                style: GoogleFonts.inter(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: AppConstants.posTextMedium,
                ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
              ),
              const SizedBox(width: 8),
              Text(
                formatCurrency(total),
                style: GoogleFonts.inter(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: AppConstants.posTextDark,
                ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
              ),
            ],
          ),
          if (subLines.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(left: 14, top: 2),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: subLines.map((line) {
                  final isCombo = line.trimLeft().startsWith('>');
                  final color = isCombo
                      ? const Color(0xFFD97706)
                      : const Color(0xFF8B5CF6);
                  return Text(
                    line,
                    softWrap: true,
                    style: GoogleFonts.inter(
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      color: color,
                    ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                  );
                }).toList(),
              ),
            ),
          if (itemNotes.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(left: 14, top: 4),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                decoration: BoxDecoration(
                  color: const Color(0xFFFFFBEB),
                  borderRadius: BorderRadius.circular(6),
                  border: Border.all(color: const Color(0xFFFCD34D)),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Padding(
                      padding: EdgeInsets.only(top: 1),
                      child: Icon(
                        Icons.sticky_note_2_rounded,
                        size: 13,
                        color: Color(0xFFD97706),
                      ),
                    ),
                    const SizedBox(width: 4),
                    Flexible(
                      child: Text(
                        'Note: $itemNotes',
                        softWrap: true,
                        style: GoogleFonts.inter(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          color: const Color(0xFF92400E),
                        ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                      ),
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _infoChip(IconData icon, String label, Color bg, Color fg) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(8)),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 13, color: fg),
          const SizedBox(width: 4),
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: GoogleFonts.inter(
              fontSize: 11.5,
              fontWeight: FontWeight.w600,
              color: fg,
            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
          ),
        ],
      ),
    );
  }
}
