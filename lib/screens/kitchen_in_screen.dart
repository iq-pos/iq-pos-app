import 'dart:async';

import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import '../constants/app_constants.dart';
import '../models/receipt_model.dart';
import '../services/app_mode_controller.dart';
import '../services/floor_table_service.dart';
import '../services/order_service.dart';
import '../services/product_service.dart';
import '../services/receipt_auto_print.dart';
import '../services/receipt_service.dart';
import '../services/socket_service.dart';
import '../widgets/api_error_toaster.dart';
import '../widgets/cash_float/register_closed_dialog.dart';
import '../widgets/payment_method_dialog.dart';
import '../widgets/product_sync_required_dialog.dart';
import '../widgets/cart_item_note_dialog.dart';
import '../widgets/receipt_preview_dialog.dart';
import '../utils/order_void_helper.dart';
import 'kitchen_mode_screen.dart';
import 'ods_screen.dart';

// ══════════════════════════════════════════════════════
//  KITCHEN IN ORDERS SCREEN
//
//  Shows all Dine-In orders with status = 'KitchenIn'.
//  Staff can mark each order as Completed, which:
//    1. Updates order_status → Completed
//    2. Frees the table (status → Available)
//    3. Removes the card from this page automatically
// ══════════════════════════════════════════════════════

class KitchenInScreen extends StatefulWidget {
  final VoidCallback? onMenuToggle;
  final bool showTopBar;

  const KitchenInScreen({
    super.key,
    this.onMenuToggle,
    this.showTopBar = true,
  });

  @override
  State<KitchenInScreen> createState() => KitchenInScreenState();
}

class KitchenInScreenState extends State<KitchenInScreen> {
  bool _isLoading          = true;
  List<dynamic> _orders    = [];

  /// Public method to refresh kitchen orders
  void refreshOrders() => _fetchKitchenOrders();

  /// Tracks order IDs that have their item details expanded.
  final Set<int> _expandedOrderIds = {};

  /// Orders with a completion in flight. Prevents double-tap and defers
  /// any live-order refresh until the write commits.
  final Set<int> _completingIds = {};

  /// Orders with a void operation in flight.
  final Set<int> _voidingIds = {};

  StreamSubscription<OrderEvent>? _orderSub;
  StreamSubscription<DateTime?>? _reconnectedSub;
  Timer? _refreshDebounce;
  int _fetchSeq = 0;

  /// Live order arrived while a completion was in flight — flush after.
  bool _refreshQueued = false;

  @override
  void initState() {
    super.initState();
    _fetchKitchenOrders();

    // This board used to fetch once and never again, so a Dine-In order sent
    // from a handheld sat on the server until someone reopened the screen —
    // the kitchen was the last part of the restaurant to learn about the food
    // it was supposed to be cooking. The Quick Sale board next door has watched
    // the live feed all along; this is the same treatment.
    _orderSub = SocketService.instance.onOrderChanged.listen(_onLiveOrder);
    _reconnectedSub = SocketService.instance.onReconnected.listen((_) {
      if (!mounted || AppModeController.instance.isOfflineMode) return;
      _scheduleDebouncedRefresh();
    });
  }

  @override
  void dispose() {
    _refreshDebounce?.cancel();
    _orderSub?.cancel();
    _reconnectedSub?.cancel();
    super.dispose();
  }

  void _onLiveOrder(OrderEvent event) {
    if (!mounted || AppModeController.instance.isOfflineMode) return;
    // Quick Sales belong to the Kitchen In (T) board, not this one.
    if (!event.isDineIn) return;

    // Completed / Cancelled Dine-In orders drop off in place without HTTP refetch.
    if (event.isCompleted || event.orderStatus == OrderService.statusCancelled) {
      final hasMatch = _orders.any(
        (o) => AppConstants.parseInt((o as Map<String, dynamic>)['id']) == event.orderId,
      );
      if (hasMatch && !_completingIds.contains(event.orderId)) {
        setState(() {
          _orders.removeWhere(
            (o) => AppConstants.parseInt((o as Map<String, dynamic>)['id']) == event.orderId,
          );
          _expandedOrderIds.remove(event.orderId);
        });
      }
      return;
    }

    // A refetch mid-completion or mid-void would resurrect the card before the
    // server has committed the update/deletion.
    if (_completingIds.isNotEmpty || _voidingIds.isNotEmpty) {
      _refreshQueued = true;
      return;
    }

    _scheduleDebouncedRefresh();
  }

  void _scheduleDebouncedRefresh() {
    _refreshDebounce?.cancel();
    _refreshDebounce = Timer(const Duration(milliseconds: 300), () {
      if (!mounted) return;
      if (_completingIds.isNotEmpty || _voidingIds.isNotEmpty) {
        _refreshQueued = true;
        return;
      }
      _fetchKitchenOrders(showSpinner: false);
    });
  }

  /// [showSpinner] is false for a socket-driven refresh: blanking the board to
  /// a spinner every time another terminal rings an order would make it
  /// unreadable during a rush.
  Future<void> _fetchKitchenOrders({bool showSpinner = true}) async {
    final seq = ++_fetchSeq;
    if (showSpinner) setState(() => _isLoading = true);
    final res = await OrderService.instance.getKitchenInOrders();
    if (!mounted || seq != _fetchSeq) return;
    setState(() {
      _orders    = res['success'] == true ? (res['orders'] as List<dynamic>? ?? []) : <dynamic>[];
      _isLoading = false;
    });
  }

  /// Runs a refresh that arrived while a write held the board.
  void _flushQueuedRefresh() {
    if (_completingIds.isNotEmpty || _voidingIds.isNotEmpty || !_refreshQueued) return;
    _refreshQueued = false;
    _fetchKitchenOrders(showSpinner: false);
  }

  /// Completes the POS order — the ONLY action on this (POS-facing) sidebar.
  ///
  /// 1. Sets order_status → Completed  (POS side only)
  /// 2. Frees the table → Available
  /// 3. Prints kitchen delta + customer receipt
  /// 4. Removes the card from the sidebar
  ///
  /// Does NOT touch kitchen_ticket_status. The kitchen ticket continues to
  /// show in Kitchen Mode as Preparing until kitchen staff close it.
  Future<void> _completeOrder(Map<String, dynamic> order) async {
    final orderId = AppConstants.parseInt(order['id']);
    final orderNum = order['order_number'] as String?;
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
          ? 'Dine-In · $tableName'
          : 'Dine-In · Kitchen In',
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
          throw Exception(res['message'] as String? ?? 'Failed to complete order');
        }

        if (tableId != null) {
          await FloorTableService.instance.updateTableStatus(tableId, 'Available');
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

        return ReceiptLoadPayload(
          order: ReceiptOrder.fromOrderMap(full),
          items: ReceiptData.itemsFromOrderMap(full),
          businessName: resolvedName,
        );
      },
    );

    if (!mounted) return;

    if (receiptDone == true) {
      setState(() {
        _orders.removeWhere(
          (o) => AppConstants.parseInt((o as Map<String, dynamic>)['id']) == orderId,
        );
        _completingIds.remove(orderId);
        _expandedOrderIds.remove(orderId);
      });

      _showSnackBar('Order completed ($selectedPaymentMethod)! Table is now available.');
      _flushQueuedRefresh();
    } else {
      setState(() => _completingIds.remove(orderId));
      _flushQueuedRefresh();
    }
  }

  /// Voids a Dine-In order from Kitchen In:
  /// - Pending status (if encountered): directly deletes without Dine-In Void flow
  /// - KitchenIn status: executes exact Dine-In table-cart Void functionality
  Future<void> _voidOrder(Map<String, dynamic> order) async {
    final orderId = AppConstants.parseInt(order['id']);
    if (orderId == 0 ||
        _completingIds.contains(orderId) ||
        _voidingIds.contains(orderId)) {
      return;
    }

    final orderNum = order['order_number'] as String? ?? 'ORD-0000';
    final tableName = order['table_name'] as String?;
    final status = order['order_status'] as String? ?? OrderService.statusKitchenIn;

    if (status == OrderService.statusPending) {
      setState(() => _voidingIds.add(orderId));
      final res = await OrderVoidHelper.deletePendingOrder(order: order);
      if (!mounted) return;
      if (res['success'] == true) {
        setState(() {
          _orders.removeWhere(
            (o) => AppConstants.parseInt((o as Map<String, dynamic>)['id']) == orderId,
          );
          _voidingIds.remove(orderId);
          _expandedOrderIds.remove(orderId);
        });
        _showSnackBar('Order #$orderNum deleted.');
        _flushQueuedRefresh();
      } else {
        setState(() => _voidingIds.remove(orderId));
        _showSnackBar(
          res['message'] as String? ?? 'Could not delete order.',
          isError: true,
        );
        _flushQueuedRefresh();
      }
      return;
    }

    final confirmed = await OrderVoidHelper.showVoidOrderConfirmDialog(
      context,
      orderNumber: orderNum,
      tableName: tableName,
      voidedItems: VoidItemSummary.listFromOrderMap(order),
    );
    if (!confirmed || !mounted) return;

    setState(() => _voidingIds.add(orderId));
    final res = await OrderVoidHelper.voidKitchenInOrder(
      order: order,
      abortIfDeleteFails: true,
    );
    if (!mounted) return;

    if (res['success'] == true) {
      setState(() {
        _orders.removeWhere(
          (o) => AppConstants.parseInt((o as Map<String, dynamic>)['id']) == orderId,
        );
        _voidingIds.remove(orderId);
        _expandedOrderIds.remove(orderId);
      });
      final tableLabel = (tableName != null && tableName.trim().isNotEmpty && tableName != '—')
          ? ' for ${tableName.trim()}'
          : '';
      _showSnackBar('Order #$orderNum$tableLabel has been voided.', isError: true);
      _flushQueuedRefresh();
    } else {
      setState(() => _voidingIds.remove(orderId));
      _showSnackBar(
        res['message'] as String? ?? 'Could not void order.',
        isError: true,
      );
      _flushQueuedRefresh();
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
    if (rawTime == null || rawTime.isEmpty) return '—';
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

  // ══════════════════════════════════════════════════
  //  BUILD
  // ══════════════════════════════════════════════════

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (widget.showTopBar) _buildTopBar(),
        Expanded(
          child: _isLoading
              ? const Center(child: CircularProgressIndicator(color: AppConstants.posGreen))
              : _orders.isEmpty
                  ? _buildEmptyState()
                  : RefreshIndicator(
                      onRefresh:    _fetchKitchenOrders,
                      color:        AppConstants.posGreen,
                      child: _buildOrderList(),
                    ),
        ),
      ],
    );
  }

  // ── TOP BAR ──────────────────────────────────────────────────

  Widget _buildTopBar() {
    return Container(
      width: double.infinity,
      height: 64,
      padding: const EdgeInsets.symmetric(horizontal: 16),
      decoration: const BoxDecoration(
        color:  Colors.white,
        border: Border(bottom: BorderSide(color: Color(0xFFF0F0F0))),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              GestureDetector(
                onTap: widget.onMenuToggle,
                child: Container(
                  width: 36, height: 36,
                  decoration: BoxDecoration(color: const Color(0xFFF5F5F5), borderRadius: BorderRadius.circular(9)),
                  child: const Icon(Icons.menu_rounded, size: 20, color: Color(0xFF6B7280)),
                ),
              ),
              const SizedBox(width: 14),

              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                decoration: BoxDecoration(
                  color:        const Color(0xFFFFF7ED),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: const Icon(Icons.kitchen_rounded, size: 20, color: Color(0xFFF59E0B)),
              ),
              const SizedBox(width: 10),

              Text(
                'Kitchen In Orders',
                style: GoogleFonts.inter(fontSize: 18, fontWeight: FontWeight.w800, color: AppConstants.posTextDark).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
              ),
              const SizedBox(width: 10),

              // Live badge
              if (!_isLoading)
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  decoration: BoxDecoration(
                    color:        _orders.isEmpty ? AppConstants.posGreenLight : const Color(0xFFFFF7ED),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Text(
                    '${_orders.length} active',
                    style: GoogleFonts.inter(
                      fontSize:   12,
                      fontWeight: FontWeight.w700,
                      color:      _orders.isEmpty ? AppConstants.posGreen : const Color(0xFFF59E0B),
                    ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                  ),
                ),
            ],
          ),

          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              // ODS Mode button
              ElevatedButton.icon(
                onPressed: () {
                  Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) => const OdsScreen(
                        initialTab: OdsModeTab.dineIn,
                      ),
                    ),
                  ).then((_) => _fetchKitchenOrders(showSpinner: false));
                },
                icon:  const Icon(Icons.display_settings_rounded, size: 18, color: Colors.white),
                label: Text(
                  'ODS Mode',
                  style: GoogleFonts.inter(fontSize: 13, fontWeight: FontWeight.w700, color: Colors.white).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                ),
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFF6366F1),
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                  shape:   RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                  elevation: 0,
                ),
              ),
              const SizedBox(width: 10),

              // Kitchen Mode button
              ElevatedButton.icon(
                onPressed: () {
                  Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) => const KitchenModeScreen(
                        initialTab: KitchenModeTab.both,
                      ),
                    ),
                  ).then((_) => _fetchKitchenOrders(showSpinner: false));
                },
                icon:  const Icon(Icons.fullscreen_rounded, size: 18, color: Colors.white),
                label: Text(
                  'Kitchen Mode',
                  style: GoogleFonts.inter(fontSize: 13, fontWeight: FontWeight.w700, color: Colors.white).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                ),
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppConstants.posGreen,
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                  shape:   RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                  elevation: 0,
                ),
              ),
              const SizedBox(width: 10),

              // Refresh button
              OutlinedButton.icon(
                onPressed: _fetchKitchenOrders,
                icon:  const Icon(Icons.refresh_rounded, size: 18, color: AppConstants.posGreen),
                label: Text('Refresh', style: GoogleFonts.inter(fontSize: 13, fontWeight: FontWeight.w600, color: AppConstants.posTextDark).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil'])),
                style: OutlinedButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                  shape:   RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                  side:    const BorderSide(color: Color(0xFFE5E7EB)),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  // ── EMPTY STATE ───────────────────────────────────────────────

  Widget _buildEmptyState() {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 80, height: 80,
            decoration: BoxDecoration(
              color:        const Color(0xFFFFF7ED),
              borderRadius: BorderRadius.circular(20),
            ),
            child: const Icon(Icons.kitchen_rounded, size: 40, color: Color(0xFFF59E0B)),
          ),
          const SizedBox(height: 16),
          Text(
            'No Kitchen In Orders',
            style: GoogleFonts.inter(fontSize: 18, fontWeight: FontWeight.w700, color: AppConstants.posTextDark).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
          ),
          const SizedBox(height: 8),
          Text(
            'All caught up! Orders sent to kitchen\nwill appear here.',
            textAlign: TextAlign.center,
            style:     GoogleFonts.inter(fontSize: 14, color: AppConstants.posTextLight, height: 1.5).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
          ),
          const SizedBox(height: 24),
          OutlinedButton.icon(
            onPressed: _fetchKitchenOrders,
            icon:  const Icon(Icons.refresh_rounded, color: AppConstants.posGreen),
            label: Text('Refresh', style: GoogleFonts.inter(color: AppConstants.posGreen, fontWeight: FontWeight.w600).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil'])),
            style: OutlinedButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
              shape:   RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
              side:    const BorderSide(color: AppConstants.posGreen),
            ),
          ),
        ],
      ),
    );
  }

  // ── ORDER LIST ────────────────────────────────────────────────

  Widget _buildOrderList() {
    return ListView.builder(
      padding:     const EdgeInsets.all(20),
      itemCount:   _orders.length,
      itemBuilder: (_, i) => _buildOrderCard(_orders[i] as Map<String, dynamic>),
    );
  }

  Widget _buildOrderCard(Map<String, dynamic> order) {
    final orderId    = AppConstants.parseInt(order['id']);
    final orderNum   = order['order_number'] as String? ?? 'ORD-0000';
    final floorName  = order['floor_name']   as String? ?? '—';
    final tableName  = order['table_name']   as String? ?? '—';
    final grandTotal = AppConstants.parseDouble(order['grand_total']);
    final createdAt  = order['created_at']   as String?;
    final items      = order['items']        as List<dynamic>? ?? [];
    final isCompleting = _completingIds.contains(orderId);
    final isVoiding    = _voidingIds.contains(orderId);
    final isExpanded   = _expandedOrderIds.contains(orderId);

    // Elapsed time badge
    String elapsed = '';
    if (createdAt != null) {
      try {
        final created = DateTime.parse(createdAt).toLocal();
        final diff    = DateTime.now().difference(created);
        if (diff.inMinutes < 60) {
          elapsed = '${diff.inMinutes} min ago';
        } else {
          elapsed = '${diff.inHours}h ${diff.inMinutes % 60}m ago';
        }
      } catch (_) {}
    }

    return Container(
      margin:     const EdgeInsets.only(bottom: 16),
      decoration: BoxDecoration(
        color:        Colors.white,
        borderRadius: BorderRadius.circular(16),
        border:       Border.all(color: const Color(0xFFFFE0A3), width: 1.5),
        boxShadow: [
          BoxShadow(
            color:      const Color(0xFFF59E0B).withValues(alpha: 0.08),
            blurRadius: 12,
            offset:     const Offset(0, 3),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Card header — amber strip
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            decoration: const BoxDecoration(
              color:        Color(0xFFFFF7ED),
              borderRadius: BorderRadius.vertical(top: Radius.circular(14)),
            ),
            child: Row(
              children: [
                // Kitchen In status badge
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  decoration: BoxDecoration(
                    color:        const Color(0xFFF59E0B),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.kitchen_rounded, size: 14, color: Colors.white),
                      const SizedBox(width: 4),
                      Text('Kitchen In', style: GoogleFonts.inter(fontSize: 12, fontWeight: FontWeight.w700, color: Colors.white).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil'])),
                    ],
                  ),
                ),
                const SizedBox(width: 10),

                // Table name (prominent, for easy reading)
                if (tableName != '—') ...[
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                    decoration: BoxDecoration(
                      color:        AppConstants.posGreenLight,
                      borderRadius: BorderRadius.circular(7),
                    ),
                    child: Text(
                      tableName,
                      style: GoogleFonts.inter(fontSize: 12, fontWeight: FontWeight.w700, color: AppConstants.posGreen).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                    ),
                  ),
                  const SizedBox(width: 8),
                ],

                // Order number fills remaining width so right-corner controls stay aligned
                Expanded(
                  child: Text(
                    orderNum,
                    style: GoogleFonts.inter(fontSize: 14, fontWeight: FontWeight.w800, color: AppConstants.posTextDark).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                const SizedBox(width: 8),

                // Elapsed time
                if (elapsed.isNotEmpty) ...[
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                    decoration: BoxDecoration(
                      color:        const Color(0xFFFFE0A3),
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Text(elapsed, style: GoogleFonts.inter(fontSize: 11, fontWeight: FontWeight.w600, color: const Color(0xFF92400E)).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil'])),
                  ),
                  const SizedBox(width: 8),
                ],

                // Expand/collapse icon button
                Material(
                  color: Colors.transparent,
                  child: InkWell(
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
                        color: const Color(0xFFFFE0A3),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: AnimatedRotation(
                        turns: isExpanded ? 0.5 : 0.0,
                        duration: const Duration(milliseconds: 250),
                        curve: Curves.easeInOut,
                        child: const Icon(
                          Icons.keyboard_arrow_down_rounded,
                          size: 18,
                          color: Color(0xFF92400E),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),

          // Card body
          Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Floor & Table row
                Row(
                  children: [
                    _infoChip(Icons.domain_rounded, floorName, const Color(0xFFEEF2FF), const Color(0xFF6366F1)),
                    const SizedBox(width: 8),
                    _infoChip(Icons.table_bar_rounded, tableName, AppConstants.posGreenLight, AppConstants.posGreen),
                    const Spacer(),
                    // Order time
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
                            // Items list
                            Text('Items (${items.length})', style: GoogleFonts.inter(fontSize: 13, fontWeight: FontWeight.w700, color: AppConstants.posTextDark).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil'])),
                            const SizedBox(height: 8),
                            ...items.map((item) {
                              final it = item as Map<String, dynamic>;
                              final rawName = it['product_name'] as String? ?? 'Product';
                              final qty   = AppConstants.parseInt(it['quantity'], 1);
                              final price = AppConstants.parseDouble(it['price']);
                              final total = price * qty;

                              final nameLines = rawName.split('\n');
                              final mainName  = nameLines.first;
                              final subLines  = ReceiptItem.buildOrderItemSubLines(it);
                              final itemNote  = normalizeItemNote((it['notes'] ?? it['item_notes'])?.toString());

                              return Padding(
                                padding: const EdgeInsets.symmetric(vertical: 4),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Row(
                                      children: [
                                        Container(
                                          width: 6, height: 6,
                                          decoration: const BoxDecoration(shape: BoxShape.circle, color: Color(0xFFF59E0B)),
                                        ),
                                        const SizedBox(width: 8),
                                        Expanded(
                                          child: Text(
                                            mainName,
                                            style: GoogleFonts.inter(fontSize: 13, fontWeight: FontWeight.w700, color: AppConstants.posTextDark).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                          ),
                                        ),
                                        Text(
                                          '× $qty',
                                          style: GoogleFonts.inter(fontSize: 13, fontWeight: FontWeight.w600, color: AppConstants.posTextMedium).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                        ),
                                        const SizedBox(width: 10),
                                        Text(
                                          '₹${total.toStringAsFixed(2)}',
                                          style: GoogleFonts.inter(fontSize: 13, fontWeight: FontWeight.w700, color: AppConstants.posTextDark).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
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
                                            final color = isCombo ? const Color(0xFFD97706) : const Color(0xFF8B5CF6);
                                            return Text(
                                              line,
                                              style: GoogleFonts.inter(
                                                fontSize: 11,
                                                fontWeight: FontWeight.w600,
                                                color: color,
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

                const SizedBox(height: 12),

                // Footer: Void (bottom-left) | Total Amount (left of Complete Order) | Complete Order (bottom-right)
                Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    isVoiding
                        ? const SizedBox(
                            width: 100,
                            height: 44,
                            child: Center(
                              child: CircularProgressIndicator(
                                color: AppConstants.posRed,
                                strokeWidth: 2.5,
                              ),
                            ),
                          )
                        : OutlinedButton.icon(
                            key: ValueKey('kitchen_in_void_btn_$orderId'),
                            onPressed: isCompleting ? null : () => _voidOrder(order),
                            icon: const Icon(
                              Icons.delete_sweep_rounded,
                              size: 18,
                              color: AppConstants.posRed,
                            ),
                            label: Text(
                              'Void',
                              style: GoogleFonts.inter(
                                fontSize: 13,
                                fontWeight: FontWeight.w700,
                                color: AppConstants.posRed,
                              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                            ),
                            style: OutlinedButton.styleFrom(
                              backgroundColor: const Color(0xFFFEF2F2),
                              side: const BorderSide(color: Color(0xFFFECACA)),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 16,
                                vertical: 12,
                              ),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(10),
                              ),
                            ),
                          ),
                    const Spacer(),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          'Total Amount',
                          style: GoogleFonts.inter(
                            fontSize: 12,
                            color: AppConstants.posTextMedium,
                          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                        ),
                        Text(
                          '₹${grandTotal.toStringAsFixed(2)}',
                          style: GoogleFonts.inter(
                            fontSize: 20,
                            fontWeight: FontWeight.w800,
                            color: AppConstants.posGreen,
                          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                        ),
                      ],
                    ),
                    const SizedBox(width: 14),
                    isCompleting
                        ? const SizedBox(
                            width: 160,
                            height: 44,
                            child: Center(
                              child: CircularProgressIndicator(
                                color: AppConstants.posGreen,
                                strokeWidth: 2.5,
                              ),
                            ),
                          )
                        : ElevatedButton.icon(
                            key: ValueKey('kitchen_in_complete_btn_$orderId'),
                            onPressed: isVoiding ? null : () => _completeOrder(order),
                            icon:  const Icon(Icons.check_circle_rounded, size: 18, color: Colors.white),
                            label: Text('Complete Order', style: GoogleFonts.inter(fontSize: 13, fontWeight: FontWeight.w700, color: Colors.white).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil'])),
                            style: ElevatedButton.styleFrom(
                              backgroundColor: AppConstants.posGreen,
                              padding:         const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
                              shape:           RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                              elevation:       0,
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
