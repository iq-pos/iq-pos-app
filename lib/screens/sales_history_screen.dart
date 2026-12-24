import 'dart:async';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import '../constants/app_constants.dart';
import '../models/receipt_model.dart';
import '../models/receipt_routing_model.dart';
import '../services/order_pdf_service.dart';
import '../services/order_service.dart';
import '../services/print_gate.dart';
import '../services/printer_service.dart';
import '../services/receipt_auto_print.dart';
import '../services/receipt_service.dart';
import '../services/report_email_service.dart';
import '../utils/api_error_helper.dart';
import '../utils/refund_calculator.dart';
import '../widgets/api_error_toaster.dart';
import '../widgets/app_dropdown.dart';
import '../widgets/date_range_picker_popup.dart';
import '../widgets/payment_method_dialog.dart';
import '../widgets/receipt_preview_dialog.dart';
import '../widgets/refund_dialog.dart';
import '../widgets/cash_float/register_closed_dialog.dart';
import '../widgets/product_sync_required_dialog.dart';

enum _SalesHistoryPrintChoice { orderReceipt, kitchenReceipt, bothReceipts }

// ══════════════════════════════════════════════════════
//  SALES HISTORY SCREEN
// ══════════════════════════════════════════════════════

class SalesHistoryScreen extends StatefulWidget {
  final VoidCallback? onMenuToggle;

  const SalesHistoryScreen({super.key, this.onMenuToggle});

  @override
  State<SalesHistoryScreen> createState() => _SalesHistoryScreenState();
}

class _SalesHistoryScreenState extends State<SalesHistoryScreen> {
  bool _isLoading = true;

  // Filter state
  String _selectedStatusFilter = 'All'; // 'All' | 'Completed' | 'Pending' | 'Canceled'
  DateTime? _startDate;
  DateTime? _endDate;

  // Data state
  List<dynamic> _orders = [];
  Map<String, dynamic> _stats = {
    'all': 0,
    'completed': 0,
    'pending': 0,
    'cancelled': 0,
  };

  // Infinite scroll pagination state (20 orders per batch)
  static const int _pageSize = 20;
  final ScrollController _scrollController = ScrollController();
  int _currentPage = 1;
  bool _hasMore = true;
  bool _isLoadingMore = false;
  int _totalOrders = 0;
  String? _loadMoreError;
  int _loadGeneration = 0;
  final Set<String> _seenOrderKeys = <String>{};

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_onScroll);
    _fetchData(reset: true);
  }

  @override
  void dispose() {
    _scrollController.removeListener(_onScroll);
    _scrollController.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (!_scrollController.hasClients) return;
    if (_isLoading || _isLoadingMore || !_hasMore || _loadMoreError != null) {
      return;
    }
    final position = _scrollController.position;
    if (position.maxScrollExtent <= 0) return;
    if (position.pixels >= position.maxScrollExtent - 200) {
      _loadMoreOrders();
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

  String _currentStatusQuery() {
    if (_selectedStatusFilter == 'Completed') return OrderService.statusCompleted;
    if (_selectedStatusFilter == 'Pending') return OrderService.statusPending;
    if (_selectedStatusFilter == 'Canceled') return OrderService.statusCancelled;
    return '';
  }

  bool _computeHasMore({
    required int pageLoaded,
    required int rawBatchLength,
    required int addedCount,
    required Map<String, dynamic> ordersRes,
  }) {
    if (rawBatchLength < _pageSize) return false;
    final pagination = ordersRes['pagination'];
    final paginationMap =
        pagination is Map<String, dynamic> ? pagination : null;
    if (paginationMap != null && paginationMap['totalPages'] != null) {
      final totalPages = AppConstants.parseInt(paginationMap['totalPages'], 1);
      return pageLoaded < totalPages;
    }
    final rawTotal = paginationMap?['total'] ?? ordersRes['total'];
    if (rawTotal != null) {
      final total = AppConstants.parseInt(rawTotal, 0);
      return pageLoaded * _pageSize < total;
    }
    // Guard against endless loops if an endpoint omits totals and repeats rows.
    if (addedCount == 0) return false;
    return true;
  }

  Future<void> _fetchData({bool reset = true}) async {
    final gen = ++_loadGeneration;
    if (reset) {
      if (_scrollController.hasClients) {
        _scrollController.jumpTo(0);
      }
      setState(() {
        _isLoading = true;
        _isLoadingMore = false;
        _loadMoreError = null;
        _currentPage = 1;
        _hasMore = true;
      });
    } else {
      setState(() {
        _isLoading = true;
        _isLoadingMore = false;
        _loadMoreError = null;
      });
    }

    // Format dates for API query (yyyy-MM-dd)
    final startStr = _startDate != null ? _formatDateYMD(_startDate!) : '';
    final endStr = _endDate != null ? _formatDateYMD(_endDate!) : '';
    final statusQuery = _currentStatusQuery();

    // Fetch stats + first batch of orders in parallel
    final results = await Future.wait([
      OrderService.instance.getOrderStats(),
      OrderService.instance.getOrders(
        page: 1,
        limit: _pageSize,
        status: statusQuery,
        startDate: startStr,
        endDate: endStr,
      ),
    ]);

    if (!mounted || gen != _loadGeneration) return;

    final statsRes = results[0];
    final ordersRes = results[1];

    setState(() {
      if (statsRes['success'] == true && statsRes['stats'] != null) {
        _stats = statsRes['stats'] as Map<String, dynamic>;
      }

      if (ordersRes['success'] == true) {
        final rawOrders = ordersRes['orders'] as List<dynamic>? ?? [];
        _seenOrderKeys.clear();
        final deduped = <dynamic>[];
        for (final ord in rawOrders) {
          final key = _orderUniqueKey(ord);
          if (_seenOrderKeys.add(key)) {
            deduped.add(ord);
          }
        }
        _orders = deduped;
        final pagination = ordersRes['pagination'];
        final paginationMap =
            pagination is Map<String, dynamic> ? pagination : null;
        _currentPage = AppConstants.parseInt(paginationMap?['page'], 1);
        final rawTotal = paginationMap?['total'] ?? ordersRes['total'];
        _totalOrders = rawTotal != null
            ? AppConstants.parseInt(rawTotal, deduped.length)
            : deduped.length;
        _hasMore = _computeHasMore(
          pageLoaded: _currentPage,
          rawBatchLength: rawOrders.length,
          addedCount: deduped.length,
          ordersRes: ordersRes,
        );
      } else if (reset) {
        _orders = [];
        _seenOrderKeys.clear();
        _totalOrders = 0;
        _hasMore = false;
      }

      _isLoading = false;
    });
  }

  Future<void> _loadMoreOrders() async {
    if (_isLoading || _isLoadingMore || !_hasMore) return;

    final gen = _loadGeneration;
    final nextPage = _currentPage + 1;
    final startStr = _startDate != null ? _formatDateYMD(_startDate!) : '';
    final endStr = _endDate != null ? _formatDateYMD(_endDate!) : '';
    final statusQuery = _currentStatusQuery();

    setState(() {
      _isLoadingMore = true;
      _loadMoreError = null;
    });

    final ordersRes = await OrderService.instance.getOrders(
      page: nextPage,
      limit: _pageSize,
      status: statusQuery,
      startDate: startStr,
      endDate: endStr,
    );

    if (!mounted || gen != _loadGeneration) return;

    setState(() {
      if (ordersRes['success'] == true) {
        final rawOrders = ordersRes['orders'] as List<dynamic>? ?? [];
        final added = <dynamic>[];
        for (final ord in rawOrders) {
          final key = _orderUniqueKey(ord);
          if (_seenOrderKeys.add(key)) {
            added.add(ord);
          }
        }
        if (added.isNotEmpty) {
          _orders = [..._orders, ...added];
        }
        final pagination = ordersRes['pagination'];
        final paginationMap =
            pagination is Map<String, dynamic> ? pagination : null;
        _currentPage = AppConstants.parseInt(paginationMap?['page'], nextPage);
        final rawTotal = paginationMap?['total'] ?? ordersRes['total'];
        if (rawTotal != null) {
          _totalOrders = AppConstants.parseInt(rawTotal, _orders.length);
        } else if (_orders.length > _totalOrders) {
          _totalOrders = _orders.length;
        }
        _hasMore = _computeHasMore(
          pageLoaded: _currentPage,
          rawBatchLength: rawOrders.length,
          addedCount: added.length,
          ordersRes: ordersRes,
        );
        _loadMoreError = null;
      } else {
        _loadMoreError =
            ordersRes['message']?.toString() ?? 'Failed to load more orders';
      }

      _isLoadingMore = false;
    });
  }

  void _applyFilter() {
    _fetchData(reset: true);
  }

  void _clearFilter() {
    setState(() {
      _selectedStatusFilter = 'All';
      _startDate = null;
      _endDate = null;
    });
    _fetchData(reset: true);
  }

  // ── DATE RANGE ────────────────────────────────────────────────

  /// Opens the same range calendar the Analytics dashboard uses.
  ///
  /// Replaces the two separate Material date dialogs this screen had: picking
  /// a start and an end in one pass is both fewer taps and impossible to leave
  /// half-set, which the old pair allowed.
  Future<void> _pickDateRange() async {
    final now = DateTime.now();
    final picked = await showDialog<DateTimeRange>(
      context: context,
      barrierDismissible: true,
      builder: (ctx) => Dialog(
        backgroundColor: Colors.transparent,
        elevation: 0,
        insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
        child: CompactDateRangePickerPopup(
          // With no filter set yet, open on the last week rather than an
          // arbitrary date — it is the range people pick most.
          initialStartDate:
              _startDate ?? now.subtract(const Duration(days: 7)),
          initialEndDate: _endDate ?? now,
        ),
      ),
    );

    if (picked == null) return;
    setState(() {
      _startDate = picked.start;
      _endDate = picked.end;
    });
    _fetchData(reset: true);
  }

  // ── DELETE CANCELED ORDERS ────────────────────────────────────

  Future<void> _confirmDeleteCanceledOrders() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: Colors.white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Row(
          children: [
            Container(
              width: 36, height: 36,
              decoration: BoxDecoration(color: AppConstants.posRedLight, borderRadius: BorderRadius.circular(8)),
              child: const Icon(Icons.delete_forever_rounded, color: AppConstants.posRed, size: 20),
            ),
            const SizedBox(width: 10),
            Text('Delete Canceled Orders', style: GoogleFonts.inter(fontWeight: FontWeight.w700, fontSize: 16, color: AppConstants.posTextDark)),
          ],
        ),
        content: Text(
          'Are you sure you want to permanently delete ALL canceled orders? This action cannot be undone.',
          style: GoogleFonts.inter(fontSize: 13, color: AppConstants.posTextMedium, height: 1.4),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text('Cancel', style: GoogleFonts.inter(color: AppConstants.posTextMedium)),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: ElevatedButton.styleFrom(
              backgroundColor: AppConstants.posRed,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
            ),
            child: Text('Delete All', style: GoogleFonts.inter(color: Colors.white, fontWeight: FontWeight.w600)),
          ),
        ],
      ),
    );

    if (confirmed == true) {
      final res = await OrderService.instance.deleteCancelledOrders();
      if (!mounted) return;

      if (res['success'] == true) {
        _showSnackBar(res['message'] ?? 'Canceled orders deleted successfully.');
        _fetchData(reset: true);
      } else {
        _showSnackBar(res['message'] ?? 'Failed to delete canceled orders', isError: true);
      }
    }
  }

  // ── PENDING ORDER ACTIONS ─────────────────────────────────────

  /// Immediately shows the Pending Order dialog with fixed dimensions and only
  /// a loader inside until the full order details are retrieved.
  Future<void> _showPendingOrderActionsModal(Map<String, dynamic> rawOrder) {
    return showDialog<void>(
      context: context,
      barrierDismissible: true,
      builder: (ctx) => _PendingOrderActionsDialog(
        rawOrder: rawOrder,
        state: this,
      ),
    );
  }

  // ── ORDER DETAILS MODAL ───────────────────────────────────────

  /// Sends an order's receipt to every enabled USB / LAN printer, using the
  /// same receipt layout as the JavaScript implementation.
  ///
  /// Immediately displays the Receipt Preview popup with its fixed dimensions
  /// and shows a loader while fetching the order data and preparing the print job.
  Future<void> _printReceiptFor(Map<String, dynamic> order) =>
      _openOrderReceiptPreview(order, includeKitchen: true, useClaimedKitchen: true);

  Future<void> _openOrderReceiptPreview(
    Map<String, dynamic> order, {
    bool includeKitchen = false,
    bool useClaimedKitchen = false,
  }) async {
    final orderId = AppConstants.parseInt(order['id']);
    if (orderId != 0) {
      ReceiptAutoPrint.instance.markAsPrinted(orderId);
    }

    await showReceiptPreview(
      context: context,
      forceShowPreview: true,
      loadReceipt: () async {
        final full = await ReceiptService.fetchFullOrder(order);
        final resolvedName = await ReceiptService.resolveBusinessName();
        if (includeKitchen) {
          if (useClaimedKitchen) {
            ReceiptService.printKitchenTicket(order: full)
                .catchError((_) => null);
          } else {
            await ReceiptService.reprintKitchenTicket(
              order: full,
              businessName: resolvedName,
            ).catchError((_) => null);
          }
        }
        return ReceiptLoadPayload(
          order: ReceiptOrder.fromOrderMap(full),
          items: ReceiptData.itemsFromOrderMap(full),
          businessName: resolvedName,
        );
      },
    );
  }

  Future<void> _printKitchenReceiptOnly(Map<String, dynamic> order) async {
    if (!PrintGate.allowed) {
      PrintGate.explain(context);
      return;
    }
    final res = await ReceiptService.reprintKitchenTicket(order: order);
    if (!mounted) return;
    if (res != null && res.success) {
      _showSnackBar('Kitchen Receipt sent to ${res.printerName ?? 'printer'}.');
    } else {
      _showSnackBar(
        res?.error ?? 'Could not print Kitchen Receipt. Verify printer connectivity.',
        isError: true,
      );
    }
  }

  Future<void> _handleOrderDetailsPrintPressed(Map<String, dynamic> order) async {
    PrinterService.instance
        .clearOrderLabelHistory(order['order_number']?.toString());
    final orderEnabled =
        await PrinterService.instance.isRoleActive(ReceiptRole.orderReceipt);
    final kitchenEnabled =
        await PrinterService.instance.isRoleActive(ReceiptRole.kitchenReceipt);
    if (!mounted) return;

    if (orderEnabled && kitchenEnabled) {
      final choice = await _showReceiptSelectionPopup(order);
      if (choice == null || !mounted) return;
      switch (choice) {
        case _SalesHistoryPrintChoice.orderReceipt:
          await _openOrderReceiptPreview(order);
        case _SalesHistoryPrintChoice.kitchenReceipt:
          await _printKitchenReceiptOnly(order);
        case _SalesHistoryPrintChoice.bothReceipts:
          await _openOrderReceiptPreview(
            order,
            includeKitchen: true,
            useClaimedKitchen: false,
          );
      }
    } else if (kitchenEnabled) {
      await _printKitchenReceiptOnly(order);
    } else {
      await _openOrderReceiptPreview(order);
    }
  }

  Future<_SalesHistoryPrintChoice?> _showReceiptSelectionPopup(
    Map<String, dynamic> order,
  ) {
    final orderNum = order['order_number']?.toString().trim();
    final orderLabel =
        (orderNum != null && orderNum.isNotEmpty) ? '#$orderNum' : 'this order';

    Widget optionTile({
      required BuildContext ctx,
      required _SalesHistoryPrintChoice choice,
      required IconData icon,
      required String title,
      required String subtitle,
      required Color accentColor,
      required Color bgColor,
    }) {
      return InkWell(
        onTap: () => Navigator.pop(ctx, choice),
        borderRadius: BorderRadius.circular(10),
        child: Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          decoration: BoxDecoration(
            color: bgColor,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: accentColor.withValues(alpha: 0.3)),
          ),
          child: Row(
            children: [
              Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Icon(icon, color: accentColor, size: 20),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: GoogleFonts.inter(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w700,
                        color: AppConstants.posTextDark,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      style: GoogleFonts.inter(
                        fontSize: 11.5,
                        color: AppConstants.posTextMedium,
                      ),
                    ),
                  ],
                ),
              ),
              Icon(Icons.chevron_right_rounded, color: accentColor, size: 20),
            ],
          ),
        ),
      );
    }

    return showDialog<_SalesHistoryPrintChoice>(
      context: context,
      barrierDismissible: true,
      builder: (ctx) => AlertDialog(
        backgroundColor: Colors.white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: AppConstants.posGreenLight,
                borderRadius: BorderRadius.circular(10),
              ),
              child: const Icon(
                Icons.print_rounded,
                color: AppConstants.posGreenDark,
                size: 20,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                'Select Receipt to Print',
                style: GoogleFonts.inter(
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                  color: AppConstants.posTextDark,
                ),
              ),
            ),
          ],
        ),
        content: SizedBox(
          width: 380,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Choose which receipt to print for Order $orderLabel.',
                style: GoogleFonts.inter(
                  fontSize: 13,
                  color: AppConstants.posTextMedium,
                ),
              ),
              const SizedBox(height: 14),
              optionTile(
                ctx: ctx,
                choice: _SalesHistoryPrintChoice.orderReceipt,
                icon: Icons.receipt_long_rounded,
                title: 'Order Receipt',
                subtitle: 'Customer payment & order summary copy',
                accentColor: AppConstants.posGreenDark,
                bgColor: AppConstants.posGreenLight,
              ),
              const SizedBox(height: 10),
              optionTile(
                ctx: ctx,
                choice: _SalesHistoryPrintChoice.kitchenReceipt,
                icon: Icons.soup_kitchen_rounded,
                title: 'Kitchen Receipt',
                subtitle: 'Kitchen preparation copy',
                accentColor: const Color(0xFF1D4ED8),
                bgColor: const Color(0xFFEFF6FF),
              ),
              const SizedBox(height: 10),
              optionTile(
                ctx: ctx,
                choice: _SalesHistoryPrintChoice.bothReceipts,
                icon: Icons.library_books_rounded,
                title: 'Both Receipts',
                subtitle: 'Print Order Receipt and Kitchen Receipt',
                accentColor: const Color(0xFF7C3AED),
                bgColor: const Color(0xFFF5F3FF),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(
              'Cancel',
              style: GoogleFonts.inter(
                color: AppConstants.posTextMedium,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _promptPrintRefundReceipt(Map<String, dynamic>? refund) async {
    if (refund == null) return;
    final printNow = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: Colors.white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Row(
          children: [
            const Icon(Icons.print_rounded, color: AppConstants.posGreen, size: 22),
            const SizedBox(width: 10),
            Text('Print Refund Voucher', style: GoogleFonts.inter(fontWeight: FontWeight.w700, fontSize: 16, color: AppConstants.posTextDark)),
          ],
        ),
        content: Text(
          'Refund #${refund['refund_number']} of ₹${AppConstants.parseDouble(refund['refund_total_amount']).toStringAsFixed(2)} was processed.\n\nWould you like to print the Refund Voucher / Receipt now?',
          style: GoogleFonts.inter(fontSize: 14, color: AppConstants.posTextDark),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text('Skip', style: GoogleFonts.inter(color: AppConstants.posTextMedium)),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: ElevatedButton.styleFrom(
              backgroundColor: AppConstants.posGreen,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
            ),
            child: Text('Print Receipt', style: GoogleFonts.inter(color: Colors.white, fontWeight: FontWeight.w600)),
          ),
        ],
      ),
    );

    if (printNow == true && mounted) {
      await ReceiptService.printRefundReceipt(context, refundData: refund);
    }
  }

  /// Immediately shows the Order Details dialog with fixed dimensions and only
  /// a loader inside until the complete order details are retrieved.
  Future<void> _showOrderDetailsModal(Map<String, dynamic> rawOrder) {
    return showDialog<void>(
      context: context,
      barrierDismissible: true,
      builder: (ctx) => _OrderDetailsDialog(
        rawOrder: rawOrder,
        state: this,
      ),
    );
  }

  Future<void> _handlePendingOrderCompletion({
    required Map<String, dynamic> order,
    required String orderNum,
    required String orderType,
    required String? tableName,
    required double grandTotal,
    required int? customerId,
    required String? customerName,
    required double? customerCredits,
    int? customerPoints,
    required int orderId,
  }) async {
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
      subtitle: orderType == OrderService.typeDineIn
          ? 'Dine-In · ${tableName ?? ''}'
          : 'Quick Sale · Pending Order',
      grandTotal: grandTotal,
      customerId: customerId,
      customerName: customerName,
      customerCredits: customerCredits,
      customerPoints: customerPoints,
    );
    if (selection == null || !mounted) return;
    final chosenPayment = selection.paymentMethod;
    final splitPayments = selection.splitPayments;

    if (!RegisterClosedDialog.checkCanTransact(
      context: context,
      paymentMethod: chosenPayment,
    )) {
      return;
    }
    final res = await OrderService.instance.updateOrderStatus(
      orderId,
      OrderService.statusCompleted,
      paymentMethod: chosenPayment,
      splitPayments: splitPayments,
    );
    if (res['success'] == true && mounted) {
      final completedOrder = Map<String, dynamic>.from(order)
        ..['payment_method'] = chosenPayment
        ..['order_status'] = OrderService.statusCompleted;
      if (splitPayments != null && splitPayments.isNotEmpty) {
        completedOrder['split_payments'] = splitPayments;
      }
      for (final key in [
        'subtotal',
        'discount_amount',
        'tax_amount',
        'tax_percentage',
        'grand_total',
        'applied_coupon_id',
        'applied_coupon_code',
        'coupon_discount_amount',
        'coupon_deduction_mode',
        'coupon_details',
        'customer_credits',
        'customer_points',
        'points_earned',
        'points_redeemed',
      ]) {
        if (res[key] != null) completedOrder[key] = res[key];
      }
      _showSnackBar('Order #$orderNum marked as Completed ($chosenPayment).');
      await _printReceiptFor(completedOrder);
      if (!mounted) return;
      _fetchData();
    } else if (mounted) {
      if (res['register_closed'] == true) {
        RegisterClosedDialog.handleRegisterClosedResponse(
          context,
          customMessage: res['message'] as String?,
        );
      } else {
        _showSnackBar(res['message'] as String? ?? 'Failed to complete order.', isError: true);
      }
    }
  }

  Future<void> _handleRefundForOrder(Map<String, dynamic> order) async {
    final res = await showRefundDialog(context, rawOrder: order);
    if (res != null && res['success'] == true && mounted) {
      final refMap = res['refund'] as Map<String, dynamic>?;
      final amt = AppConstants.parseDouble(refMap?['refund_total_amount']);
      final creditsRestored = AppConstants.parseDouble(refMap?['credits_restored']);
      final msg = creditsRestored > 0
          ? 'Refund processed: ₹${amt.toStringAsFixed(2)} (₹${creditsRestored.toStringAsFixed(2)} restored to Customer Credits)'
          : 'Refund processed: ₹${amt.toStringAsFixed(2)}';
      _showSnackBar(msg);
      _fetchData();
      if (mounted) {
        _promptPrintRefundReceipt(refMap);
      }
    }
  }

  // ── SEND ORDER PDF POPUP ──────────────────────────────────────

  /// Opens the Send Order PDF dialog allowing the user to enter a recipient
  /// email, quickly append @gmail.com, and dispatch the generated PDF.
  Future<void> _showSendOrderPdfDialog(Map<String, dynamic> order) async {
    final orderNum = order['order_number'] as String? ?? 'ORD-0000';
    final grandTotal = AppConstants.parseDouble(order['grand_total']);
    final emailCtrl = TextEditingController();
    String? errorMessage;
    bool isSending = false;

    // Prefill with stored recipient email if available
    try {
      final savedEmail = await ReportEmailService.instance.getRecipientEmail();
      if (savedEmail != null && savedEmail.isNotEmpty) {
        emailCtrl.text = savedEmail;
      }
    } catch (_) {}

    if (!mounted) return;

    await showDialog<void>(
      context: context,
      barrierDismissible: !isSending,
      builder: (dialogCtx) {
        return StatefulBuilder(
          builder: (ctx, setDialogState) {
            void appendGmail() {
              final current = emailCtrl.text.trim();
              String updated;
              if (current.isEmpty) {
                updated = '@gmail.com';
              } else if (current.endsWith('@gmail.com')) {
                return;
              } else if (current.contains('@')) {
                final atIndex = current.indexOf('@');
                final prefix = current.substring(0, atIndex);
                updated = '$prefix@gmail.com';
              } else {
                updated = '$current@gmail.com';
              }
              emailCtrl.text = updated;
              emailCtrl.selection = TextSelection.fromPosition(TextPosition(offset: updated.length));
              setDialogState(() {
                errorMessage = null;
              });
            }

            Future<void> handleSend() async {
              final email = emailCtrl.text.trim();
              final emailRegex = RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$');

              if (email.isEmpty) {
                setDialogState(() {
                  errorMessage = 'Please enter an email address.';
                });
                return;
              }

              if (!emailRegex.hasMatch(email)) {
                setDialogState(() {
                  errorMessage = 'Please enter a valid email address.';
                });
                return;
              }

              setDialogState(() {
                isSending = true;
                errorMessage = null;
              });

              try {
                // 1. Generate Order PDF with IQ POS styling
                final pdfFile = await OrderPdfService.instance.generateOrderPdf(order);

                // 2. Dispatch via ReportEmailService
                final result = await ReportEmailService.instance.sendReportPdf(
                  pdfFile: pdfFile,
                  recipientEmail: email,
                  subject: 'IQ POS Order Receipt — #$orderNum',
                  message: 'Hello,\n\nPlease find attached the order receipt PDF for Order #$orderNum.\n\nThank you for choosing IQ POS!',
                );

                if (!ctx.mounted) return;

                if (result.success) {
                  Navigator.pop(dialogCtx);
                  _showSnackBar('Order PDF successfully sent to $email!');
                } else {
                  final isStd = ApiErrorToaster.showIfStandardFailure(
                    context,
                    message: result.message,
                  );
                  setDialogState(() {
                    isSending = false;
                    errorMessage = isStd ? null : result.message;
                  });
                }
              } catch (e) {
                if (!ctx.mounted) return;
                final isApi = ApiErrorHelper.shouldShowStandardError(e.toString());
                if (isApi) {
                  ApiErrorToaster.show(
                    context,
                    isOffline: ApiErrorHelper.isOfflineException(e),
                  );
                }
                setDialogState(() {
                  isSending = false;
                  errorMessage = isApi
                      ? null
                      : 'Failed to generate order PDF. Please try again.';
                });
              }
            }

            return AlertDialog(
              backgroundColor: Colors.white,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(16),
                side: const BorderSide(color: Color(0xFF10B981), width: 1.8),
              ),
              titlePadding: const EdgeInsets.fromLTRB(22, 20, 22, 12),
              contentPadding: const EdgeInsets.fromLTRB(22, 0, 22, 12),
              actionsPadding: const EdgeInsets.fromLTRB(22, 0, 22, 18),
              title: Row(
                children: [
                  Container(
                    width: 38,
                    height: 38,
                    decoration: BoxDecoration(
                      color: const Color(0xFFECFDF5),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: const Color(0xFF10B981), width: 1),
                    ),
                    child: const Icon(Icons.mark_email_read_rounded, color: Color(0xFF10B981), size: 20),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Send Order PDF',
                          style: GoogleFonts.inter(fontWeight: FontWeight.w700, fontSize: 16, color: Colors.black),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          'Order #$orderNum • ₹${grandTotal.toStringAsFixed(2)}',
                          style: GoogleFonts.inter(fontSize: 12, fontWeight: FontWeight.w500, color: const Color(0xFF4B5563)),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              content: SizedBox(
                width: 420,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Divider(height: 16, color: Color(0xFFE5E7EB)),
                    Text(
                      'Email Address',
                      style: GoogleFonts.inter(fontWeight: FontWeight.w600, fontSize: 13, color: Colors.black),
                    ),
                    const SizedBox(height: 8),
                    TextField(
                      controller: emailCtrl,
                      enabled: !isSending,
                      keyboardType: TextInputType.emailAddress,
                      style: GoogleFonts.inter(color: Colors.black, fontSize: 13.5, fontWeight: FontWeight.w500),
                      decoration: InputDecoration(
                        hintText: 'Enter customer email address',
                        hintStyle: GoogleFonts.inter(color: const Color(0xFF9CA3AF), fontSize: 13),
                        prefixIcon: const Icon(Icons.alternate_email_rounded, color: Color(0xFF10B981), size: 18),
                        contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                        filled: true,
                        fillColor: const Color(0xFFF9FAFB),
                        enabledBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(10),
                          borderSide: const BorderSide(color: Color(0xFFD1D5DB)),
                        ),
                        focusedBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(10),
                          borderSide: const BorderSide(color: Color(0xFF10B981), width: 1.5),
                        ),
                      ),
                      onChanged: (_) {
                        if (errorMessage != null) {
                          setDialogState(() => errorMessage = null);
                        }
                      },
                    ),
                    const SizedBox(height: 8),

                    // Floating / Inline @gmail.com shortcut button
                    Align(
                      alignment: Alignment.centerRight,
                      child: InkWell(
                        onTap: isSending ? null : appendGmail,
                        borderRadius: BorderRadius.circular(20),
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                          decoration: BoxDecoration(
                            color: const Color(0xFFECFDF5),
                            borderRadius: BorderRadius.circular(20),
                            border: Border.all(color: const Color(0xFF10B981), width: 1),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Icon(Icons.add_rounded, size: 14, color: Color(0xFF10B981)),
                              const SizedBox(width: 4),
                              Text(
                                '@gmail.com',
                                style: GoogleFonts.inter(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w700,
                                  color: const Color(0xFF047857),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),

                    if (errorMessage != null) ...[
                      const SizedBox(height: 10),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                        decoration: BoxDecoration(
                          color: const Color(0xFFFEF2F2),
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: const Color(0xFFF87171), width: 1),
                        ),
                        child: Row(
                          children: [
                            const Icon(Icons.error_outline_rounded, color: Color(0xFFEF4444), size: 16),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                errorMessage!,
                                style: GoogleFonts.inter(color: const Color(0xFFB91C1C), fontSize: 12, fontWeight: FontWeight.w500),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              actions: [
                // Red color Close Text button
                TextButton(
                  onPressed: isSending ? null : () => Navigator.pop(dialogCtx),
                  child: Text(
                    'Close',
                    style: GoogleFonts.inter(
                      color: const Color(0xFFEF4444),
                      fontWeight: FontWeight.w700,
                      fontSize: 14,
                    ),
                  ),
                ),
                // Send button: green text, light green bg, and green border
                OutlinedButton(
                  onPressed: isSending ? null : handleSend,
                  style: OutlinedButton.styleFrom(
                    backgroundColor: const Color(0xFFECFDF5),
                    foregroundColor: const Color(0xFF059669),
                    side: const BorderSide(color: Color(0xFF10B981), width: 1.3),
                    padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                  ),
                  child: isSending
                      ? Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const SizedBox(
                              width: 14,
                              height: 14,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: Color(0xFF059669),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Text(
                              'Sending...',
                              style: GoogleFonts.inter(
                                color: const Color(0xFF059669),
                                fontWeight: FontWeight.w700,
                                fontSize: 13,
                              ),
                            ),
                          ],
                        )
                      : Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(Icons.send_rounded, size: 15, color: Color(0xFF059669)),
                            const SizedBox(width: 6),
                            Text(
                              'Send',
                              style: GoogleFonts.inter(
                                color: const Color(0xFF059669),
                                fontWeight: FontWeight.w700,
                                fontSize: 13,
                              ),
                            ),
                          ],
                        ),
                ),
              ],
            );
          },
        );
      },
    );
  }

  Widget _summaryRow(String label, double value, {String prefix = '', Color? color}) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        children: [
          Expanded(
            child: Text(
              label,
              style: GoogleFonts.inter(fontSize: 13, fontWeight: FontWeight.w500, color: Colors.black87),
            ),
          ),
          const SizedBox(width: 8),
          Text('$prefix₹${value.toStringAsFixed(2)}',
              style: GoogleFonts.inter(fontSize: 13, fontWeight: FontWeight.w700, color: color ?? Colors.black)),
        ],
      ),
    );
  }

  List<Widget> _buildFinancialBreakdownRows({
    required double subtotal,
    required double normalDiscount,
    required double taxAmount,
    required double taxPct,
    required ReceiptOrder receiptOrder,
  }) {
    final taxLabel = taxPct > 0 ? 'Tax (${_trimPct(taxPct)}%)' : 'Tax';

    if (!receiptOrder.hasCoupon) {
      return [
        _summaryRow('Subtotal', subtotal),
        if (taxAmount > 0 || receiptOrder.hasProductWiseTax)
          if (receiptOrder.hasDetailedTaxBreakdown)
            for (final t in receiptOrder.taxBreakdown)
              _summaryRow(t.displayLabel, t.taxAmount, prefix: '+ ')
          else
            _summaryRow(taxLabel, taxAmount, prefix: '+ '),
        if (normalDiscount > 0)
          _summaryRow('Discount', normalDiscount, prefix: '- '),
        if (receiptOrder.deliveryFee > 0)
          _summaryRow('Delivery Fee', receiptOrder.deliveryFee, prefix: '+ '),
      ];
    }

    final beforeCoupons = receiptOrder.beforeGstExpandedCoupons;
    final afterCoupons = receiptOrder.afterGstExpandedCoupons;
    final beforeGstTotal = receiptOrder.beforeGstCouponDiscount;

    final taxableSubtotal =
        (subtotal - normalDiscount - beforeGstTotal).clamp(0.0, double.infinity);
    final totalInclGst = taxableSubtotal + taxAmount;

    return [
      _summaryRow('Subtotal', subtotal),
      if (normalDiscount > 0)
        _summaryRow('Normal Discount', normalDiscount, prefix: '- '),
      for (final c in beforeCoupons)
        _summaryRow(
          c.couponName,
          c.actualDiscountAmount,
          prefix: '- ',
          color: AppConstants.posGreenDark,
        ),
      if (normalDiscount > 0 || beforeCoupons.isNotEmpty)
        _summaryRow('Taxable Subtotal', taxableSubtotal),
      if (taxAmount > 0 || receiptOrder.hasProductWiseTax)
        if (receiptOrder.hasDetailedTaxBreakdown)
          for (final t in receiptOrder.taxBreakdown)
            _summaryRow(t.displayLabel, t.taxAmount, prefix: '+ ')
        else
          _summaryRow(taxLabel, taxAmount, prefix: '+ '),
      if (afterCoupons.isNotEmpty) ...[
        _summaryRow('Total Including GST', totalInclGst),
        for (final c in afterCoupons)
          _summaryRow(
            c.couponName,
            c.actualDiscountAmount,
            prefix: '- ',
            color: AppConstants.posGreenDark,
          ),
      ],
      if (receiptOrder.deliveryFee > 0)
        _summaryRow('Delivery Fee', receiptOrder.deliveryFee, prefix: '+ '),
    ];
  }

  Widget _couponDetailsBanner(ReceiptOrder info) {
    final entries = info.expandedCoupons;
    if (entries.length > 1) {
      return Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
        decoration: BoxDecoration(
          color: const Color(0xFFECFDF5),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: AppConstants.posGreen.withValues(alpha: 0.35)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.local_offer_rounded, size: 15, color: AppConstants.posGreenDark),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    'Applied Coupons (${entries.length})',
                    style: GoogleFonts.inter(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700,
                      color: AppConstants.posTextDark,
                    ),
                  ),
                ),
                Text(
                  '-₹${info.effectiveCouponDiscount.toStringAsFixed(2)}',
                  style: GoogleFonts.inter(
                    fontSize: 13,
                    fontWeight: FontWeight.w800,
                    color: AppConstants.posGreenDark,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            for (final c in entries)
              Padding(
                padding: const EdgeInsets.only(bottom: 3),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Expanded(
                      child: Text(
                        '• ${c.couponName}${c.couponCode != null && c.couponCode!.isNotEmpty ? ' (${c.couponCode})' : ''}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: GoogleFonts.inter(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w600,
                          color: AppConstants.posTextDark,
                        ),
                      ),
                    ),
                    Text(
                      '-₹${c.actualDiscountAmount.toStringAsFixed(2)}',
                      style: GoogleFonts.inter(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w700,
                        color: AppConstants.posGreenDark,
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ),
      );
    }

    final typeLabel = (info.couponType != null && info.couponType!.trim().isNotEmpty)
        ? info.couponType!.trim()
        : (info.isAfterGstCoupon ? 'Voucher' : 'Discount');
    final modeHint = info.isAfterGstCoupon ? 'After GST' : 'Before GST';

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
      decoration: BoxDecoration(
        color: const Color(0xFFECFDF5),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: AppConstants.posGreen.withValues(alpha: 0.35)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.local_offer_rounded, size: 15, color: AppConstants.posGreenDark),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  info.couponName ?? info.couponCode ?? 'Applied Coupon',
                  style: GoogleFonts.inter(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                    color: AppConstants.posTextDark,
                  ),
                ),
              ),
              Text(
                '-₹${info.couponDiscount.toStringAsFixed(2)}',
                style: GoogleFonts.inter(
                  fontSize: 13,
                  fontWeight: FontWeight.w800,
                  color: AppConstants.posGreenDark,
                ),
              ),
            ],
          ),
          const SizedBox(height: 5),
          Wrap(
            spacing: 6,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              if (info.couponCode != null)
                _couponPill(
                  info.couponCode!,
                  bg: Colors.white,
                  fg: AppConstants.posGreenDark,
                  border: AppConstants.posGreen.withValues(alpha: 0.4),
                ),
              _couponTypeBadge(typeLabel),
              Text(
                modeHint,
                style: GoogleFonts.inter(
                  fontSize: 10.5,
                  fontWeight: FontWeight.w600,
                  color: AppConstants.posTextMedium,
                ),
              ),
              if (info.couponAppliedAt != null)
                Text(
                  '· Applied ${_formatDateTime(info.couponAppliedAt)}',
                  style: GoogleFonts.inter(
                    fontSize: 10.5,
                    color: AppConstants.posTextMedium,
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _couponPill(
    String text, {
    required Color bg,
    required Color fg,
    Color? border,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(5),
        border: border != null ? Border.all(color: border) : null,
      ),
      child: Text(
        text,
        style: GoogleFonts.inter(
          fontSize: 10,
          fontWeight: FontWeight.w700,
          color: fg,
        ),
      ),
    );
  }

  Widget _couponTypeBadge(String couponType) {
    final lower = couponType.trim().toLowerCase();
    Color bg = const Color(0xFFE0F2FE);
    Color fg = const Color(0xFF0369A1);
    if (lower == 'voucher') {
      bg = const Color(0xFFF3E8FF);
      fg = const Color(0xFF7E22CE);
    } else if (lower.contains('promo')) {
      bg = const Color(0xFFFEF3C7);
      fg = const Color(0xFFB45309);
    }
    return _couponPill(couponType, bg: bg, fg: fg);
  }

  /// Renders a tax percentage the same way the receipt does (`5` not `5.0`).
  String _trimPct(double pct) =>
      pct == pct.roundToDouble() ? pct.toInt().toString() : pct.toString();

  void _showSnackBar(String message, {bool isError = false}) {
    if (!mounted) return;
    if (isError &&
        ApiErrorToaster.showIfStandardFailure(context, message: message)) {
      return;
    }
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message, style: GoogleFonts.inter(color: Colors.white)),
        backgroundColor: isError ? AppConstants.posRed : AppConstants.posGreen,
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
        margin: const EdgeInsets.all(16),
        duration: const Duration(seconds: 2),
      ),
    );
  }

  String _formatDateYMD(DateTime dt) {
    final y = dt.year.toString().padLeft(4, '0');
    final m = dt.month.toString().padLeft(2, '0');
    final d = dt.day.toString().padLeft(2, '0');
    return '$y-$m-$d';
  }

  String _formatDateDMY(DateTime dt) {
    final y = dt.year.toString().padLeft(4, '0');
    final m = dt.month.toString().padLeft(2, '0');
    final d = dt.day.toString().padLeft(2, '0');
    return '$d-$m-$y';
  }

  String _formatDateTime(String? raw) {
    if (raw == null || raw.isEmpty) return '—';
    try {
      final dt = DateTime.parse(raw).toLocal();
      const months = ['Jan','Feb','Mar','Apr','May','Jun','Jul','Aug','Sep','Oct','Nov','Dec'];
      final monthStr = months[dt.month - 1];
      final dayStr   = dt.day.toString().padLeft(2, '0');
      final yearStr  = dt.year.toString();
      final hourStr  = dt.hour.toString().padLeft(2, '0');
      final minStr   = dt.minute.toString().padLeft(2, '0');
      return '$monthStr $dayStr, $yearStr · $hourStr:$minStr';
    } catch (_) {
      return raw.substring(0, raw.length > 16 ? 16 : raw.length);
    }
  }

  String _formatNumber(num n) {
    final str = n.toInt().toString();
    final reg = RegExp(r'(\d{1,3})(?=(\d{3})+(?!\d))');
    return str.replaceAllMapped(reg, (Match m) => '${m[1]},');
  }

  // ══════════════════════════════════════════════════
  //  BUILD
  // ══════════════════════════════════════════════════

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        _buildTopBar(),
        Expanded(
          child: Container(
            color: AppConstants.posBackground,
            child: CustomScrollView(
              controller: _scrollController,
              physics: const AlwaysScrollableScrollPhysics(),
              slivers: [
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(20, 20, 20, 0),
                  sliver: SliverToBoxAdapter(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        // 1. Summary Cards
                        _buildSummaryCards(),
                        const SizedBox(height: 20),

                        // 2. Filter Bar Box
                        _buildFilterBox(),
                        const SizedBox(height: 20),
                      ],
                    ),
                  ),
                ),

                // 3. Orders Data Table (lazy-built slivers for smooth infinite scroll)
                ..._buildOrdersTableSlivers(),

                const SliverToBoxAdapter(child: SizedBox(height: 20)),
              ],
            ),
          ),
        ),
      ],
    );
  }

  // ── TOP BAR ──────────────────────────────────────────────────

  Widget _buildTopBar() {
    return Container(
      height: 64,
      padding: const EdgeInsets.symmetric(horizontal: 16),
      decoration: const BoxDecoration(
        color: Colors.white,
        border: Border(bottom: BorderSide(color: Color(0xFFF0F0F0))),
      ),
      child: Row(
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

          Text(
            'Sales History',
            style: GoogleFonts.inter(fontSize: 18, fontWeight: FontWeight.w800, color: AppConstants.posTextDark),
          ),
          const Spacer(),

          IconButton(
            onPressed: () => _fetchData(),
            icon: const Icon(Icons.refresh_rounded, color: Color(0xFF6B7280)),
            tooltip: 'Refresh',
          ),
        ],
      ),
    );
  }

  // ══════════════════════════════════════════════════
  //  1. SUMMARY CARDS
  // ══════════════════════════════════════════════════

  Widget _buildSummaryCards() {
    final allCnt       = AppConstants.parseInt(_stats['all']);
    final completedCnt = AppConstants.parseInt(_stats['completed']);
    final pendingCnt   = AppConstants.parseInt(_stats['pending']);
    final cancelledCnt = AppConstants.parseInt(_stats['cancelled']);

    return Row(
      children: [
        Expanded(child: _summaryCard('All Orders', _formatNumber(allCnt), Icons.grid_view_rounded, const Color(0xFFEEF2FF), const Color(0xFF4F46E5), 'All')),
        const SizedBox(width: 14),
        Expanded(child: _summaryCard('Completed', _formatNumber(completedCnt), Icons.check_circle_rounded, const Color(0xFFECFDF5), const Color(0xFF10B981), 'Completed', countColor: const Color(0xFF10B981))),
        const SizedBox(width: 14),
        Expanded(child: _summaryCard('Pending', _formatNumber(pendingCnt), Icons.pending_actions_rounded, const Color(0xFFEFF6FF), const Color(0xFF3B82F6), 'Pending')),
        const SizedBox(width: 14),
        Expanded(child: _summaryCard('Canceled', _formatNumber(cancelledCnt), Icons.cancel_rounded, const Color(0xFFFEF2F2), const Color(0xFFEF4444), 'Canceled')),
      ],
    );
  }

  Widget _summaryCard(String title, String countStr, IconData icon, Color bg, Color iconColor, String statusKey, {Color? countColor}) {
    final isSelected = _selectedStatusFilter == statusKey;

    return GestureDetector(
      onTap: () {
        setState(() => _selectedStatusFilter = statusKey);
        _fetchData(reset: true);
      },
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: isSelected ? AppConstants.posGreen : const Color(0xFFE5E7EB),
            width: isSelected ? 2.0 : 1.0,
          ),
          boxShadow: [
            BoxShadow(
              color: isSelected ? AppConstants.posGreen.withValues(alpha: 0.12) : Colors.black.withValues(alpha: 0.03),
              blurRadius: 8,
              offset: const Offset(0, 2),
            ),
          ],
        ),
        child: Row(
          children: [
            Container(
              width: 44, height: 44,
              decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(12)),
              child: Icon(icon, size: 22, color: iconColor),
            ),
            const SizedBox(width: 14),
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  title,
                  style: GoogleFonts.inter(fontSize: 12, fontWeight: FontWeight.w600, color: AppConstants.posTextMedium),
                ),
                const SizedBox(height: 2),
                Text(
                  countStr,
                  style: GoogleFonts.inter(
                    fontSize: 20,
                    fontWeight: FontWeight.w800,
                    color: countColor ?? AppConstants.posTextDark,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  // ══════════════════════════════════════════════════
  //  2. FILTER BOX
  // ══════════════════════════════════════════════════

  Widget _buildFilterBox() {
    final showDeleteBtn = _selectedStatusFilter == 'Canceled';

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFFE5E7EB)),
        boxShadow: [
          BoxShadow(color: Colors.black.withValues(alpha: 0.02), blurRadius: 6, offset: const Offset(0, 2)),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Subheader
          Row(
            children: [
              const Icon(Icons.filter_list_rounded, size: 18, color: AppConstants.posTextDark),
              const SizedBox(width: 8),
              Text(
                'FILTER BY DATE & STATUS',
                style: GoogleFonts.inter(fontSize: 11, fontWeight: FontWeight.w800, color: AppConstants.posTextDark, letterSpacing: 0.5),
              ),
            ],
          ),
          const SizedBox(height: 14),

          // Filters Row
          Wrap(
            spacing: 12,
            runSpacing: 12,
            crossAxisAlignment: WrapCrossAlignment.end,
            children: [
              // 1. Status Filter Button Popup
              _buildStatusFilterDropdown(),

              // 2. Date Range Field
              _buildDateRangeField(),

              // 3. Apply Filter Button
              SizedBox(
                height: 46,
                child: ElevatedButton(
                  onPressed: _applyFilter,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppConstants.posGreen,
                    padding: const EdgeInsets.symmetric(horizontal: 22),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                    elevation: 0,
                  ),
                  child: Text('Apply Filter', style: GoogleFonts.inter(color: Colors.white, fontWeight: FontWeight.w700, fontSize: 13)),
                ),
              ),

              // 4. Clear Filter Button
              SizedBox(
                height: 46,
                child: OutlinedButton(
                  onPressed: _clearFilter,
                  style: OutlinedButton.styleFrom(
                    backgroundColor: const Color(0xFFF3F4F6),
                    padding: const EdgeInsets.symmetric(horizontal: 18),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                    side: const BorderSide(color: Color(0xFFE5E7EB)),
                  ),
                  child: Text('Clear Filter', style: GoogleFonts.inter(color: AppConstants.posTextMedium, fontWeight: FontWeight.w600, fontSize: 13)),
                ),
              ),

              // Delete Canceled Orders Button (ONLY visible when Canceled filter selected)
              if (showDeleteBtn)
                SizedBox(
                  height: 46,
                  child: ElevatedButton.icon(
                    onPressed: _confirmDeleteCanceledOrders,
                    icon: const Icon(Icons.delete_forever_rounded, size: 16, color: Colors.white),
                    label: Text('Delete Canceled Orders', style: GoogleFonts.inter(color: Colors.white, fontWeight: FontWeight.w700, fontSize: 13)),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppConstants.posRed,
                      padding: const EdgeInsets.symmetric(horizontal: 18),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                      elevation: 0,
                    ),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildStatusFilterDropdown() {
    // Four fixed options, so no search box — the same control as everywhere
    // else, just without the filter field.
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('STATUS', style: GoogleFonts.inter(fontSize: 10, fontWeight: FontWeight.w700, color: AppConstants.posTextMedium)),
        const SizedBox(height: 4),
        AppDropdown<String>(
          value: _selectedStatusFilter,
          width: 190,
          hint: 'All Orders',
          icon: Icons.tune_rounded,
          items: const [
            AppDropdownItem(value: 'All', label: 'All Orders'),
            AppDropdownItem(value: 'Completed', label: 'Completed Orders'),
            AppDropdownItem(value: 'Pending', label: 'Pending Orders'),
            AppDropdownItem(value: 'Canceled', label: 'Canceled Orders'),
          ],
          onChanged: (val) {
            setState(() => _selectedStatusFilter = val);
            _fetchData(reset: true);
          },
        ),
      ],
    );
  }

  Widget _buildDateRangeField() {
    final hasRange = _startDate != null && _endDate != null;
    final label = hasRange
        ? '${_formatDateDMY(_startDate!)}  →  ${_formatDateDMY(_endDate!)}'
        : 'All dates';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('DATE RANGE', style: GoogleFonts.inter(fontSize: 10, fontWeight: FontWeight.w700, color: AppConstants.posTextMedium)),
        const SizedBox(height: 4),
        MouseRegion(
          cursor: SystemMouseCursors.click,
          child: GestureDetector(
            onTap: _pickDateRange,
            child: Container(
              height: 46,
              padding: const EdgeInsets.symmetric(horizontal: 13),
              decoration: BoxDecoration(
                // Matches AppDropdown's closed field, so the filter bar reads
                // as one row of controls rather than three unrelated boxes.
                color: hasRange ? AppConstants.posGreenLight : AppConstants.posSurface,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: AppConstants.posGreenBorder),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.date_range_rounded, size: 17, color: AppConstants.posGreenDark),
                  const SizedBox(width: 9),
                  Text(
                    label,
                    style: GoogleFonts.inter(
                      fontSize: 13.5,
                      fontWeight: hasRange ? FontWeight.w600 : FontWeight.w400,
                      color: hasRange ? AppConstants.posTextDark : AppConstants.posTextLight,
                    ),
                  ),
                  const SizedBox(width: 9),
                  const Icon(Icons.keyboard_arrow_down_rounded, size: 21, color: AppConstants.posGreenDark),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }

  // ══════════════════════════════════════════════════
  //  3. ORDERS DATA TABLE (INFINITE SCROLL)
  // ══════════════════════════════════════════════════

  List<Widget> _buildOrdersTableSlivers() {
    const borderSide = BorderSide(color: Color(0xFFE5E7EB));

    if (_isLoading || _orders.isEmpty) {
      return [
        SliverPadding(
          padding: const EdgeInsets.symmetric(horizontal: 20),
          sliver: SliverToBoxAdapter(
            child: Container(
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: const Color(0xFFE5E7EB)),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.02),
                    blurRadius: 6,
                    offset: const Offset(0, 2),
                  ),
                ],
              ),
              child: _isLoading
                  ? const Padding(
                      padding: EdgeInsets.all(40),
                      child: Center(
                        child: CircularProgressIndicator(
                          color: AppConstants.posGreen,
                        ),
                      ),
                    )
                  : _buildEmptyTableState(),
            ),
          ),
        ),
      ];
    }

    return [
      // Rounded table card header
      SliverPadding(
        padding: const EdgeInsets.symmetric(horizontal: 20),
        sliver: SliverToBoxAdapter(
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
            decoration: const BoxDecoration(
              color: Color(0xFFF8FAFC),
              borderRadius: BorderRadius.vertical(top: Radius.circular(14)),
              border: Border.fromBorderSide(borderSide),
            ),
            child: Row(
              children: [
                _headerCell('ORDER ID', flex: 2),
                _headerCell('DATE & TIME', flex: 3),
                _headerCell('TABLE/CUSTOMER', flex: 2),
                _headerCell('TYPE', flex: 2),
                _headerCell('COUPON / DISCOUNT', flex: 3),
                _headerCell('STATUS', flex: 3),
                _headerCell('NET AMOUNT', flex: 2, alignRight: true),
              ],
            ),
          ),
        ),
      ),

      // Lazily built order rows
      SliverPadding(
        padding: const EdgeInsets.symmetric(horizontal: 20),
        sliver: SliverList(
          delegate: SliverChildBuilderDelegate(
            (context, i) {
              final ord = _orders[i] as Map<String, dynamic>;
              final isLast = i == _orders.length - 1;
              return Container(
                decoration: BoxDecoration(
                  color: Colors.white,
                  border: Border(
                    left: borderSide,
                    right: borderSide,
                    bottom: isLast
                        ? BorderSide.none
                        : const BorderSide(color: Color(0xFFF8F8F8)),
                  ),
                ),
                child: Material(
                  color: Colors.transparent,
                  child: _buildOrderRow(ord),
                ),
              );
            },
            childCount: _orders.length,
          ),
        ),
      ),

      // Rounded table card footer (infinite scroll loader / retry / end marker)
      SliverPadding(
        padding: const EdgeInsets.symmetric(horizontal: 20),
        sliver: SliverToBoxAdapter(
          child: Container(
            decoration: const BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.vertical(bottom: Radius.circular(14)),
              border: Border.fromBorderSide(borderSide),
            ),
            child: _buildInfiniteScrollFooter(),
          ),
        ),
      ),
    ];
  }

  Widget _buildEmptyTableState() {
    return Padding(
      padding: const EdgeInsets.all(48),
      child: Center(
        child: Column(
          children: [
            const Icon(Icons.search_off_rounded, size: 44, color: AppConstants.posTextLight),
            const SizedBox(height: 12),
            Text('No orders found matching filters', style: GoogleFonts.inter(fontSize: 15, fontWeight: FontWeight.w600, color: AppConstants.posTextDark)),
            const SizedBox(height: 4),
            Text('Try clearing or adjusting date/status filters', style: GoogleFonts.inter(fontSize: 12, color: AppConstants.posTextLight)),
          ],
        ),
      ),
    );
  }

  Widget _headerCell(String label, {int flex = 1, bool alignRight = false}) {
    return Expanded(
      flex: flex,
      child: Text(
        label,
        textAlign: alignRight ? TextAlign.right : TextAlign.left,
        style: GoogleFonts.inter(fontSize: 11, fontWeight: FontWeight.w800, color: const Color(0xFF64748B), letterSpacing: 0.4),
      ),
    );
  }

  Widget _buildOrderRow(Map<String, dynamic> ord) {
    final orderNum     = ord['order_number'] as String? ?? 'ORD-0000';
    final createdAt    = ord['created_at']   as String?;
    final orderType    = ord['order_type']   as String? ?? 'QuickSale';
    final tableName    = ord['table_name']   as String?;
    final customerName = ord['customer_name'] as String?;
    final customerPhone = ord['customer_phone'] as String?;
    final status       = ord['order_status'] as String? ?? 'Pending';
    final refundStatus = ord['refund_status'] as String? ?? 'No Refund';
    final refundedAmt  = AppConstants.parseDouble(ord['total_refunded_amount']);
    final grandTotal   = AppConstants.parseDouble(ord['grand_total']);
    final netAmount    = (grandTotal - refundedAmt).clamp(0.0, double.infinity);
    final normalDisc   = AppConstants.parseDouble(ord['discount_amount']);
    final couponInfo   = ReceiptOrder.fromOrderMap(ord);
    final isPending    = (status == 'Pending');

    String tableCustomerText = 'Takeaway';
    if (orderType == 'DineIn') {
      tableCustomerText = tableName != null && tableName.isNotEmpty ? tableName : 'Dine-In';
    } else if (orderType == OrderService.typeDelivery) {
      tableCustomerText = (customerName != null && customerName.isNotEmpty)
          ? customerName
          : 'Delivery Customer';
    } else {
      tableCustomerText = 'Quick Sale';
    }

    return InkWell(
      onTap: () {
        if (isPending) {
          _showPendingOrderActionsModal(ord);
        } else {
          _showOrderDetailsModal(ord);
        }
      },
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
        child: Row(
          children: [
            // Order ID
            Expanded(
              flex: 2,
              child: Text(
                '#$orderNum',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: GoogleFonts.inter(fontSize: 13, fontWeight: FontWeight.w700, color: const Color(0xFF14B8A6)),
              ),
            ),

            // Date & Time
            Expanded(
              flex: 3,
              child: Text(
                _formatDateTime(createdAt),
                style: GoogleFonts.inter(fontSize: 13, color: AppConstants.posTextDark),
              ),
            ),

            // Table / Customer
            Expanded(
              flex: 2,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    tableCustomerText,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: GoogleFonts.inter(fontSize: 13, fontWeight: FontWeight.w700, color: AppConstants.posTextDark),
                  ),
                  if ((customerName != null && customerName.isNotEmpty) || (customerPhone != null && customerPhone.isNotEmpty)) ...[
                    const SizedBox(height: 2),
                    Text(
                      [
                        if (customerName != null && customerName.isNotEmpty) customerName,
                        if (customerPhone != null && customerPhone.isNotEmpty) customerPhone,
                      ].join(' • '),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: GoogleFonts.inter(fontSize: 11, fontWeight: FontWeight.w500, color: AppConstants.posTextMedium),
                    ),
                  ],
                ],
              ),
            ),

            // Type Badge
            Expanded(
              flex: 2,
              child: Align(
                alignment: Alignment.centerLeft,
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    color: const Color(0xFFF1F5F9),
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Text(
                    orderType == 'DineIn'
                        ? 'DINE-IN'
                        : (orderType == OrderService.typeDelivery ? 'DELIVERY' : 'TAKEAWAY'),
                    style: GoogleFonts.inter(fontSize: 10, fontWeight: FontWeight.w800, color: const Color(0xFF64748B)),
                  ),
                ),
              ),
            ),

            // Coupon / Discount Cell
            Expanded(
              flex: 3,
              child: Padding(
                padding: const EdgeInsets.only(right: 8),
                child: _buildCouponTableCell(couponInfo, normalDisc),
              ),
            ),

            // Status Badge & Refund Badge
            Expanded(
              flex: 3,
              child: Align(
                alignment: Alignment.centerLeft,
                child: Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    _statusBadge(status),
                    if (refundStatus == 'Partially Refunded')
                      _refundStatusBadge('PARTIAL REFUND', const Color(0xFFFFF7ED), const Color(0xFFF59E0B)),
                    if (refundStatus == 'Fully Refunded')
                      _refundStatusBadge('REFUNDED', const Color(0xFFF5F3FF), const Color(0xFF8B5CF6)),
                  ],
                ),
              ),
            ),

            // Net Amount (after refund)
            Expanded(
              flex: 2,
              child: Text(
                '₹${netAmount.toStringAsFixed(2)}',
                textAlign: TextAlign.right,
                style: GoogleFonts.inter(
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                  color: AppConstants.posTextDark,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildCouponTableCell(ReceiptOrder couponInfo, double normalDisc) {
    if (!couponInfo.hasCoupon && normalDisc <= 0) {
      return Text(
        '—',
        style: GoogleFonts.inter(fontSize: 13, color: AppConstants.posTextLight),
      );
    }

    if (!couponInfo.hasCoupon) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            'Manual Discount',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: GoogleFonts.inter(
              fontSize: 11.5,
              fontWeight: FontWeight.w600,
              color: AppConstants.posTextDark,
            ),
          ),
          Text(
            '-₹${normalDisc.toStringAsFixed(2)}',
            style: GoogleFonts.inter(
              fontSize: 11.5,
              fontWeight: FontWeight.w700,
              color: const Color(0xFFDC2626),
            ),
          ),
        ],
      );
    }

    final typeLabel = (couponInfo.couponType != null &&
            couponInfo.couponType!.trim().isNotEmpty)
        ? couponInfo.couponType!.trim()
        : (couponInfo.isAfterGstCoupon ? 'Voucher' : 'Discount');
    final displayTitle = couponInfo.couponName ?? couponInfo.couponCode ?? 'Coupon';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          displayTitle,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: GoogleFonts.inter(
            fontSize: 12.5,
            fontWeight: FontWeight.w700,
            color: AppConstants.posTextDark,
          ),
        ),
        const SizedBox(height: 3),
        Wrap(
          spacing: 5,
          runSpacing: 3,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            if (couponInfo.couponCode != null)
              _couponPill(
                couponInfo.couponCode!,
                bg: const Color(0xFFECFDF5),
                fg: AppConstants.posGreenDark,
                border: AppConstants.posGreen.withValues(alpha: 0.35),
              ),
            _couponTypeBadge(typeLabel),
            Text(
              '-₹${couponInfo.couponDiscount.toStringAsFixed(2)}',
              style: GoogleFonts.inter(
                fontSize: 11.5,
                fontWeight: FontWeight.w800,
                color: AppConstants.posGreenDark,
              ),
            ),
          ],
        ),
        if (normalDisc > 0)
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Text(
              'Manual: -₹${normalDisc.toStringAsFixed(2)}',
              style: GoogleFonts.inter(
                fontSize: 10,
                fontWeight: FontWeight.w600,
                color: const Color(0xFF64748B),
              ),
            ),
          ),
      ],
    );
  }

  Widget _refundStatusBadge(String label, Color bg, Color fg) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(10)),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(width: 5, height: 5, decoration: BoxDecoration(shape: BoxShape.circle, color: fg)),
          const SizedBox(width: 4),
          Text(
            label,
            style: GoogleFonts.inter(fontSize: 9, fontWeight: FontWeight.w800, color: fg),
          ),
        ],
      ),
    );
  }

  Widget _statusBadge(String status) {
    Color bg = const Color(0xFFECFDF5);
    Color fg = const Color(0xFF10B981);
    String label = 'COMPLETED';

    if (status == 'Pending') {
      bg = const Color(0xFFEFF6FF);
      fg = const Color(0xFF3B82F6);
      label = 'PENDING';
    } else if (status == 'Cancelled' || status == 'Canceled') {
      bg = const Color(0xFFFEF2F2);
      fg = const Color(0xFFEF4444);
      label = 'CANCELED';
    } else if (status == 'KitchenIn') {
      bg = const Color(0xFFFFF7ED);
      fg = const Color(0xFFF59E0B);
      label = 'KITCHEN IN';
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(12)),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(width: 6, height: 6, decoration: BoxDecoration(shape: BoxShape.circle, color: fg)),
          const SizedBox(width: 6),
          Text(
            label,
            style: GoogleFonts.inter(fontSize: 10, fontWeight: FontWeight.w800, color: fg),
          ),
        ],
      ),
    );
  }

  // ══════════════════════════════════════════════════
  //  4. INFINITE SCROLL FOOTER
  // ══════════════════════════════════════════════════

  Widget _buildInfiniteScrollFooter() {
    if (_isLoadingMore) {
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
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
              'Loading more orders...',
              style: GoogleFonts.inter(
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
                color: AppConstants.posTextMedium,
              ),
            ),
          ],
        ),
      );
    }

    if (_loadMoreError != null) {
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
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
                _loadMoreError!,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: GoogleFonts.inter(
                  fontSize: 12.5,
                  color: AppConstants.posRed,
                ),
              ),
            ),
            const SizedBox(width: 10),
            TextButton.icon(
              onPressed: _loadMoreOrders,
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

    final footerLabel = _hasMore
        ? (_totalOrders > _orders.length
            ? 'Showing ${_formatNumber(_orders.length)} of ${_formatNumber(_totalOrders)} orders — scroll to load more'
            : 'Showing ${_formatNumber(_orders.length)} orders — scroll to load more')
        : 'All ${_formatNumber(_orders.length)} orders loaded';

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
      child: Center(
        child: Text(
          footerLabel,
          style: GoogleFonts.inter(
            fontSize: 12,
            fontWeight: FontWeight.w500,
            color: AppConstants.posTextLight,
          ),
        ),
      ),
    );
  }
}

// ══════════════════════════════════════════════════════
//  IMMEDIATE PENDING ORDER ACTIONS DIALOG
// ══════════════════════════════════════════════════════

class _PendingOrderActionsDialog extends StatefulWidget {
  final Map<String, dynamic> rawOrder;
  final _SalesHistoryScreenState state;

  const _PendingOrderActionsDialog({
    required this.rawOrder,
    required this.state,
  });

  @override
  State<_PendingOrderActionsDialog> createState() => _PendingOrderActionsDialogState();
}

class _PendingOrderActionsDialogState extends State<_PendingOrderActionsDialog> {
  bool _isLoading = true;
  String? _errorMessage;
  Map<String, dynamic>? _order;

  @override
  void initState() {
    super.initState();
    _loadOrder();
  }

  Future<void> _loadOrder() async {
    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });

    try {
      final order = await ReceiptService.fetchFullOrder(widget.rawOrder);
      if (!mounted) return;
      setState(() {
        _order = order;
        _isLoading = false;
      });
    } catch (e) {
      if (!mounted) return;
      final sanitized = ApiErrorHelper.sanitizeFailureMessage(
        e.toString().replaceFirst(RegExp(r'^Exception:\s*'), ''),
      );
      ApiErrorToaster.showIfStandardFailure(context, message: sanitized);
      setState(() {
        _isLoading = false;
        _errorMessage = sanitized;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final orderNum = _order?['order_number'] as String? ??
        widget.rawOrder['order_number'] as String? ??
        'ORD-0000';

    return AlertDialog(
      backgroundColor: Colors.white,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      title: Row(
        children: [
          Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(
              color: const Color(0xFFEFF6FF),
              borderRadius: BorderRadius.circular(10),
            ),
            child: const Icon(Icons.pending_actions_rounded, color: Color(0xFF3B82F6), size: 20),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              'Pending Order — #$orderNum',
              style: GoogleFonts.inter(fontWeight: FontWeight.w700, fontSize: 16, color: Colors.black),
            ),
          ),
        ],
      ),
      content: SizedBox(
        width: 450,
        height: 480,
        child: _buildBody(context),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text('Close', style: GoogleFonts.inter(color: Colors.black87, fontWeight: FontWeight.w600)),
        ),
      ],
    );
  }

  Widget _buildBody(BuildContext context) {
    if (_isLoading) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(
              width: 38,
              height: 38,
              child: CircularProgressIndicator(
                strokeWidth: 3.0,
                color: AppConstants.posGreen,
              ),
            ),
            const SizedBox(height: 16),
            Text(
              'Loading pending order...',
              style: GoogleFonts.inter(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: AppConstants.posTextMedium,
              ),
            ),
          ],
        ),
      );
    }

    if (_errorMessage != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 48,
                height: 48,
                decoration: BoxDecoration(
                  color: AppConstants.posRedLight,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: const Icon(Icons.error_outline_rounded, color: AppConstants.posRed, size: 28),
              ),
              const SizedBox(height: 14),
              Text(
                'Failed to load pending order',
                style: GoogleFonts.inter(fontSize: 15, fontWeight: FontWeight.w700, color: AppConstants.posTextDark),
              ),
              const SizedBox(height: 6),
              Text(
                _errorMessage!,
                textAlign: TextAlign.center,
                style: GoogleFonts.inter(fontSize: 12.5, color: AppConstants.posTextMedium),
              ),
              const SizedBox(height: 18),
              ElevatedButton.icon(
                onPressed: _loadOrder,
                icon: const Icon(Icons.refresh_rounded, size: 16, color: Colors.white),
                label: Text('Retry', style: GoogleFonts.inter(fontWeight: FontWeight.w700)),
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppConstants.posGreen,
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                ),
              ),
            ],
          ),
        ),
      );
    }

    final order = _order!;
    final orderId = AppConstants.parseInt(order['id']);
    final orderNum = order['order_number'] as String? ?? 'ORD-0000';
    final items = order['items'] as List<dynamic>? ?? [];
    final subtotal = AppConstants.parseDouble(order['subtotal']);
    final discount = AppConstants.parseDouble(order['discount_amount']);
    final taxAmount = AppConstants.parseDouble(order['tax_amount']);
    final taxPct = AppConstants.parseDouble(order['tax_percentage']);
    final grandTotal = AppConstants.parseDouble(order['grand_total']);
    final receiptInfo = ReceiptOrder.fromOrderMap(order);
    final createdAt = order['created_at'] as String? ?? '';
    final orderType = order['order_type'] as String? ?? 'QuickSale';
    final floorName = order['floor_name'] as String?;
    final tableName = order['table_name'] as String?;
    final customerId = order['customer_id'] != null ? AppConstants.parseInt(order['customer_id']) : null;
    final customerName = order['customer_name'] as String?;
    final customerCredits = order['customer_credits'] != null ? AppConstants.parseDouble(order['customer_credits']) : null;
    final customerPoints = order['customer_points'] != null ? AppConstants.parseInt(order['customer_points']) : null;

    return SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              widget.state._statusBadge('Pending'),
              const Spacer(),
              Text(widget.state._formatDateTime(createdAt), style: GoogleFonts.inter(fontSize: 12, fontWeight: FontWeight.w500, color: Colors.black87)),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            orderType == OrderService.typeDineIn
                ? 'Dine-In · ${floorName ?? '—'} · ${tableName ?? '—'}'
                : (orderType == OrderService.typeDelivery
                    ? 'Food Delivery${receiptInfo.deliveryPartnerName != null ? ' · Rider: ${receiptInfo.deliveryPartnerName}' : ''}'
                    : 'Quick Sale · Takeaway'),
            style: GoogleFonts.inter(fontSize: 12, fontWeight: FontWeight.w600, color: Colors.black87),
          ),
          const SizedBox(height: 14),
          if (items.isNotEmpty) ...[
            Text('Items (${items.length}):', style: GoogleFonts.inter(fontWeight: FontWeight.w700, fontSize: 13, color: Colors.black)),
            const SizedBox(height: 8),
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 180),
              child: ListView.builder(
                shrinkWrap: true,
                itemCount: items.length,
                itemBuilder: (_, i) {
                  final it = items[i] as Map<String, dynamic>;
                  final rawName = it['product_name'] as String? ?? 'Product';
                  final qty = AppConstants.parseInt(it['quantity'], 1);
                  final price = AppConstants.parseDouble(it['price']);
                  final total = price * qty;

                  final nameLines = rawName.split('\n');
                  final mainName = nameLines.first;
                  final subLines = ReceiptItem.buildOrderItemSubLines(it);

                  return Padding(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                mainName,
                                style: GoogleFonts.inter(fontSize: 13, fontWeight: FontWeight.w700, color: Colors.black),
                              ),
                            ),
                            Text('x$qty', style: GoogleFonts.inter(fontSize: 13, fontWeight: FontWeight.w600, color: Colors.black87)),
                            const SizedBox(width: 12),
                            Text('₹${total.toStringAsFixed(2)}', style: GoogleFonts.inter(fontSize: 13, fontWeight: FontWeight.w700, color: Colors.black)),
                          ],
                        ),
                        if (subLines.isNotEmpty)
                          Padding(
                            padding: const EdgeInsets.only(left: 8, top: 2),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: subLines.map((line) {
                                return Text(
                                  line,
                                  style: GoogleFonts.inter(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w600,
                                    color: Colors.black87,
                                  ),
                                );
                              }).toList(),
                            ),
                          ),
                      ],
                    ),
                  );
                },
              ),
            ),
            const Divider(height: 16),
            if (receiptInfo.hasCoupon) ...[
              widget.state._couponDetailsBanner(receiptInfo),
              const SizedBox(height: 10),
            ],
            ...widget.state._buildFinancialBreakdownRows(
              subtotal: subtotal,
              normalDiscount: discount,
              taxAmount: taxAmount,
              taxPct: taxPct,
              receiptOrder: receiptInfo,
            ),
            const SizedBox(height: 4),
            Row(
              children: [
                Text('Grand Total:', style: GoogleFonts.inter(fontSize: 14, fontWeight: FontWeight.w700, color: Colors.black)),
                const Spacer(),
                Text('₹${grandTotal.toStringAsFixed(2)}',
                    style: GoogleFonts.inter(fontSize: 17, fontWeight: FontWeight.w800, color: AppConstants.posGreen)),
              ],
            ),
            const SizedBox(height: 16),
          ],

          // Complete Order Button
          GestureDetector(
            onTap: () {
              Navigator.pop(context);
              widget.state._handlePendingOrderCompletion(
                order: order,
                orderNum: orderNum,
                orderType: orderType,
                tableName: tableName,
                grandTotal: grandTotal,
                customerId: customerId,
                customerName: customerName,
                customerCredits: customerCredits,
                customerPoints: customerPoints,
                orderId: orderId,
              );
            },
            child: Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(vertical: 12),
              decoration: BoxDecoration(
                color: AppConstants.posGreen,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  const Icon(Icons.check_circle_rounded, color: Colors.white, size: 18),
                  const SizedBox(width: 8),
                  Text('Complete Order', style: GoogleFonts.inter(color: Colors.white, fontWeight: FontWeight.w700, fontSize: 13)),
                ],
              ),
            ),
          ),
          const SizedBox(height: 10),

          // Cancel Order Button
          GestureDetector(
            onTap: () async {
              Navigator.pop(context);
              final res = await OrderService.instance.updateOrderStatus(orderId, OrderService.statusCancelled);
              if (res['success'] == true && widget.state.mounted) {
                widget.state._showSnackBar('Order #$orderNum canceled.');
                widget.state._fetchData();
              }
            },
            child: Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(vertical: 12),
              decoration: BoxDecoration(
                color: AppConstants.posRedLight,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: AppConstants.posRed.withValues(alpha: 0.3)),
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  const Icon(Icons.cancel_rounded, color: AppConstants.posRed, size: 18),
                  const SizedBox(width: 8),
                  Text('Cancel Order', style: GoogleFonts.inter(color: AppConstants.posRed, fontWeight: FontWeight.w700, fontSize: 13)),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// ══════════════════════════════════════════════════════
//  IMMEDIATE ORDER DETAILS DIALOG
// ══════════════════════════════════════════════════════

class _OrderDetailsDialog extends StatefulWidget {
  final Map<String, dynamic> rawOrder;
  final _SalesHistoryScreenState state;

  const _OrderDetailsDialog({
    required this.rawOrder,
    required this.state,
  });

  @override
  State<_OrderDetailsDialog> createState() => _OrderDetailsDialogState();
}

class _OrderDetailsDialogState extends State<_OrderDetailsDialog> {
  bool _isLoading = true;
  String? _errorMessage;
  Map<String, dynamic>? _order;
  bool _isEmailEnabled = false;

  @override
  void initState() {
    super.initState();
    _loadOrderDetails();
  }

  Future<void> _loadOrderDetails() async {
    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });

    try {
      final results = await Future.wait([
        ReceiptService.fetchFullOrder(widget.rawOrder),
        ReportEmailService.instance.isSendEmailEnabled(),
      ]);

      if (!mounted) return;

      setState(() {
        _order = results[0] as Map<String, dynamic>;
        _isEmailEnabled = results[1] as bool;
        _isLoading = false;
      });
    } catch (e) {
      if (!mounted) return;
      final sanitized = ApiErrorHelper.sanitizeFailureMessage(
        e.toString().replaceFirst(RegExp(r'^Exception:\s*'), ''),
      );
      ApiErrorToaster.showIfStandardFailure(context, message: sanitized);
      setState(() {
        _isLoading = false;
        _errorMessage = sanitized;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final orderNum = _order?['order_number'] as String? ??
        widget.rawOrder['order_number'] as String? ??
        'ORD-0000';

    return AlertDialog(
      backgroundColor: Colors.white,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      title: Row(
        children: [
          const Icon(Icons.receipt_long_rounded, color: AppConstants.posGreen, size: 22),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              'Order Details — #$orderNum',
              style: GoogleFonts.inter(fontWeight: FontWeight.w700, fontSize: 16, color: Colors.black),
            ),
          ),
        ],
      ),
      content: SizedBox(
        width: 450,
        height: 520,
        child: _buildBody(context),
      ),
      actionsPadding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
      actions: [
        _buildActions(context),
      ],
    );
  }

  Widget _buildBody(BuildContext context) {
    if (_isLoading) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(
              width: 40,
              height: 40,
              child: CircularProgressIndicator(
                strokeWidth: 3.0,
                color: AppConstants.posGreen,
              ),
            ),
            const SizedBox(height: 16),
            Text(
              'Loading order details...',
              style: GoogleFonts.inter(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: AppConstants.posTextMedium,
              ),
            ),
          ],
        ),
      );
    }

    if (_errorMessage != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 50,
                height: 50,
                decoration: BoxDecoration(
                  color: AppConstants.posRedLight,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: const Icon(Icons.error_outline_rounded, color: AppConstants.posRed, size: 28),
              ),
              const SizedBox(height: 16),
              Text(
                'Failed to load order details',
                style: GoogleFonts.inter(
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                  color: AppConstants.posTextDark,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                _errorMessage ?? ApiErrorHelper.standardErrorMessage,
                textAlign: TextAlign.center,
                style: GoogleFonts.inter(
                  fontSize: 12.5,
                  color: AppConstants.posTextMedium,
                ),
              ),
              const SizedBox(height: 20),
              ElevatedButton.icon(
                onPressed: _loadOrderDetails,
                icon: const Icon(Icons.refresh_rounded, size: 16, color: Colors.white),
                label: Text('Retry', style: GoogleFonts.inter(fontWeight: FontWeight.w700)),
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppConstants.posGreen,
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                ),
              ),
            ],
          ),
        ),
      );
    }

    final order = _order!;
    final items = order['items'] as List<dynamic>? ?? [];
    final displayItems = ReceiptData.partitionRawItemsForDisplay(items);
    final subtotal = AppConstants.parseDouble(order['subtotal']);
    final discount = AppConstants.parseDouble(order['discount_amount']);
    final taxAmount = AppConstants.parseDouble(order['tax_amount']);
    final taxPct = AppConstants.parseDouble(order['tax_percentage']);
    final grandTotal = AppConstants.parseDouble(order['grand_total']);
    final receiptInfo = ReceiptOrder.fromOrderMap(order);
    final status = order['order_status'] as String? ?? 'Pending';
    final refundStatus = order['refund_status'] as String? ?? 'No Refund';
    final totalRefunded = AppConstants.parseDouble(order['total_refunded_amount']);
    final createdAt = order['created_at'] as String? ?? '';
    final orderType = order['order_type'] as String? ?? 'QuickSale';
    final floorName = order['floor_name'] as String?;
    final tableName = order['table_name'] as String?;
    final customerName = order['customer_name'] as String?;
    final customerPhone = order['customer_phone'] as String?;
    final paymentMethod = order['payment_method'] as String?;

    return SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: double.infinity,
            child: Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 8,
              runSpacing: 4,
              children: [
                Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    widget.state._statusBadge(status),
                    if (refundStatus == 'Partially Refunded')
                      widget.state._refundStatusBadge('PARTIAL REFUND', const Color(0xFFFFF7ED), const Color(0xFFF59E0B))
                    else if (refundStatus == 'Fully Refunded')
                      widget.state._refundStatusBadge('REFUNDED', const Color(0xFFF5F3FF), const Color(0xFF8B5CF6)),
                  ],
                ),
                Text(
                  widget.state._formatDateTime(createdAt),
                  style: GoogleFonts.inter(fontSize: 12, fontWeight: FontWeight.w500, color: Colors.black87),
                ),
              ],
            ),
          ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        orderType == OrderService.typeDineIn
                            ? 'Dine-In · ${floorName ?? '—'} · ${tableName ?? '—'}'
                            : (orderType == OrderService.typeDelivery
                                ? 'Food Delivery${receiptInfo.deliveryPartnerName != null ? ' · Rider: ${receiptInfo.deliveryPartnerName}' : ''}'
                                : 'Quick Sale · Takeaway'),
                        style: GoogleFonts.inter(fontSize: 12, fontWeight: FontWeight.w600, color: Colors.black87),
                      ),
                    ),
                    if (paymentMethod != null && paymentMethod.trim().isNotEmpty)
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                        decoration: BoxDecoration(
                          color: const Color(0xFFF0FDF4),
                          borderRadius: BorderRadius.circular(6),
                          border: Border.all(color: AppConstants.posGreen.withValues(alpha: 0.3)),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              receiptInfo.isSplitPayment
                                  ? Icons.call_split_rounded
                                  : Icons.payments_outlined,
                              size: 13,
                              color: AppConstants.posGreenDark,
                            ),
                            const SizedBox(width: 4),
                            Text(
                              receiptInfo.isSplitPayment
                                  ? 'Split Payment'
                                  : paymentMethod.trim(),
                              style: GoogleFonts.inter(fontSize: 11, fontWeight: FontWeight.w700, color: AppConstants.posGreenDark),
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
                if ((customerName != null && customerName.isNotEmpty) || (customerPhone != null && customerPhone.isNotEmpty)) ...[
                  const SizedBox(height: 6),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                    decoration: BoxDecoration(
                      color: const Color(0xFFF9FAFB),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: const Color(0xFFE5E7EB)),
                    ),
                    child: Row(
                      children: [
                        const Icon(Icons.person_outline_rounded, size: 16, color: AppConstants.posGreen),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            [
                              if (customerName != null && customerName.isNotEmpty) customerName,
                              if (customerPhone != null && customerPhone.isNotEmpty) customerPhone,
                            ].join(' • '),
                            style: GoogleFonts.inter(fontSize: 12, fontWeight: FontWeight.w600, color: AppConstants.posTextDark),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
                const SizedBox(height: 14),
                Text('Items (${items.length}):', style: GoogleFonts.inter(fontWeight: FontWeight.w700, fontSize: 13, color: Colors.black)),
                const SizedBox(height: 8),
                ListView.builder(
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  itemCount: displayItems.length,
                  itemBuilder: (_, i) {
                    final it = displayItems[i];
                    final labelName = it.isRefunded ? '${it.name} (Refunded)' : it.name;
                    final textColor = it.isRefunded ? const Color(0xFFB45309) : Colors.black;
                    final qtyColor = it.isRefunded ? const Color(0xFFB45309) : Colors.black87;
                    final subLines = it.rawSubLines;

                    return Padding(
                      padding: const EdgeInsets.symmetric(vertical: 4),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Expanded(
                                child: Text(
                                  labelName,
                                  style: GoogleFonts.inter(fontSize: 13, fontWeight: FontWeight.w700, color: textColor),
                                ),
                              ),
                              Text('x${it.quantity}', style: GoogleFonts.inter(fontSize: 13, fontWeight: FontWeight.w600, color: qtyColor)),
                              const SizedBox(width: 12),
                              Text('₹${it.lineTotal.toStringAsFixed(2)}', style: GoogleFonts.inter(fontSize: 13, fontWeight: FontWeight.w700, color: textColor)),
                            ],
                          ),
                          if (subLines.isNotEmpty)
                            Padding(
                              padding: const EdgeInsets.only(left: 8, top: 2),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: subLines.map((line) {
                                  return Text(
                                    line,
                                    style: GoogleFonts.inter(
                                      fontSize: 11,
                                      fontWeight: FontWeight.w600,
                                      color: it.isRefunded ? const Color(0xFFB45309) : Colors.black87,
                                    ),
                                  );
                                }).toList(),
                              ),
                            ),
                        ],
                      ),
                    );
                  },
                ),

          const Divider(height: 20),

            if (receiptInfo.hasCoupon) ...[
              widget.state._couponDetailsBanner(receiptInfo),
              const SizedBox(height: 10),
            ],

            // Full money breakdown — the same figures the receipt prints.
            ...widget.state._buildFinancialBreakdownRows(
              subtotal: subtotal,
              normalDiscount: discount,
              taxAmount: taxAmount,
              taxPct: taxPct,
              receiptOrder: receiptInfo,
            ),
            const SizedBox(height: 6),
            if (receiptInfo.hasRoundOff) ...[
              widget.state._summaryRow('Total', receiptInfo.effectiveOriginalAmount),
              widget.state._summaryRow(
                'Round-Off (${receiptInfo.effectiveRoundOffType})',
                (receiptInfo.roundOffAmount ?? 0).abs(),
                prefix: (receiptInfo.roundOffAmount ?? 0) > 0 ? '+ ' : '- ',
                color: (receiptInfo.roundOffAmount ?? 0) > 0
                    ? AppConstants.posGreenDark
                    : AppConstants.posRed,
              ),
              const SizedBox(height: 4),
              Row(
                children: [
                  Text('Payable Amount:', style: GoogleFonts.inter(fontSize: 15, fontWeight: FontWeight.w700, color: Colors.black)),
                  const Spacer(),
                  Text('₹${receiptInfo.effectivePayableAmount.toStringAsFixed(2)}',
                      style: GoogleFonts.inter(fontSize: 18, fontWeight: FontWeight.w800, color: AppConstants.posGreen)),
                ],
              ),
            ] else ...[
              Row(
                children: [
                  Text('Grand Total:', style: GoogleFonts.inter(fontSize: 15, fontWeight: FontWeight.w700, color: Colors.black)),
                  const Spacer(),
                  Text('₹${grandTotal.toStringAsFixed(2)}',
                      style: GoogleFonts.inter(fontSize: 18, fontWeight: FontWeight.w800, color: AppConstants.posGreen)),
                ],
              ),
            ],
            if (receiptInfo.isSplitPayment &&
                receiptInfo.splitPayments != null &&
                receiptInfo.splitPayments!.isNotEmpty) ...[
              const SizedBox(height: 10),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: const Color(0xFFF8FAFC),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: const Color(0xFFE2E8F0)),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        const Icon(Icons.call_split_rounded, size: 14, color: AppConstants.posGreenDark),
                        const SizedBox(width: 6),
                        Text(
                          'SPLIT PAYMENT BREAKDOWN',
                          style: GoogleFonts.inter(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            color: AppConstants.posGreenDark,
                            letterSpacing: 0.5,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    for (final split in receiptInfo.splitPayments!)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 2),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text(
                              split['payment_method']?.toString().trim() ??
                                  split['method']?.toString().trim() ??
                                  'Other',
                              style: GoogleFonts.inter(fontSize: 12, fontWeight: FontWeight.w600, color: const Color(0xFF475569)),
                            ),
                            Text(
                              '₹${AppConstants.parseDouble(split['amount']).toStringAsFixed(2)}',
                              style: GoogleFonts.inter(fontSize: 12, fontWeight: FontWeight.w700, color: AppConstants.posTextDark),
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
            ],
            if (totalRefunded > 0) ...[
              const SizedBox(height: 4),
              widget.state._summaryRow('Refunded Amount', totalRefunded, prefix: '- ', color: const Color(0xFFB45309)),
              const SizedBox(height: 4),
              Row(
                children: [
                  Text('Net Amount:', style: GoogleFonts.inter(fontSize: 14, fontWeight: FontWeight.w700, color: Colors.black)),
                  const Spacer(),
                  Text(
                    '₹${(grandTotal - totalRefunded).clamp(0.0, double.infinity).toStringAsFixed(2)}',
                    style: GoogleFonts.inter(fontSize: 16, fontWeight: FontWeight.w800, color: const Color(0xFF1E293B)),
                  ),
                ],
              ),
              if (receiptInfo.hasProportionalRefundDetails) ...[
                const SizedBox(height: 8),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: const Color(0xFFF8FAFC),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: const Color(0xFFE2E8F0)),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'REMAINING ORDER SUMMARY AFTER REFUND',
                        style: GoogleFonts.inter(
                          fontSize: 10,
                          fontWeight: FontWeight.w800,
                          color: const Color(0xFF64748B),
                          letterSpacing: 0.4,
                        ),
                      ),
                      const SizedBox(height: 4),
                      widget.state._summaryRow('Rem. Subtotal', receiptInfo.remainingSummary.subtotal),
                      if (discount > 0)
                        widget.state._summaryRow('Rem. Discount', receiptInfo.remainingSummary.discountAmount, prefix: '- '),
                      ...() {
                        final remSplit = RefundCalculator.splitCouponAmountProportional(
                          receiptInfo.remainingSummary.couponAmount,
                          receiptInfo.beforeGstCouponDiscount,
                          receiptInfo.afterGstCouponDiscount,
                          receiptInfo.couponDeductionMode ?? 'after_gst',
                        );
                        return [
                          if (remSplit.beforeGst > 0)
                            widget.state._summaryRow(
                              'Rem. Coupon',
                              remSplit.beforeGst,
                              prefix: '- ',
                              color: AppConstants.posGreenDark,
                            ),
                          if (discount > 0 || remSplit.beforeGst > 0)
                            widget.state._summaryRow('Rem. Taxable Subtotal', receiptInfo.remainingSummary.taxableSubtotal),
                          if (taxAmount > 0 || receiptInfo.hasProductWiseTax)
                            if (receiptInfo.hasDetailedTaxBreakdown)
                              for (final t in receiptInfo.effectiveRemainingTaxBreakdown)
                                widget.state._summaryRow('Rem. ${t.displayLabel}', t.taxAmount, prefix: '+ ')
                            else
                              widget.state._summaryRow('Rem. Tax', receiptInfo.remainingSummary.taxAmount, prefix: '+ '),
                          if (remSplit.afterGst > 0) ...[
                            widget.state._summaryRow('Rem. Total Incl. GST', receiptInfo.remainingSummary.totalInclGst),
                            widget.state._summaryRow(
                              'Rem. Coupon',
                              remSplit.afterGst,
                              prefix: '- ',
                              color: AppConstants.posGreenDark,
                            ),
                          ],
                        ];
                      }(),
                      if (receiptInfo.remainingSummary.hasRoundOff ||
                          (receiptInfo.hasRoundOff && receiptInfo.remainingSummary.payableAmount > 0)) ...[
                        widget.state._summaryRow('Rem. Total', receiptInfo.remainingSummary.originalAmount),
                        widget.state._summaryRow(
                          'Rem. Round-Off (${receiptInfo.effectiveRoundOffType})',
                          receiptInfo.remainingSummary.roundOffAmount.abs(),
                          prefix: receiptInfo.remainingSummary.roundOffAmount == 0
                              ? ''
                              : (receiptInfo.remainingSummary.roundOffAmount > 0 ? '+ ' : '- '),
                          color: receiptInfo.remainingSummary.roundOffAmount > 0
                              ? AppConstants.posGreenDark
                              : (receiptInfo.remainingSummary.roundOffAmount < 0 ? AppConstants.posRed : null),
                        ),
                        widget.state._summaryRow(
                          'Rem. Payable Amount',
                          receiptInfo.remainingSummary.payableAmount,
                          color: AppConstants.posGreenDark,
                        ),
                      ] else
                        widget.state._summaryRow(
                          'Rem. Final Total',
                          receiptInfo.remainingSummary.finalTotal,
                          color: AppConstants.posGreenDark,
                        ),
                    ],
                  ),
                ),
              ],
            ],
            if (totalRefunded > 0 &&
                receiptInfo.refundDestinationTotals.isNotEmpty) ...[
              const SizedBox(height: 8),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: const Color(0xFFFFFBEB),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: const Color(0xFFFDE68A)),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'REFUND DETAILS',
                      style: GoogleFonts.inter(
                        fontSize: 10,
                        fontWeight: FontWeight.w800,
                        color: const Color(0xFFB45309),
                        letterSpacing: 0.4,
                      ),
                    ),
                    const SizedBox(height: 4),
                    for (final d in receiptInfo.refundDestinationTotals)
                      if (AppConstants.parseDouble(d['amount']) > 0)
                        widget.state._summaryRow(
                          '${d['refund_method']} Refund',
                          AppConstants.parseDouble(d['amount']),
                          color: RefundCalculator.isCreditsPaymentMethod(
                                  d['refund_method']?.toString())
                              ? AppConstants.posGreenDark
                              : const Color(0xFF92400E),
                        ),
                    Row(
                      children: [
                        Text(
                          'Total Refunded',
                          style: GoogleFonts.inter(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w700,
                            color: const Color(0xFFB45309),
                          ),
                        ),
                        const Spacer(),
                        Text(
                          '₹${totalRefunded.toStringAsFixed(2)}',
                          style: GoogleFonts.inter(
                            fontSize: 13,
                            fontWeight: FontWeight.w800,
                            color: const Color(0xFFB45309),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
        ],
      ),
    );
  }

  Widget _buildActions(BuildContext context) {
    if (_isLoading || _errorMessage != null || _order == null) {
      return SizedBox(
        width: double.infinity,
        child: Row(
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: Text('Close', style: GoogleFonts.inter(color: Colors.black87, fontWeight: FontWeight.w600)),
            ),
          ],
        ),
      );
    }

    final order = _order!;
    final status = order['order_status'] as String? ?? 'Pending';
    final refundStatus = order['refund_status'] as String? ?? 'No Refund';
    final bool canRefund = (status == OrderService.statusCompleted) && (refundStatus != 'Fully Refunded');

    return SizedBox(
      width: double.infinity,
      child: Row(
        children: [
          if (_isEmailEnabled) ...[
            ElevatedButton.icon(
              onPressed: () {
                widget.state._showSendOrderPdfDialog(order);
              },
              icon: const Icon(Icons.send_rounded, size: 16, color: Colors.white),
              style: ElevatedButton.styleFrom(
                backgroundColor: AppConstants.posGreen,
                elevation: 0,
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
              ),
              label: Text(
                'Send Email',
                style: GoogleFonts.inter(color: Colors.white, fontWeight: FontWeight.w700, fontSize: 13),
              ),
            ),
            const SizedBox(width: 8),
          ],
          if (canRefund) ...[
            ElevatedButton.icon(
              onPressed: () {
                Navigator.pop(context);
                widget.state._handleRefundForOrder(order);
              },
              icon: const Icon(Icons.assignment_return_rounded, size: 16, color: Colors.white),
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFFF59E0B),
                elevation: 0,
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
              ),
              label: Text(
                'Refund',
                style: GoogleFonts.inter(color: Colors.white, fontWeight: FontWeight.w700, fontSize: 13),
              ),
            ),
          ],
          const Spacer(),
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text('Close', style: GoogleFonts.inter(color: Colors.black87, fontWeight: FontWeight.w600)),
          ),
          const SizedBox(width: 8),
          ElevatedButton.icon(
            onPressed: () {
              Navigator.pop(context);
              widget.state._handleOrderDetailsPrintPressed(order);
            },
            icon: const Icon(Icons.print_rounded, size: 18, color: Colors.white),
            style: ElevatedButton.styleFrom(backgroundColor: AppConstants.posGreen),
            label: Text('Print Receipt', style: GoogleFonts.inter(color: Colors.white, fontWeight: FontWeight.w600)),
          ),
        ],
      ),
    );
  }
}

