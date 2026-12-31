import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';
import '../../constants/app_constants.dart';
import '../../models/cash_shift_model.dart';
import '../../services/cash_float_service.dart';
import '../../services/receipt_service.dart';
import '../../services/settings_service.dart';
import '../../services/terminal_service.dart';
import '../../utils/currency.dart';
import '../api_error_toaster.dart';
import '../custom_numeric_keypad.dart';
import 'register_closed_dialog.dart';

/// Full-Screen End-of-Shift Close Sale & Cash Reconciliation View.
///
/// Three-section layout:
/// - Left Section: Payment Summary (all payment types & collected totals)
/// - Centre Section: Cash Denomination (direct note/coin entry or flat cash entry)
/// - Right Section: Cash Reconciliation (switch toggle, opening/expected/actual cash,
///   automatic discrepancy / overage / shortage, remarks, and bottom Close Sale button)
class CloseShiftDialog extends StatefulWidget {
  const CloseShiftDialog({super.key});

  static const String defaultClosingRemark = 'Normal Close Sale';

  static Future<bool?> show(BuildContext context) {
    return Navigator.of(context, rootNavigator: true).push<bool>(
      MaterialPageRoute<bool>(
        fullscreenDialog: true,
        builder: (ctx) => const CloseShiftDialog(),
      ),
    );
  }

  @override
  State<CloseShiftDialog> createState() => _CloseShiftDialogState();
}

class _CloseShiftDialogState extends State<CloseShiftDialog> {
  final Map<int, TextEditingController> _denomControllers = {};
  final _manualTotalController = TextEditingController();
  final _closingNotesController = TextEditingController();

  bool _useDenominations = false;
  bool _showFlatKeypad = false;
  bool _isFirstFlatInput = false;
  final FocusNode _manualTotalFocusNode = FocusNode();
  bool _isSubmitting = false;
  String? _error;
  CashShiftModel? _lastActiveShift;
  List<String> _configuredPosPaymentMethods = const [];

  static const List<int> _denominations = [500, 200, 100, 50, 20, 10, 5, 2, 1];

  @override
  void initState() {
    super.initState();
    for (final d in _denominations) {
      _denomControllers[d] = TextEditingController(text: '');
    }
    _manualTotalFocusNode.addListener(_onManualTotalFocusChanged);
    // Refresh current shift figures & load configured payment methods
    CashFloatService.instance.fetchCurrentShift();
    _loadConfiguredPaymentMethods();
  }

  void _onManualTotalFocusChanged() {
    if (_manualTotalFocusNode.hasFocus && !_useDenominations && !_showFlatKeypad) {
      if (mounted) {
        setState(() => _showFlatKeypad = true);
      }
    }
  }

  void _openFlatKeypad() {
    if (_isSubmitting) return;
    setState(() => _showFlatKeypad = true);
    if (!_manualTotalFocusNode.hasFocus) {
      _manualTotalFocusNode.requestFocus();
    }
  }

  void _onFlatKeypadKeyPress(String key) {
    if (_isSubmitting) return;
    final nextText = CustomNumericKeypad.appendKey(
      _manualTotalController.text,
      key,
      isFirstInput: _isFirstFlatInput,
      maxDecimalPlaces: 2,
    );
    setState(() {
      _isFirstFlatInput = false;
      _error = null;
      _manualTotalController.text = nextText;
      _manualTotalController.selection = TextSelection.collapsed(
        offset: nextText.length,
      );
    });
  }

  void _onFlatKeypadBackspace() {
    if (_isSubmitting) return;
    final nextText = CustomNumericKeypad.handleBackspace(_manualTotalController.text);
    setState(() {
      _isFirstFlatInput = false;
      _error = null;
      _manualTotalController.text = nextText;
      _manualTotalController.selection = TextSelection.collapsed(
        offset: nextText.length,
      );
    });
  }

  void _onFlatKeypadClear() {
    if (_isSubmitting) return;
    setState(() {
      _isFirstFlatInput = false;
      _error = null;
      _manualTotalController.clear();
    });
  }

  Future<void> _loadConfiguredPaymentMethods() async {
    try {
      var methods = await SettingsService.instance.getLocalPaymentMethods(
        enabledOnly: true,
        channel: 'POS',
      );
      if (methods.isEmpty) {
        methods = await SettingsService.instance.getPaymentMethods(
          enabledOnly: true,
          channel: 'POS',
        );
      }
      if (!mounted || methods.isEmpty) return;
      final names = <String>[];
      final seen = <String>{};
      for (final row in methods) {
        final name = row['name']?.toString().trim() ?? '';
        if (name.isEmpty) continue;
        final lower = name.toLowerCase();
        if (seen.add(lower)) {
          names.add(name);
        }
      }
      if (names.isNotEmpty) {
        setState(() {
          _configuredPosPaymentMethods = names;
        });
      }
    } catch (_) {
      // Non-fatal: falls back to shift breakdown / standard buckets
    }
  }

  @override
  void dispose() {
    for (final c in _denomControllers.values) {
      c.dispose();
    }
    _manualTotalFocusNode.removeListener(_onManualTotalFocusChanged);
    _manualTotalController.dispose();
    _manualTotalFocusNode.dispose();
    _closingNotesController.dispose();
    super.dispose();
  }

  double get _countedFromDenominations {
    double total = 0.0;
    for (final d in _denominations) {
      final cnt = int.tryParse(_denomControllers[d]?.text.trim() ?? '') ?? 0;
      total += d * cnt;
    }
    return total;
  }

  double get _actualCash {
    if (_useDenominations) {
      return _countedFromDenominations;
    }
    return double.tryParse(_manualTotalController.text.trim()) ?? 0.0;
  }

  Map<String, int> get _denominationsMap {
    final map = <String, int>{};
    for (final d in _denominations) {
      final cnt = int.tryParse(_denomControllers[d]?.text.trim() ?? '') ?? 0;
      if (cnt > 0) map[d.toString()] = cnt;
    }
    return map;
  }

  Future<void> _kickDrawer() async {
    await ReceiptService.openCashDrawer();
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Cash drawer opened for counting.'),
        duration: Duration(seconds: 2),
      ),
    );
  }

  Future<void> _submitClose() async {
    final terminal = TerminalService.instance.current;
    if (terminal == null || !terminal.isPrimary) {
      setState(() => _error = 'Only the Primary Terminal can close a Cash Register.');
      return;
    }

    final activeShift = CashFloatService.instance.currentShift.value;
    if (activeShift == null) {
      setState(() => _error = 'No active cash shift is currently open.');
      return;
    }

    setState(() {
      _isSubmitting = true;
      _error = null;
    });

    // Check uncompleted Kitchen In & Pending orders separately for Dine-In and Takeaway (Quick Sale)
    final precheck = await CashFloatService.instance.fetchUncompletedOrders();
    if (!mounted) return;

    if (precheck != null && precheck.hasUncompletedOrders) {
      setState(() => _isSubmitting = false);
      await _showUncompletedOrdersBlockingDialog(precheck);
      return;
    }

    final actual = _actualCash;
    final expected = activeShift.expectedCash;
    final discrepancy = actual - expected;
    final enteredNotes = _closingNotesController.text.trim();

    if (discrepancy.abs() > 0.01 && enteredNotes.isEmpty) {
      setState(() {
        _isSubmitting = false;
        _error = 'Please provide an explanation in closing notes for the cash variance.';
      });
      return;
    }

    final usedDefaultRemark = enteredNotes.isEmpty;
    final closingNotes = usedDefaultRemark
        ? CloseShiftDialog.defaultClosingRemark
        : enteredNotes;
    if (usedDefaultRemark) {
      _closingNotesController.text = closingNotes;
    }

    final res = await CashFloatService.instance.closeShift(
      actualCash: actual,
      denominations: _useDenominations ? _denominationsMap : null,
      closingNotes: closingNotes,
      printZReport: true,
    );

    if (!mounted) return;

    if (res['success'] == true) {
      final messenger = ScaffoldMessenger.maybeOf(context);
      await RegisterClosedDialog.navigateToTerminalSelection(context);
      messenger?.showSnackBar(
        SnackBar(
          content: Text(
            'Shift closed and reconciled successfully. Z-Report printed.',
            style: GoogleFonts.inter(fontWeight: FontWeight.w600).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
          ),
          backgroundColor: AppConstants.posGreen,
        ),
      );
    } else {
      if (usedDefaultRemark) {
        _closingNotesController.clear();
      }
      setState(() => _isSubmitting = false);
      final blockedSummary = res['uncompleted_orders'];
      if (res['has_uncompleted_orders'] == true && blockedSummary is UncompletedOrdersSummary) {
        await _showUncompletedOrdersBlockingDialog(blockedSummary);
      } else {
        final isStd = ApiErrorToaster.showIfStandardFailure(context, result: res);
        setState(() {
          _error = isStd ? null : (res['message']?.toString() ?? 'Failed to close shift.');
        });
      }
    }
  }

  Future<void> _showUncompletedOrdersBlockingDialog(UncompletedOrdersSummary summary) {
    String headline(String label, int count) =>
        '$label: $count ${count == 1 ? 'order' : 'orders'} not yet completed.';

    return showDialog<void>(
      context: context,
      barrierDismissible: true,
      barrierColor: Colors.black.withValues(alpha: 0.55),
      builder: (ctx) {
        return AlertDialog(
          backgroundColor: Colors.white,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
          titlePadding: const EdgeInsets.fromLTRB(24, 22, 24, 12),
          contentPadding: const EdgeInsets.symmetric(horizontal: 24),
          actionsPadding: const EdgeInsets.fromLTRB(24, 16, 24, 20),
          title: Row(
            children: [
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  color: const Color(0xFFFEF2F2),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: const Color(0xFFFECACA)),
                ),
                child: const Icon(
                  Icons.warning_amber_rounded,
                  color: Color(0xFFDC2626),
                  size: 24,
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Cannot Close Cash Register',
                      style: GoogleFonts.inter(
                        fontWeight: FontWeight.w800,
                        fontSize: 17,
                        color: AppConstants.posTextDark,
                      ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'Uncompleted orders must be settled or cancelled first.',
                      style: GoogleFonts.inter(
                        fontSize: 12,
                        color: AppConstants.posTextMedium,
                      ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                    ),
                  ],
                ),
              ),
            ],
          ),
          content: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 460),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _uncompletedOrderTypeCard(
                    title: 'Dine-In',
                    headline: headline('Dine-In', summary.dineInTotal),
                    totalCount: summary.dineInTotal,
                    kitchenInCount: summary.dineInKitchenIn,
                    pendingCount: summary.dineInPending,
                    icon: Icons.restaurant_rounded,
                  ),
                  const SizedBox(height: 10),
                  _uncompletedOrderTypeCard(
                    title: 'Takeaway (Quick Sale)',
                    headline: headline('Takeaway', summary.takeawayTotal),
                    totalCount: summary.takeawayTotal,
                    kitchenInCount: summary.takeawayKitchenIn,
                    pendingCount: summary.takeawayPending,
                    icon: Icons.shopping_bag_rounded,
                  ),
                  const SizedBox(height: 10),
                  _uncompletedOrderTypeCard(
                    title: 'Smart Ordering',
                    headline: headline('Smart Ordering', summary.smartOrderingTotal),
                    totalCount: summary.smartOrderingTotal,
                    kitchenInCount: summary.smartOrderingKitchenIn,
                    pendingCount: summary.smartOrderingPending,
                    icon: Icons.phone_android_rounded,
                  ),
                  if (summary.otherTotal > 0) ...[
                    const SizedBox(height: 10),
                    _uncompletedOrderTypeCard(
                      title: 'Other Orders',
                      headline: headline('Other', summary.otherTotal),
                      totalCount: summary.otherTotal,
                      kitchenInCount: summary.otherKitchenIn,
                      pendingCount: summary.otherPending,
                      icon: Icons.receipt_long_rounded,
                    ),
                  ],
                  const SizedBox(height: 12),
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: const Color(0xFFFFFBEB),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: const Color(0xFFFDE68A)),
                    ),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Icon(
                          Icons.info_outline_rounded,
                          size: 18,
                          color: Color(0xFFD97706),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            'Shift closing is blocked while ${summary.total} uncompleted ${summary.total == 1 ? 'order remains' : 'orders remain'}. Complete or cancel all uncompleted orders in Dine-In, Quick Sale, or Smart Ordering, then close the shift.',
                            style: GoogleFonts.inter(
                              fontSize: 12,
                              height: 1.4,
                              fontWeight: FontWeight.w600,
                              color: const Color(0xFF92400E),
                            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
          actions: [
            ElevatedButton.icon(
              onPressed: () => Navigator.of(ctx).pop(),
              icon: const Icon(Icons.check_rounded, size: 18),
              label: Text(
                'OK, Understood',
                style: GoogleFonts.inter(fontWeight: FontWeight.w700).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
              ),
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFFDC2626),
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _uncompletedOrderTypeCard({
    required String title,
    required String headline,
    required int totalCount,
    required int kitchenInCount,
    required int pendingCount,
    required IconData icon,
  }) {
    final hasOrders = totalCount > 0;
    final bg = hasOrders ? const Color(0xFFFEF2F2) : const Color(0xFFECFDF5);
    final border = hasOrders ? const Color(0xFFFECACA) : const Color(0xFFA7F3D0);
    final accent = hasOrders ? const Color(0xFFDC2626) : const Color(0xFF059669);

    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: border),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: border),
            ),
            child: Icon(icon, size: 18, color: accent),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        title,
                        style: GoogleFonts.inter(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w800,
                          color: AppConstants.posTextDark,
                        ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(999),
                        border: Border.all(color: border),
                      ),
                      child: Text(
                        '$totalCount',
                        style: GoogleFonts.inter(
                          fontSize: 12,
                          fontWeight: FontWeight.w800,
                          color: accent,
                        ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  headline,
                  style: GoogleFonts.inter(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                    color: accent,
                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                ),
                if (hasOrders) ...[
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 8,
                    runSpacing: 4,
                    children: [
                      _statusChip('Kitchen In: $kitchenInCount', accent, border),
                      _statusChip('Pending: $pendingCount', accent, border),
                    ],
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _statusChip(String label, Color textColor, Color borderColor) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: borderColor),
      ),
      child: Text(
        label,
        style: GoogleFonts.inter(
          fontSize: 11,
          fontWeight: FontWeight.w700,
          color: textColor,
        ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
      ),
    );
  }

  static const Color _inputFill = Color(0xFFF9FAFB);
  static const Color _inputBorder = Color(0xFFD1D5DB);

  InputDecoration _buildInputDecoration({
    String? hintText,
    TextStyle? hintStyle,
    String? prefixText,
    TextStyle? prefixStyle,
    Widget? suffixIcon,
    double borderRadius = 10,
    EdgeInsetsGeometry? contentPadding,
  }) {
    final baseBorder = OutlineInputBorder(
      borderRadius: BorderRadius.circular(borderRadius),
      borderSide: const BorderSide(color: _inputBorder, width: 1),
    );
    return InputDecoration(
      hintText: hintText,
      hintStyle: hintStyle,
      prefixText: prefixText,
      prefixStyle: prefixStyle,
      suffixIcon: suffixIcon,
      isDense: true,
      filled: true,
      fillColor: _inputFill,
      contentPadding: contentPadding,
      border: baseBorder,
      enabledBorder: baseBorder,
      disabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(borderRadius),
        borderSide: const BorderSide(color: Color(0xFFE5E7EB), width: 1),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(borderRadius),
        borderSide: const BorderSide(color: AppConstants.posGreen, width: 1.5),
      ),
    );
  }

  ThemeData _screenTheme(BuildContext context) {
    final base = Theme.of(context);
    return base.copyWith(
      textSelectionTheme: TextSelectionThemeData(
        cursorColor: AppConstants.posGreen,
        selectionColor: AppConstants.posGreen.withValues(alpha: 0.22),
        selectionHandleColor: AppConstants.posGreen,
      ),
      inputDecorationTheme: InputDecorationTheme(
        isDense: true,
        filled: true,
        fillColor: _inputFill,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: const BorderSide(color: _inputBorder, width: 1),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: const BorderSide(color: _inputBorder, width: 1),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: const BorderSide(color: AppConstants.posGreen, width: 1.5),
        ),
      ),
    );
  }

  /// Builds the ordered list of payment types with their collected amounts
  /// by combining live `payment_breakdown`, configured POS methods, and
  /// standard shift summary totals (`Cash`, `Card`, `UPI`, `Other`).
  List<ShiftPaymentMethodTotal> _buildPaymentSummaryEntries(CashShiftModel shift) {
    final byLowerName = <String, ShiftPaymentMethodTotal>{};
    final orderedKeys = <String>[];

    void addOrMerge(String name, int orderCount, double amount) {
      final cleanName = name.trim().isEmpty ? 'Cash' : name.trim();
      final key = cleanName.toLowerCase();
      if (!byLowerName.containsKey(key)) {
        orderedKeys.add(key);
        byLowerName[key] = ShiftPaymentMethodTotal(
          paymentMethod: cleanName,
          orderCount: orderCount,
          totalAmount: amount,
        );
      } else {
        final existing = byLowerName[key]!;
        byLowerName[key] = ShiftPaymentMethodTotal(
          paymentMethod: existing.paymentMethod,
          orderCount: existing.orderCount > 0 ? existing.orderCount : orderCount,
          totalAmount: existing.totalAmount > 0 ? existing.totalAmount : amount,
        );
      }
    }

    // 1. Seed configured POS payment methods in configured order (₹0.00 default)
    for (final name in _configuredPosPaymentMethods) {
      addOrMerge(name, 0, 0.0);
    }

    // 2. Overlay authoritative live payment breakdown from orders in this shift
    if (shift.paymentBreakdown.isNotEmpty) {
      for (final item in shift.paymentBreakdown) {
        final key = item.paymentMethod.trim().toLowerCase();
        if (byLowerName.containsKey(key)) {
          byLowerName[key] = item;
        } else {
          orderedKeys.add(key);
          byLowerName[key] = item;
        }
      }
    } else {
      // Fallback when endpoint/mock only returned aggregated category columns
      addOrMerge('Cash', shift.liveCashOrderCount, shift.totalCashSales);
      if (shift.totalCardSales > 0 || !byLowerName.containsKey('card')) {
        addOrMerge('Card', 0, shift.totalCardSales);
      }
      if (shift.totalUpiSales > 0 || !byLowerName.containsKey('upi')) {
        addOrMerge('UPI', 0, shift.totalUpiSales);
      }
      if (shift.totalOtherSales > 0) {
        addOrMerge('Other', 0, shift.totalOtherSales);
      }
    }

    return orderedKeys.map((k) => byLowerName[k]!).toList();
  }

  @override
  Widget build(BuildContext context) {
    return Theme(
      data: _screenTheme(context),
      child: ValueListenableBuilder<CashShiftModel?>(
        valueListenable: CashFloatService.instance.currentShift,
        builder: (context, liveShift, _) {
          if (liveShift != null) {
            _lastActiveShift = liveShift;
          }
          final activeShift = liveShift ?? (_isSubmitting ? _lastActiveShift : null);
          if (activeShift == null) {
            return Scaffold(
              backgroundColor: AppConstants.posBackground,
              body: Center(
                child: AlertDialog(
                  backgroundColor: Colors.white,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
                  title: Text(
                    'No Open Register',
                    style: GoogleFonts.inter(
                      fontWeight: FontWeight.w800,
                      fontSize: 17,
                      color: AppConstants.posTextDark,
                    ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                  ),
                  content: Text(
                    'No cash shift is currently active to close.',
                    style: GoogleFonts.inter(fontSize: 13.5, color: AppConstants.posTextMedium).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                  ),
                  actions: [
                    TextButton(
                      onPressed: () => Navigator.of(context).pop(false),
                      style: TextButton.styleFrom(foregroundColor: AppConstants.posGreenDark),
                      child: const Text('Close'),
                    ),
                  ],
                ),
              ),
            );
          }

          final expected = activeShift.expectedCash;
          final actual = _actualCash;
          final discrepancy = actual - expected;

          return Scaffold(
            backgroundColor: AppConstants.posBackground,
            body: SafeArea(
              child: Column(
                children: [
                  _buildTopBar(context, activeShift),
                  Expanded(
                    child: LayoutBuilder(
                      builder: (context, constraints) {
                        final isWide = constraints.maxWidth >= 900;
                        if (isWide) {
                          return Padding(
                            padding: const EdgeInsets.all(14),
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                Expanded(
                                  flex: 27,
                                  child: _buildPaymentSummarySection(activeShift, isScrollableList: true),
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  flex: 39,
                                  child: _buildDenominationSection(actual, isScrollableGrid: true),
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  flex: 34,
                                  child: _buildReconciliationSection(
                                    activeShift: activeShift,
                                    expected: expected,
                                    actual: actual,
                                    discrepancy: discrepancy,
                                    isWidePane: true,
                                  ),
                                ),
                              ],
                            ),
                          );
                        }

                        return SingleChildScrollView(
                          padding: const EdgeInsets.all(14),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              _buildPaymentSummarySection(activeShift, isScrollableList: false),
                              const SizedBox(height: 12),
                              _buildDenominationSection(actual, isScrollableGrid: false),
                              const SizedBox(height: 12),
                              _buildReconciliationSection(
                                activeShift: activeShift,
                                expected: expected,
                                actual: actual,
                                discrepancy: discrepancy,
                                isWidePane: false,
                              ),
                            ],
                          ),
                        );
                      },
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildTopBar(BuildContext context, CashShiftModel activeShift) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 11),
      decoration: const BoxDecoration(
        color: Colors.white,
        border: Border(bottom: BorderSide(color: Color(0xFFE5E7EB))),
      ),
      child: Row(
        children: [
          IconButton(
            onPressed: _isSubmitting ? null : () => Navigator.of(context).pop(false),
            tooltip: 'Back to POS',
            icon: const Icon(Icons.arrow_back_rounded, color: AppConstants.posTextDark),
            style: IconButton.styleFrom(
              backgroundColor: const Color(0xFFF3F4F6),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
            ),
          ),
          const SizedBox(width: 12),
          Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              color: const Color(0xFFFEF3C7),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: const Color(0xFFFDE68A)),
            ),
            child: const Icon(Icons.lock_clock_rounded, color: Color(0xFFD97706), size: 22),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Close Sale & Reconcile Shift',
                  style: GoogleFonts.inter(
                    fontWeight: FontWeight.w800,
                    fontSize: 17,
                    color: AppConstants.posTextDark,
                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                ),
                Text(
                  'Shift #${activeShift.shiftNumber} • Opened by ${activeShift.openedByUsername}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: GoogleFonts.inter(fontSize: 12, color: AppConstants.posTextMedium).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                ),
              ],
            ),
          ),
          OutlinedButton.icon(
            onPressed: _kickDrawer,
            icon: const Icon(Icons.lock_open_rounded, size: 16),
            label: Text('Open Drawer', style: GoogleFonts.inter(fontSize: 12.5, fontWeight: FontWeight.w700).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil'])),
            style: OutlinedButton.styleFrom(
              foregroundColor: AppConstants.posTextDark,
              side: const BorderSide(color: AppConstants.posBorderMedium),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
            ),
          ),
          const SizedBox(width: 10),
          TextButton(
            onPressed: _isSubmitting ? null : () => Navigator.of(context).pop(false),
            style: TextButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
            ),
            child: Text(
              'Cancel',
              style: GoogleFonts.inter(
                color: AppConstants.posTextMedium,
                fontWeight: FontWeight.w600,
                fontSize: 13,
              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
            ),
          ),
        ],
      ),
    );
  }

  /// Left Section – Payment Summary
  Widget _buildPaymentSummarySection(
    CashShiftModel activeShift, {
    required bool isScrollableList,
  }) {
    final entries = _buildPaymentSummaryEntries(activeShift);
    final totalCollected = entries.fold<double>(0.0, (sum, e) => sum + e.totalAmount);

    final listContent = Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (int i = 0; i < entries.length; i++) ...[
          _paymentSummaryRow(entries[i]),
          if (i < entries.length - 1) const SizedBox(height: 8),
        ],
      ],
    );

    return Container(
      key: const ValueKey('close_sale_payment_summary_section'),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFFE5E7EB)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(
                  color: const Color(0xFFEFF6FF),
                  borderRadius: BorderRadius.circular(9),
                ),
                child: const Icon(Icons.payments_outlined, color: Color(0xFF1D4ED8), size: 18),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Payment Summary',
                      style: GoogleFonts.inter(
                        fontSize: 15,
                        fontWeight: FontWeight.w800,
                        color: AppConstants.posTextDark,
                      ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                    ),
                    Text(
                      'Collected amount by payment type',
                      style: GoogleFonts.inter(fontSize: 11.5, color: AppConstants.posTextMedium).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          const Divider(height: 1, color: Color(0xFFE5E7EB)),
          const SizedBox(height: 12),
          if (isScrollableList)
            Expanded(
              child: SingleChildScrollView(child: listContent),
            )
          else
            listContent,
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            decoration: BoxDecoration(
              color: AppConstants.posGreenLight,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: AppConstants.posGreenBorder),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Expanded(
                      child: Text(
                        'Total Collected',
                        style: GoogleFonts.inter(
                          fontSize: 13,
                          fontWeight: FontWeight.w800,
                          color: AppConstants.posGreenDark,
                        ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                      ),
                    ),
                    Text(
                      formatCurrency(totalCollected),
                      style: GoogleFonts.inter(
                        fontSize: 16,
                        fontWeight: FontWeight.w900,
                        color: AppConstants.posGreenDark,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                    ),
                  ],
                ),
                if (activeShift.totalCashRefunds > 0) ...[
                  const SizedBox(height: 4),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Expanded(
                        child: Text(
                          'Cash Refunds',
                          style: GoogleFonts.inter(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w600,
                            color: const Color(0xFFDC2626),
                          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        '-${formatCurrency(activeShift.totalCashRefunds)}',
                        style: GoogleFonts.inter(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: const Color(0xFFDC2626),
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                      ),
                    ],
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _paymentSummaryRow(ShiftPaymentMethodTotal entry) {
    final lower = entry.paymentMethod.trim().toLowerCase();
    IconData icon;
    Color iconBg;
    Color iconColor;

    if (lower == 'cash') {
      icon = Icons.payments_rounded;
      iconBg = const Color(0xFFECFDF5);
      iconColor = const Color(0xFF059669);
    } else if (lower.contains('card')) {
      icon = Icons.credit_card_rounded;
      iconBg = const Color(0xFFEFF6FF);
      iconColor = const Color(0xFF1D4ED8);
    } else if (lower.contains('upi') || lower.contains('qr')) {
      icon = Icons.qr_code_2_rounded;
      iconBg = const Color(0xFFF5F3FF);
      iconColor = const Color(0xFF6D28D9);
    } else {
      icon = Icons.account_balance_wallet_outlined;
      iconBg = const Color(0xFFF0FDFA);
      iconColor = const Color(0xFF0F766E);
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
      decoration: BoxDecoration(
        color: const Color(0xFFF9FAFB),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFFE5E7EB)),
      ),
      child: Row(
        children: [
          Container(
            width: 34,
            height: 34,
            decoration: BoxDecoration(
              color: iconBg,
              borderRadius: BorderRadius.circular(9),
            ),
            child: Icon(icon, size: 17, color: iconColor),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  entry.paymentMethod,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: GoogleFonts.inter(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w700,
                    color: AppConstants.posTextDark,
                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                ),
                if (entry.orderCount > 0)
                  Text(
                    '${entry.orderCount} ${entry.orderCount == 1 ? 'order' : 'orders'}',
                    style: GoogleFonts.inter(
                      fontSize: 11,
                      color: AppConstants.posTextMedium,
                    ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                  ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Text(
            formatCurrency(entry.totalAmount),
            style: GoogleFonts.inter(
              fontSize: 14,
              fontWeight: FontWeight.w800,
              color: AppConstants.posTextDark,
              fontFeatures: const [FontFeature.tabularFigures()],
            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
          ),
        ],
      ),
    );
  }

  /// Centre Section – Cash Denomination
  Widget _buildDenominationSection(
    double actual, {
    required bool isScrollableGrid,
  }) {
    final denominationBody = _useDenominations
        ? Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: const Color(0xFFF9FAFB),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: const Color(0xFFE5E7EB)),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (int i = 0; i < _denominations.length; i += 2)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    child: Row(
                      children: [
                        Expanded(child: _denomRow(_denominations[i])),
                        const SizedBox(width: 10),
                        if (i + 1 < _denominations.length)
                          Expanded(child: _denomRow(_denominations[i + 1]))
                        else
                          const Spacer(),
                      ],
                    ),
                  ),
              ],
            ),
          )
        : Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: const Color(0xFFF9FAFB),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: const Color(0xFFE5E7EB)),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Actual Cash Received',
                      style: GoogleFonts.inter(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w700,
                        color: AppConstants.posTextDark,
                      ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'Enter the total physical cash counted in the drawer directly.',
                      style: GoogleFonts.inter(
                        fontSize: 11.5,
                        color: AppConstants.posTextMedium,
                      ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      key: const ValueKey('manual_actual_cash_input'),
                      controller: _manualTotalController,
                      focusNode: _manualTotalFocusNode,
                      enabled: !_isSubmitting,
                      keyboardType: TextInputType.none,
                      showCursor: true,
                      inputFormatters: [
                        FilteringTextInputFormatter.allow(RegExp(r'^\d*\.?\d{0,2}')),
                      ],
                      cursorColor: AppConstants.posGreen,
                      onTap: _openFlatKeypad,
                      onChanged: (_) => setState(() {
                        _isFirstFlatInput = false;
                        _error = null;
                      }),
                      style: GoogleFonts.inter(
                        fontSize: 22,
                        fontWeight: FontWeight.w800,
                        color: AppConstants.posGreenDark,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                      decoration: _buildInputDecoration(
                        prefixText: '₹ ',
                        prefixStyle: GoogleFonts.inter(
                          fontSize: 22,
                          fontWeight: FontWeight.w800,
                          color: AppConstants.posGreenDark,
                        ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                        suffixIcon: _manualTotalController.text.isNotEmpty
                            ? IconButton(
                                key: const ValueKey('manual_actual_cash_clear'),
                                tooltip: 'Clear amount',
                                onPressed: _isSubmitting ? null : _onFlatKeypadClear,
                                icon: const Icon(
                                  Icons.close_rounded,
                                  size: 18,
                                  color: AppConstants.posTextMedium,
                                ),
                              )
                            : null,
                        hintText: 'Enter total physical cash counted',
                        hintStyle: GoogleFonts.inter(
                          fontSize: 15,
                          fontWeight: FontWeight.w500,
                          color: AppConstants.posTextLight,
                        ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                        borderRadius: 12,
                        contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
                      ),
                    ),
                    const SizedBox(height: 12),
                    if (!_showFlatKeypad)
                      Material(
                        color: Colors.transparent,
                        child: InkWell(
                          key: const ValueKey('enter_flat_amount_trigger'),
                          onTap: _isSubmitting ? null : _openFlatKeypad,
                          borderRadius: BorderRadius.circular(12),
                          child: Ink(
                            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                            decoration: BoxDecoration(
                              color: Colors.white,
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(color: AppConstants.posGreenBorder),
                            ),
                            child: Row(
                              children: [
                                Container(
                                  width: 34,
                                  height: 34,
                                  decoration: BoxDecoration(
                                    color: AppConstants.posGreenLight,
                                    borderRadius: BorderRadius.circular(9),
                                  ),
                                  child: const Icon(
                                    Icons.dialpad_rounded,
                                    size: 18,
                                    color: AppConstants.posGreenDark,
                                  ),
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        'Enter Flat Amount',
                                        style: GoogleFonts.inter(
                                          fontSize: 13,
                                          fontWeight: FontWeight.w800,
                                          color: AppConstants.posGreenDark,
                                        ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                      ),
                                      Text(
                                        'Tap to open numeric keypad',
                                        style: GoogleFonts.inter(
                                          fontSize: 11.5,
                                          color: AppConstants.posTextMedium,
                                        ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                      ),
                                    ],
                                  ),
                                ),
                                const Icon(
                                  Icons.keyboard_arrow_down_rounded,
                                  color: AppConstants.posGreenDark,
                                  size: 20,
                                ),
                              ],
                            ),
                          ),
                        ),
                      )
                    else
                      Container(
                        key: const ValueKey('close_sale_flat_keypad'),
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: const Color(0xFFE5E7EB)),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Text(
                                  'Enter Flat Amount',
                                  style: GoogleFonts.inter(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w700,
                                    color: AppConstants.posTextMedium,
                                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                ),
                                TextButton(
                                  key: const ValueKey('close_sale_flat_keypad_clear'),
                                  onPressed: _isSubmitting ? null : _onFlatKeypadClear,
                                  style: TextButton.styleFrom(
                                    foregroundColor: AppConstants.posRed,
                                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                                    minimumSize: Size.zero,
                                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                  ),
                                  child: Text(
                                    'Clear',
                                    style: GoogleFonts.inter(
                                      fontSize: 11.5,
                                      fontWeight: FontWeight.w700,
                                    ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 8),
                            CustomNumericKeypad(
                              onKeyPress: _onFlatKeypadKeyPress,
                              onBackspace: _onFlatKeypadBackspace,
                              onClear: _onFlatKeypadClear,
                              allowDecimal: true,
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
            ],
          );

    return Container(
      key: const ValueKey('close_sale_denomination_section'),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFFE5E7EB)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(
                  color: AppConstants.posGreenLight,
                  borderRadius: BorderRadius.circular(9),
                ),
                child: const Icon(Icons.calculate_outlined, color: AppConstants.posGreenDark, size: 18),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Cash Denomination',
                      style: GoogleFonts.inter(
                        fontSize: 15,
                        fontWeight: FontWeight.w800,
                        color: AppConstants.posTextDark,
                      ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                    ),
                    Text(
                      _useDenominations
                          ? 'Direct number entry or – / + steppers per note/coin'
                          : 'Enter flat cash amount directly',
                      style: GoogleFonts.inter(fontSize: 11.5, color: AppConstants.posTextMedium).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          const Divider(height: 1, color: Color(0xFFE5E7EB)),
          const SizedBox(height: 12),
          if (isScrollableGrid)
            Expanded(
              child: SingleChildScrollView(child: denominationBody),
            )
          else
            denominationBody,
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            decoration: BoxDecoration(
              color: AppConstants.posGreenLight,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: AppConstants.posGreenBorder),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Expanded(
                  child: Text(
                    'Actual Cash Received',
                    style: GoogleFonts.inter(
                      fontSize: 13,
                      fontWeight: FontWeight.w800,
                      color: AppConstants.posGreenDark,
                    ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  formatCurrency(actual),
                  style: GoogleFonts.inter(
                    fontSize: 16,
                    fontWeight: FontWeight.w900,
                    color: AppConstants.posGreenDark,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// Right Section – Cash Reconciliation + Bottom Close Sale Button
  Widget _buildReconciliationSection({
    required CashShiftModel activeShift,
    required double expected,
    required double actual,
    required double discrepancy,
    required bool isWidePane,
  }) {
    final netMovements = activeShift.totalCashIn - activeShift.totalCashOut;

    final middleContent = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Opening, Expected, Actual Cash Breakdown
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: const Color(0xFFF9FAFB),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: const Color(0xFFE5E7EB)),
          ),
          child: Column(
            children: [
              _reconciliationRow('Opening Cash', formatCurrency(activeShift.openingFloat)),
              const SizedBox(height: 6),
              _reconciliationRow('Cash Sales', formatCurrency(activeShift.totalCashSales)),
              const SizedBox(height: 6),
              _reconciliationRow(
                'Net Cash In / Out',
                '${netMovements >= 0 ? "+" : "-"}${formatCurrency(netMovements.abs())}',
              ),
              if (activeShift.totalCashRefunds > 0) ...[
                const SizedBox(height: 6),
                _reconciliationRow(
                  'Cash Refunds',
                  '-${formatCurrency(activeShift.totalCashRefunds)}',
                  valueColor: const Color(0xFFDC2626),
                ),
              ],
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 8),
                child: Divider(height: 1, color: Color(0xFFE5E7EB)),
              ),
              _reconciliationRow(
                'Expected Cash',
                formatCurrency(expected),
                bold: true,
                valueColor: const Color(0xFF1D4ED8),
              ),
              const SizedBox(height: 8),
              _reconciliationRow(
                'Actual Cash',
                formatCurrency(actual),
                bold: true,
                valueColor: AppConstants.posGreenDark,
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),

        // KPI Summary Cards (Actual & Discrepancy / Overage / Shortage)
        _kpiCard(
          label: 'Actual Counted Cash',
          amount: formatCurrency(actual),
          subtitle: _useDenominations ? 'Calculated from notes & coins' : 'Manually entered total',
          color: AppConstants.posGreenLight,
          borderColor: AppConstants.posGreenBorder,
          textColor: AppConstants.posGreenDark,
        ),
        const SizedBox(height: 10),
        _discrepancyKpiCard(discrepancy),
        const SizedBox(height: 12),

        // Closing Notes & Handover Remarks
        Text(
          'Closing Notes & Handover Remarks',
          style: GoogleFonts.inter(fontSize: 12.5, fontWeight: FontWeight.w700, color: AppConstants.posTextDark).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
        ),
        const SizedBox(height: 6),
        TextField(
          controller: _closingNotesController,
          maxLines: 2,
          cursorColor: AppConstants.posGreen,
          style: GoogleFonts.inter(
            fontSize: 13,
            fontWeight: FontWeight.w500,
            color: AppConstants.posTextDark,
          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
          decoration: _buildInputDecoration(
            hintText: discrepancy.abs() > 0.01
                ? 'Mandatory: Explain reason for ₹${discrepancy.abs().toStringAsFixed(2)} difference...'
                : 'Default: Normal Close Sale (leave blank to auto-set, or enter custom remarks)',
            hintStyle: GoogleFonts.inter(color: AppConstants.posTextLight, fontSize: 11.5).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
            borderRadius: 10,
            contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          ),
        ),

        if (_error != null) ...[
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: const Color(0xFFFEF2F2),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: const Color(0xFFFECACA)),
            ),
            child: Text(
              _error!,
              style: GoogleFonts.inter(fontSize: 12, color: const Color(0xFFDC2626), fontWeight: FontWeight.w700).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
            ),
          ),
        ],
      ],
    );

    return Container(
      key: const ValueKey('close_sale_reconciliation_section'),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFFE5E7EB)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 8,
            runSpacing: 6,
            children: [
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    'Cash Reconciliation',
                    style: GoogleFonts.inter(
                      fontSize: 15,
                      fontWeight: FontWeight.w800,
                      color: AppConstants.posTextDark,
                    ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                  ),
                  Text(
                    'Live expected vs actual tally',
                    style: GoogleFonts.inter(fontSize: 11.5, color: AppConstants.posTextMedium).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                  ),
                ],
              ),
              TextButton.icon(
                key: const ValueKey('close_sale_mode_toggle_button'),
                onPressed: _isSubmitting
                    ? null
                    : () {
                        setState(() {
                          _useDenominations = !_useDenominations;
                          if (_useDenominations) {
                            _manualTotalFocusNode.unfocus();
                          } else {
                            _showFlatKeypad = false;
                            if (_countedFromDenominations > 0) {
                              _manualTotalController.text =
                                  _countedFromDenominations.toStringAsFixed(2);
                              _isFirstFlatInput = true;
                            }
                          }
                        });
                      },
                style: TextButton.styleFrom(
                  foregroundColor: AppConstants.posGreenDark,
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  minimumSize: Size.zero,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                icon: Icon(_useDenominations ? Icons.edit_note_rounded : Icons.calculate_rounded, size: 16),
                label: Text(
                  _useDenominations ? 'Enter Flat Amount' : 'Use Denominations',
                  style: GoogleFonts.inter(fontSize: 12, fontWeight: FontWeight.w700).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          const Divider(height: 1, color: Color(0xFFE5E7EB)),
          const SizedBox(height: 12),
          if (isWidePane)
            Expanded(
              child: SingleChildScrollView(child: middleContent),
            )
          else
            middleContent,
          const SizedBox(height: 12),
          const Divider(height: 1, color: Color(0xFFE5E7EB)),
          const SizedBox(height: 12),
          SizedBox(
            height: 48,
            child: ElevatedButton.icon(
              key: const ValueKey('close_sale_submit_button'),
              onPressed: _isSubmitting ? null : _submitClose,
              icon: _isSubmitting
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2),
                    )
                  : const Icon(Icons.check_circle_rounded, size: 20),
              label: Text(
                'Close Sale',
                style: GoogleFonts.inter(fontSize: 15, fontWeight: FontWeight.w800).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
              ),
              style: ElevatedButton.styleFrom(
                backgroundColor: AppConstants.posGreen,
                foregroundColor: Colors.white,
                elevation: 0,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _reconciliationRow(
    String label,
    String value, {
    bool bold = false,
    Color? valueColor,
  }) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Expanded(
          child: Text(
            label,
            style: GoogleFonts.inter(
              fontSize: bold ? 13 : 12,
              fontWeight: bold ? FontWeight.w800 : FontWeight.w600,
              color: bold ? AppConstants.posTextDark : AppConstants.posTextMedium,
            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
          ),
        ),
        Text(
          value,
          style: GoogleFonts.inter(
            fontSize: bold ? 14 : 12.5,
            fontWeight: bold ? FontWeight.w900 : FontWeight.w700,
            color: valueColor ?? AppConstants.posTextDark,
            fontFeatures: const [FontFeature.tabularFigures()],
          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
        ),
      ],
    );
  }

  Widget _kpiCard({
    required String label,
    required String amount,
    required String subtitle,
    required Color color,
    required Color borderColor,
    required Color textColor,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: borderColor),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(label, style: GoogleFonts.inter(fontSize: 11.5, fontWeight: FontWeight.w700, color: textColor).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil'])),
                const SizedBox(height: 2),
                Text(
                  subtitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: GoogleFonts.inter(fontSize: 10.5, color: AppConstants.posTextMedium).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Text(
            amount,
            style: GoogleFonts.inter(
              fontSize: 17,
              fontWeight: FontWeight.w900,
              color: textColor,
              fontFeatures: const [FontFeature.tabularFigures()],
            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
          ),
        ],
      ),
    );
  }

  Widget _discrepancyKpiCard(double discrepancy) {
    Color bg;
    Color border;
    Color fg;
    String title;
    String label;
    IconData icon;

    if (discrepancy.abs() <= 0.01) {
      bg = const Color(0xFFECFDF5);
      border = const Color(0xFFA7F3D0);
      fg = const Color(0xFF059669);
      title = 'Cash Discrepancy';
      label = 'BALANCED';
      icon = Icons.check_circle_outline_rounded;
    } else if (discrepancy > 0.01) {
      bg = const Color(0xFFFFFBEB);
      border = const Color(0xFFFDE68A);
      fg = const Color(0xFFD97706);
      title = 'Cash Discrepancy • Overage';
      label = 'OVER (+${formatCurrency(discrepancy)})';
      icon = Icons.arrow_upward_rounded;
    } else {
      bg = const Color(0xFFFEF2F2);
      border = const Color(0xFFFCA5A5);
      fg = const Color(0xFFDC2626);
      title = 'Cash Discrepancy • Shortage';
      label = 'SHORT (-${formatCurrency(discrepancy.abs())})';
      icon = Icons.arrow_downward_rounded;
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: border),
      ),
      child: Row(
        children: [
          Icon(icon, size: 18, color: fg),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: GoogleFonts.inter(fontSize: 11.5, fontWeight: FontWeight.w700, color: fg).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil'])),
                const SizedBox(height: 2),
                Text(
                  label,
                  style: GoogleFonts.inter(
                    fontSize: 15,
                    fontWeight: FontWeight.w900,
                    color: fg,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  void _stepDenomination(int denom, int delta) {
    final controller = _denomControllers[denom]!;
    final current = int.tryParse(controller.text.trim()) ?? 0;
    final next = (current + delta).clamp(0, 999999);
    setState(() {
      controller.text = next == 0 ? '' : next.toString();
      controller.selection = TextSelection.collapsed(
        offset: controller.text.length,
      );
    });
  }

  Widget _denomStepperBtn({
    required Key key,
    required String tooltip,
    required IconData icon,
    required bool enabled,
    required bool isIncrement,
    required VoidCallback? onTap,
  }) {
    final Color bg;
    final Color border;
    final Color fg;

    if (!enabled) {
      bg = const Color(0xFFF3F4F6);
      border = const Color(0xFFE5E7EB);
      fg = const Color(0xFFD1D5DB);
    } else if (isIncrement) {
      bg = AppConstants.posGreenLight;
      border = AppConstants.posGreenBorder;
      fg = AppConstants.posGreenDark;
    } else {
      bg = const Color(0xFFF3F4F6);
      border = const Color(0xFFD1D5DB);
      fg = AppConstants.posTextDark;
    }

    return Tooltip(
      message: tooltip,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          key: key,
          onTap: onTap,
          borderRadius: BorderRadius.circular(8),
          child: Ink(
            width: 32,
            height: 32,
            decoration: BoxDecoration(
              color: bg,
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: border),
            ),
            child: Icon(icon, size: 17, color: fg),
          ),
        ),
      ),
    );
  }

  Widget _denomRow(int denom) {
    final controller = _denomControllers[denom]!;
    final cnt = int.tryParse(controller.text.trim()) ?? 0;
    final subtotal = denom * cnt;
    final canDecrement = !_isSubmitting && cnt > 0;
    final canIncrement = !_isSubmitting;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: cnt > 0 ? AppConstants.posGreenBorder : const Color(0xFFE5E7EB),
        ),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Container(
                constraints: const BoxConstraints(minWidth: 46),
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: AppConstants.posGreenLight,
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Text(
                  '₹$denom',
                  style: GoogleFonts.inter(
                    fontSize: 12,
                    fontWeight: FontWeight.w800,
                    color: AppConstants.posGreenDark,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerRight,
                  child: Text(
                    '= ₹$subtotal',
                    style: GoogleFonts.inter(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w800,
                      color: cnt > 0 ? AppConstants.posGreenDark : AppConstants.posTextMedium,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 7),
          Row(
            children: [
              _denomStepperBtn(
                key: ValueKey('denom_dec_$denom'),
                tooltip: 'Decrease ₹$denom quantity',
                icon: Icons.remove_rounded,
                enabled: canDecrement,
                isIncrement: false,
                onTap: canDecrement ? () => _stepDenomination(denom, -1) : null,
              ),
              const SizedBox(width: 6),
              Expanded(
                child: SizedBox(
                  height: 32,
                  child: TextField(
                    key: ValueKey('denom_input_$denom'),
                    controller: controller,
                    enabled: !_isSubmitting,
                    keyboardType: TextInputType.number,
                    inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                    textAlign: TextAlign.center,
                    textAlignVertical: TextAlignVertical.center,
                    cursorColor: AppConstants.posGreen,
                    onChanged: (_) => setState(() {}),
                    style: GoogleFonts.inter(
                      fontSize: 13.5,
                      height: 1.15,
                      fontWeight: FontWeight.w700,
                      color: AppConstants.posTextDark,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                    decoration: _buildInputDecoration(
                      hintText: '0',
                      borderRadius: 7,
                      contentPadding: const EdgeInsets.symmetric(horizontal: 6, vertical: 7),
                      hintStyle: GoogleFonts.inter(
                        fontSize: 13,
                        height: 1.15,
                        fontWeight: FontWeight.w600,
                        color: AppConstants.posTextLight,
                      ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 6),
              _denomStepperBtn(
                key: ValueKey('denom_inc_$denom'),
                tooltip: 'Increase ₹$denom quantity',
                icon: Icons.add_rounded,
                enabled: canIncrement,
                isIncrement: true,
                onTap: canIncrement ? () => _stepDenomination(denom, 1) : null,
              ),
            ],
          ),
        ],
      ),
    );
  }
}
