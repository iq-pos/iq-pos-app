import 'dart:async';

import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import '../constants/app_constants.dart';
import '../services/app_mode_controller.dart';
import '../services/auth_service.dart';
import '../services/order_service.dart';
import '../services/settings_service.dart';
import '../services/socket_service.dart';
import '../widgets/api_error_toaster.dart';

// ══════════════════════════════════════════════════════
//  ODS — ORDER DISPLAY SYSTEM
//
//  Full-screen overlay showing the kitchen-ticket
//  lifecycle independently of POS order_status:
//
//    PREPARING  ← kitchen_ticket_status = KitchenIn
//    READY      ← kitchen_ticket_status = Ready
//
//  Kitchen staff click "Ready" to move a ticket from
//  Preparing to Ready, then "Close Ticket" to dismiss it.
//
//  The POS order lifecycle (Pending / KitchenIn /
//  Completed / Cancelled) is NEVER touched here.
// ══════════════════════════════════════════════════════

enum OdsModeTab { dineIn, quickSale, delivery, both }

// ── Colour tokens ──────────────────────────────────────
// Preparing column — amber/orange
const Color _kPrepBg     = Color(0xFFFFF7ED);
const Color _kPrepBorder = Color(0xFFFFE0A3);
const Color _kPrepAccent = Color(0xFFF59E0B);
const Color _kPrepDeep   = Color(0xFF92400E);

// Ready column — green
const Color _kReadyBg     = Color(0xFFEFF9EF);
const Color _kReadyBorder = Color(0xFFBEF2BC);
const Color _kReadyAccent = Color(0xFF3DB83A);
const Color _kReadyDeep   = Color(0xFF1C6B1A);

// Tab button accents
const Color _kDineInAccent = Color(0xFF6366F1);
const Color _kQsAccent     = Color(0xFF8B5CF6);

class OdsScreen extends StatefulWidget {
  final OdsModeTab initialTab;

  const OdsScreen({super.key, this.initialTab = OdsModeTab.both});

  @override
  State<OdsScreen> createState() => _OdsScreenState();
}

class _OdsScreenState extends State<OdsScreen> {
  late OdsModeTab _activeTab;
  bool _isLoading = true;
  int _gridColumns = 4; // Loaded from SQLite (4, 5, or 6)

  // Preparing = KitchenIn tickets, Ready = Ready tickets
  List<Map<String, dynamic>> _preparing = [];
  List<Map<String, dynamic>> _ready     = [];

  // In-flight action guards
  final Set<int> _busyTicketIds = {};
  int _localOrderSeq = 0;
  String _currentBusinessId = '';
  int? _currentLocationId;

  // Pagination state (both Preparing and Ready columns)
  static const int _pageSize = 50;
  int _prepPage = 1;
  int _readyPage = 1;
  bool _prepHasMore = false;
  bool _readyHasMore = false;
  bool _isLoadingMore = false;
  bool _isFetching = false;
  bool _queuedRefetch = false;
  final List<void Function()> _pendingFetchMutations = [];

  final ScrollController _prepScrollCtrl = ScrollController();
  final ScrollController _readyScrollCtrl = ScrollController();

  // Socket.IO subscriptions — cancelled on dispose
  StreamSubscription<KitchenTicketEvent>? _createdSub;
  StreamSubscription<KitchenTicketEvent>? _updatedSub;
  StreamSubscription<KitchenTicketEvent>? _readySub;
  StreamSubscription<KitchenTicketEvent>? _closedSub;
  StreamSubscription<OrderEvent>? _orderSub;
  StreamSubscription<DateTime?>? _reconnectedSub;
  StreamSubscription<Map<String, dynamic>>? _batchSyncedSub;
  int _fetchSeq = 0;

  @override
  void initState() {
    super.initState();
    _activeTab = widget.initialTab;
    _loadGridSettings();
    _fetchTickets();
    _subscribeToTicketEvents();
    _prepScrollCtrl.addListener(_handleScrollPagination);
    _readyScrollCtrl.addListener(_handleScrollPagination);
  }

  void _handleScrollPagination() {
    if (_isLoadingMore || (!_prepHasMore && !_readyHasMore)) return;
    final prepNearEnd = _prepHasMore &&
        _prepScrollCtrl.hasClients &&
        _prepScrollCtrl.position.pixels >= _prepScrollCtrl.position.maxScrollExtent - 280;
    final readyNearEnd = _readyHasMore &&
        _readyScrollCtrl.hasClients &&
        _readyScrollCtrl.position.pixels >= _readyScrollCtrl.position.maxScrollExtent - 280;
    if (prepNearEnd || readyNearEnd) {
      unawaited(_loadMoreTickets());
    }
  }

  Future<void> _loadGridSettings() async {
    final cols = await SettingsService.instance.getOdsCardGridColumns();
    if (mounted) {
      setState(() => _gridColumns = cols);
    }
  }

  @override
  void dispose() {
    // Cancel all ODS-specific socket subscriptions.
    // Does NOT disconnect the main socket — other screens still use it.
    _createdSub?.cancel();
    _updatedSub?.cancel();
    _readySub?.cancel();
    _closedSub?.cancel();
    _orderSub?.cancel();
    _reconnectedSub?.cancel();
    _batchSyncedSub?.cancel();
    _prepScrollCtrl.removeListener(_handleScrollPagination);
    _readyScrollCtrl.removeListener(_handleScrollPagination);
    _prepScrollCtrl.dispose();
    _readyScrollCtrl.dispose();
    super.dispose();
  }

  // ── Socket.IO subscriptions ────────────────────────────────

  void _subscribeToTicketEvents() {
    _createdSub = SocketService.instance.onTicketCreated.listen(_onTicketCreated);
    _updatedSub = SocketService.instance.onTicketUpdated.listen(_onTicketCreated);
    _readySub   = SocketService.instance.onTicketReady.listen(_onTicketReady);
    _closedSub  = SocketService.instance.onTicketClosed.listen(_onTicketClosed);
    _orderSub   = SocketService.instance.onOrderChanged.listen(_onOrderChanged);
    _reconnectedSub = SocketService.instance.onReconnected.listen((_) {
      if (mounted && !AppModeController.instance.isOfflineMode) {
        _fetchTickets(showSpinner: false);
      }
    });
    _batchSyncedSub = SocketService.instance.onTicketsBatchSynced.listen((payload) {
      if (!mounted || AppModeController.instance.isOfflineMode) return;
      if (!_matchesBatchScope(payload)) return;
      if (_isFetching) {
        _queuedRefetch = true;
      } else {
        _fetchTickets(showSpinner: false);
      }
    });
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

  DateTime? _parseTimestamp(dynamic raw) {
    if (raw == null) return null;
    final str = raw.toString().trim();
    if (str.isEmpty) return null;
    return DateTime.tryParse(str)?.toUtc();
  }

  DateTime? _effectiveTimestamp(Map<String, dynamic> ticket) {
    return _parseTimestamp(ticket['updated_at']) ?? _parseTimestamp(ticket['created_at']);
  }

  int _compareTicketsDesc(Map<String, dynamic> a, Map<String, dynamic> b) {
    final aDt = _effectiveTimestamp(a);
    final bDt = _effectiveTimestamp(b);
    if (aDt != null && bDt != null) {
      final cmp = bDt.compareTo(aDt);
      if (cmp != 0) return cmp;
    } else {
      final aAt = (a['updated_at'] ?? a['created_at'])?.toString() ?? '';
      final bAt = (b['updated_at'] ?? b['created_at'])?.toString() ?? '';
      final cmp = bAt.compareTo(aAt);
      if (cmp != 0) return cmp;
    }
    final aSeq = AppConstants.parseInt(a['_ods_seq']);
    final bSeq = AppConstants.parseInt(b['_ods_seq']);
    if (aSeq != bSeq) return bSeq.compareTo(aSeq);
    return _ticketId(b).compareTo(_ticketId(a));
  }

  void _applyTicketUpserted(KitchenTicketEvent event) {
    if (event.isVoided || event.kitchenTicketStatus == 'Closed') {
      _applyTicketClosed(event);
      return;
    }
    if (event.kitchenTicketStatus == 'Ready') {
      _applyTicketReady(event);
      return;
    }

    final existingIdx = _preparing.indexWhere((t) => _matchesTicket(t, event));
    final readyIdx = _ready.indexWhere((t) => _matchesTicket(t, event));
    final wasInReady = readyIdx >= 0;
    final existing = existingIdx >= 0
        ? _preparing[existingIdx]
        : (readyIdx >= 0 ? _ready[readyIdx] : null);
    final incoming = _ticketFromEvent(event, 'KitchenIn');
    final merged = Map<String, dynamic>.from(existing ?? const {});
    merged.addAll(incoming);
    final existingCreated = existing?['created_at']?.toString() ?? '';
    if (existingCreated.isNotEmpty) {
      merged['created_at'] = existingCreated;
    }
    final eventUpdated = event.updatedAt?.trim() ?? '';
    if (eventUpdated.isNotEmpty) {
      merged['updated_at'] = eventUpdated;
    } else {
      merged['updated_at'] = event.receivedAt.toUtc().toIso8601String();
    }
    if (!event.hasItemsField && existing != null) {
      merged['items'] = existing['items'];
    }
    merged['kitchen_ticket_status'] = 'KitchenIn';
    merged['_ods_seq'] = wasInReady ? ++_localOrderSeq : (existing?['_ods_seq'] ?? ++_localOrderSeq);

    _preparing.removeWhere((t) => _matchesTicket(t, event));
    _ready.removeWhere((t) => _matchesTicket(t, event));
    _preparing.insert(0, merged);
    _preparing.sort(_compareTicketsDesc);
    _busyTicketIds.remove(event.ticketId);
  }

  /// A ticket arrived or reopened to KitchenIn — move it to Preparing.
  /// Deduplicates across both Preparing and Ready by ticketId, deliveryOrderId,
  /// and orderId so the same order is NEVER displayed in both sections.
  void _onTicketCreated(KitchenTicketEvent event) {
    if (!mounted || AppModeController.instance.isOfflineMode) return;
    if (!_matchesBusiness(event.businessId) || !_matchesLocation(event.locationId)) return;

    if (_isFetching) {
      _pendingFetchMutations.add(() => _applyTicketUpserted(event));
    }
    setState(() => _applyTicketUpserted(event));
  }

  void _applyTicketReady(KitchenTicketEvent event) {
    final pIdx = _preparing.indexWhere((t) => _matchesTicket(t, event));
    final rIdx = _ready.indexWhere((t) => _matchesTicket(t, event));
    final alreadyReady = rIdx >= 0 && pIdx < 0;
    Map<String, dynamic> ticket;
    if (pIdx >= 0) {
      ticket = Map<String, dynamic>.from(_preparing[pIdx]);
      _preparing.removeAt(pIdx);
    } else if (rIdx >= 0) {
      ticket = Map<String, dynamic>.from(_ready[rIdx]);
    } else {
      ticket = _ticketFromEvent(event, 'Ready');
    }
    if (event.orderNumber.isNotEmpty) ticket['order_number'] = event.orderNumber;
    if (event.tableName != null && event.tableName!.isNotEmpty) ticket['table_name'] = event.tableName;
    if (event.customerName != null && event.customerName!.isNotEmpty) ticket['customer_name'] = event.customerName;
    if (event.locationId != null && event.locationId! > 0) ticket['location_id'] = event.locationId;
    if (event.businessId != null && event.businessId!.isNotEmpty) ticket['business_id'] = event.businessId;
    final eventCreated = event.createdAt?.trim() ?? '';
    if (eventCreated.isNotEmpty && (ticket['created_at']?.toString().isEmpty ?? true)) {
      ticket['created_at'] = eventCreated;
    }
    final eventUpdated = event.updatedAt?.trim() ?? '';
    final existingUpdatedDt = _parseTimestamp(ticket['updated_at']);
    final eventUpdatedDt = _parseTimestamp(eventUpdated);
    if (!alreadyReady ||
        (eventUpdatedDt != null &&
            (existingUpdatedDt == null || eventUpdatedDt.isAfter(existingUpdatedDt)))) {
      ticket['updated_at'] = eventUpdated.isNotEmpty
          ? eventUpdated
          : event.receivedAt.toUtc().toIso8601String();
    }
    ticket['kitchen_ticket_status'] = 'Ready';
    if (!alreadyReady) {
      ticket['_ods_seq'] = ++_localOrderSeq;
    }
    _ready.removeWhere((t) => _matchesTicket(t, event));
    _ready.insert(0, ticket);
    _ready.sort(_compareTicketsDesc);
    _busyTicketIds.remove(event.ticketId);
  }

  /// A ticket moved to Ready — shift it from Preparing to Ready.
  void _onTicketReady(KitchenTicketEvent event) {
    if (!mounted || AppModeController.instance.isOfflineMode) return;
    if (!_matchesBusiness(event.businessId) || !_matchesLocation(event.locationId)) return;

    if (_isFetching) {
      _pendingFetchMutations.add(() => _applyTicketReady(event));
    }
    setState(() => _applyTicketReady(event));
  }

  void _applyTicketClosed(KitchenTicketEvent event) {
    _preparing.removeWhere((t) => _matchesTicket(t, event));
    _ready.removeWhere((t) => _matchesTicket(t, event));
    _busyTicketIds.remove(event.ticketId);
  }

  /// A ticket was closed — remove it from both Ready and Preparing.
  void _onTicketClosed(KitchenTicketEvent event) {
    if (!mounted || AppModeController.instance.isOfflineMode) return;
    if (!_matchesBusiness(event.businessId) || !_matchesLocation(event.locationId)) return;

    if (_isFetching) {
      _pendingFetchMutations.add(() => _applyTicketClosed(event));
    }
    setState(() => _applyTicketClosed(event));
  }

  void _onOrderChanged(OrderEvent event) {
    if (!mounted || AppModeController.instance.isOfflineMode) return;
    if (!_matchesBusiness(event.businessId) || !_matchesLocation(event.locationId)) return;
    if (event.orderStatus != 'Cancelled') return;
    if (_isFetching) {
      _pendingFetchMutations.add(() {
        _preparing.removeWhere((t) => _matchesTicketIds(t, 0, event.orderId, 0));
        _ready.removeWhere((t) => _matchesTicketIds(t, 0, event.orderId, 0));
      });
    }
    final hasMatch = _preparing.any((t) => _matchesTicketIds(t, 0, event.orderId, 0)) ||
        _ready.any((t) => _matchesTicketIds(t, 0, event.orderId, 0));
    if (!hasMatch) return;
    setState(() {
      _preparing.removeWhere((t) => _matchesTicketIds(t, 0, event.orderId, 0));
      _ready.removeWhere((t) => _matchesTicketIds(t, 0, event.orderId, 0));
    });
  }

  // ── Helpers ───────────────────────────────────────────────

  int _ticketId(Map<String, dynamic> t) =>
      AppConstants.parseInt(t['ticket_id']);

  int _orderId(Map<String, dynamic> t) =>
      AppConstants.parseInt(t['order_id']);

  int _deliveryOrderId(Map<String, dynamic> t) =>
      AppConstants.parseInt(t['delivery_order_id']);

  bool _matchesTicketIds(
    Map<String, dynamic> t,
    int ticketId,
    int orderId,
    int deliveryOrderId,
  ) {
    final tId = _ticketId(t);
    if (ticketId > 0 && tId == ticketId) return true;
    final dId = _deliveryOrderId(t);
    if (deliveryOrderId > 0 && dId == deliveryOrderId) return true;
    final oId = _orderId(t);
    if (orderId > 0 && dId == 0 && oId == orderId) return true;
    return false;
  }

  bool _matchesTicket(Map<String, dynamic> t, KitchenTicketEvent event) {
    return _matchesTicketIds(t, event.ticketId, event.orderId, event.deliveryOrderId ?? 0);
  }

  Map<String, dynamic> _ticketFromEvent(
      KitchenTicketEvent event, String status) {
    return event.toTicketMap(statusOverride: status);
  }

  // ── Data load ─────────────────────────────────────────────

  Future<void> _fetchTickets({bool showSpinner = true}) async {
    final seq = ++_fetchSeq;
    _isFetching = true;
    _pendingFetchMutations.clear();
    if (showSpinner) setState(() => _isLoading = true);

    try {
      final currentBiz = await SettingsService.resolveCurrentBusinessId();
      final currentLoc = await AuthService.instance.getLocationId();
      _currentBusinessId = currentBiz.trim();
      _currentLocationId = (currentLoc != null && currentLoc > 0) ? currentLoc : null;

      final orderType = _activeTab == OdsModeTab.both
          ? ''
          : (_activeTab == OdsModeTab.dineIn
              ? 'DineIn'
              : (_activeTab == OdsModeTab.delivery ? 'Delivery' : 'QuickSale'));

      final results = await Future.wait([
        OrderService.instance.getKitchenTickets(
          status: 'KitchenIn',
          orderType: orderType,
          businessId: currentBiz,
          page: 1,
          limit: _pageSize,
        ),
        OrderService.instance.getKitchenTickets(
          status: 'Ready',
          orderType: orderType,
          businessId: currentBiz,
          page: 1,
          limit: _pageSize,
        ),
      ]);

      if (!mounted || seq != _fetchSeq) return;

      final replay = List<void Function()>.from(_pendingFetchMutations);
      _pendingFetchMutations.clear();

      final rawPrep = results[0]['success'] == true
          ? (results[0]['tickets'] as List<dynamic>? ?? [])
              .whereType<Map>()
              .map((t) => Map<String, dynamic>.from(t))
              .toList()
          : <Map<String, dynamic>>[];

      final rawReady = results[1]['success'] == true
          ? (results[1]['tickets'] as List<dynamic>? ?? [])
              .whereType<Map>()
              .map((t) => Map<String, dynamic>.from(t))
              .toList()
          : <Map<String, dynamic>>[];

      // Deduplicate Preparing by order_id / delivery_order_id
      final prepOrderIds = <int>{};
      final prepDeliveryIds = <int>{};
      final dedupPrep = <Map<String, dynamic>>[];
      for (final t in rawPrep) {
        final dId = _deliveryOrderId(t);
        final oId = _orderId(t);
        if (dId > 0) {
          if (!prepDeliveryIds.add(dId)) continue;
        } else if (oId > 0) {
          if (!prepOrderIds.add(oId)) continue;
        }
        dedupPrep.add(t);
      }

      // Deduplicate Ready by order_id / delivery_order_id and exclude any orders already in Preparing
      final readyOrderIds = <int>{};
      final readyDeliveryIds = <int>{};
      final dedupReady = <Map<String, dynamic>>[];
      for (final t in rawReady) {
        final dId = _deliveryOrderId(t);
        final oId = _orderId(t);
        if (dId > 0) {
          if (prepDeliveryIds.contains(dId) || !readyDeliveryIds.add(dId)) continue;
        } else if (oId > 0) {
          if (prepOrderIds.contains(oId) || !readyOrderIds.add(oId)) continue; // Never in both!
        }
        dedupReady.add(t);
      }

      dedupPrep.sort(_compareTicketsDesc);
      dedupReady.sort(_compareTicketsDesc);

      setState(() {
        _preparing = dedupPrep;
        _ready     = dedupReady;
        _prepPage = 1;
        _readyPage = 1;
        _prepHasMore = results[0]['has_more'] == true;
        _readyHasMore = results[1]['has_more'] == true;
        _isLoadingMore = false;
        for (final mut in replay) {
          mut();
        }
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
          unawaited(_fetchTickets(showSpinner: false));
        }
      }
    }
  }

  Future<void> _loadMoreTickets() async {
    if (_isLoadingMore || _isFetching || (!_prepHasMore && !_readyHasMore)) return;
    final seq = _fetchSeq;
    final nextPrepPage = _prepHasMore ? _prepPage + 1 : _prepPage;
    final nextReadyPage = _readyHasMore ? _readyPage + 1 : _readyPage;
    setState(() => _isLoadingMore = true);

    try {
      final currentBiz = _currentBusinessId.isNotEmpty
          ? _currentBusinessId
          : await SettingsService.resolveCurrentBusinessId();
      final orderType = _activeTab == OdsModeTab.both
          ? ''
          : (_activeTab == OdsModeTab.dineIn
              ? 'DineIn'
              : (_activeTab == OdsModeTab.delivery ? 'Delivery' : 'QuickSale'));

      final prepFut = _prepHasMore
          ? OrderService.instance.getKitchenTickets(
              status: 'KitchenIn',
              orderType: orderType,
              businessId: currentBiz,
              page: nextPrepPage,
              limit: _pageSize,
            )
          : Future<Map<String, dynamic>?>.value(null);
      final readyFut = _readyHasMore
          ? OrderService.instance.getKitchenTickets(
              status: 'Ready',
              orderType: orderType,
              businessId: currentBiz,
              page: nextReadyPage,
              limit: _pageSize,
            )
          : Future<Map<String, dynamic>?>.value(null);

      final results = await Future.wait([prepFut, readyFut]);
      if (!mounted || seq != _fetchSeq) return;

      final prepRes = results[0];
      final readyRes = results[1];

      setState(() {
        if (prepRes != null && prepRes['success'] == true) {
          final more = (prepRes['tickets'] as List<dynamic>? ?? [])
              .whereType<Map>()
              .map((t) => Map<String, dynamic>.from(t));
          for (final t in more) {
            final tId = _ticketId(t);
            final oId = _orderId(t);
            final dId = _deliveryOrderId(t);
            final exists = _preparing.any((e) => _matchesTicketIds(e, tId, oId, dId)) ||
                _ready.any((e) => _matchesTicketIds(e, tId, oId, dId));
            if (!exists) _preparing.add(t);
          }
          _preparing.sort(_compareTicketsDesc);
          _prepPage = nextPrepPage;
          _prepHasMore = prepRes['has_more'] == true;
        }
        if (readyRes != null && readyRes['success'] == true) {
          final more = (readyRes['tickets'] as List<dynamic>? ?? [])
              .whereType<Map>()
              .map((t) => Map<String, dynamic>.from(t));
          for (final t in more) {
            final tId = _ticketId(t);
            final oId = _orderId(t);
            final dId = _deliveryOrderId(t);
            final exists = _preparing.any((e) => _matchesTicketIds(e, tId, oId, dId)) ||
                _ready.any((e) => _matchesTicketIds(e, tId, oId, dId));
            if (!exists) _ready.add(t);
          }
          _ready.sort(_compareTicketsDesc);
          _readyPage = nextReadyPage;
          _readyHasMore = readyRes['has_more'] == true;
        }
        _isLoadingMore = false;
      });
    } catch (_) {
      if (mounted && seq == _fetchSeq) setState(() => _isLoadingMore = false);
    }
  }

  // ── Actions ───────────────────────────────────────────────

  Future<void> _markReady(Map<String, dynamic> ticket) async {
    final ticketId = _ticketId(ticket);
    final orderId  = _orderId(ticket);
    final delId    = _deliveryOrderId(ticket);
    if (_busyTicketIds.contains(ticketId)) return;
    setState(() => _busyTicketIds.add(ticketId));

    // Optimistic: move immediately to the front of Ready before the server confirms
    setState(() {
      _preparing.removeWhere((t) => _matchesTicketIds(t, ticketId, orderId, delId));
      final updated = Map<String, dynamic>.from(ticket);
      updated['kitchen_ticket_status'] = 'Ready';
      updated['updated_at'] = DateTime.now().toUtc().toIso8601String();
      updated['_ods_seq'] = ++_localOrderSeq;
      _ready.removeWhere((t) => _matchesTicketIds(t, ticketId, orderId, delId));
      _ready.insert(0, updated);
      _ready.sort(_compareTicketsDesc);
    });

    final bizId = ticket['business_id']?.toString();
    final res = await OrderService.instance.markTicketReady(ticketId, businessId: bizId);
    if (!mounted) return;

    if (res['success'] != true) {
      // Roll back on failure
      setState(() {
        _ready.removeWhere((t) => _matchesTicketIds(t, ticketId, orderId, delId));
        _preparing.insert(0, ticket);
        _preparing.sort(_compareTicketsDesc);
        _busyTicketIds.remove(ticketId);
      });
      _showSnackBar(res['message'] as String? ?? 'Failed to mark as ready.', isError: true);
    } else {
      setState(() => _busyTicketIds.remove(ticketId));
    }
  }

  Future<void> _closeTicket(Map<String, dynamic> ticket) async {
    final ticketId = _ticketId(ticket);
    final orderId  = _orderId(ticket);
    final delId    = _deliveryOrderId(ticket);
    if (_busyTicketIds.contains(ticketId)) return;
    setState(() => _busyTicketIds.add(ticketId));

    // Optimistic: remove immediately
    setState(() {
      _preparing.removeWhere((t) => _matchesTicketIds(t, ticketId, orderId, delId));
      _ready.removeWhere((t) => _matchesTicketIds(t, ticketId, orderId, delId));
    });

    final bizId = ticket['business_id']?.toString();
    final res = await OrderService.instance.closeTicket(ticketId, businessId: bizId);
    if (!mounted) return;

    if (res['success'] != true) {
      // Roll back
      setState(() {
        _ready.insert(0, ticket);
        _ready.sort(_compareTicketsDesc);
        _busyTicketIds.remove(ticketId);
      });
      _showSnackBar(res['message'] as String? ?? 'Failed to close ticket.', isError: true);
    } else {
      setState(() => _busyTicketIds.remove(ticketId));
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

  // ── Filtered lists by active tab ─────────────────────────

  List<Map<String, dynamic>> get _filteredPreparing {
    if (_activeTab == OdsModeTab.both) return _preparing;
    final type = _activeTab == OdsModeTab.dineIn
        ? 'DineIn'
        : (_activeTab == OdsModeTab.delivery ? 'Delivery' : 'QuickSale');
    return _preparing.where((t) => t['order_type'] == type).toList();
  }

  List<Map<String, dynamic>> get _filteredReady {
    if (_activeTab == OdsModeTab.both) return _ready;
    final type = _activeTab == OdsModeTab.dineIn
        ? 'DineIn'
        : (_activeTab == OdsModeTab.delivery ? 'Delivery' : 'QuickSale');
    return _ready.where((t) => t['order_type'] == type).toList();
  }

  // ══════════════════════════════════════════════════
  //  BUILD
  // ══════════════════════════════════════════════════

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppConstants.posBackground,
      body: SafeArea(
        child: Column(
          children: [
            _buildTopBar(),
            Expanded(
              child: _isLoading
                  ? const Center(
                      child: CircularProgressIndicator(color: AppConstants.posGreen),
                    )
                  : _buildTwoColumnLayout(),
            ),
            if (_prepHasMore || _readyHasMore || _isLoadingMore)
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
                        onPressed: _loadMoreTickets,
                        icon: const Icon(Icons.expand_more_rounded, size: 18, color: AppConstants.posGreen),
                        label: Text(
                          'Load More Tickets',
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

  // ── TOP BAR ──────────────────────────────────────────────

  Widget _buildTopBar() {
    final prepCount  = _filteredPreparing.length;
    final readyCount = _filteredReady.length;
    final dineInCount = [
      ..._preparing.where((t) => t['order_type'] == 'DineIn'),
      ..._ready.where((t) => t['order_type'] == 'DineIn'),
    ].length;
    final qsCount = [
      ..._preparing.where((t) => t['order_type'] == 'QuickSale'),
      ..._ready.where((t) => t['order_type'] == 'QuickSale'),
    ].length;
    final deliveryCount = [
      ..._preparing.where((t) => t['order_type'] == 'Delivery'),
      ..._ready.where((t) => t['order_type'] == 'Delivery'),
    ].length;
    final bothCount = _preparing.length + _ready.length;

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      decoration: const BoxDecoration(
        color: Colors.white,
        border: Border(bottom: BorderSide(color: Color(0xFFE5E7EB))),
        boxShadow: [
          BoxShadow(
            color:     Color(0x0A000000),
            blurRadius: 6,
            offset:    Offset(0, 2),
          ),
        ],
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final exitBtn = OutlinedButton.icon(
            onPressed: () => Navigator.of(context).pop(),
            icon:  const Icon(Icons.fullscreen_exit_rounded, size: 20, color: AppConstants.posTextDark),
            label: Text(
              'Exit ODS Mode',
              style: GoogleFonts.inter(
                fontSize: 13, fontWeight: FontWeight.w700, color: AppConstants.posTextDark,
              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
            ),
            style: OutlinedButton.styleFrom(
              padding:         const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              shape:           RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
              side:            const BorderSide(color: Color(0xFFE5E7EB)),
              backgroundColor: const Color(0xFFF9FAFB),
            ),
          );

          final brandBadge = Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            decoration: BoxDecoration(
              color:        const Color(0xFFEEF2FF),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.display_settings_rounded, size: 20, color: _kDineInAccent),
                const SizedBox(width: 6),
                Text(
                  'ODS Mode',
                  style: GoogleFonts.inter(
                    fontSize: 16, fontWeight: FontWeight.w800, color: AppConstants.posTextDark,
                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                ),
              ],
            ),
          );

          final centerTabs = Container(
            padding:    const EdgeInsets.all(4),
            decoration: BoxDecoration(
              color:        const Color(0xFFF3F4F6),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                _buildTabButton(
                  tab:         OdsModeTab.dineIn,
                  label:       'Dine In',
                  count:       dineInCount,
                  icon:        Icons.table_restaurant_rounded,
                  activeColor: _kDineInAccent,
                ),
                const SizedBox(width: 4),
                _buildTabButton(
                  tab:         OdsModeTab.quickSale,
                  label:       'Quick Sale',
                  count:       qsCount,
                  icon:        Icons.shopping_bag_rounded,
                  activeColor: _kQsAccent,
                ),
                const SizedBox(width: 4),
                _buildTabButton(
                  tab:         OdsModeTab.delivery,
                  label:       'Delivery',
                  count:       deliveryCount,
                  icon:        Icons.delivery_dining_rounded,
                  activeColor: AppConstants.posGreenDark,
                ),
                const SizedBox(width: 4),
                _buildTabButton(
                  tab:         OdsModeTab.both,
                  label:       'Both',
                  count:       bothCount,
                  icon:        Icons.auto_awesome_mosaic_rounded,
                  activeColor: AppConstants.posGreen,
                ),
              ],
            ),
          );

          final prepBadge = _columnBadge('Preparing', prepCount, _kPrepAccent);
          final readyBadge = _columnBadge('Ready', readyCount, _kReadyAccent);

          final liveIndicator = Container(
            padding:    const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            decoration: BoxDecoration(
              color: AppConstants.posGreenLight,
              borderRadius: BorderRadius.circular(20),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 8, height: 8,
                  decoration: const BoxDecoration(
                    color: AppConstants.posGreen, shape: BoxShape.circle,
                  ),
                ),
                const SizedBox(width: 6),
                Text(
                  'Live ODS',
                  style: GoogleFonts.inter(
                    fontSize: 12, fontWeight: FontWeight.w700, color: AppConstants.posGreen,
                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                ),
              ],
            ),
          );

          final refreshBtn = IconButton(
            onPressed:  () => _fetchTickets(),
            tooltip:    'Refresh tickets',
            icon:       const Icon(Icons.refresh_rounded, color: AppConstants.posGreen),
            style: IconButton.styleFrom(
              backgroundColor: Colors.white,
              side:  const BorderSide(color: Color(0xFFE5E7EB)),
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
                      prepBadge,
                      const SizedBox(width: 8),
                      readyBadge,
                      const SizedBox(width: 10),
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

  Widget _columnBadge(String label, int count, Color color) {
    return Container(
      padding:    const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color:        color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(
        '$label $count',
        style: GoogleFonts.inter(
          fontSize: 12, fontWeight: FontWeight.w700, color: color,
        ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
      ),
    );
  }

  Widget _buildTabButton({
    required OdsModeTab tab,
    required String     label,
    required int        count,
    required IconData   icon,
    required Color      activeColor,
  }) {
    final isSelected = _activeTab == tab;

    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: () => setState(() {
          _activeTab = tab;
          _fetchTickets(showSpinner: false);
        }),
        borderRadius: BorderRadius.circular(9),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          padding:  const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          decoration: BoxDecoration(
            color:        isSelected ? Colors.white : Colors.transparent,
            borderRadius: BorderRadius.circular(9),
            boxShadow: isSelected
                ? [BoxShadow(color: Colors.black.withValues(alpha: 0.06), blurRadius: 4, offset: const Offset(0, 2))]
                : null,
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 16, color: isSelected ? activeColor : AppConstants.posTextMedium),
              const SizedBox(width: 6),
              Text(
                label,
                style: GoogleFonts.inter(
                  fontSize:   13,
                  fontWeight: isSelected ? FontWeight.w800 : FontWeight.w600,
                  color:      isSelected ? AppConstants.posTextDark : AppConstants.posTextMedium,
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
                    fontSize:   11,
                    fontWeight: FontWeight.w700,
                    color:      isSelected ? activeColor : AppConstants.posTextMedium,
                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  // ── TWO-COLUMN LAYOUT ─────────────────────────────────────

  Widget _buildTwoColumnLayout() {
    final preparing = _filteredPreparing;
    final ready     = _filteredReady;

    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // ── PREPARING column ─────────────────────────
        Expanded(
          child: Column(
            children: [
              _buildColumnHeader('PREPARING', preparing.length, _kPrepAccent, _kPrepBg, Icons.soup_kitchen_rounded),
              Expanded(
                child: preparing.isEmpty
                    ? _buildEmptyColumn('No preparing tickets', Icons.kitchen_rounded, _kPrepBg, _kPrepAccent)
                    : GridView.builder(
                        controller: _prepScrollCtrl,
                        padding: const EdgeInsets.all(16),
                        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                          crossAxisCount: _gridColumns,
                          mainAxisSpacing: 12,
                          crossAxisSpacing: 12,
                          childAspectRatio: 1.1,
                        ),
                        itemCount: preparing.length,
                        itemBuilder: (_, i) => _buildSquareCard(preparing[i], isReady: false),
                      ),
              ),
            ],
          ),
        ),

        // Divider
        Container(width: 1, color: const Color(0xFFE5E7EB)),

        // ── READY column ──────────────────────────────
        Expanded(
          child: Column(
            children: [
              _buildColumnHeader('READY', ready.length, _kReadyAccent, _kReadyBg, Icons.check_circle_rounded),
              Expanded(
                child: ready.isEmpty
                    ? _buildEmptyColumn('No ready tickets', Icons.check_circle_outline_rounded, _kReadyBg, _kReadyAccent)
                    : GridView.builder(
                        controller: _readyScrollCtrl,
                        padding: const EdgeInsets.all(16),
                        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                          crossAxisCount: _gridColumns,
                          mainAxisSpacing: 12,
                          crossAxisSpacing: 12,
                          childAspectRatio: 1.1,
                        ),
                        itemCount: ready.length,
                        itemBuilder: (_, i) => _buildSquareCard(ready[i], isReady: true),
                      ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildColumnHeader(
    String title, int count, Color accent, Color bg, IconData icon,
  ) {
    return Container(
      width:   double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      decoration: BoxDecoration(
        color:  bg,
        border: Border(bottom: BorderSide(color: accent.withValues(alpha: 0.3))),
      ),
      child: Row(
        children: [
          Icon(icon, size: 18, color: accent),
          const SizedBox(width: 8),
          Text(
            title,
            style: GoogleFonts.inter(
              fontSize: 14, fontWeight: FontWeight.w800, color: AppConstants.posTextDark, letterSpacing: 0.8,
            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
          ),
          const SizedBox(width: 8),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
            decoration: BoxDecoration(
              color:        accent.withValues(alpha: 0.15),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Text(
              '$count',
              style: GoogleFonts.inter(fontSize: 12, fontWeight: FontWeight.w700, color: accent).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildEmptyColumn(String label, IconData icon, Color bg, Color accent) {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 64, height: 64,
            decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(16)),
            child: Icon(icon, size: 32, color: accent),
          ),
          const SizedBox(height: 12),
          Text(
            label,
            style: GoogleFonts.inter(
              fontSize: 14, fontWeight: FontWeight.w600, color: AppConstants.posTextLight,
            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
          ),
        ],
      ),
    );
  }

  // ── SQUARE ODS CARD ───────────────────────────────────────
  // Dine-In:
  // ┌─────────────┐
  // │  ORD-1001   │  <- Order Number (Top, Black, Multiline wrapping)
  // │   Table 4   │  <- Table Name (Bottom)
  // └─────────────┘
  //
  // Quick Sale / Smart Ordering:
  // ┌─────────────┐
  // │  ORD-1002   │  <- Order Number (Top, Black, Multiline wrapping)
  // │ Quick Sale  │  <- Quick Sale / Customer Name (Bottom)
  // └─────────────┘

  Widget _buildSquareCard(Map<String, dynamic> ticket, {required bool isReady}) {
    final ticketId  = _ticketId(ticket);
    final orderNum  = (ticket['order_number'] as String?)?.trim().isNotEmpty == true
        ? (ticket['order_number'] as String).trim()
        : 'ORD-0000';
    final orderType = ticket['order_type']   as String? ?? 'QuickSale';
    final tableName = ticket['table_name']   as String?;
    final customerName = ticket['customer_name'] as String?;
    final isDineIn  = orderType == 'DineIn';
    final isDelivery = orderType == 'Delivery' || _deliveryOrderId(ticket) > 0;
    final isBusy    = _busyTicketIds.contains(ticketId);

    final border = isReady ? _kReadyBorder : _kPrepBorder;
    final accent = isReady ? _kReadyAccent : _kPrepAccent;
    final deep   = isReady ? _kReadyDeep   : _kPrepDeep;
    final bg     = isReady ? _kReadyBg     : _kPrepBg;

    final subLabel = isDineIn
        ? (tableName?.isNotEmpty == true ? tableName! : 'Table —')
        : isDelivery
            ? (customerName?.isNotEmpty == true ? 'Delivery · $customerName' : 'Delivery')
            : (customerName?.isNotEmpty == true ? customerName! : 'Quick Sale');

    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: isBusy
            ? null
            : () {
                if (isReady) {
                  _closeTicket(ticket);
                } else {
                  _markReady(ticket);
                }
              },
        borderRadius: BorderRadius.circular(14),
        child: Ink(
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: border, width: 2.0),
            boxShadow: [
              BoxShadow(
                color: accent.withValues(alpha: 0.10),
                blurRadius: 6,
                offset: const Offset(0, 2),
              ),
            ],
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
            child: isBusy
                ? Center(
                    child: SizedBox(
                      width: 24,
                      height: 24,
                      child: CircularProgressIndicator(color: accent, strokeWidth: 2.5),
                    ),
                  )
                : Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      // Top: Order Number - always clearly in black, wraps to next line if long
                      Text(
                        orderNum,
                        softWrap: true,
                        maxLines: 2,
                        textAlign: TextAlign.center,
                        style: GoogleFonts.inter(
                          fontSize: 16,
                          fontWeight: FontWeight.w900,
                          color: Colors.black, // High-contrast solid black text
                          letterSpacing: -0.3,
                        ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                      ),
                      const SizedBox(height: 8),

                      // Bottom: Table Name or Quick Sale / Customer Name
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                        decoration: BoxDecoration(
                          color: bg,
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Text(
                          subLabel,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          textAlign: TextAlign.center,
                          style: GoogleFonts.inter(
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                            color: deep,
                          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                        ),
                      ),
                    ],
                  ),
          ),
        ),
      ),
    );
  }
}
