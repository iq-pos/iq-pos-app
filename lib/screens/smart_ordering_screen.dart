import 'dart:async';

import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../constants/app_constants.dart';
import '../models/cash_shift_model.dart';
import '../models/receipt_model.dart';
import '../services/app_mode_controller.dart';
import '../services/auth_service.dart';
import '../services/cash_float_service.dart';
import '../services/floor_table_service.dart';
import '../services/order_service.dart';
import '../services/post_payment_receipt_coordinator.dart';
import '../services/printer_service.dart';
import '../services/product_service.dart';
import '../services/receipt_auto_print.dart';
import '../services/receipt_service.dart';
import '../services/settings_service.dart';
import '../services/socket_service.dart';
import '../state/floor_plan_state.dart';
import '../utils/api_error_helper.dart';
import '../widgets/api_error_toaster.dart';
import '../widgets/cart_item_note_dialog.dart';
import '../widgets/cash_float/register_closed_dialog.dart';
import '../widgets/payment_method_dialog.dart';
import '../widgets/product_sync_required_dialog.dart';
import '../widgets/receipt_preview_dialog.dart';
import '../widgets/smooth_sliding_toggle.dart';

/// Available tabs on the Smart Ordering screen.
enum SmartOrderTab { ongoing, completed }

/// Smart Ordering Screen
///
/// Manages both Ongoing and Completed orders placed through Smart Ordering.
/// - Ongoing orders: Real-time updates via SocketService; displays orders
///   matching the Kitchen In visual layout with Complete Order actions.
/// - Completed orders: Filtered strictly by:
///   * Business ID: Current logged-in business ID.
///   * Start Time: Current Cash Register opening time.
///   * End Time: Current date and time.
class SmartOrderingScreen extends StatefulWidget {
  final VoidCallback? onMenuToggle;
  final bool showTopBar;

  const SmartOrderingScreen({
    super.key,
    this.onMenuToggle,
    this.showTopBar = true,
  });

  @override
  State<SmartOrderingScreen> createState() => SmartOrderingScreenState();
}

class SmartOrderingScreenState extends State<SmartOrderingScreen> {
  SmartOrderTab _selectedTab = SmartOrderTab.ongoing;

  static const int _pageSize = 20;

  /// Public method to trigger refresh for the current Smart Ordering tab
  void refreshOrders() {
    _fetchCurrentShift();
    if (_selectedTab == SmartOrderTab.ongoing) {
      _fetchOngoingOrders(showSpinner: true, reset: true);
    } else {
      _fetchCompletedOrders(showSpinner: true, reset: true);
    }
  }

  // Ongoing orders state (independent infinite scrolling)
  final ScrollController _ongoingScrollController = ScrollController();
  bool _isLoadingOngoing = true;
  bool _isLoadingMoreOngoing = false;
  bool _hasMoreOngoing = true;
  int _ongoingPage = 1;
  int _ongoingTotal = 0;
  String? _ongoingError;
  String? _ongoingLoadMoreError;
  String _ongoingBusinessId = '';
  List<dynamic> _ongoingOrders = [];
  final Set<String> _seenOngoingKeys = <String>{};

  // Completed orders state (independent infinite scrolling)
  final ScrollController _completedScrollController = ScrollController();
  bool _isLoadingCompleted = false;
  bool _isLoadingMoreCompleted = false;
  bool _hasMoreCompleted = true;
  int _completedPage = 1;
  int _completedTotal = 0;
  String? _completedError;
  String? _completedLoadMoreError;
  String _completedBusinessId = '';
  String _completedStartTime = '';
  String _completedEndTime = '';
  List<dynamic> _completedOrders = [];
  final Set<String> _seenCompletedKeys = <String>{};
  CashShiftModel? _currentShift;

  /// Expanded item list tracking by order ID
  final Set<int> _expandedOrderIds = {};

  /// In-flight order completion IDs to prevent duplicate actions
  final Set<int> _completingIds = {};

  /// In-flight receipt print IDs
  final Set<int> _printingIds = {};

  StreamSubscription<OrderEvent>? _orderChangedSub;
  StreamSubscription<DateTime?>? _reconnectedSub;
  Timer? _refreshDebounce;
  bool _refreshQueued = false;
  int _ongoingRequestSeq = 0;
  int _completedRequestSeq = 0;

  @override
  void initState() {
    super.initState();
    _ongoingScrollController.addListener(_onOngoingScroll);
    _completedScrollController.addListener(_onCompletedScroll);
    _initData();

    // Listen on unified order stream (debounced) filtered to Smart Ordering events.
    _orderChangedSub = SocketService.instance.onOrderChanged.listen(_onLiveOrder);
    _reconnectedSub = SocketService.instance.onReconnected.listen((_) {
      if (!mounted || AppModeController.instance.isOfflineMode) return;
      _scheduleLiveRefresh();
    });
  }

  @override
  void dispose() {
    _ongoingScrollController.removeListener(_onOngoingScroll);
    _ongoingScrollController.dispose();
    _completedScrollController.removeListener(_onCompletedScroll);
    _completedScrollController.dispose();
    _refreshDebounce?.cancel();
    _orderChangedSub?.cancel();
    _reconnectedSub?.cancel();
    super.dispose();
  }

  void _onOngoingScroll() {
    if (!_ongoingScrollController.hasClients) return;
    if (_isLoadingOngoing ||
        _isLoadingMoreOngoing ||
        !_hasMoreOngoing ||
        _ongoingLoadMoreError != null) {
      return;
    }
    final position = _ongoingScrollController.position;
    if (position.maxScrollExtent <= 0) return;
    if (position.pixels >= position.maxScrollExtent - 200) {
      _loadMoreOngoingOrders();
    }
  }

  void _onCompletedScroll() {
    if (!_completedScrollController.hasClients) return;
    if (_isLoadingCompleted ||
        _isLoadingMoreCompleted ||
        !_hasMoreCompleted ||
        _completedLoadMoreError != null) {
      return;
    }
    final position = _completedScrollController.position;
    if (position.maxScrollExtent <= 0) return;
    if (position.pixels >= position.maxScrollExtent - 200) {
      _loadMoreCompletedOrders();
    }
  }

  String _orderUniqueKey(dynamic raw) {
    if (raw is Map) {
      final rawId = raw['id'];
      if (rawId != null && '$rawId'.isNotEmpty && AppConstants.parseInt(rawId) != 0) {
        return 'id:${AppConstants.parseInt(rawId)}';
      }
      final orderNum = raw['order_number']?.toString().trim() ?? '';
      if (orderNum.isNotEmpty) {
        return 'num:$orderNum';
      }
    }
    return 'obj:${identityHashCode(raw)}';
  }

  void _sortNewestFirst(List<dynamic> list) {
    list.sort((a, b) {
      final aMap = a is Map ? a : const {};
      final bMap = b is Map ? b : const {};
      final aRaw = aMap['created_at']?.toString() ?? '';
      final bRaw = bMap['created_at']?.toString() ?? '';
      final aDt = DateTime.tryParse(aRaw);
      final bDt = DateTime.tryParse(bRaw);
      int cmp;
      if (aDt != null && bDt != null) {
        cmp = bDt.compareTo(aDt);
      } else {
        cmp = bRaw.compareTo(aRaw);
      }
      if (cmp != 0) return cmp;
      return AppConstants.parseInt(bMap['id'])
          .compareTo(AppConstants.parseInt(aMap['id']));
    });
  }

  bool _computeHasMore({
    required int pageLoaded,
    required int rawBatchLength,
    required int addedCount,
    required Map<String, dynamic> res,
  }) {
    if (rawBatchLength < _pageSize) return false;
    final pagination = res['pagination'];
    final paginationMap =
        pagination is Map<String, dynamic> ? pagination : null;
    if (paginationMap != null && paginationMap['totalPages'] != null) {
      final totalPages = AppConstants.parseInt(paginationMap['totalPages'], 1);
      return pageLoaded < totalPages;
    }
    final rawTotal = paginationMap?['total'] ?? res['total'];
    if (rawTotal != null) {
      final total = AppConstants.parseInt(rawTotal, 0);
      return pageLoaded * _pageSize < total;
    }
    // Guard against endless loops if an endpoint omits totals and repeats rows.
    if (addedCount == 0) return false;
    return true;
  }

  Future<String> _resolveBusinessId() async {
    final user = await AuthService.instance.getStoredUser();
    return (user?.businessId != null && user!.businessId.trim().isNotEmpty)
        ? user.businessId.trim()
        : await SettingsService.resolveCurrentBusinessId();
  }

  Future<void> _initData() async {
    await _fetchCurrentShift();
    await _fetchOngoingOrders(showSpinner: true, reset: true);
    if (_selectedTab == SmartOrderTab.completed) {
      await _fetchCompletedOrders(showSpinner: true, reset: true);
    }
  }

  void _onLiveOrder(OrderEvent event) {
    if (!mounted || AppModeController.instance.isOfflineMode) return;
    if (!event.isSmartOrdering) return;
    _scheduleLiveRefresh();
  }

  void _scheduleLiveRefresh() {
    if (_completingIds.isNotEmpty) {
      _refreshQueued = true;
      return;
    }
    _refreshDebounce?.cancel();
    _refreshDebounce = Timer(const Duration(milliseconds: 300), () {
      if (!mounted) return;
      if (_completingIds.isNotEmpty) {
        _refreshQueued = true;
        return;
      }
      if (_selectedTab == SmartOrderTab.ongoing) {
        _fetchOngoingOrders(showSpinner: false, reset: _ongoingPage <= 1);
      } else {
        _fetchCompletedOrders(showSpinner: false, reset: _completedPage <= 1);
      }
    });
  }

  void _flushQueuedRefresh() {
    if (_completingIds.isNotEmpty || !_refreshQueued) return;
    _refreshQueued = false;
    if (_selectedTab == SmartOrderTab.ongoing) {
      _fetchOngoingOrders(showSpinner: false, reset: _ongoingPage <= 1);
    } else {
      _fetchCompletedOrders(showSpinner: false, reset: _completedPage <= 1);
    }
  }

  Future<void> _fetchCurrentShift() async {
    try {
      final shift = await CashFloatService.instance.fetchCurrentShift();
      if (mounted) {
        setState(() => _currentShift = shift);
      }
    } catch (_) {}
  }

  // ═════════════════════════════════════════════════════════════════════════
  //  1. ONGOING ORDERS FETCH & ACTIONS
  // ═════════════════════════════════════════════════════════════════════════

  Future<void> _fetchOngoingOrders({
    bool showSpinner = true,
    bool reset = true,
  }) async {
    final requestSeq = ++_ongoingRequestSeq;
    if (showSpinner || reset) {
      if (reset && showSpinner && _ongoingScrollController.hasClients) {
        _ongoingScrollController.jumpTo(0);
      }
      setState(() {
        if (showSpinner) _isLoadingOngoing = true;
        if (reset) {
          _isLoadingMoreOngoing = false;
          _ongoingLoadMoreError = null;
          _ongoingPage = 1;
          _hasMoreOngoing = true;
        }
        _ongoingError = null;
      });
    }

    try {
      final businessId = await _resolveBusinessId();
      final res = await OrderService.instance.getOngoingSmartOrders(
        businessId: businessId,
        page: 1,
        limit: _pageSize,
      );

      if (!mounted || requestSeq != _ongoingRequestSeq) return;

      if (res['success'] == true) {
        final rawList = (res['orders'] as List<dynamic>? ?? []);
        final pagination = res['pagination'];
        final paginationMap =
            pagination is Map<String, dynamic> ? pagination : null;
        final rawTotal = paginationMap?['total'] ?? res['total'];

        setState(() {
          _ongoingBusinessId = businessId;
          if (reset) {
            _seenOngoingKeys.clear();
            final deduped = <dynamic>[];
            for (final ord in rawList) {
              if (_seenOngoingKeys.add(_orderUniqueKey(ord))) {
                deduped.add(ord);
              }
            }
            _sortNewestFirst(deduped);
            _ongoingOrders = deduped;
            _ongoingPage = AppConstants.parseInt(paginationMap?['page'], 1);
            _ongoingTotal = rawTotal != null
                ? AppConstants.parseInt(rawTotal, deduped.length)
                : deduped.length;
            _hasMoreOngoing = _computeHasMore(
              pageLoaded: _ongoingPage,
              rawBatchLength: rawList.length,
              addedCount: deduped.length,
              res: res,
            );
          } else {
            // Preserve already-loaded scroll pages during live socket updates.
            final byKey = <String, dynamic>{
              for (final ord in _ongoingOrders) _orderUniqueKey(ord): ord,
            };
            for (final ord in rawList) {
              final key = _orderUniqueKey(ord);
              byKey[key] = ord;
              _seenOngoingKeys.add(key);
            }
            final merged = byKey.values.toList();
            _sortNewestFirst(merged);
            _ongoingOrders = merged;
            if (rawTotal != null) {
              _ongoingTotal = AppConstants.parseInt(rawTotal, merged.length);
            } else if (merged.length > _ongoingTotal) {
              _ongoingTotal = merged.length;
            }
          }
          _isLoadingOngoing = false;
          _ongoingError = null;
        });
      } else {
        ApiErrorToaster.showIfStandardFailure(context, result: res);
        setState(() {
          _isLoadingOngoing = false;
          _ongoingError = ApiErrorHelper.sanitizeFailureMessage(
            res['message']?.toString(),
          );
        });
      }
    } catch (e) {
      if (mounted && requestSeq == _ongoingRequestSeq) {
        final err = ApiErrorHelper.fromException(e);
        ApiErrorToaster.showIfStandardFailure(context, result: err);
        setState(() {
          _isLoadingOngoing = false;
          _ongoingError = err['message']?.toString();
        });
      }
    }
  }

  Future<void> _loadMoreOngoingOrders() async {
    if (_isLoadingOngoing || _isLoadingMoreOngoing || !_hasMoreOngoing) return;

    final requestSeq = _ongoingRequestSeq;
    final nextPage = _ongoingPage + 1;

    setState(() {
      _isLoadingMoreOngoing = true;
      _ongoingLoadMoreError = null;
    });

    try {
      final businessId = _ongoingBusinessId.isNotEmpty
          ? _ongoingBusinessId
          : await _resolveBusinessId();
      final res = await OrderService.instance.getOngoingSmartOrders(
        businessId: businessId,
        page: nextPage,
        limit: _pageSize,
      );

      if (!mounted || requestSeq != _ongoingRequestSeq) return;

      setState(() {
        if (res['success'] == true) {
          final rawList = (res['orders'] as List<dynamic>? ?? []);
          final added = <dynamic>[];
          for (final ord in rawList) {
            if (_seenOngoingKeys.add(_orderUniqueKey(ord))) {
              added.add(ord);
            }
          }
          if (added.isNotEmpty) {
            final combined = [..._ongoingOrders, ...added];
            _sortNewestFirst(combined);
            _ongoingOrders = combined;
          }
          final pagination = res['pagination'];
          final paginationMap =
              pagination is Map<String, dynamic> ? pagination : null;
          _ongoingPage =
              AppConstants.parseInt(paginationMap?['page'], nextPage);
          final rawTotal = paginationMap?['total'] ?? res['total'];
          if (rawTotal != null) {
            _ongoingTotal = AppConstants.parseInt(rawTotal, _ongoingOrders.length);
          } else if (_ongoingOrders.length > _ongoingTotal) {
            _ongoingTotal = _ongoingOrders.length;
          }
          _hasMoreOngoing = _computeHasMore(
            pageLoaded: _ongoingPage,
            rawBatchLength: rawList.length,
            addedCount: added.length,
            res: res,
          );
          _ongoingLoadMoreError = null;
        } else {
          _ongoingLoadMoreError =
              ApiErrorHelper.sanitizeFailureMessage(res['message']?.toString());
        }
        _isLoadingMoreOngoing = false;
      });
    } catch (e) {
      if (!mounted || requestSeq != _ongoingRequestSeq) return;
      final err = ApiErrorHelper.fromException(e);
      setState(() {
        _isLoadingMoreOngoing = false;
        _ongoingLoadMoreError =
            err['message']?.toString() ?? 'Failed to load more orders';
      });
    }
  }

  Future<void> _completeOrder(Map<String, dynamic> order) async {
    final orderId = AppConstants.parseInt(order['id']);
    final orderNum = order['order_number'] as String? ?? 'ORD-$orderId';
    final tableName = order['table_name'] as String?;
    final grandTotal = AppConstants.parseDouble(order['grand_total']);
    final tableId = order['table_id'] != null
        ? AppConstants.parseInt(order['table_id'])
        : null;
    final customerId = order['customer_id'] != null
        ? AppConstants.parseInt(order['customer_id'])
        : null;
    final customerName = order['customer_name'] as String?;
    final customerCredits = order['customer_credits'] != null
        ? AppConstants.parseDouble(order['customer_credits'])
        : null;
    final customerPoints = order['customer_points'] != null
        ? AppConstants.parseInt(order['customer_points'])
        : null;

    if (_completingIds.contains(orderId)) return;

    // Call GET /api/products/sync-status before Complete Order
    final syncResult = await checkProductSyncBeforeProceeding(
      context,
      actionTitle: 'Complete Order',
    );
    if (syncResult == ProductSyncGateResult.synced ||
        syncResult == ProductSyncGateResult.cancelled) {
      return;
    }

    final selection = await showPaymentMethodSelectionDialog(
      context,
      orderNumber: orderNum,
      subtitle: tableName != null && tableName.isNotEmpty
          ? 'Smart Ordering · $tableName'
          : 'Smart Ordering · Takeaway',
      grandTotal: grandTotal > 0 ? grandTotal : null,
      customerId: customerId,
      customerName: customerName,
      customerCredits: customerCredits,
      customerPoints: customerPoints,
      preLoadCheck: () async {
        final syncStatus = await ProductService.instance.checkSyncStatus();
        if (syncStatus.syncRequired) {
          throw Exception(
            syncStatus.message?.isNotEmpty == true
                ? syncStatus.message!
                : 'Products are out of sync. Please synchronize from Catalog.',
          );
        }
      },
    );

    if (selection == null || !mounted) return;
    final selectedPaymentMethod = selection.paymentMethod;
    final splitPayments = selection.splitPayments;

    if (!RegisterClosedDialog.checkCanTransact(
      context: context,
      paymentMethod: selectedPaymentMethod,
    )) {
      return;
    }

    setState(() => _completingIds.add(orderId));

    // 6.2 Receipt Popup
    // After selecting the payment method and confirming completion, immediately display the existing Receipt popup.
    // Show only a loader while the receipt/payment API is processing.
    // Once the response is received, display the receipt details inside the same popup.
    final receiptDone = await showReceiptPreview(
      context: context,
      forceShowPreview: true,
      loadReceipt: () async {
        final res = await OrderService.instance.updateOrderStatus(
          orderId,
          OrderService.statusCompleted,
          paymentMethod: selectedPaymentMethod,
          splitPayments: splitPayments,
        );

        if (res['success'] != true) {
          throw Exception(res['message'] as String? ?? 'Failed to complete order.');
        }

        // Mark the table Red (Paid) until staff explicitly click Close Table.
        if (tableId != null) {
          await FloorTableService.instance.updateTableStatus(tableId, 'Completed');
          await FloorPlanState.instance.onTablePaymentCompleted(tableId: tableId);
        }

        ReceiptAutoPrint.instance.markAsPrinted(orderId);

        final completedOrder = Map<String, dynamic>.from(order)
          ..['payment_method'] = selectedPaymentMethod
          ..['order_status'] = OrderService.statusCompleted;
        if (splitPayments != null && splitPayments.isNotEmpty) {
          completedOrder['split_payments'] = splitPayments;
        }

        final full = await ReceiptService.fetchFullOrder(completedOrder);
        final resolvedName = await ReceiptService.resolveBusinessName();
        final receiptOrder = ReceiptOrder.fromOrderMap(full);
        final receiptItems = ReceiptData.itemsFromOrderMap(full);

        // Print BOTH the Kitchen Ticket (two-phase claimed; skips automatically
        // if this Dynamic QR order already sent items to the kitchen) AND the
        // Customer Order Receipt in the background without blocking the preview.
        final postPaymentJob =
            PostPaymentReceiptCoordinator.instance.startQuickSalePostPayment(
          order: receiptOrder,
          items: receiptItems,
          kitchenOrderSnapshot: full,
          shouldPrintKitchen: true,
          initialBusinessName: resolvedName,
        );

        return ReceiptLoadPayload(
          order: receiptOrder,
          items: receiptItems,
          businessName: resolvedName,
          externalJob: postPaymentJob,
        );
      },
    );

    if (!mounted) return;

    if (receiptDone == true) {
      _showSnackBar('Order $orderNum completed successfully ($selectedPaymentMethod).');
      // Remove from ongoing orders
      setState(() {
        final beforeLen = _ongoingOrders.length;
        _ongoingOrders.removeWhere(
          (o) => AppConstants.parseInt((o as Map<String, dynamic>)['id']) == orderId,
        );
        _seenOngoingKeys.remove(_orderUniqueKey(order));
        if (_ongoingOrders.length < beforeLen && _ongoingTotal > 0) {
          _ongoingTotal--;
        }
        _completingIds.remove(orderId);
        _expandedOrderIds.remove(orderId);
      });
      _flushQueuedRefresh();
    } else {
      setState(() => _completingIds.remove(orderId));
      _flushQueuedRefresh();
    }
  }

  // ═════════════════════════════════════════════════════════════════════════
  //  2. COMPLETED ORDERS FETCH & ACTIONS
  // ═════════════════════════════════════════════════════════════════════════

  String _formatDateTimeForApi(DateTime dt) {
    final y = dt.year.toString().padLeft(4, '0');
    final m = dt.month.toString().padLeft(2, '0');
    final d = dt.day.toString().padLeft(2, '0');
    final h = dt.hour.toString().padLeft(2, '0');
    final min = dt.minute.toString().padLeft(2, '0');
    final s = dt.second.toString().padLeft(2, '0');
    return '$y-$m-$d $h:$min:$s';
  }

  Future<void> _fetchCompletedOrders({
    bool showSpinner = true,
    bool reset = true,
  }) async {
    final requestSeq = ++_completedRequestSeq;
    if (showSpinner || reset) {
      if (reset && showSpinner && _completedScrollController.hasClients) {
        _completedScrollController.jumpTo(0);
      }
      setState(() {
        if (showSpinner) _isLoadingCompleted = true;
        if (reset) {
          _isLoadingMoreCompleted = false;
          _completedLoadMoreError = null;
          _completedPage = 1;
          _hasMoreCompleted = true;
        }
        _completedError = null;
      });
    }

    try {
      // 1. Business ID: Current logged-in business ID
      final businessId = await _resolveBusinessId();

      // 2. Fetch current Cash Register shift
      final shift = await CashFloatService.instance.fetchCurrentShift();
      if (mounted && requestSeq == _completedRequestSeq) {
        setState(() => _currentShift = shift);
      }

      // 3. Start Time: Current Cash Register opening time
      // 4. End Time: Current date and time
      final now = DateTime.now();
      final endTimeStr = _formatDateTimeForApi(now);

      String startTimeStr;
      if (shift != null && shift.isOpen) {
        startTimeStr = _formatDateTimeForApi(shift.openedAt.toLocal());
      } else {
        // Fallback to start of today if no active shift is open
        final todayStart = DateTime(now.year, now.month, now.day, 0, 0, 0);
        startTimeStr = _formatDateTimeForApi(todayStart);
      }

      final res = await OrderService.instance.getCompletedSmartOrders(
        businessId: businessId,
        startTime: startTimeStr,
        endTime: endTimeStr,
        page: 1,
        limit: _pageSize,
      );

      if (!mounted || requestSeq != _completedRequestSeq) return;

      if (res['success'] == true) {
        final rawList = (res['orders'] as List<dynamic>? ?? []);
        final pagination = res['pagination'];
        final paginationMap =
            pagination is Map<String, dynamic> ? pagination : null;
        final rawTotal = paginationMap?['total'] ?? res['total'];

        setState(() {
          _completedBusinessId = businessId;
          _completedStartTime = startTimeStr;
          _completedEndTime = endTimeStr;

          if (reset) {
            _seenCompletedKeys.clear();
            final deduped = <dynamic>[];
            for (final ord in rawList) {
              if (_seenCompletedKeys.add(_orderUniqueKey(ord))) {
                deduped.add(ord);
              }
            }
            _sortNewestFirst(deduped);
            _completedOrders = deduped;
            _completedPage = AppConstants.parseInt(paginationMap?['page'], 1);
            _completedTotal = rawTotal != null
                ? AppConstants.parseInt(rawTotal, deduped.length)
                : deduped.length;
            _hasMoreCompleted = _computeHasMore(
              pageLoaded: _completedPage,
              rawBatchLength: rawList.length,
              addedCount: deduped.length,
              res: res,
            );
          } else {
            // Preserve already-loaded scroll pages during live socket updates.
            final byKey = <String, dynamic>{
              for (final ord in _completedOrders) _orderUniqueKey(ord): ord,
            };
            for (final ord in rawList) {
              final key = _orderUniqueKey(ord);
              byKey[key] = ord;
              _seenCompletedKeys.add(key);
            }
            final merged = byKey.values.toList();
            _sortNewestFirst(merged);
            _completedOrders = merged;
            if (rawTotal != null) {
              _completedTotal = AppConstants.parseInt(rawTotal, merged.length);
            } else if (merged.length > _completedTotal) {
              _completedTotal = merged.length;
            }
          }
          _isLoadingCompleted = false;
          _completedError = null;
        });
      } else {
        ApiErrorToaster.showIfStandardFailure(context, result: res);
        setState(() {
          _isLoadingCompleted = false;
          _completedError = ApiErrorHelper.sanitizeFailureMessage(
            res['message']?.toString(),
          );
        });
      }
    } catch (e) {
      if (!mounted || requestSeq != _completedRequestSeq) return;
      final err = ApiErrorHelper.fromException(e);
      ApiErrorToaster.showIfStandardFailure(context, result: err);
      setState(() {
        _isLoadingCompleted = false;
        _completedError = err['message']?.toString();
      });
    }
  }

  Future<void> _loadMoreCompletedOrders() async {
    if (_isLoadingCompleted || _isLoadingMoreCompleted || !_hasMoreCompleted) {
      return;
    }

    final requestSeq = _completedRequestSeq;
    final nextPage = _completedPage + 1;

    setState(() {
      _isLoadingMoreCompleted = true;
      _completedLoadMoreError = null;
    });

    try {
      final businessId = _completedBusinessId.isNotEmpty
          ? _completedBusinessId
          : await _resolveBusinessId();
      final startTimeStr = _completedStartTime;
      final endTimeStr = _completedEndTime;

      final res = await OrderService.instance.getCompletedSmartOrders(
        businessId: businessId,
        startTime: startTimeStr,
        endTime: endTimeStr,
        page: nextPage,
        limit: _pageSize,
      );

      if (!mounted || requestSeq != _completedRequestSeq) return;

      setState(() {
        if (res['success'] == true) {
          final rawList = (res['orders'] as List<dynamic>? ?? []);
          final added = <dynamic>[];
          for (final ord in rawList) {
            if (_seenCompletedKeys.add(_orderUniqueKey(ord))) {
              added.add(ord);
            }
          }
          if (added.isNotEmpty) {
            final combined = [..._completedOrders, ...added];
            _sortNewestFirst(combined);
            _completedOrders = combined;
          }
          final pagination = res['pagination'];
          final paginationMap =
              pagination is Map<String, dynamic> ? pagination : null;
          _completedPage =
              AppConstants.parseInt(paginationMap?['page'], nextPage);
          final rawTotal = paginationMap?['total'] ?? res['total'];
          if (rawTotal != null) {
            _completedTotal =
                AppConstants.parseInt(rawTotal, _completedOrders.length);
          } else if (_completedOrders.length > _completedTotal) {
            _completedTotal = _completedOrders.length;
          }
          _hasMoreCompleted = _computeHasMore(
            pageLoaded: _completedPage,
            rawBatchLength: rawList.length,
            addedCount: added.length,
            res: res,
          );
          _completedLoadMoreError = null;
        } else {
          _completedLoadMoreError =
              ApiErrorHelper.sanitizeFailureMessage(res['message']?.toString());
        }
        _isLoadingMoreCompleted = false;
      });
    } catch (e) {
      if (!mounted || requestSeq != _completedRequestSeq) return;
      final err = ApiErrorHelper.fromException(e);
      setState(() {
        _isLoadingMoreCompleted = false;
        _completedLoadMoreError =
            err['message']?.toString() ?? 'Failed to load more orders';
      });
    }
  }

  Future<void> _reprintReceipt(Map<String, dynamic> order) async {
    final orderId = AppConstants.parseInt(order['id']);
    if (orderId <= 0 || _printingIds.contains(orderId)) return;

    PrinterService.instance
        .clearOrderLabelHistory(order['order_number']?.toString());
    setState(() => _printingIds.add(orderId));
    try {
      await ReceiptService.printOrderReceipt(
        context: context,
        order: order,
      );
      if (mounted) {
        _showSnackBar('Receipt printed successfully.');
      }
    } catch (e) {
      if (mounted) {
        _showSnackBar('Error printing receipt: $e', isError: true);
      }
    } finally {
      if (mounted) {
        setState(() => _printingIds.remove(orderId));
      }
    }
  }

  // ═════════════════════════════════════════════════════════════════════════
  //  3. UI HELPERS & FORMATTING
  // ═════════════════════════════════════════════════════════════════════════

  void _showSnackBar(String message, {bool isError = false}) {
    if (!mounted) return;
    if (isError &&
        ApiErrorToaster.showIfStandardFailure(context, message: message)) {
      return;
    }
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message, style: GoogleFonts.inter(color: Colors.white, fontWeight: FontWeight.w600).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil'])),
        backgroundColor: isError ? AppConstants.posRed : AppConstants.posGreen,
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
        margin: const EdgeInsets.all(16),
        duration: const Duration(seconds: 2),
      ),
    );
  }

  String _formatTime(String? rawTime) {
    if (rawTime == null || rawTime.isEmpty) return '—';
    try {
      final dt = DateTime.parse(rawTime).toLocal();
      final hour = dt.hour.toString().padLeft(2, '0');
      final min = dt.minute.toString().padLeft(2, '0');
      final day = dt.day.toString().padLeft(2, '0');
      final month = dt.month.toString().padLeft(2, '0');
      return '$day/$month  $hour:$min';
    } catch (_) {
      return rawTime.length > 16 ? rawTime.substring(0, 16) : rawTime;
    }
  }

  String _formatElapsed(String? rawTime) {
    if (rawTime == null || rawTime.isEmpty) return '';
    try {
      final created = DateTime.parse(rawTime).toLocal();
      final diff = DateTime.now().difference(created);
      if (diff.inMinutes < 60) {
        return '${diff.inMinutes} min ago';
      } else {
        return '${diff.inHours}h ${diff.inMinutes % 60}m ago';
      }
    } catch (_) {
      return '';
    }
  }

  // ═════════════════════════════════════════════════════════════════════════
  //  4. BUILD METHOD
  // ═════════════════════════════════════════════════════════════════════════

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFF9FAFB),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (widget.showTopBar) _buildTopBar(),
          _buildTabsHeader(),
          Expanded(
            child: _selectedTab == SmartOrderTab.ongoing
                ? _buildOngoingSection()
                : _buildCompletedSection(),
          ),
        ],
      ),
    );
  }

  // ── TOP BAR ───────────────────────────────────────────────────────────────

  Widget _buildTopBar() {
    final activeCount =
        _ongoingTotal > _ongoingOrders.length ? _ongoingTotal : _ongoingOrders.length;
    final completedCount = _completedTotal > _completedOrders.length
        ? _completedTotal
        : _completedOrders.length;

    return Container(
      width: double.infinity,
      height: 64,
      padding: const EdgeInsets.symmetric(horizontal: 16),
      decoration: const BoxDecoration(
        color: Colors.white,
        border: Border(bottom: BorderSide(color: Color(0xFFF0F0F0))),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              GestureDetector(
                key: const ValueKey('smart_ordering_menu_toggle'),
                onTap: widget.onMenuToggle,
                child: Container(
                  width: 36,
                  height: 36,
                  decoration: BoxDecoration(
                    color: const Color(0xFFF5F5F5),
                    borderRadius: BorderRadius.circular(9),
                  ),
                  child: const Icon(Icons.menu_rounded, size: 20, color: Color(0xFF6B7280)),
                ),
              ),
              const SizedBox(width: 14),

              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                decoration: BoxDecoration(
                  color: AppConstants.posGreenLight,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: const Icon(
                  Icons.smartphone_rounded,
                  size: 20,
                  color: AppConstants.posGreenDark,
                ),
              ),
              const SizedBox(width: 10),

              Text(
                'Smart Ordering',
                key: const ValueKey('smart_ordering_header_title'),
                style: GoogleFonts.inter(
                  fontSize: 18,
                  fontWeight: FontWeight.w800,
                  color: AppConstants.posTextDark,
                ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
              ),
              const SizedBox(width: 10),

              // Active count badge
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: _selectedTab == SmartOrderTab.ongoing
                      ? (activeCount > 0 ? const Color(0xFFFFF7ED) : AppConstants.posGreenLight)
                      : const Color(0xFFF1F5F9),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Text(
                  _selectedTab == SmartOrderTab.ongoing
                      ? '$activeCount ongoing'
                      : '$completedCount completed',
                  style: GoogleFonts.inter(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: _selectedTab == SmartOrderTab.ongoing
                        ? (activeCount > 0 ? const Color(0xFFD97706) : AppConstants.posGreen)
                        : AppConstants.posTextMedium,
                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                ),
              ),
            ],
          ),

          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              // Register Shift Info Pill
              if (_currentShift != null && _currentShift!.isOpen) ...[
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  decoration: BoxDecoration(
                    color: const Color(0xFFF0FDF4),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: const Color(0xFFBBF7D0)),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.lock_open_rounded, size: 14, color: Color(0xFF16A34A)),
                      const SizedBox(width: 6),
                      Text(
                        'Shift #${_currentShift!.shiftNumber} (Opened ${_formatTime(_currentShift!.openedAt.toIso8601String())})',
                        style: GoogleFonts.inter(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: const Color(0xFF16A34A),
                        ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 10),
              ],

              // Refresh button
              OutlinedButton.icon(
                key: const ValueKey('smart_ordering_refresh_btn'),
                onPressed: () {
                  _fetchCurrentShift();
                  if (_selectedTab == SmartOrderTab.ongoing) {
                    _fetchOngoingOrders(showSpinner: true, reset: true);
                  } else {
                    _fetchCompletedOrders(showSpinner: true, reset: true);
                  }
                },
                icon: const Icon(Icons.refresh_rounded, size: 18, color: AppConstants.posGreen),
                label: Text(
                  'Refresh',
                  style: GoogleFonts.inter(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: AppConstants.posTextDark,
                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                ),
                style: OutlinedButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                  side: const BorderSide(color: Color(0xFFE5E7EB)),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  // ── TABS HEADER ───────────────────────────────────────────────────────────

  Widget _buildTabsHeader() {
    return Container(
      width: double.infinity,
      color: Colors.white,
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final isNarrow = constraints.maxWidth < 680;
          return Row(
            children: [
              SmoothSlidingToggle<SmartOrderTab>(
                items: [
                  SmoothToggleItem(
                    value: SmartOrderTab.ongoing,
                    label: 'Ongoing Orders',
                    count: _ongoingTotal > _ongoingOrders.length
                        ? _ongoingTotal
                        : _ongoingOrders.length,
                    icon: Icons.timer_outlined,
                    key: const ValueKey('tab_ongoing_orders'),
                  ),
                  SmoothToggleItem(
                    value: SmartOrderTab.completed,
                    label: 'Completed Orders',
                    count: _completedTotal > _completedOrders.length
                        ? _completedTotal
                        : _completedOrders.length,
                    icon: Icons.check_circle_outline_rounded,
                    key: const ValueKey('tab_completed_orders'),
                  ),
                ],
                selectedValue: _selectedTab,
                itemWidth: 200,
                height: 44,
                backgroundColor: const Color(0xFFF1F5F9),
                border: Border.all(color: const Color(0xFFE2E8F0)),
                borderRadius: BorderRadius.circular(12),
                indicatorBorderRadius: BorderRadius.circular(9),
                activeTextColor: AppConstants.posGreenDark,
                inactiveTextColor: AppConstants.posTextMedium,
                activeIconColor: AppConstants.posGreenDark,
                inactiveIconColor: AppConstants.posTextMedium,
                onValueChanged: (tab) {
                  if (_selectedTab == tab) return;
                  setState(() => _selectedTab = tab);
                  if (tab == SmartOrderTab.ongoing) {
                    if (_ongoingOrders.isEmpty) {
                      _fetchOngoingOrders(showSpinner: true, reset: true);
                    }
                  } else {
                    _fetchCompletedOrders(
                      showSpinner: _completedOrders.isEmpty,
                      reset: _completedOrders.isEmpty,
                    );
                  }
                },
              ),
              if (_selectedTab == SmartOrderTab.completed && !isNarrow) ...[
                const Spacer(),
                Flexible(
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                    decoration: BoxDecoration(
                      color: const Color(0xFFF8FAFC),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: const Color(0xFFE2E8F0)),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.filter_alt_outlined, size: 14, color: AppConstants.posTextMedium),
                        const SizedBox(width: 6),
                        Flexible(
                          child: Text(
                            'Time Range: Register Open → Current Time',
                            style: GoogleFonts.inter(
                              fontSize: 12,
                              fontWeight: FontWeight.w500,
                              color: AppConstants.posTextMedium,
                            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ],
          );
        },
      ),
    );
  }

  // ── ONGOING ORDERS SECTION ────────────────────────────────────────────────

  Widget _buildOngoingSection() {
    if (_isLoadingOngoing) {
      return const Center(child: CircularProgressIndicator(color: AppConstants.posGreen));
    }

    if (_ongoingError != null) {
      return _buildErrorState(_ongoingError!, () => _fetchOngoingOrders(showSpinner: true));
    }

    if (_ongoingOrders.isEmpty) {
      return _buildEmptyOngoing();
    }

    return RefreshIndicator(
      onRefresh: () => _fetchOngoingOrders(showSpinner: false, reset: true),
      color: AppConstants.posGreen,
      child: ListView.builder(
        key: const ValueKey('smart_ordering_ongoing_list'),
        controller: _ongoingScrollController,
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.all(20),
        itemCount: _ongoingOrders.length + 1,
        itemBuilder: (_, i) {
          if (i == _ongoingOrders.length) {
            return _buildInfiniteScrollFooter(
              isLoadingMore: _isLoadingMoreOngoing,
              error: _ongoingLoadMoreError,
              hasMore: _hasMoreOngoing,
              loadedCount: _ongoingOrders.length,
              totalCount: _ongoingTotal,
              onRetry: _loadMoreOngoingOrders,
              label: 'ongoing orders',
            );
          }
          return _buildOngoingOrderCard(
            _ongoingOrders[i] as Map<String, dynamic>,
          );
        },
      ),
    );
  }

  Widget _buildOngoingOrderCard(Map<String, dynamic> order) {
    final orderId = AppConstants.parseInt(order['id']);
    final orderNum = order['order_number'] as String? ?? 'ORD-$orderId';
    final tableName = order['table_name'] as String? ?? '—';
    final floorName = order['floor_name'] as String? ?? '—';
    final customerName = order['customer_name'] as String?;
    final customerPhone = order['customer_phone'] as String?;
    final grandTotal = AppConstants.parseDouble(order['grand_total']);
    final createdAt = order['created_at'] as String?;
    final orderStatus = order['order_status'] as String? ?? 'KitchenIn';
    final items = order['items'] as List<dynamic>? ?? [];
    final isExpanded = _expandedOrderIds.contains(orderId);
    final isCompleting = _completingIds.contains(orderId);
    final elapsed = _formatElapsed(createdAt);

    final isPending = orderStatus == OrderService.statusPending;
    final rawPaymentMethod = (order['payment_method']?.toString() ?? '').trim();
    final isPayAtCounter =
        RegExp(r'^pay[\s_]+at[\s_]+counter$', caseSensitive: false)
            .hasMatch(rawPaymentMethod);
    final accentColor = isPending ? const Color(0xFF8B5CF6) : const Color(0xFFF59E0B);
    final bgColor = isPending ? const Color(0xFFF3E8FF) : const Color(0xFFFFF7ED);
    final borderColor = isPending ? const Color(0xFFE9D5FF) : const Color(0xFFFFE0A3);

    return Container(
      margin: const EdgeInsets.only(bottom: 16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: borderColor, width: 1.5),
        boxShadow: [
          BoxShadow(
            color: accentColor.withValues(alpha: 0.08),
            blurRadius: 12,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Header strip
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            decoration: BoxDecoration(
              color: bgColor,
              borderRadius: const BorderRadius.vertical(top: Radius.circular(14)),
            ),
            child: Row(
              children: [
                // Status badge
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  decoration: BoxDecoration(
                    color: accentColor,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        isPending ? Icons.pending_actions_rounded : Icons.kitchen_rounded,
                        size: 14,
                        color: Colors.white,
                      ),
                      const SizedBox(width: 4),
                      Text(
                        isPending ? 'Pending' : 'Kitchen In',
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

                // Smart Ordering Indicator Badge
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  decoration: BoxDecoration(
                    color: AppConstants.posGreenLight,
                    borderRadius: BorderRadius.circular(7),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.qr_code_2_rounded, size: 13, color: AppConstants.posGreenDark),
                      const SizedBox(width: 4),
                      Text(
                        'Smart Ordering',
                        style: GoogleFonts.inter(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          color: AppConstants.posGreenDark,
                        ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 10),

                // Table or Takeaway Tag
                if (tableName != '—') ...[
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                    decoration: BoxDecoration(
                      color: const Color(0xFFEFF6FF),
                      borderRadius: BorderRadius.circular(7),
                      border: Border.all(color: const Color(0xFFBFDBFE)),
                    ),
                    child: Text(
                      tableName,
                      style: GoogleFonts.inter(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: const Color(0xFF1D4ED8),
                      ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                    ),
                  ),
                  const SizedBox(width: 8),
                ] else ...[
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                    decoration: BoxDecoration(
                      color: const Color(0xFFF3F4F6),
                      borderRadius: BorderRadius.circular(7),
                    ),
                    child: Text(
                      'Takeaway',
                      style: GoogleFonts.inter(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: AppConstants.posTextDark,
                      ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                    ),
                  ),
                  const SizedBox(width: 8),
                ],

                // Order Number
                Expanded(
                  child: Text(
                    orderNum,
                    style: GoogleFonts.inter(
                      fontSize: 14,
                      fontWeight: FontWeight.w800,
                      color: AppConstants.posTextDark,
                    ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),

                // Elapsed time
                if (elapsed.isNotEmpty) ...[
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                    decoration: BoxDecoration(
                      color: borderColor,
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Text(
                      elapsed,
                      style: GoogleFonts.inter(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        color: isPending ? const Color(0xFF5B21B6) : const Color(0xFF92400E),
                      ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                    ),
                  ),
                  const SizedBox(width: 8),
                ],

                // Expand/collapse button
                Material(
                  color: Colors.transparent,
                  child: InkWell(
                    key: ValueKey('expand_btn_$orderId'),
                    onTap: () {
                      setState(() {
                        if (_expandedOrderIds.contains(orderId)) {
                          _expandedOrderIds.remove(orderId);
                        } else {
                          _expandedOrderIds.add(orderId);
                        }
                      });
                    },
                    borderRadius: BorderRadius.circular(6),
                    child: Container(
                      padding: const EdgeInsets.all(4),
                      decoration: BoxDecoration(
                        color: borderColor,
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: AnimatedRotation(
                        turns: isExpanded ? 0.5 : 0.0,
                        duration: const Duration(milliseconds: 240),
                        curve: Curves.easeInOut,
                        child: Icon(
                          Icons.keyboard_arrow_down_rounded,
                          size: 18,
                          color: isPending ? const Color(0xFF5B21B6) : const Color(0xFF92400E),
                        ),
                      ),
                    ),
                  ),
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
                // Info chips row
                Row(
                  children: [
                    if (floorName != '—') ...[
                      _infoChip(Icons.domain_rounded, floorName, const Color(0xFFEEF2FF), const Color(0xFF6366F1)),
                      const SizedBox(width: 8),
                    ],
                    if (tableName != '—') ...[
                      _infoChip(Icons.table_bar_rounded, tableName, AppConstants.posGreenLight, AppConstants.posGreen),
                      const SizedBox(width: 8),
                    ],
                    if (isPayAtCounter) ...[
                      _infoChip(
                        Icons.payments_outlined,
                        'Pay at Counter',
                        const Color(0xFFFFFBEB),
                        const Color(0xFFB45309),
                      ),
                      const SizedBox(width: 8),
                    ],
                    if (customerName != null && customerName.isNotEmpty) ...[
                      _infoChip(
                        Icons.person_rounded,
                        customerPhone != null && customerPhone.isNotEmpty
                            ? '$customerName ($customerPhone)'
                            : customerName,
                        const Color(0xFFF1F5F9),
                        AppConstants.posTextDark,
                      ),
                      const SizedBox(width: 8),
                    ],
                    const Spacer(),
                    Text(
                      _formatTime(createdAt),
                      style: GoogleFonts.inter(fontSize: 12, color: AppConstants.posTextLight).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                    ),
                  ],
                ),

                // Expandable items section
                AnimatedSize(
                  duration: const Duration(milliseconds: 250),
                  curve: Curves.easeInOut,
                  clipBehavior: Clip.hardEdge,
                  child: isExpanded
                      ? Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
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
                            ...items.map((item) {
                              final it = item as Map<String, dynamic>;
                              final rawName = it['product_name'] as String? ?? 'Product';
                              final qty = AppConstants.parseInt(it['quantity'], 1);
                              final price = AppConstants.parseDouble(it['price']);
                              final total = price * qty;

                              final nameLines = rawName.split('\n');
                              final mainName = nameLines.first;
                              final subLines = nameLines.skip(1).toList();
                              final itemNote = normalizeItemNote(
                                (it['notes'] ?? it['item_notes'])?.toString(),
                              );

                              return Padding(
                                padding: const EdgeInsets.symmetric(vertical: 4),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Row(
                                      children: [
                                        Container(
                                          width: 6,
                                          height: 6,
                                          decoration: BoxDecoration(
                                            shape: BoxShape.circle,
                                            color: accentColor,
                                          ),
                                        ),
                                        const SizedBox(width: 8),
                                        Expanded(
                                          child: Text(
                                            mainName,
                                            style: GoogleFonts.inter(
                                              fontSize: 13,
                                              fontWeight: FontWeight.w700,
                                              color: AppConstants.posTextDark,
                                            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                          ),
                                        ),
                                        Text(
                                          '× $qty',
                                          style: GoogleFonts.inter(
                                            fontSize: 13,
                                            fontWeight: FontWeight.w600,
                                            color: AppConstants.posTextMedium,
                                          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                        ),
                                        const SizedBox(width: 10),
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
                                            return Text(
                                              line,
                                              style: GoogleFonts.inter(
                                                fontSize: 11,
                                                fontWeight: FontWeight.w600,
                                                color: const Color(0xFFD97706),
                                              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                            );
                                          }).toList(),
                                        ),
                                      ),
                                    if (itemNote != null)
                                      Padding(
                                        padding: const EdgeInsets.only(left: 14, top: 4),
                                        child: ItemNoteChip(note: itemNote),
                                      ),
                                  ],
                                ),
                              );
                            }),
                            const SizedBox(height: 14),
                            const Divider(height: 1, color: Color(0xFFF3F4F6)),
                          ],
                        )
                      : const SizedBox(width: double.infinity, height: 0),
                ),

                const SizedBox(height: 14),

                // Total & Complete button
                Row(
                  children: [
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Total Amount',
                          style: GoogleFonts.inter(fontSize: 12, color: AppConstants.posTextMedium).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                        ),
                        Text(
                          formatCurrency(grandTotal),
                          style: GoogleFonts.inter(
                            fontSize: 20,
                            fontWeight: FontWeight.w800,
                            color: AppConstants.posGreen,
                          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                        ),
                      ],
                    ),
                    const Spacer(),
                    isCompleting
                        ? const SizedBox(
                            width: 150,
                            height: 42,
                            child: Center(
                              child: CircularProgressIndicator(
                                color: AppConstants.posGreen,
                                strokeWidth: 2.5,
                              ),
                            ),
                          )
                        : ElevatedButton.icon(
                            key: ValueKey('complete_btn_$orderId'),
                            onPressed: () => _completeOrder(order),
                            icon: const Icon(Icons.check_circle_rounded, size: 18, color: Colors.white),
                            label: Text(
                              'Complete Order',
                              style: GoogleFonts.inter(
                                fontSize: 13,
                                fontWeight: FontWeight.w700,
                                color: Colors.white,
                              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                            ),
                            style: ElevatedButton.styleFrom(
                              backgroundColor: AppConstants.posGreen,
                              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                              elevation: 0,
                            ),
                          ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildEmptyOngoing() {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 80,
            height: 80,
            decoration: BoxDecoration(
              color: const Color(0xFFFFF7ED),
              borderRadius: BorderRadius.circular(20),
            ),
            child: const Icon(Icons.qr_code_2_rounded, size: 40, color: Color(0xFFF59E0B)),
          ),
          const SizedBox(height: 16),
          Text(
            'No Ongoing Smart Orders',
            style: GoogleFonts.inter(
              fontSize: 18,
              fontWeight: FontWeight.w700,
              color: AppConstants.posTextDark,
            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
          ),
          const SizedBox(height: 8),
          Text(
            'Orders placed by customers through\nSmart Ordering QR will appear here in real time.',
            textAlign: TextAlign.center,
            style: GoogleFonts.inter(fontSize: 14, color: AppConstants.posTextLight, height: 1.5).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
          ),
          const SizedBox(height: 24),
          OutlinedButton.icon(
            onPressed: () => _fetchOngoingOrders(showSpinner: true),
            icon: const Icon(Icons.refresh_rounded, color: AppConstants.posGreen),
            label: Text(
              'Refresh',
              style: GoogleFonts.inter(color: AppConstants.posGreen, fontWeight: FontWeight.w600).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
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

  // ── COMPLETED ORDERS SECTION ──────────────────────────────────────────────

  Widget _buildCompletedSection() {
    if (_isLoadingCompleted) {
      return const Center(child: CircularProgressIndicator(color: AppConstants.posGreen));
    }

    if (_completedError != null) {
      return _buildErrorState(_completedError!, () => _fetchCompletedOrders(showSpinner: true));
    }

    final isRegisterOpen = _currentShift != null && _currentShift!.isOpen;

    return Column(
      children: [
        // Cash Register Range Status Banner
        Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
          decoration: BoxDecoration(
            color: isRegisterOpen ? const Color(0xFFF0FDF4) : const Color(0xFFFFFBEB),
            border: Border(
              bottom: BorderSide(
                color: isRegisterOpen ? const Color(0xFFBBF7D0) : const Color(0xFFFDE68A),
              ),
            ),
          ),
          child: Row(
            children: [
              Icon(
                isRegisterOpen ? Icons.check_circle_rounded : Icons.info_outline_rounded,
                size: 18,
                color: isRegisterOpen ? const Color(0xFF16A34A) : const Color(0xFFD97706),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  isRegisterOpen
                      ? 'Filtered by Cash Register shift: Opened at ${_formatTime(_currentShift!.openedAt.toIso8601String())} up to Current Time.'
                      : 'Cash Register is currently closed. Showing completed Smart Orders within current operating window.',
                  style: GoogleFonts.inter(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    color: isRegisterOpen ? const Color(0xFF15803D) : const Color(0xFFB45309),
                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                ),
              ),
            ],
          ),
        ),

        Expanded(
          child: _completedOrders.isEmpty
              ? _buildEmptyCompleted()
              : RefreshIndicator(
                  onRefresh: () =>
                      _fetchCompletedOrders(showSpinner: false, reset: true),
                  color: AppConstants.posGreen,
                  child: ListView.builder(
                    key: const ValueKey('smart_ordering_completed_list'),
                    controller: _completedScrollController,
                    physics: const AlwaysScrollableScrollPhysics(),
                    padding: const EdgeInsets.all(20),
                    itemCount: _completedOrders.length + 1,
                    itemBuilder: (_, i) {
                      if (i == _completedOrders.length) {
                        return _buildInfiniteScrollFooter(
                          isLoadingMore: _isLoadingMoreCompleted,
                          error: _completedLoadMoreError,
                          hasMore: _hasMoreCompleted,
                          loadedCount: _completedOrders.length,
                          totalCount: _completedTotal,
                          onRetry: _loadMoreCompletedOrders,
                          label: 'completed orders',
                        );
                      }
                      return _buildCompletedOrderCard(
                        _completedOrders[i] as Map<String, dynamic>,
                      );
                    },
                  ),
                ),
        ),
      ],
    );
  }

  Widget _buildCompletedOrderCard(Map<String, dynamic> order) {
    final orderId = AppConstants.parseInt(order['id']);
    final orderNum = order['order_number'] as String? ?? 'ORD-$orderId';
    final tableName = order['table_name'] as String? ?? '—';
    final customerName = order['customer_name'] as String?;
    final customerPhone = order['customer_phone'] as String?;
    final paymentMethod = order['payment_method'] as String? ?? 'Card';
    final grandTotal = AppConstants.parseDouble(order['grand_total']);
    final createdAt = order['created_at'] as String?;
    final items = order['items'] as List<dynamic>? ?? [];
    final isExpanded = _expandedOrderIds.contains(orderId);
    final isPrinting = _printingIds.contains(orderId);

    return Container(
      margin: const EdgeInsets.only(bottom: 16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFFE5E7EB), width: 1.2),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.035),
            blurRadius: 8,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Header
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            decoration: const BoxDecoration(
              color: Color(0xFFF9FAFB),
              borderRadius: BorderRadius.vertical(top: Radius.circular(14)),
              border: Border(bottom: BorderSide(color: Color(0xFFE5E7EB))),
            ),
            child: Row(
              children: [
                // Completed status chip
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  decoration: BoxDecoration(
                    color: const Color(0xFFF0FDF4),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: const Color(0xFFBBF7D0)),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.check_circle_rounded, size: 14, color: Color(0xFF16A34A)),
                      const SizedBox(width: 5),
                      Text(
                        'Completed',
                        style: GoogleFonts.inter(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: const Color(0xFF16A34A),
                        ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 10),

                // Smart Ordering Tag
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  decoration: BoxDecoration(
                    color: AppConstants.posGreenLight,
                    borderRadius: BorderRadius.circular(7),
                  ),
                  child: Text(
                    'Smart Ordering',
                    style: GoogleFonts.inter(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      color: AppConstants.posGreenDark,
                    ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                  ),
                ),
                const SizedBox(width: 8),

                // Table / Takeaway
                if (tableName != '—') ...[
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                    decoration: BoxDecoration(
                      color: const Color(0xFFEFF6FF),
                      borderRadius: BorderRadius.circular(7),
                      border: Border.all(color: const Color(0xFFBFDBFE)),
                    ),
                    child: Text(
                      tableName,
                      style: GoogleFonts.inter(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: const Color(0xFF1D4ED8),
                      ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                    ),
                  ),
                  const SizedBox(width: 8),
                ] else ...[
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                    decoration: BoxDecoration(
                      color: const Color(0xFFF3F4F6),
                      borderRadius: BorderRadius.circular(7),
                    ),
                    child: Text(
                      'Takeaway',
                      style: GoogleFonts.inter(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: AppConstants.posTextDark,
                      ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                    ),
                  ),
                  const SizedBox(width: 8),
                ],

                Expanded(
                  child: Text(
                    orderNum,
                    style: GoogleFonts.inter(
                      fontSize: 14,
                      fontWeight: FontWeight.w800,
                      color: AppConstants.posTextDark,
                    ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),

                // Expand button
                Material(
                  color: Colors.transparent,
                  child: InkWell(
                    key: ValueKey('completed_expand_btn_$orderId'),
                    onTap: () {
                      setState(() {
                        if (_expandedOrderIds.contains(orderId)) {
                          _expandedOrderIds.remove(orderId);
                        } else {
                          _expandedOrderIds.add(orderId);
                        }
                      });
                    },
                    borderRadius: BorderRadius.circular(6),
                    child: Container(
                      padding: const EdgeInsets.all(4),
                      decoration: BoxDecoration(
                        color: const Color(0xFFE5E7EB),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: AnimatedRotation(
                        turns: isExpanded ? 0.5 : 0.0,
                        duration: const Duration(milliseconds: 240),
                        curve: Curves.easeInOut,
                        child: const Icon(
                          Icons.keyboard_arrow_down_rounded,
                          size: 18,
                          color: AppConstants.posTextDark,
                        ),
                      ),
                    ),
                  ),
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
                // Info row
                Row(
                  children: [
                    _infoChip(Icons.payments_rounded, paymentMethod, const Color(0xFFF3F4F6), AppConstants.posTextDark),
                    const SizedBox(width: 8),
                    if (customerName != null && customerName.isNotEmpty) ...[
                      _infoChip(
                        Icons.person_rounded,
                        customerPhone != null && customerPhone.isNotEmpty
                            ? '$customerName ($customerPhone)'
                            : customerName,
                        const Color(0xFFF1F5F9),
                        AppConstants.posTextDark,
                      ),
                      const SizedBox(width: 8),
                    ],
                    const Spacer(),
                    Text(
                      _formatTime(createdAt),
                      style: GoogleFonts.inter(fontSize: 12, color: AppConstants.posTextLight).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                    ),
                  ],
                ),

                // Expandable items
                AnimatedSize(
                  duration: const Duration(milliseconds: 250),
                  curve: Curves.easeInOut,
                  clipBehavior: Clip.hardEdge,
                  child: isExpanded
                      ? Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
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
                            ...items.map((item) {
                              final it = item as Map<String, dynamic>;
                              final rawName = it['product_name'] as String? ?? 'Product';
                              final qty = AppConstants.parseInt(it['quantity'], 1);
                              final price = AppConstants.parseDouble(it['price']);
                              final total = price * qty;
                              final itemNote = normalizeItemNote(
                                (it['notes'] ?? it['item_notes'])?.toString(),
                              );

                              return Padding(
                                padding: const EdgeInsets.symmetric(vertical: 3),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Row(
                                      children: [
                                        Container(
                                          width: 5,
                                          height: 5,
                                          decoration: const BoxDecoration(
                                            shape: BoxShape.circle,
                                            color: Color(0xFF16A34A),
                                          ),
                                        ),
                                        const SizedBox(width: 8),
                                        Expanded(
                                          child: Text(
                                            rawName,
                                            style: GoogleFonts.inter(
                                              fontSize: 13,
                                              fontWeight: FontWeight.w600,
                                              color: AppConstants.posTextDark,
                                            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                          ),
                                        ),
                                        Text(
                                          '× $qty',
                                          style: GoogleFonts.inter(
                                            fontSize: 12.5,
                                            fontWeight: FontWeight.w500,
                                            color: AppConstants.posTextMedium,
                                          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                        ),
                                        const SizedBox(width: 10),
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
                                    if (itemNote != null)
                                      Padding(
                                        padding: const EdgeInsets.only(left: 13, top: 4),
                                        child: ItemNoteChip(note: itemNote),
                                      ),
                                  ],
                                ),
                              );
                            }),
                            const SizedBox(height: 14),
                            const Divider(height: 1, color: Color(0xFFF3F4F6)),
                          ],
                        )
                      : const SizedBox(width: double.infinity, height: 0),
                ),

                const SizedBox(height: 14),

                // Total and Reprint button
                Row(
                  children: [
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Paid Amount',
                          style: GoogleFonts.inter(fontSize: 12, color: AppConstants.posTextMedium).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                        ),
                        Text(
                          formatCurrency(grandTotal),
                          style: GoogleFonts.inter(
                            fontSize: 19,
                            fontWeight: FontWeight.w800,
                            color: AppConstants.posGreen,
                          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                        ),
                      ],
                    ),
                    const Spacer(),
                    isPrinting
                        ? const SizedBox(
                            width: 130,
                            height: 40,
                            child: Center(
                              child: CircularProgressIndicator(
                                color: AppConstants.posGreen,
                                strokeWidth: 2.2,
                              ),
                            ),
                          )
                        : OutlinedButton.icon(
                            key: ValueKey('reprint_btn_$orderId'),
                            onPressed: () => _reprintReceipt(order),
                            icon: const Icon(Icons.print_rounded, size: 16, color: AppConstants.posGreenDark),
                            label: Text(
                              'Reprint Receipt',
                              style: GoogleFonts.inter(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w700,
                                color: AppConstants.posGreenDark,
                              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                            ),
                            style: OutlinedButton.styleFrom(
                              side: const BorderSide(color: AppConstants.posGreenBorder),
                              backgroundColor: AppConstants.posGreenLight,
                              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                            ),
                          ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildEmptyCompleted() {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 80,
            height: 80,
            decoration: BoxDecoration(
              color: const Color(0xFFF0FDF4),
              borderRadius: BorderRadius.circular(20),
            ),
            child: const Icon(Icons.check_circle_outline_rounded, size: 40, color: Color(0xFF16A34A)),
          ),
          const SizedBox(height: 16),
          Text(
            'No Completed Smart Orders',
            style: GoogleFonts.inter(
              fontSize: 18,
              fontWeight: FontWeight.w700,
              color: AppConstants.posTextDark,
            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
          ),
          const SizedBox(height: 8),
          Text(
            'No completed orders placed through Smart Ordering\nfound within the current Cash Register time range.',
            textAlign: TextAlign.center,
            style: GoogleFonts.inter(fontSize: 14, color: AppConstants.posTextLight, height: 1.5).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
          ),
          const SizedBox(height: 24),
          OutlinedButton.icon(
            onPressed: () => _fetchCompletedOrders(showSpinner: true),
            icon: const Icon(Icons.refresh_rounded, color: AppConstants.posGreen),
            label: Text(
              'Refresh',
              style: GoogleFonts.inter(color: AppConstants.posGreen, fontWeight: FontWeight.w600).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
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

  Widget _buildErrorState(String error, VoidCallback onRetry) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.error_outline_rounded, size: 48, color: Color(0xFFDC2626)),
            const SizedBox(height: 14),
            Text(
              'Something went wrong',
              style: GoogleFonts.inter(fontSize: 17, fontWeight: FontWeight.w700, color: AppConstants.posTextDark).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
            ),
            const SizedBox(height: 6),
            Text(
              error,
              textAlign: TextAlign.center,
              style: GoogleFonts.inter(fontSize: 13, color: AppConstants.posTextMedium).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
            ),
            const SizedBox(height: 18),
            ElevatedButton.icon(
              onPressed: onRetry,
              icon: const Icon(Icons.refresh_rounded, size: 16, color: Colors.white),
              label: Text(
                'Try Again',
                style: GoogleFonts.inter(fontSize: 13, fontWeight: FontWeight.w600, color: Colors.white).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
              ),
              style: ElevatedButton.styleFrom(
                backgroundColor: AppConstants.posGreen,
                padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 11),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildInfiniteScrollFooter({
    required bool isLoadingMore,
    required String? error,
    required bool hasMore,
    required int loadedCount,
    required int totalCount,
    required VoidCallback onRetry,
    required String label,
  }) {
    if (isLoadingMore) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 16),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const SizedBox(
              width: 18,
              height: 18,
              child: CircularProgressIndicator(
                strokeWidth: 2.2,
                color: AppConstants.posGreen,
              ),
            ),
            const SizedBox(width: 10),
            Text(
              'Loading more $label...',
              style: GoogleFonts.inter(
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
                color: AppConstants.posTextMedium,
              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
            ),
          ],
        ),
      );
    }

    if (error != null) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 12),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const Icon(
              Icons.error_outline_rounded,
              size: 16,
              color: AppConstants.posRed,
            ),
            const SizedBox(width: 8),
            Flexible(
              child: Text(
                error,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: GoogleFonts.inter(
                  fontSize: 12.5,
                  color: AppConstants.posRed,
                ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
              ),
            ),
            const SizedBox(width: 10),
            TextButton.icon(
              onPressed: onRetry,
              icon: const Icon(Icons.refresh_rounded, size: 15),
              label: const Text('Retry'),
              style: TextButton.styleFrom(
                foregroundColor: AppConstants.posGreenDark,
              ),
            ),
          ],
        ),
      );
    }

    final footerText = hasMore
        ? (totalCount > loadedCount
            ? 'Showing $loadedCount of $totalCount $label — scroll to load more'
            : 'Showing $loadedCount $label — scroll to load more')
        : 'All $loadedCount $label loaded';

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 14),
      child: Center(
        child: Text(
          footerText,
          style: GoogleFonts.inter(
            fontSize: 12,
            fontWeight: FontWeight.w500,
            color: AppConstants.posTextLight,
          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
        ),
      ),
    );
  }

  Widget _infoChip(IconData icon, String label, Color bg, Color fg) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(8)),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 14, color: fg),
          const SizedBox(width: 5),
          Text(label, style: GoogleFonts.inter(fontSize: 12, fontWeight: FontWeight.w600, color: fg).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil'])),
        ],
      ),
    );
  }
}
