import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import '../constants/app_constants.dart';
import '../models/receipt_model.dart';
import '../services/order_service.dart';
import '../services/settings_service.dart';
import '../services/terminal_service.dart';
import '../utils/api_error_helper.dart';
import '../utils/refund_calculator.dart';
import 'api_error_toaster.dart';
import 'app_dropdown.dart';
import 'cash_float/register_closed_dialog.dart';

Future<Map<String, dynamic>?> showRefundDialog(
  BuildContext context, {
  required Map<String, dynamic> rawOrder,
}) {
  return showDialog<Map<String, dynamic>>(
    context: context,
    barrierDismissible: false,
    builder: (ctx) => RefundDialog(rawOrder: rawOrder),
  );
}

class RefundDialog extends StatefulWidget {
  final Map<String, dynamic> rawOrder;

  const RefundDialog({super.key, required this.rawOrder});

  @override
  State<RefundDialog> createState() => _RefundDialogState();
}

class _RefundDialogState extends State<RefundDialog> {
  bool _isLoading = true;
  String? _errorMessage;

  Map<String, dynamic>? _orderData;
  List<dynamic> _items = [];
  ({bool enabled, String type, double value})? _fallbackRoundOff;

  // Refund Mode: 'Partial' | 'Full'
  String _refundMode = 'Partial';

  // Map of order_item_id -> refund_quantity
  final Map<int, int> _refundQuantities = {};

  // Refund Reason & Payment
  String _selectedReason = 'Customer Dissatisfaction / Food Quality Issue';
  final List<String> _presetReasons = const [
    'Customer Dissatisfaction / Food Quality Issue',
    'Damaged / Spoiled Item',
    'Wrong Item Served',
    'Billing / Cashier Error',
    'Order Cancelled Post-Payment',
    'Other',
  ];

  String _selectedPaymentMethod = '';
  List<String> _paymentMethods = [];
  bool _loadingMethods = true;

  final TextEditingController _notesCtrl = TextEditingController();
  bool _isSubmitting = false;

  @override
  void initState() {
    super.initState();
    _loadPaymentMethods();
    _loadOrderData();
  }

  static const Color _fieldFill = Color(0xFFF9FAFB);
  static const Color _fieldBorder = Color(0xFFD1D5DB);

  ThemeData _dialogTheme(BuildContext context) {
    final base = Theme.of(context);
    return base.copyWith(
      brightness: Brightness.light,
      textSelectionTheme: TextSelectionThemeData(
        cursorColor: AppConstants.posGreen,
        selectionColor: AppConstants.posGreen.withValues(alpha: 0.22),
        selectionHandleColor: AppConstants.posGreen,
      ),
      inputDecorationTheme: InputDecorationTheme(
        isDense: true,
        filled: true,
        fillColor: _fieldFill,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: const BorderSide(color: _fieldBorder, width: 1),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: const BorderSide(color: _fieldBorder, width: 1),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: const BorderSide(color: AppConstants.posGreen, width: 1.5),
        ),
      ),
    );
  }

  Future<void> _loadPaymentMethods() async {
    setState(() => _loadingMethods = true);
    final rows = await SettingsService.instance.getPaymentMethods(
      enabledOnly: true,
      channel: 'pos',
    );
    if (!mounted) return;

    final names = rows
        .map((r) => r['name']?.toString().trim() ?? '')
        .where((n) => n.isNotEmpty)
        .toList();
    final origPayment = (widget.rawOrder['payment_method'] as String?)?.trim() ?? '';
    final matchedOrig = origPayment.isEmpty
        ? ''
        : names.firstWhere(
            (n) => n.toLowerCase() == origPayment.toLowerCase(),
            orElse: () => '',
          );

    setState(() {
      _paymentMethods = names;
      _loadingMethods = false;
      if (names.isEmpty) {
        _selectedPaymentMethod = '';
      } else if (matchedOrig.isNotEmpty) {
        _selectedPaymentMethod = matchedOrig;
      } else {
        _selectedPaymentMethod = names.first;
      }
    });
  }

  @override
  void dispose() {
    _notesCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadOrderData() async {
    final orderId = AppConstants.parseInt(widget.rawOrder['id']);
    if (orderId <= 0) {
      setState(() {
        _errorMessage = 'Invalid order ID';
        _isLoading = false;
      });
      return;
    }

    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });

    final res = await OrderService.instance.getRefundableOrder(orderId);
    ({bool enabled, String type, double value})? fbRo;
    try {
      fbRo = await SettingsService.instance.getRoundOffSettings();
    } catch (_) {
      fbRo = null;
    }

    if (!mounted) return;

    if (res['success'] == true && res['order'] != null) {
      final order = res['order'] as Map<String, dynamic>;
      final items = order['items'] as List<dynamic>? ?? [];

      setState(() {
        _orderData = order;
        _items = items;
        _fallbackRoundOff = fbRo;
        _refundQuantities.clear();
        for (final it in items) {
          final id = AppConstants.parseInt(it['id']);
          _refundQuantities[id] = 0;
        }
        _isLoading = false;
      });
    } else {
      ApiErrorToaster.showIfStandardFailure(context, result: res);
      setState(() {
        _errorMessage = ApiErrorHelper.sanitizeFailureMessage(
          res['message']?.toString(),
        );
        _isLoading = false;
      });
    }
  }

  void _onModeChanged(String mode) {
    if (_refundMode == mode) return;
    setState(() {
      _refundMode = mode;
      if (_refundMode == 'Full') {
        for (final it in _items) {
          final id = AppConstants.parseInt(it['id']);
          final rem = AppConstants.parseInt(it['remaining_quantity'], 0);
          _refundQuantities[id] = rem;
        }
      } else {
        for (final it in _items) {
          final id = AppConstants.parseInt(it['id']);
          _refundQuantities[id] = 0;
        }
      }
    });
  }

  void _updateQuantity(int itemId, int delta, int maxAvailable) {
    if (_refundMode == 'Full') return; // Read-only in Full mode
    final current = _refundQuantities[itemId] ?? 0;
    final next = (current + delta).clamp(0, maxAvailable);
    if (next != current) {
      setState(() {
        _refundQuantities[itemId] = next;
      });
    }
  }

  // ── LIVE FINANCIAL CALCULATIONS ────────────────────────────────
  double get _taxPct => AppConstants.parseDouble(_orderData?['tax_percentage']);
  double get _grandTotalOrig => AppConstants.parseDouble(_orderData?['grand_total']);
  double get _totalPrevRef => AppConstants.parseDouble(_orderData?['total_refunded_amount']);

  bool get _isFinishingAllItems {
    if (_items.isEmpty) return false;
    for (final it in _items) {
      final id = AppConstants.parseInt(it['id']);
      final qty = AppConstants.parseInt(it['quantity'], 0);
      final refQty = AppConstants.parseInt(it['refunded_quantity'], 0);
      final currentRef = _refundQuantities[id] ?? 0;
      if (refQty + currentRef < qty) {
        return false;
      }
    }
    return true;
  }

  int get _totalSelectedRefundUnits {
    return _refundQuantities.values.fold(0, (sum, q) => sum + q);
  }

  double get _selectedRefundSubtotal {
    if (_totalSelectedRefundUnits <= 0) return 0.0;
    double total = 0.0;
    for (final it in _items) {
      final id = AppConstants.parseInt(it['id']);
      final qty = _refundQuantities[id] ?? 0;
      final price = AppConstants.parseDouble(it['price']);
      total += qty * price;
    }
    return RefundCalculator.round2(total);
  }

  RefundCalculationSnapshot get _snapshot {
    final selectedRefundItems = <Map<String, dynamic>>[
      for (final entry in _refundQuantities.entries)
        if (entry.value > 0)
          {
            'order_item_id': entry.key,
            'refund_quantity': entry.value,
          },
    ];
    return RefundCalculator.computeSnapshot(
      _orderData ?? const <String, dynamic>{},
      currentRefundSubtotal: _selectedRefundSubtotal,
      isAllRefunded: _isFinishingAllItems,
      refundItems: selectedRefundItems,
      orderItems: _items,
      fallbackRoundOffEnabled: _fallbackRoundOff?.enabled,
      fallbackRoundOffType: _fallbackRoundOff?.type,
      fallbackRoundOffValue: _fallbackRoundOff?.value,
    );
  }

  double get _refundGrossSubtotal => _snapshot.currentReduction.subtotal;
  double get _refundAllocatedDiscount => _snapshot.currentReduction.discountAmount;
  double get _refundAllocatedCoupon => _snapshot.currentReduction.couponAmount;
  double get _refundAllocatedTax => _snapshot.currentReduction.taxAmount;
  double get _refundAllocatedRoundOff => _snapshot.currentReduction.roundOffAmount;
  double get _refundGrandTotal => _snapshot.currentReduction.finalTotal;

  RefundDestinationPlan get _destinationPlan {
    return RefundCalculator.allocateRefundDestinations(
      order: _orderData ?? widget.rawOrder,
      currentRefundTotal: _refundGrandTotal,
      isAllRefunded: _isFinishingAllItems,
      selectedStandardMethod: _selectedPaymentMethod,
    );
  }

  // ── SUBMIT REFUND ──────────────────────────────────────────────
  Future<void> _handleProcessRefund() async {
    final plan = _destinationPlan;
    final submitMethod = plan.isForcedCreditsOnly
        ? 'Credits'
        : (plan.isForcedSplit ? plan.summaryPaymentMethod : _selectedPaymentMethod);

    if (plan.isStandard && submitMethod.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('No enabled POS refund method available. Check Admin Panel → Payment Configuration.'),
          backgroundColor: AppConstants.posRed,
        ),
      );
      return;
    }

    // Cash register gating check applies whenever any Cash refund leaves the drawer
    final registerCheckMethod = plan.isStandard
        ? _selectedPaymentMethod
        : (plan.hasCashRefund ? 'Cash' : 'NonCash');
    if (!RegisterClosedDialog.checkCanTransact(context: context, paymentMethod: registerCheckMethod)) {
      return;
    }

    if (_totalSelectedRefundUnits <= 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Please select at least 1 item to refund.'),
          backgroundColor: AppConstants.posRed,
        ),
      );
      return;
    }

    if (_selectedReason == 'Other' && _notesCtrl.text.trim().isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Please enter notes explaining the refund reason.'),
          backgroundColor: AppConstants.posRed,
        ),
      );
      return;
    }

    // Confirmation dialog
    final orderNum = (_orderData?['order_number'] ?? widget.rawOrder['order_number'] ?? 'ORD-0000').toString();
    final confirmed = await _showConfirmRefundDialog(orderNum);

    if (confirmed != true) return;

    setState(() => _isSubmitting = true);

    final orderId = AppConstants.parseInt(_orderData?['id']);
    final itemsPayload = <Map<String, dynamic>>[];

    _refundQuantities.forEach((itemId, qty) {
      if (qty > 0) {
        itemsPayload.add({
          'order_item_id': itemId,
          'refund_quantity': qty,
        });
      }
    });

    final res = await OrderService.instance.processRefund(
      orderId: orderId,
      refundType: _refundMode,
      items: itemsPayload,
      refundReason: _selectedReason,
      refundPaymentMethod: submitMethod,
      notes: _notesCtrl.text.trim().isNotEmpty ? _notesCtrl.text.trim() : null,
      terminalId: TerminalService.instance.current?.id,
    );

    if (!mounted) return;
    setState(() => _isSubmitting = false);

    if (res['success'] == true) {
      Navigator.pop(context, res);
    } else {
      if (res['register_closed'] == true) {
        RegisterClosedDialog.handleRegisterClosedResponse(
          context,
          customMessage: res['message'] as String?,
        );
      } else if (!ApiErrorToaster.showIfStandardFailure(context, result: res)) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(res['message'] as String? ?? 'Refund failed. Please try again.'),
            backgroundColor: AppConstants.posRed,
          ),
        );
      }
    }
  }

  Future<bool?> _showConfirmRefundDialog(String orderNum) {
    final selectedLines = <Map<String, dynamic>>[];
    for (final it in _items) {
      final map = it as Map<String, dynamic>;
      final id = AppConstants.parseInt(map['id']);
      final qty = _refundQuantities[id] ?? 0;
      if (qty > 0) {
        selectedLines.add({
          'name': (map['product_name'] as String? ?? 'Product').split('\n').first,
          'qty': qty,
          'price': AppConstants.parseDouble(map['price']),
        });
      }
    }
    final notesText = _notesCtrl.text.trim();
    final plan = _destinationPlan;
    final isCash = plan.isStandard
        ? _selectedPaymentMethod.trim().toLowerCase() == 'cash'
        : plan.hasCashRefund;
    final hasCreditsRestore = plan.creditsRestored > 0;
    final displayMethodBadge = plan.isForcedCreditsOnly
        ? 'Credits Refund'
        : (plan.isForcedSplit
            ? 'Proportional Split'
            : _selectedPaymentMethod);

    return showDialog<bool>(
      context: context,
      builder: (ctx) => Theme(
        data: _dialogTheme(ctx),
        child: Dialog(
          key: const ValueKey('confirm_refund_dialog'),
          backgroundColor: Colors.white,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
          insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: 480,
              maxHeight: MediaQuery.of(ctx).size.height - 48,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                // ── Header ──
                Container(
                  padding: const EdgeInsets.fromLTRB(20, 18, 12, 16),
                  decoration: const BoxDecoration(
                    color: Color(0xFFF8FAFC),
                    borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
                    border: Border(bottom: BorderSide(color: Color(0xFFE2E8F0))),
                  ),
                  child: Row(
                    children: [
                      Container(
                        width: 42,
                        height: 42,
                        decoration: BoxDecoration(
                          color: const Color(0xFFFFF7ED),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: const Color(0xFFFDE68A)),
                        ),
                        child: const Icon(
                          Icons.assignment_return_rounded,
                          color: Color(0xFFD97706),
                          size: 22,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              'Confirm Refund',
                              style: GoogleFonts.inter(
                                fontWeight: FontWeight.w800,
                                fontSize: 17.5,
                                color: AppConstants.posTextDark,
                              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              'Order #$orderNum  •  ${_refundMode == 'Full' ? 'Full Refund' : 'Partial Refund'}',
                              style: GoogleFonts.inter(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                color: AppConstants.posTextMedium,
                              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                            ),
                          ],
                        ),
                      ),
                      IconButton(
                        onPressed: () => Navigator.pop(ctx, false),
                        icon: const Icon(Icons.close_rounded, color: Color(0xFF94A3B8)),
                        tooltip: 'Cancel',
                      ),
                    ],
                  ),
                ),

                // ── Scrollable Body ──
                Flexible(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.fromLTRB(20, 18, 20, 18),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        // Amount Highlight Card
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                          decoration: BoxDecoration(
                            color: const Color(0xFFFFFBEB),
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(color: const Color(0xFFFDE68A)),
                          ),
                          child: Row(
                            children: [
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      'TOTAL REFUND AMOUNT',
                                      style: GoogleFonts.inter(
                                        fontSize: 10.5,
                                        fontWeight: FontWeight.w800,
                                        letterSpacing: 0.5,
                                        color: const Color(0xFFB45309),
                                      ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                    ),
                                    const SizedBox(height: 3),
                                    Text(
                                      '$_totalSelectedRefundUnits unit(s) across ${selectedLines.length} item(s)',
                                      style: GoogleFonts.inter(
                                        fontSize: 12,
                                        fontWeight: FontWeight.w600,
                                        color: const Color(0xFF92400E),
                                      ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(width: 12),
                              Text(
                                '₹${_refundGrandTotal.toStringAsFixed(2)}',
                                style: GoogleFonts.inter(
                                  fontSize: 22,
                                  fontWeight: FontWeight.w800,
                                  color: const Color(0xFFD97706),
                                ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 14),

                        // Structured Summary Details Card
                        Container(
                          padding: const EdgeInsets.all(14),
                          decoration: BoxDecoration(
                            color: const Color(0xFFF8FAFC),
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(color: const Color(0xFFE2E8F0)),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              SizedBox(
                                width: double.infinity,
                                child: Wrap(
                                  alignment: WrapAlignment.spaceBetween,
                                  crossAxisAlignment: WrapCrossAlignment.center,
                                  spacing: 8,
                                  runSpacing: 6,
                                  children: [
                                    Text(
                                      'Return Method',
                                      style: GoogleFonts.inter(
                                        fontSize: 12.5,
                                        fontWeight: FontWeight.w600,
                                        color: AppConstants.posTextMedium,
                                      ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                    ),
                                    Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                                      decoration: BoxDecoration(
                                        color: AppConstants.posGreenLight,
                                        borderRadius: BorderRadius.circular(8),
                                        border: Border.all(color: AppConstants.posGreenBorder),
                                      ),
                                      child: Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          const Icon(
                                            Icons.payments_outlined,
                                            size: 14,
                                            color: AppConstants.posGreenDark,
                                          ),
                                          const SizedBox(width: 5),
                                          Flexible(
                                            child: Text(
                                              displayMethodBadge,
                                              overflow: TextOverflow.ellipsis,
                                              style: GoogleFonts.inter(
                                                fontSize: 12,
                                                fontWeight: FontWeight.w700,
                                                color: AppConstants.posGreenDark,
                                              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              if (!plan.isStandard) ...[
                                const SizedBox(height: 8),
                                Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                                  decoration: BoxDecoration(
                                    color: Colors.white,
                                    borderRadius: BorderRadius.circular(8),
                                    border: Border.all(color: const Color(0xFFE2E8F0)),
                                  ),
                                  child: Column(
                                    children: [
                                      for (final dest in plan.previewDestinations)
                                        if (dest.amount > 0 || plan.isForcedCreditsOnly)
                                          Padding(
                                            padding: const EdgeInsets.symmetric(vertical: 2),
                                            child: Row(
                                              children: [
                                                Expanded(
                                                  child: Text(
                                                    '${dest.refundMethod} Refund',
                                                    overflow: TextOverflow.ellipsis,
                                                    style: GoogleFonts.inter(
                                                      fontSize: 12,
                                                      fontWeight: FontWeight.w600,
                                                      color: AppConstants.posTextDark,
                                                    ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                                  ),
                                                ),
                                                const SizedBox(width: 8),
                                                Text(
                                                  '₹${dest.amount.toStringAsFixed(2)}',
                                                  style: GoogleFonts.inter(
                                                    fontSize: 12,
                                                    fontWeight: FontWeight.w800,
                                                    color: RefundCalculator.isCreditsPaymentMethod(dest.refundMethod)
                                                        ? AppConstants.posGreenDark
                                                        : AppConstants.posTextDark,
                                                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                                ),
                                              ],
                                            ),
                                          ),
                                    ],
                                  ),
                                ),
                              ],
                              const SizedBox(height: 10),
                              Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    'Refund Reason',
                                    style: GoogleFonts.inter(
                                      fontSize: 12.5,
                                      fontWeight: FontWeight.w600,
                                      color: AppConstants.posTextMedium,
                                    ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                  ),
                                  const SizedBox(width: 16),
                                  Expanded(
                                    child: Text(
                                      _selectedReason,
                                      textAlign: TextAlign.right,
                                      style: GoogleFonts.inter(
                                        fontSize: 12.5,
                                        fontWeight: FontWeight.w700,
                                        color: AppConstants.posTextDark,
                                      ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                    ),
                                  ),
                                ],
                              ),
                              if (selectedLines.isNotEmpty) ...[
                                const Divider(height: 18, color: Color(0xFFE2E8F0)),
                                Text(
                                  'ITEMS TO REFUND',
                                  style: GoogleFonts.inter(
                                    fontSize: 10.5,
                                    fontWeight: FontWeight.w800,
                                    letterSpacing: 0.4,
                                    color: const Color(0xFF64748B),
                                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                ),
                                const SizedBox(height: 8),
                                ConstrainedBox(
                                  constraints: const BoxConstraints(maxHeight: 130),
                                  child: ListView.separated(
                                    shrinkWrap: true,
                                    itemCount: selectedLines.length,
                                    separatorBuilder: (_, _) => const SizedBox(height: 5),
                                    itemBuilder: (_, idx) {
                                      final line = selectedLines[idx];
                                      final qty = line['qty'] as int;
                                      final price = line['price'] as double;
                                      return Row(
                                        children: [
                                          Container(
                                            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                            decoration: BoxDecoration(
                                              color: const Color(0xFFFFF7ED),
                                              borderRadius: BorderRadius.circular(5),
                                              border: Border.all(color: const Color(0xFFFDE68A)),
                                            ),
                                            child: Text(
                                              '${qty}x',
                                              style: GoogleFonts.inter(
                                                fontSize: 11,
                                                fontWeight: FontWeight.w800,
                                                color: const Color(0xFFB45309),
                                              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                            ),
                                          ),
                                          const SizedBox(width: 8),
                                          Expanded(
                                            child: Text(
                                              line['name'] as String,
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: GoogleFonts.inter(
                                                fontSize: 12.5,
                                                fontWeight: FontWeight.w600,
                                                color: AppConstants.posTextDark,
                                              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                            ),
                                          ),
                                          const SizedBox(width: 8),
                                          Text(
                                            '₹${(qty * price).toStringAsFixed(2)}',
                                            style: GoogleFonts.inter(
                                              fontSize: 12.5,
                                              fontWeight: FontWeight.w700,
                                              color: AppConstants.posTextDark,
                                            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                          ),
                                        ],
                                      );
                                    },
                                  ),
                                ),
                              ],
                              if (_refundGrossSubtotal > 0) ...[
                                const Divider(height: 18, color: Color(0xFFE2E8F0)),
                                Text(
                                  'PROPORTIONAL BREAKDOWN',
                                  style: GoogleFonts.inter(
                                    fontSize: 10.5,
                                    fontWeight: FontWeight.w800,
                                    letterSpacing: 0.4,
                                    color: const Color(0xFF64748B),
                                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                ),
                                const SizedBox(height: 6),
                                _confirmRow('Refund Subtotal', _refundGrossSubtotal),
                                if (_refundAllocatedDiscount > 0)
                                  _confirmRow('Discount Reduction', _refundAllocatedDiscount, prefix: '- ', valueColor: AppConstants.posRed),
                                if (_snapshot.hasDetailedTaxBreakdown) ...[
                                  for (final t in _snapshot.currentReductionTaxBreakdown)
                                    if (t.taxAmount > 0 || t.taxSource == 'product_wise')
                                      _confirmRow(
                                        '${t.displayLabel} Reduction',
                                        t.taxAmount,
                                        prefix: '+ ',
                                      ),
                                ] else if (_refundAllocatedTax > 0)
                                  _confirmRow(
                                    _taxPct > 0 ? 'Tax Reduction (${_trimPct(_taxPct)}%)' : 'Tax Reduction',
                                    _refundAllocatedTax,
                                    prefix: '+ ',
                                  ),
                                if (_refundAllocatedCoupon > 0)
                                  _confirmRow('Coupon Reduction', _refundAllocatedCoupon, prefix: '- ', valueColor: AppConstants.posGreenDark),
                                if (_refundAllocatedRoundOff.abs() > 0.0001)
                                  _confirmRow(
                                    'Round-Off Adjustment',
                                    _refundAllocatedRoundOff.abs(),
                                    prefix: _refundAllocatedRoundOff > 0 ? '+ ' : '- ',
                                    valueColor: _refundAllocatedRoundOff > 0 ? AppConstants.posGreenDark : AppConstants.posRed,
                                  ),
                                if (_snapshot.newRemaining.hasRoundOff)
                                  _confirmRow(
                                    'Remaining Round-Off',
                                    _snapshot.newRemaining.roundOffAmount.abs(),
                                    prefix: _snapshot.newRemaining.roundOffAmount > 0 ? '+ ' : '- ',
                                    valueColor: _snapshot.newRemaining.roundOffAmount > 0 ? AppConstants.posGreenDark : AppConstants.posRed,
                                  ),
                                _confirmRow(
                                  (_snapshot.roundOffEnabled || _snapshot.original.hasRoundOff || _snapshot.newRemaining.hasRoundOff)
                                      ? 'Remaining Payable Amount'
                                      : 'Remaining Order Total',
                                  _snapshot.newRemaining.finalTotal,
                                  valueColor: AppConstants.posTextDark,
                                  bold: true,
                                ),
                              ],
                              if (notesText.isNotEmpty) ...[
                                const Divider(height: 18, color: Color(0xFFE2E8F0)),
                                Text(
                                  'Staff Notes',
                                  style: GoogleFonts.inter(
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.w700,
                                    color: AppConstants.posTextMedium,
                                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  notesText,
                                  style: GoogleFonts.inter(
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w500,
                                    color: AppConstants.posTextDark,
                                    height: 1.35,
                                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                ),
                              ],
                            ],
                          ),
                        ),

                        if (hasCreditsRestore) ...[
                          const SizedBox(height: 12),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                            decoration: BoxDecoration(
                              color: const Color(0xFFF0FDF4),
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(color: AppConstants.posGreenBorder),
                            ),
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                const Icon(
                                  Icons.account_balance_wallet_rounded,
                                  size: 16,
                                  color: AppConstants.posGreenDark,
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(
                                    '₹${plan.creditsRestored.toStringAsFixed(2)} will be added back to the customer\'s Credits balance (Points are never restored).',
                                    style: GoogleFonts.inter(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w600,
                                      color: AppConstants.posGreenDark,
                                      height: 1.35,
                                    ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                        if (isCash) ...[
                          const SizedBox(height: 12),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                            decoration: BoxDecoration(
                              color: AppConstants.posGreenLight,
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(color: AppConstants.posGreenBorder),
                            ),
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                const Icon(
                                  Icons.point_of_sale_rounded,
                                  size: 16,
                                  color: AppConstants.posGreenDark,
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(
                                    'This cash refund will be deducted from the active cash register drawer balance.',
                                    style: GoogleFonts.inter(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w600,
                                      color: AppConstants.posGreenDark,
                                      height: 1.35,
                                    ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),

                // ── Bottom Actions ──
                Container(
                  padding: const EdgeInsets.fromLTRB(20, 12, 20, 16),
                  decoration: const BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.vertical(bottom: Radius.circular(20)),
                    border: Border(top: BorderSide(color: Color(0xFFE2E8F0))),
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: SizedBox(
                          height: 44,
                          child: OutlinedButton(
                            onPressed: () => Navigator.pop(ctx, false),
                            style: OutlinedButton.styleFrom(
                              foregroundColor: AppConstants.posTextDark,
                              side: const BorderSide(color: Color(0xFFD1D5DB)),
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                            ),
                            child: Text(
                              'Cancel',
                              style: GoogleFonts.inter(
                                fontSize: 13.5,
                                fontWeight: FontWeight.w700,
                                color: AppConstants.posTextDark,
                              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        flex: 2,
                        child: SizedBox(
                          height: 44,
                          child: ElevatedButton.icon(
                            onPressed: () => Navigator.pop(ctx, true),
                            icon: const Icon(Icons.check_circle_rounded, size: 18, color: Colors.white),
                            style: ElevatedButton.styleFrom(
                              backgroundColor: const Color(0xFFF59E0B),
                              foregroundColor: Colors.white,
                              elevation: 0,
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                            ),
                            label: Text(
                              'Yes, Process Refund',
                              style: GoogleFonts.inter(
                                fontSize: 13.5,
                                fontWeight: FontWeight.w700,
                                color: Colors.white,
                              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final orderNum = widget.rawOrder['order_number'] as String? ?? 'ORD-0000';

    return Theme(
      data: _dialogTheme(context),
      child: Dialog(
        backgroundColor: Colors.white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 720, maxHeight: 780),
          child: _isLoading
              ? const SizedBox(
                  height: 300,
                  child: Center(
                    child: CircularProgressIndicator(color: AppConstants.posGreen),
                  ),
                )
              : _errorMessage != null
                  ? Padding(
                      padding: const EdgeInsets.all(24),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Container(
                            width: 56,
                            height: 56,
                            decoration: BoxDecoration(
                              color: const Color(0xFFFEF2F2),
                              borderRadius: BorderRadius.circular(16),
                              border: Border.all(color: const Color(0xFFFECACA)),
                            ),
                            child: const Icon(Icons.error_outline_rounded, color: AppConstants.posRed, size: 32),
                          ),
                          const SizedBox(height: 14),
                          Text(
                            _errorMessage!,
                            textAlign: TextAlign.center,
                            style: GoogleFonts.inter(
                              fontSize: 14,
                              fontWeight: FontWeight.w600,
                              color: AppConstants.posTextDark,
                            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                          ),
                          const SizedBox(height: 18),
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              OutlinedButton(
                                onPressed: () => Navigator.pop(context),
                                style: OutlinedButton.styleFrom(
                                  foregroundColor: AppConstants.posTextDark,
                                  side: const BorderSide(color: Color(0xFFD1D5DB)),
                                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                                ),
                                child: Text(
                                  'Close',
                                  style: GoogleFonts.inter(
                                    fontWeight: FontWeight.w600,
                                    color: AppConstants.posTextDark,
                                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                ),
                              ),
                              const SizedBox(width: 10),
                              ElevatedButton(
                                onPressed: _loadOrderData,
                                style: ElevatedButton.styleFrom(
                                  backgroundColor: AppConstants.posGreen,
                                  foregroundColor: Colors.white,
                                  elevation: 0,
                                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                                ),
                                child: Text(
                                  'Retry',
                                  style: GoogleFonts.inter(
                                    color: Colors.white,
                                    fontWeight: FontWeight.w700,
                                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    )
                  : _buildDialogContent(orderNum),
        ),
      ),
    );
  }

  Widget _buildDialogContent(String orderNum) {
    final remBalance = (_grandTotalOrig - _totalPrevRef).clamp(0.0, double.infinity);

    return Column(
      children: [
        // ── Header ──
        Container(
          padding: const EdgeInsets.fromLTRB(22, 18, 16, 16),
          decoration: const BoxDecoration(
            color: Color(0xFFF8FAFC),
            borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
            border: Border(bottom: BorderSide(color: Color(0xFFE2E8F0))),
          ),
          child: Row(
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: const Color(0xFFFFF7ED),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: const Icon(Icons.assignment_return_rounded, color: Color(0xFFF59E0B), size: 22),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Process Refund — #$orderNum',
                      style: GoogleFonts.inter(fontSize: 16, fontWeight: FontWeight.w800, color: AppConstants.posTextDark).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'Original: ₹${_grandTotalOrig.toStringAsFixed(2)}  ·  '
                      'Already Refunded: ₹${_totalPrevRef.toStringAsFixed(2)}  ·  '
                      'Remaining: ₹${remBalance.toStringAsFixed(2)}',
                      style: GoogleFonts.inter(fontSize: 12, fontWeight: FontWeight.w600, color: const Color(0xFF64748B)).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                    ),
                  ],
                ),
              ),
              IconButton(
                onPressed: () => Navigator.pop(context),
                icon: const Icon(Icons.close_rounded, color: Color(0xFF94A3B8)),
              ),
            ],
          ),
        ),

        // ── Scrollable Body ──
        Expanded(
          child: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // 1. Mode Switch Tabs
                _buildModeSelector(),
                const SizedBox(height: 16),

                // 2. Items List Table
                Text(
                  'SELECT ITEMS TO REFUND',
                  style: GoogleFonts.inter(fontSize: 11, fontWeight: FontWeight.w800, color: const Color(0xFF64748B), letterSpacing: 0.5).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                ),
                const SizedBox(height: 8),
                _buildItemsTable(),
                const SizedBox(height: 18),

                // 3. Reason & Payment Details
                _buildReasonAndPaymentSection(),
                const SizedBox(height: 18),

                // 4. Live Calculation Breakdown Card
                _buildLiveSummaryCard(),
              ],
            ),
          ),
        ),

        // ── Bottom Action Bar ──
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 14),
          decoration: const BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.vertical(bottom: Radius.circular(20)),
            border: Border(top: BorderSide(color: Color(0xFFE2E8F0))),
          ),
          child: Row(
            children: [
              OutlinedButton(
                onPressed: _isSubmitting ? null : () => Navigator.pop(context),
                style: OutlinedButton.styleFrom(
                  foregroundColor: AppConstants.posTextDark,
                  side: const BorderSide(color: Color(0xFFD1D5DB)),
                  padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                ),
                child: Text(
                  'Cancel',
                  style: GoogleFonts.inter(
                    color: AppConstants.posTextDark,
                    fontWeight: FontWeight.w600,
                    fontSize: 13,
                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                ),
              ),
              const Spacer(),
              ElevatedButton.icon(
                onPressed: (_isSubmitting || _totalSelectedRefundUnits <= 0) ? null : _handleProcessRefund,
                icon: _isSubmitting
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                      )
                    : Icon(
                        Icons.check_circle_rounded,
                        size: 18,
                        color: (_isSubmitting || _totalSelectedRefundUnits <= 0)
                            ? const Color(0xFF94A3B8)
                            : Colors.white,
                      ),
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFFF59E0B),
                  foregroundColor: Colors.white,
                  disabledBackgroundColor: const Color(0xFFE2E8F0),
                  disabledForegroundColor: const Color(0xFF94A3B8),
                  padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 12),
                  elevation: 0,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                ),
                label: Text(
                  _isSubmitting
                      ? 'Processing...'
                      : 'Process Refund (₹${_refundGrandTotal.toStringAsFixed(2)})',
                  style: GoogleFonts.inter(
                    color: (_isSubmitting || _totalSelectedRefundUnits <= 0)
                        ? const Color(0xFF94A3B8)
                        : Colors.white,
                    fontWeight: FontWeight.w700,
                    fontSize: 13,
                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  // ── 1. MODE SELECTOR ──
  Widget _buildModeSelector() {
    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: const Color(0xFFF1F5F9),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        children: [
          Expanded(
            child: _modeTab(
              title: 'Partial Refund',
              subtitle: 'Select specific products or quantities',
              mode: 'Partial',
              icon: Icons.tune_rounded,
            ),
          ),
          const SizedBox(width: 4),
          Expanded(
            child: _modeTab(
              title: 'Full Refund',
              subtitle: 'Refund all remaining products',
              mode: 'Full',
              icon: Icons.done_all_rounded,
            ),
          ),
        ],
      ),
    );
  }

  Widget _modeTab({
    required String title,
    required String subtitle,
    required String mode,
    required IconData icon,
  }) {
    final isSelected = _refundMode == mode;
    return InkWell(
      onTap: () => _onModeChanged(mode),
      borderRadius: BorderRadius.circular(8),
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 12),
        decoration: BoxDecoration(
          color: isSelected ? Colors.white : Colors.transparent,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(
            color: isSelected ? const Color(0xFFFDE68A) : Colors.transparent,
          ),
          boxShadow: isSelected
              ? [
                  BoxShadow(color: Colors.black.withValues(alpha: 0.05), blurRadius: 4, offset: const Offset(0, 1)),
                ]
              : null,
        ),
        child: Row(
          children: [
            Icon(icon, size: 18, color: isSelected ? const Color(0xFFF59E0B) : const Color(0xFF64748B)),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    title,
                    style: GoogleFonts.inter(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: isSelected ? AppConstants.posTextDark : const Color(0xFF64748B),
                    ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                  ),
                  Text(
                    subtitle,
                    style: GoogleFonts.inter(
                      fontSize: 10,
                      color: const Color(0xFF94A3B8),
                    ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  // ── 2. ITEMS TABLE ──
  Widget _buildItemsTable() {
    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFFE2E8F0)),
      ),
      child: Column(
        children: [
          // Header
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            decoration: const BoxDecoration(
              color: Color(0xFFF8FAFC),
              borderRadius: BorderRadius.vertical(top: Radius.circular(12)),
            ),
            child: Row(
              children: [
                Expanded(flex: 4, child: _tblHead('ITEM NAME')),
                Expanded(flex: 2, child: _tblHead('UNIT PRICE', alignRight: true)),
                Expanded(flex: 2, child: _tblHead('ORIG / PREV', alignCenter: true)),
                Expanded(flex: 2, child: _tblHead('AVAILABLE', alignCenter: true)),
                Expanded(flex: 3, child: _tblHead('REFUND QTY', alignCenter: true)),
              ],
            ),
          ),
          const Divider(height: 1, color: Color(0xFFE2E8F0)),

          // Item rows
          if (_items.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 22),
              child: Center(
                child: Text(
                  'No refundable items found for this order.',
                  style: GoogleFonts.inter(
                    fontSize: 13,
                    color: AppConstants.posTextMedium,
                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                ),
              ),
            )
          else
            ListView.separated(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              itemCount: _items.length,
              separatorBuilder: (_, _) => const Divider(height: 1, color: Color(0xFFF1F5F9)),
              itemBuilder: (_, i) {
                final it = _items[i] as Map<String, dynamic>;
                return _buildItemRow(it);
              },
            ),
        ],
      ),
    );
  }

  Widget _tblHead(String label, {bool alignRight = false, bool alignCenter = false}) {
    TextAlign ta = TextAlign.left;
    if (alignRight) ta = TextAlign.right;
    if (alignCenter) ta = TextAlign.center;
    return Text(
      label,
      textAlign: ta,
      style: GoogleFonts.inter(fontSize: 10, fontWeight: FontWeight.w800, color: const Color(0xFF64748B)).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
    );
  }

  Widget _buildItemRow(Map<String, dynamic> it) {
    final id = AppConstants.parseInt(it['id']);
    final rawName = it['product_name'] as String? ?? 'Product';
    final price = AppConstants.parseDouble(it['price']);
    final origQty = AppConstants.parseInt(it['quantity'], 0);
    final refQty = AppConstants.parseInt(it['refunded_quantity'], 0);
    final remQty = AppConstants.parseInt(it['remaining_quantity'], 0);

    final currentSelected = _refundQuantities[id] ?? 0;
    final isFullyRefunded = remQty <= 0;

    final nameLines = rawName.split('\n');
    final mainName = nameLines.first;
    final subLines = ReceiptItem.buildOrderItemSubLines(it);

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      child: Row(
        children: [
          // Item Name + Modifiers
          Expanded(
            flex: 4,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  mainName,
                  style: GoogleFonts.inter(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: isFullyRefunded ? const Color(0xFF94A3B8) : AppConstants.posTextDark,
                    decoration: isFullyRefunded ? TextDecoration.lineThrough : null,
                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                ),
                if (subLines.isNotEmpty)
                  ...subLines.map(
                    (s) => Text(
                      s,
                      style: GoogleFonts.inter(fontSize: 10, color: const Color(0xFF64748B)).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                    ),
                  ),
              ],
            ),
          ),

          // Unit Price
          Expanded(
            flex: 2,
            child: Text(
              '₹${price.toStringAsFixed(2)}',
              textAlign: TextAlign.right,
              style: GoogleFonts.inter(fontSize: 12, fontWeight: FontWeight.w600, color: AppConstants.posTextDark).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
            ),
          ),

          // Orig / Prev Ref
          Expanded(
            flex: 2,
            child: Text(
              '$origQty  /  $refQty',
              textAlign: TextAlign.center,
              style: GoogleFonts.inter(fontSize: 11, color: const Color(0xFF64748B)).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
            ),
          ),

          // Available
          Expanded(
            flex: 2,
            child: Text(
              '$remQty',
              textAlign: TextAlign.center,
              style: GoogleFonts.inter(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: isFullyRefunded ? const Color(0xFF94A3B8) : const Color(0xFF10B981),
              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
            ),
          ),

          // Stepper: [-] [qty] [+]
          Expanded(
            flex: 3,
            child: isFullyRefunded
                ? Center(
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                      decoration: BoxDecoration(
                        color: const Color(0xFFF1F5F9),
                        borderRadius: BorderRadius.circular(4),
                      ),
                      child: Text(
                        'Refunded',
                        style: GoogleFonts.inter(fontSize: 10, fontWeight: FontWeight.w700, color: const Color(0xFF94A3B8)).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                      ),
                    ),
                  )
                : Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      _qtyBtn(
                        icon: Icons.remove_rounded,
                        onTap: (_refundMode == 'Full' || currentSelected <= 0)
                            ? null
                            : () => _updateQuantity(id, -1, remQty),
                      ),
                      Container(
                        constraints: const BoxConstraints(minWidth: 32),
                        alignment: Alignment.center,
                        child: Text(
                          '$currentSelected',
                          style: GoogleFonts.inter(
                            fontSize: 13,
                            fontWeight: FontWeight.w800,
                            color: currentSelected > 0 ? const Color(0xFFF59E0B) : AppConstants.posTextDark,
                          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                        ),
                      ),
                      _qtyBtn(
                        icon: Icons.add_rounded,
                        onTap: (_refundMode == 'Full' || currentSelected >= remQty)
                            ? null
                            : () => _updateQuantity(id, 1, remQty),
                      ),
                    ],
                  ),
          ),
        ],
      ),
    );
  }

  Widget _qtyBtn({required IconData icon, required VoidCallback? onTap}) {
    final enabled = onTap != null;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(6),
      child: Container(
        width: 26,
        height: 26,
        decoration: BoxDecoration(
          color: enabled ? const Color(0xFFF1F5F9) : const Color(0xFFF8FAFC),
          borderRadius: BorderRadius.circular(6),
          border: Border.all(color: enabled ? const Color(0xFFCBD5E1) : const Color(0xFFE2E8F0)),
        ),
        child: Icon(icon, size: 14, color: enabled ? AppConstants.posTextDark : const Color(0xFFCBD5E1)),
      ),
    );
  }

  // ── 3. REASON & PAYMENT ──
  Widget _buildReasonDropdownField() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'REFUND REASON *',
          style: GoogleFonts.inter(
            fontSize: 11,
            fontWeight: FontWeight.w800,
            color: const Color(0xFF64748B),
            letterSpacing: 0.4,
          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
        ),
        const SizedBox(height: 6),
        AppDropdown<String>(
          key: const ValueKey('refund_reason_dropdown'),
          value: _selectedReason,
          hint: 'Select refund reason',
          icon: Icons.assignment_outlined,
          maxVisibleItems: 6,
          items: _presetReasons
              .map((r) => AppDropdownItem<String>(value: r, label: r))
              .toList(),
          onChanged: (val) => setState(() => _selectedReason = val),
        ),
      ],
    );
  }

  Widget _buildReturnMethodDropdownField() {
    final plan = _destinationPlan;
    if (!plan.isStandard) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            plan.isForcedCreditsOnly
                ? 'REFUND DESTINATION *'
                : 'RETURN METHOD (PROPORTIONAL SPLIT) *',
            style: GoogleFonts.inter(
              fontSize: 11,
              fontWeight: FontWeight.w800,
              color: const Color(0xFF64748B),
              letterSpacing: 0.4,
            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
          ),
          const SizedBox(height: 6),
          Container(
            key: const ValueKey('auto_refund_destination_box'),
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              color: plan.isForcedCreditsOnly
                  ? const Color(0xFFF0FDF4)
                  : const Color(0xFFF8FAFC),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                color: plan.isForcedCreditsOnly
                    ? AppConstants.posGreenBorder
                    : const Color(0xFFCBD5E1),
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (plan.isForcedCreditsOnly) ...[
                  Row(
                    children: [
                      Expanded(
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(
                              Icons.account_balance_wallet_rounded,
                              size: 16,
                              color: AppConstants.posGreenDark,
                            ),
                            const SizedBox(width: 6),
                            Flexible(
                              child: Text(
                                'Credits Refund',
                                overflow: TextOverflow.ellipsis,
                                style: GoogleFonts.inter(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w700,
                                  color: AppConstants.posGreenDark,
                                ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        '₹${_refundGrandTotal.toStringAsFixed(2)}',
                        style: GoogleFonts.inter(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w800,
                          color: AppConstants.posGreenDark,
                        ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'Returned directly to customer\'s Credits balance.',
                    style: GoogleFonts.inter(
                      fontSize: 11,
                      fontWeight: FontWeight.w500,
                      color: const Color(0xFF15803D),
                    ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                  ),
                ] else ...[
                  for (final dest in plan.previewDestinations)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 2),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Flexible(
                            child: Text(
                              '${dest.refundMethod} Refund (Paid ₹${dest.originalAmount.toStringAsFixed(2)})',
                              overflow: TextOverflow.ellipsis,
                              style: GoogleFonts.inter(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                color: AppConstants.posTextDark,
                              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Text(
                            '₹${dest.amount.toStringAsFixed(2)}',
                            style: GoogleFonts.inter(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w800,
                              color: RefundCalculator.isCreditsPaymentMethod(dest.refundMethod)
                                  ? AppConstants.posGreenDark
                                  : AppConstants.posTextDark,
                            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                          ),
                        ],
                      ),
                    ),
                  const SizedBox(height: 4),
                  Text(
                    'Auto-calculated from original payment breakdown (Points → Credits).',
                    style: GoogleFonts.inter(
                      fontSize: 10.5,
                      color: const Color(0xFF64748B),
                    ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                  ),
                ],
              ],
            ),
          ),
        ],
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'RETURN METHOD *',
          style: GoogleFonts.inter(
            fontSize: 11,
            fontWeight: FontWeight.w800,
            color: const Color(0xFF64748B),
            letterSpacing: 0.4,
          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
        ),
        const SizedBox(height: 6),
        if (_loadingMethods)
          Container(
            height: 46,
            padding: const EdgeInsets.symmetric(horizontal: 13),
            decoration: BoxDecoration(
              color: const Color(0xFFF3F4F6),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: AppConstants.posGreenBorder),
            ),
            child: Row(
              children: [
                const SizedBox(
                  width: 14,
                  height: 14,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: AppConstants.posGreenDark,
                  ),
                ),
                const SizedBox(width: 9),
                Expanded(
                  child: Text(
                    'Loading payment methods...',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: GoogleFonts.inter(
                      fontSize: 13,
                      color: AppConstants.posTextMedium,
                    ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                  ),
                ),
              ],
            ),
          )
        else if (_paymentMethods.isEmpty)
          Container(
            height: 46,
            padding: const EdgeInsets.symmetric(horizontal: 13),
            decoration: BoxDecoration(
              color: const Color(0xFFFEF2F2),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: const Color(0xFFFCA5A5)),
            ),
            child: Row(
              children: [
                const Icon(
                  Icons.error_outline_rounded,
                  size: 17,
                  color: AppConstants.posRed,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'No POS methods enabled in Admin Panel',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: GoogleFonts.inter(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                      color: AppConstants.posRed,
                    ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                  ),
                ),
              ],
            ),
          )
        else
          AppDropdown<String>(
            key: const ValueKey('return_method_dropdown'),
            value: _paymentMethods.contains(_selectedPaymentMethod)
                ? _selectedPaymentMethod
                : _paymentMethods.first,
            hint: 'Select return method',
            icon: Icons.payments_outlined,
            maxVisibleItems: 5,
            items: _paymentMethods
                .map((m) => AppDropdownItem<String>(value: m, label: m))
                .toList(),
            onChanged: (val) => setState(() => _selectedPaymentMethod = val),
          ),
      ],
    );
  }

  Widget _buildReasonAndPaymentSection() {
    final isNotesRequired = _selectedReason == 'Other';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        LayoutBuilder(
          builder: (context, constraints) {
            if (constraints.maxWidth < 500) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _buildReasonDropdownField(),
                  const SizedBox(height: 12),
                  _buildReturnMethodDropdownField(),
                ],
              );
            }
            return Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(flex: 5, child: _buildReasonDropdownField()),
                const SizedBox(width: 14),
                Expanded(flex: 4, child: _buildReturnMethodDropdownField()),
              ],
            );
          },
        ),
        const SizedBox(height: 14),

        // Staff Notes Input
        Row(
          children: [
            Text(
              isNotesRequired
                  ? 'STAFF NOTES / REMARKS *'
                  : 'STAFF NOTES / REMARKS',
              style: GoogleFonts.inter(
                fontSize: 11,
                fontWeight: FontWeight.w800,
                color: const Color(0xFF64748B),
                letterSpacing: 0.4,
              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
            ),
            const SizedBox(width: 6),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
              decoration: BoxDecoration(
                color: isNotesRequired
                    ? const Color(0xFFFFF7ED)
                    : const Color(0xFFF1F5F9),
                borderRadius: BorderRadius.circular(5),
              ),
              child: Text(
                isNotesRequired ? 'REQUIRED FOR OTHER' : 'OPTIONAL',
                style: GoogleFonts.inter(
                  fontSize: 9.5,
                  fontWeight: FontWeight.w700,
                  color: isNotesRequired
                      ? const Color(0xFFB45309)
                      : const Color(0xFF64748B),
                ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
              ),
            ),
          ],
        ),
        const SizedBox(height: 6),
        TextField(
          key: const ValueKey('refund_notes_field'),
          controller: _notesCtrl,
          minLines: 2,
          maxLines: 3,
          cursorColor: AppConstants.posGreen,
          style: GoogleFonts.inter(
            fontSize: 13,
            fontWeight: FontWeight.w500,
            color: AppConstants.posTextDark,
          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
          decoration: InputDecoration(
            hintText: isNotesRequired
                ? 'Please explain the refund reason...'
                : 'e.g. Customer reported item was overcooked...',
            hintStyle: GoogleFonts.inter(
              fontSize: 12.5,
              color: AppConstants.posTextLight,
            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
            filled: true,
            fillColor: _fieldFill,
            isDense: true,
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 14,
              vertical: 12,
            ),
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(10),
              borderSide: const BorderSide(color: _fieldBorder),
            ),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(10),
              borderSide: const BorderSide(color: _fieldBorder),
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(10),
              borderSide: const BorderSide(
                color: AppConstants.posGreen,
                width: 1.5,
              ),
            ),
          ),
        ),
      ],
    );
  }

  String _trimPct(double pct) =>
      pct == pct.roundToDouble() ? pct.toInt().toString() : pct.toStringAsFixed(1);

  Widget _confirmRow(
    String label,
    double amount, {
    String prefix = '',
    Color? valueColor,
    bool bold = false,
  }) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        children: [
          Expanded(
            child: Text(
              label,
              style: GoogleFonts.inter(
                fontSize: 12,
                fontWeight: bold ? FontWeight.w700 : FontWeight.w500,
                color: bold ? AppConstants.posTextDark : AppConstants.posTextMedium,
              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
            ),
          ),
          Text(
            '$prefix₹${amount.toStringAsFixed(2)}',
            style: GoogleFonts.inter(
              fontSize: 12,
              fontWeight: bold ? FontWeight.w800 : FontWeight.w700,
              color: valueColor ?? AppConstants.posTextDark,
            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
          ),
        ],
      ),
    );
  }

  // ── 4. LIVE SUMMARY CARD ──
  Widget _buildLiveSummaryCard() {
    final snap = _snapshot;
    final orig = snap.original;
    final red = snap.currentReduction;
    final rem = snap.newRemaining;
    final prevRef = snap.alreadyRefunded;
    final hasCoupon = orig.couponAmount > 0;
    final hasDiscount = orig.discountAmount > 0;
    final taxLabel = _taxPct > 0 ? 'Tax (${_trimPct(_taxPct)}%)' : 'Tax';

    final couponType = (_orderData?['coupon_type'] ??
            (_orderData?['coupon_details'] is Map
                ? (_orderData!['coupon_details'] as Map)['coupon_type']
                : null))
        ?.toString()
        .trim();
    final couponLabel = (couponType != null && couponType.isNotEmpty)
        ? 'Coupon ($couponType)'
        : 'Coupon (Voucher)';

    return Container(
      key: const ValueKey('refund_live_summary_card'),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: const Color(0xFFF8FAFC),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFFE2E8F0)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (prevRef.subtotal > 0) ...[
            Container(
              width: double.infinity,
              margin: const EdgeInsets.only(bottom: 10),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
              decoration: BoxDecoration(
                color: const Color(0xFFFFFBEB),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: const Color(0xFFFDE68A)),
              ),
              child: Text(
                'Prior Refunds Applied: ₹${prevRef.subtotal.toStringAsFixed(2)} subtotal '
                '(₹${prevRef.finalTotal.toStringAsFixed(2)} refunded) · '
                'Remaining before selection: ₹${snap.previousRemaining.finalTotal.toStringAsFixed(2)}',
                style: GoogleFonts.inter(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  color: const Color(0xFF92400E),
                ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
              ),
            ),
          ],

          // 4-Column Breakdown Header: Description | Original | Refund Reduction | Remaining
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Row(
              children: [
                Expanded(
                  flex: 4,
                  child: Text(
                    'DESCRIPTION',
                    style: GoogleFonts.inter(
                      fontSize: 10,
                      fontWeight: FontWeight.w800,
                      color: const Color(0xFF64748B),
                      letterSpacing: 0.4,
                    ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                  ),
                ),
                Expanded(
                  flex: 2,
                  child: Text(
                    'ORIGINAL',
                    textAlign: TextAlign.right,
                    style: GoogleFonts.inter(
                      fontSize: 10,
                      fontWeight: FontWeight.w800,
                      color: const Color(0xFF64748B),
                      letterSpacing: 0.4,
                    ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                  ),
                ),
                Expanded(
                  flex: 2,
                  child: Text(
                    'REDUCTION',
                    textAlign: TextAlign.right,
                    style: GoogleFonts.inter(
                      fontSize: 10,
                      fontWeight: FontWeight.w800,
                      color: const Color(0xFFD97706),
                      letterSpacing: 0.4,
                    ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                  ),
                ),
                Expanded(
                  flex: 2,
                  child: Text(
                    'REMAINING',
                    textAlign: TextAlign.right,
                    style: GoogleFonts.inter(
                      fontSize: 10,
                      fontWeight: FontWeight.w800,
                      color: AppConstants.posGreenDark,
                      letterSpacing: 0.4,
                    ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                  ),
                ),
              ],
            ),
          ),
          const Divider(height: 1, color: Color(0xFFE2E8F0)),
          const SizedBox(height: 4),

          _breakdownRow('Subtotal', orig.subtotal, red.subtotal, rem.subtotal),

          if (hasDiscount)
            _breakdownRow(
              'Discount',
              orig.discountAmount,
              red.discountAmount,
              rem.discountAmount,
              redColor: AppConstants.posRed,
            ),

          if (snap.isBeforeGst && hasCoupon)
            _breakdownRow(
              couponLabel,
              orig.couponAmount,
              red.couponAmount,
              rem.couponAmount,
              redColor: AppConstants.posGreenDark,
            ),

          if (hasDiscount || (snap.isBeforeGst && hasCoupon))
            _breakdownRow(
              'Taxable Subtotal',
              orig.taxableSubtotal,
              red.taxableSubtotal,
              rem.taxableSubtotal,
            ),

          if (snap.hasDetailedTaxBreakdown)
            for (var i = 0; i < snap.originalTaxBreakdown.length; i++)
              _breakdownRow(
                snap.originalTaxBreakdown[i].displayLabel,
                snap.originalTaxBreakdown[i].taxAmount,
                i < snap.currentReductionTaxBreakdown.length
                    ? snap.currentReductionTaxBreakdown[i].taxAmount
                    : 0.0,
                i < snap.newRemainingTaxBreakdown.length
                    ? snap.newRemainingTaxBreakdown[i].taxAmount
                    : 0.0,
                redColor: const Color(0xFF059669),
              )
          else if (orig.taxAmount > 0 || red.taxAmount > 0 || _taxPct > 0)
            _breakdownRow(
              taxLabel,
              orig.taxAmount,
              red.taxAmount,
              rem.taxAmount,
              redColor: const Color(0xFF059669),
            ),

          if (snap.isAfterGst && hasCoupon) ...[
            _breakdownRow(
              'Total Incl. GST',
              orig.totalInclGst,
              red.totalInclGst,
              rem.totalInclGst,
            ),
            _breakdownRow(
              couponLabel,
              orig.couponAmount,
              red.couponAmount,
              rem.couponAmount,
              redColor: AppConstants.posGreenDark,
            ),
          ],

          const Divider(height: 12, color: Color(0xFFCBD5E1)),
          if (snap.roundOffEnabled || orig.hasRoundOff || rem.hasRoundOff) ...[
            _breakdownRow(
              'Total',
              orig.originalAmount,
              red.originalAmount,
              rem.originalAmount,
            ),
            _roundOffBreakdownRow(
              snap.roundOffType != null && snap.roundOffType!.isNotEmpty
                  ? 'Round-Off (${snap.roundOffType})'
                  : 'Round-Off',
              orig.roundOffAmount,
              red.roundOffAmount,
              rem.roundOffAmount,
            ),
            _breakdownRow(
              'Payable Amount',
              orig.payableAmount,
              red.payableAmount,
              rem.payableAmount,
              isBold: true,
              redColor: const Color(0xFFD97706),
              remColor: AppConstants.posGreenDark,
            ),
          ] else
            _breakdownRow(
              'Final Total',
              orig.finalTotal,
              red.finalTotal,
              rem.finalTotal,
              isBold: true,
              redColor: const Color(0xFFD97706),
              remColor: AppConstants.posGreenDark,
            ),

          const Divider(height: 16, color: Color(0xFFE2E8F0)),
          Row(
            children: [
              Text(
                'TOTAL REFUND AMOUNT:',
                style: GoogleFonts.inter(fontSize: 13, fontWeight: FontWeight.w800, color: AppConstants.posTextDark).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
              ),
              const Spacer(),
              Text(
                '₹${_refundGrandTotal.toStringAsFixed(2)}',
                style: GoogleFonts.inter(fontSize: 18, fontWeight: FontWeight.w800, color: const Color(0xFFF59E0B)).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _breakdownRow(
    String label,
    double origVal,
    double redVal,
    double remVal, {
    bool isBold = false,
    Color? redColor,
    Color? remColor,
  }) {
    final fw = isBold ? FontWeight.w800 : FontWeight.w600;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        children: [
          Expanded(
            flex: 4,
            child: Text(
              label,
              style: GoogleFonts.inter(
                fontSize: isBold ? 12.5 : 11.5,
                fontWeight: isBold ? FontWeight.w800 : FontWeight.w600,
                color: isBold ? AppConstants.posTextDark : const Color(0xFF475569),
              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
            ),
          ),
          Expanded(
            flex: 2,
            child: Text(
              '₹${origVal.toStringAsFixed(2)}',
              textAlign: TextAlign.right,
              style: GoogleFonts.inter(
                fontSize: isBold ? 12.5 : 11.5,
                fontWeight: fw,
                color: AppConstants.posTextDark,
              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
            ),
          ),
          Expanded(
            flex: 2,
            child: Text(
              '₹${redVal.toStringAsFixed(2)}',
              textAlign: TextAlign.right,
              style: GoogleFonts.inter(
                fontSize: isBold ? 12.5 : 11.5,
                fontWeight: fw,
                color: redVal > 0 ? (redColor ?? const Color(0xFFD97706)) : const Color(0xFF94A3B8),
              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
            ),
          ),
          Expanded(
            flex: 2,
            child: Text(
              '₹${remVal.toStringAsFixed(2)}',
              textAlign: TextAlign.right,
              style: GoogleFonts.inter(
                fontSize: isBold ? 12.5 : 11.5,
                fontWeight: fw,
                color: remColor ?? AppConstants.posTextDark,
              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
            ),
          ),
        ],
      ),
    );
  }

  Widget _roundOffBreakdownRow(
    String label,
    double origVal,
    double redVal,
    double remVal,
  ) {
    String fmtSigned(double v, {bool isRedCol = false}) {
      if (v.abs() <= 0.0001) return '₹0.00';
      return '${v > 0 ? '+ ' : '- '}₹${v.abs().toStringAsFixed(2)}';
    }

    Color colorFor(double v) {
      if (v > 0.0001) return AppConstants.posGreenDark;
      if (v < -0.0001) return AppConstants.posRed;
      return const Color(0xFF94A3B8);
    }

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        children: [
          Expanded(
            flex: 4,
            child: Text(
              label,
              style: GoogleFonts.inter(
                fontSize: 11.5,
                fontWeight: FontWeight.w600,
                color: const Color(0xFF475569),
              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
            ),
          ),
          Expanded(
            flex: 2,
            child: Text(
              fmtSigned(origVal),
              textAlign: TextAlign.right,
              style: GoogleFonts.inter(
                fontSize: 11.5,
                fontWeight: FontWeight.w600,
                color: colorFor(origVal),
              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
            ),
          ),
          Expanded(
            flex: 2,
            child: Text(
              fmtSigned(redVal, isRedCol: true),
              textAlign: TextAlign.right,
              style: GoogleFonts.inter(
                fontSize: 11.5,
                fontWeight: FontWeight.w600,
                color: redVal.abs() > 0.0001 ? const Color(0xFFD97706) : const Color(0xFF94A3B8),
              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
            ),
          ),
          Expanded(
            flex: 2,
            child: Text(
              fmtSigned(remVal),
              textAlign: TextAlign.right,
              style: GoogleFonts.inter(
                fontSize: 11.5,
                fontWeight: FontWeight.w600,
                color: colorFor(remVal),
              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
            ),
          ),
        ],
      ),
    );
  }
}

