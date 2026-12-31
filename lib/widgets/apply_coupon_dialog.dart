import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../constants/app_constants.dart';
import '../models/coupon_model.dart';
import '../models/tax_model.dart';
import '../services/coupon_service.dart';
import '../utils/api_error_helper.dart';
import '../utils/currency.dart';
import '../utils/order_pricing.dart';
import 'api_error_toaster.dart';

/// Displays a clear modal popup whenever a coupon cannot be applied or is
/// invalidated by cart / discount edits.
Future<void> showCouponValidationPopup(
  BuildContext context, {
  required String title,
  required String message,
}) {
  return showDialog<void>(
    context: context,
    builder: (ctx) => AlertDialog(
      backgroundColor: Colors.white,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      titlePadding: const EdgeInsets.fromLTRB(22, 20, 22, 10),
      contentPadding: const EdgeInsets.fromLTRB(22, 4, 22, 16),
      actionsPadding: const EdgeInsets.fromLTRB(22, 0, 22, 16),
      title: Row(
        children: [
          Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              color: AppConstants.posRedLight,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: const Color(0xFFFCA5A5)),
            ),
            child: const Icon(
              Icons.error_outline_rounded,
              color: AppConstants.posRed,
              size: 22,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              title,
              style: GoogleFonts.inter(
                fontSize: 16,
                fontWeight: FontWeight.w800,
                color: AppConstants.posTextDark,
              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
            ),
          ),
        ],
      ),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 400),
        child: Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: const Color(0xFFFEF2F2),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: const Color(0xFFFECACA)),
          ),
          child: Text(
            message,
            style: GoogleFonts.inter(
              fontSize: 13.5,
              color: AppConstants.posTextDark,
              height: 1.45,
            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
          ),
        ),
      ),
      actions: [
        ElevatedButton(
          onPressed: () => Navigator.of(ctx).pop(),
          style: ElevatedButton.styleFrom(
            backgroundColor: AppConstants.posRed,
            foregroundColor: Colors.white,
            elevation: 0,
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(10),
            ),
          ),
          child: Text(
            'OK',
            style: GoogleFonts.inter(fontWeight: FontWeight.w700).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
          ),
        ),
      ],
    ),
  );
}

/// Opens the Apply / Change Coupon popup allowing the cashier to pick an active
/// coupon from the list, manually enter a coupon code, or remove an applied one.
Future<CouponModel?> showApplyCouponDialog(
  BuildContext context, {
  required double subtotal,
  required int totalQuantity,
  required String normalDiscountType,
  required double normalDiscountValue,
  required double normalDiscountAmount,
  required double taxPercentage,
  TaxGroupModel? taxGroup,
  List<OrderPricingItem>? items,
  CouponModel? currentlyAppliedCoupon,
  VoidCallback? onRemoveCoupon,
}) async {
  final res = await showDialog<dynamic>(
    context: context,
    builder: (_) => ApplyCouponDialog(
      subtotal: subtotal,
      totalQuantity: totalQuantity,
      normalDiscountType: normalDiscountType,
      normalDiscountValue: normalDiscountValue,
      normalDiscountAmount: normalDiscountAmount,
      taxPercentage: taxPercentage,
      taxGroup: taxGroup,
      items: items,
      currentlyAppliedCoupon: currentlyAppliedCoupon,
      initialCoupons: currentlyAppliedCoupon != null
          ? [AppliedCouponEntry(coupon: currentlyAppliedCoupon, quantity: 1)]
          : const [],
      singleSelectMode: true,
      onRemoveCoupon: onRemoveCoupon,
    ),
  );
  if (res is CouponModel) return res;
  if (res is List<AppliedCouponEntry> && res.isNotEmpty) return res.first.coupon;
  return null;
}

/// Opens the Multi-Coupon popup for Dine-In and Quick Sale Cart, supporting
/// applying multiple different coupons and adjusting each coupon's quantity.
/// Returns `null` if cancelled, or the updated list of [AppliedCouponEntry].
Future<List<AppliedCouponEntry>?> showApplyMultiCouponDialog(
  BuildContext context, {
  required double subtotal,
  required int totalQuantity,
  required String normalDiscountType,
  required double normalDiscountValue,
  required double normalDiscountAmount,
  required double taxPercentage,
  TaxGroupModel? taxGroup,
  List<OrderPricingItem>? items,
  List<AppliedCouponEntry> initialCoupons = const [],
}) {
  return showDialog<List<AppliedCouponEntry>>(
    context: context,
    barrierDismissible: false,
    builder: (_) => ApplyCouponDialog(
      subtotal: subtotal,
      totalQuantity: totalQuantity,
      normalDiscountType: normalDiscountType,
      normalDiscountValue: normalDiscountValue,
      normalDiscountAmount: normalDiscountAmount,
      taxPercentage: taxPercentage,
      taxGroup: taxGroup,
      items: items,
      initialCoupons: initialCoupons,
      singleSelectMode: false,
    ),
  );
}

/// Pure UI grouping of already-computed coupon breakdowns into the three cart
/// display categories:
/// - `Coupon Discount` (Before GST)
/// - `Coupon Voucher` (After GST)
/// - `Coupon Promo` (After GST)
class CartCouponCategoryAmounts {
  final bool hasDiscount;
  final double discountTotal;
  final bool hasVoucher;
  final double voucherTotal;
  final bool hasPromo;
  final double promoTotal;

  const CartCouponCategoryAmounts({
    required this.hasDiscount,
    required this.discountTotal,
    required this.hasVoucher,
    required this.voucherTotal,
    required this.hasPromo,
    required this.promoTotal,
  });

  bool get hasAfterGstSection => hasVoucher || hasPromo;

  factory CartCouponCategoryAmounts.fromPricing(OrderPricingBreakdown pricing) {
    var hasDiscount = false;
    var discountTotal = 0.0;
    var hasVoucher = false;
    var voucherTotal = 0.0;
    var hasPromo = false;
    var promoTotal = 0.0;

    for (final line in pricing.appliedCoupons) {
      switch (line.coupon.couponType) {
        case 'Voucher':
          hasVoucher = true;
          voucherTotal += line.totalDiscountAmount;
          break;
        case 'Promo Code':
          hasPromo = true;
          promoTotal += line.totalDiscountAmount;
          break;
        default:
          hasDiscount = true;
          discountTotal += line.totalDiscountAmount;
          break;
      }
    }

    return CartCouponCategoryAmounts(
      hasDiscount: hasDiscount,
      discountTotal: OrderPricing.round2(discountTotal),
      hasVoucher: hasVoucher,
      voucherTotal: OrderPricing.round2(voucherTotal),
      hasPromo: hasPromo,
      promoTotal: OrderPricing.round2(promoTotal),
    );
  }
}

/// Consistent pill-styled increment (`+`) / decrement (`-`) quantity stepper.
class _CouponQuantityStepper extends StatelessWidget {
  final int quantity;
  final bool enabled;
  final VoidCallback onDecrement;
  final VoidCallback onIncrement;
  final bool compact;

  const _CouponQuantityStepper({
    required this.quantity,
    required this.enabled,
    required this.onDecrement,
    required this.onIncrement,
    this.compact = false,
  });

  @override
  Widget build(BuildContext context) {
    final btnWidth = compact ? 28.0 : 32.0;
    final btnHeight = compact ? 30.0 : 34.0;
    final iconSize = compact ? 14.5 : 16.0;

    return Container(
      decoration: BoxDecoration(
        color: const Color(0xFFF0FDF4),
        borderRadius: BorderRadius.circular(9),
        border: Border.all(color: AppConstants.posGreen),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          IconButton(
            onPressed: enabled ? onDecrement : null,
            icon: Icon(Icons.remove, size: iconSize),
            color: AppConstants.posGreenDark,
            disabledColor: AppConstants.posTextLight,
            constraints: BoxConstraints(minWidth: btnWidth, minHeight: btnHeight),
            padding: EdgeInsets.zero,
            tooltip: 'Decrease quantity',
          ),
          Container(
            constraints: const BoxConstraints(minWidth: 24),
            padding: const EdgeInsets.symmetric(horizontal: 4),
            alignment: Alignment.center,
            child: Text(
              '$quantity',
              style: GoogleFonts.inter(
                fontSize: compact ? 12 : 13,
                fontWeight: FontWeight.w800,
                color: AppConstants.posGreenDark,
              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
            ),
          ),
          IconButton(
            onPressed: enabled ? onIncrement : null,
            icon: Icon(Icons.add, size: iconSize),
            color: AppConstants.posGreenDark,
            disabledColor: AppConstants.posTextLight,
            constraints: BoxConstraints(minWidth: btnWidth, minHeight: btnHeight),
            padding: EdgeInsets.zero,
            tooltip: 'Increase quantity',
          ),
        ],
      ),
    );
  }
}

class ApplyCouponDialog extends StatefulWidget {
  final double subtotal;
  final int totalQuantity;
  final String normalDiscountType;
  final double normalDiscountValue;
  final double normalDiscountAmount;
  final double taxPercentage;
  final TaxGroupModel? taxGroup;
  final List<OrderPricingItem>? items;
  final CouponModel? currentlyAppliedCoupon;
  final List<AppliedCouponEntry> initialCoupons;
  final bool singleSelectMode;
  final VoidCallback? onRemoveCoupon;

  const ApplyCouponDialog({
    super.key,
    required this.subtotal,
    required this.totalQuantity,
    required this.normalDiscountType,
    required this.normalDiscountValue,
    required this.normalDiscountAmount,
    required this.taxPercentage,
    this.taxGroup,
    this.items,
    this.currentlyAppliedCoupon,
    this.initialCoupons = const [],
    this.singleSelectMode = true,
    this.onRemoveCoupon,
  });

  @override
  State<ApplyCouponDialog> createState() => _ApplyCouponDialogState();
}

class _ApplyCouponDialogState extends State<ApplyCouponDialog> {
  final TextEditingController _codeCtrl = TextEditingController();
  final FocusNode _codeFocusNode = FocusNode();
  final ScrollController _dialogScrollCtrl = ScrollController();

  bool _isLoadingList = true;
  bool _isApplying = false;
  String? _loadError;
  List<CouponModel> _availableCoupons = [];
  late List<AppliedCouponEntry> _selectedCoupons;

  double get _totalCouponsDiscount => OrderPricing.round2(
        _selectedCoupons.fold<double>(
          0.0,
          (sum, e) => sum + e.totalDiscountForSubtotal(widget.subtotal),
        ),
      );

  double get _remainingEligible => OrderPricing.round2(
        (widget.subtotal - widget.normalDiscountAmount - _totalCouponsDiscount)
            .clamp(0.0, double.infinity),
      );

  @override
  void initState() {
    super.initState();
    if (widget.initialCoupons.isNotEmpty) {
      _selectedCoupons = List<AppliedCouponEntry>.from(widget.initialCoupons);
    } else if (widget.currentlyAppliedCoupon != null) {
      _selectedCoupons = [
        AppliedCouponEntry(coupon: widget.currentlyAppliedCoupon!, quantity: 1),
      ];
    } else {
      _selectedCoupons = [];
    }
    _loadCoupons();
  }

  @override
  void dispose() {
    _codeCtrl.dispose();
    _codeFocusNode.dispose();
    _dialogScrollCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadCoupons() async {
    setState(() {
      _isLoadingList = true;
      _loadError = null;
    });
    final res = await CouponService.instance.fetchAvailableCoupons();
    if (!mounted) return;
    if (!res.success) {
      ApiErrorToaster.showIfStandardFailure(context, message: res.message);
    }
    setState(() {
      _isLoadingList = false;
      if (res.success) {
        _availableCoupons = res.coupons;
      } else {
        _loadError = ApiErrorHelper.sanitizeFailureMessage(res.message);
      }
    });
  }

  AppliedCouponEntry? _findSelectedEntry(CouponModel coupon) {
    final k = AppliedCouponEntry.keyForCoupon(coupon);
    for (final e in _selectedCoupons) {
      if (e.uniqueKey == k) return e;
    }
    return null;
  }

  AppliedCouponEntry? _findSelectedByCode(String normalizedCode) {
    for (final e in _selectedCoupons) {
      if (CouponModel.normalizeCouponCode(e.couponCode) == normalizedCode) {
        return e;
      }
    }
    return null;
  }

  Future<void> _attemptApply({
    CouponModel? selectedCoupon,
    String? manualCode,
    int? targetQuantity,
    BuildContext? validationDialogContext,
  }) async {
    if (_isApplying) return;
    final popupContext = validationDialogContext ?? context;

    final normalizedManual = manualCode != null
        ? CouponModel.normalizeCouponCode(manualCode)
        : '';

    if (selectedCoupon == null && normalizedManual.isEmpty) {
      await showCouponValidationPopup(
        popupContext,
        title: 'Coupon Code Required',
        message: 'Please enter a coupon code or select an available coupon.',
      );
      return;
    }

    if (widget.singleSelectMode && selectedCoupon != null && _isSameCoupon(selectedCoupon)) {
      return;
    }

    if (widget.singleSelectMode &&
        selectedCoupon == null &&
        widget.currentlyAppliedCoupon != null &&
        CouponModel.normalizeCouponCode(
              widget.currentlyAppliedCoupon!.couponCode,
            ) ==
            normalizedManual &&
        normalizedManual.isNotEmpty) {
      await showCouponValidationPopup(
        popupContext,
        title: 'Coupon Already Applied',
        message:
            'Coupon "${widget.currentlyAppliedCoupon!.couponName}" (${widget.currentlyAppliedCoupon!.couponCode}) is already applied to this cart.',
      );
      return;
    }

    // Determine target quantity & list of OTHER selected coupons in multi-coupon mode
    final AppliedCouponEntry? existingSelected = selectedCoupon != null
        ? _findSelectedEntry(selectedCoupon)
        : _findSelectedByCode(normalizedManual);
    final int desiredQty = targetQuantity ??
        (widget.singleSelectMode
            ? 1
            : (existingSelected != null ? existingSelected.quantity + 1 : 1));
    final List<AppliedCouponEntry> otherSelected = widget.singleSelectMode
        ? const []
        : (existingSelected == null
            ? _selectedCoupons
            : _selectedCoupons
                .where((e) => e.uniqueKey != existingSelected.uniqueKey)
                .toList());

    // Check if manual entry matches an available loaded coupon so we can give
    // immediate local feedback before hitting the server.
    CouponModel? localCandidate = selectedCoupon ?? existingSelected?.coupon;
    if (localCandidate == null && normalizedManual.isNotEmpty) {
      for (final c in _availableCoupons) {
        if (CouponModel.normalizeCouponCode(c.couponCode) ==
            normalizedManual) {
          localCandidate = c;
          break;
        }
      }
    }

    if (localCandidate != null) {
      final localCheck = OrderPricing.validateCouponLocally(
        coupon: localCandidate,
        enteredCode: selectedCoupon == null ? normalizedManual : null,
        subtotal: widget.subtotal,
        totalQuantity: widget.totalQuantity,
        normalDiscountType: widget.normalDiscountType,
        normalDiscountValue: widget.normalDiscountValue,
        normalDiscountAmountOverride: widget.normalDiscountAmount,
        existingCoupons: otherSelected,
        targetQuantity: desiredQty,
        taxPercentage: widget.taxPercentage,
        taxGroup: widget.taxGroup,
        items: widget.items,
      );
      if (!localCheck.ok) {
        await showCouponValidationPopup(
          popupContext,
          title: localCheck.title,
          message: localCheck.message,
        );
        return;
      }
    }

    setState(() => _isApplying = true);
    final serverRes = await CouponService.instance.validateCoupon(
      couponCode: selectedCoupon?.couponCode ??
          existingSelected?.couponCode ??
          normalizedManual,
      couponId: selectedCoupon?.id ?? existingSelected?.id,
      quantity: desiredQty,
      existingCoupons: otherSelected,
      subtotal: widget.subtotal,
      totalQuantity: widget.totalQuantity,
      normalDiscountType: widget.normalDiscountType,
      normalDiscountValue: widget.normalDiscountValue,
      normalDiscountAmount: widget.normalDiscountAmount,
      taxPercentage: widget.taxPercentage,
      taxGroup: widget.taxGroup,
      items: widget.items,
    );
    if (!mounted) return;
    setState(() => _isApplying = false);

    if (serverRes.ok && serverRes.coupon != null) {
      if (widget.singleSelectMode) {
        Navigator.of(context).pop(serverRes.coupon);
      } else {
        setState(() {
          _selectedCoupons = AppliedCouponEntry.setQuantity(
            _selectedCoupons,
            serverRes.coupon!,
            desiredQty,
          );
          if (selectedCoupon == null && manualCode != null) {
            _codeCtrl.clear();
          }
        });
      }
    } else {
      if (!ApiErrorToaster.showIfStandardFailure(
        context,
        message: serverRes.message,
      )) {
        await showCouponValidationPopup(
          popupContext.mounted ? popupContext : context,
          title: serverRes.title,
          message: serverRes.message,
        );
      }
    }
  }

  void _decrementOrRemoveEntry(AppliedCouponEntry entry) {
    if (_isApplying) return;
    setState(() {
      _selectedCoupons = AppliedCouponEntry.setQuantity(
        _selectedCoupons,
        entry.coupon,
        entry.quantity - 1,
      );
    });
  }

  void _removeEntryCompletely(AppliedCouponEntry entry) {
    if (_isApplying) return;
    setState(() {
      _selectedCoupons = _selectedCoupons
          .where((e) => e.uniqueKey != entry.uniqueKey)
          .toList();
    });
  }

  bool _isSameCoupon(CouponModel coupon) {
    final applied = widget.currentlyAppliedCoupon;
    if (applied == null) return false;
    if (applied.id > 0 && coupon.id > 0 && applied.id == coupon.id) {
      return true;
    }
    final appliedCode = CouponModel.normalizeCouponCode(applied.couponCode);
    final candidateCode = CouponModel.normalizeCouponCode(coupon.couponCode);
    return appliedCode.isNotEmpty && appliedCode == candidateCode;
  }

  void _handleRemoveCurrentCoupon() {
    if (_isApplying) return;
    if (widget.singleSelectMode) {
      widget.onRemoveCoupon?.call();
      Navigator.of(context).pop();
    } else {
      setState(() => _selectedCoupons = []);
    }
  }

  void _handleConfirmMultiCoupons() {
    if (_isApplying) return;
    Navigator.of(context).pop(List<AppliedCouponEntry>.from(_selectedCoupons));
  }

  @override
  Widget build(BuildContext context) {
    final applied = widget.currentlyAppliedCoupon;
    final hasApplied = widget.singleSelectMode
        ? applied != null
        : _selectedCoupons.isNotEmpty;
    final totalSelectedCount = _selectedCoupons.fold<int>(0, (s, e) => s + e.quantity);

    return Dialog(
      backgroundColor: Colors.white,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: 680,
          maxHeight: hasApplied ? 720 : 620,
        ),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final isCompactHeight = constraints.maxHeight < 500;
            final availableInnerHeight =
                (constraints.maxHeight - 32).clamp(0.0, double.infinity);
            // Reserve space for the pinned footer (divider + spacing + buttons)
            // so Clear All / Cancel / Done always stay visible on screen.
            const footerReserveHeight = 64.0;
            final scrollAreaHeight =
                (availableInnerHeight - footerReserveHeight)
                    .clamp(0.0, double.infinity);
            final headerAndFormEstimate = hasApplied ? 276.0 : 212.0;
            final listHeight = isCompactHeight
                ? 180.0
                : (scrollAreaHeight - headerAndFormEstimate)
                    .clamp(150.0, 420.0);

            // Keep one stable SingleChildScrollView -> Column -> TextField tree
            // across height changes so opening the soft keyboard never unmounts
            // the TextField and immediately dismisses the keyboard. The footer
            // stays pinned outside the scroll view so action buttons are never
            // clipped or pushed off-screen.
            return Padding(
              padding: const EdgeInsets.fromLTRB(20, 18, 20, 14),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Flexible(
                    child: SingleChildScrollView(
                      controller: _dialogScrollCtrl,
                      keyboardDismissBehavior:
                          ScrollViewKeyboardDismissBehavior.manual,
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          // Header
                          Row(
                      children: [
                        Container(
                          width: 40,
                          height: 40,
                          decoration: BoxDecoration(
                            color: AppConstants.posGreenLight,
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: const Icon(
                            Icons.confirmation_number_outlined,
                            color: AppConstants.posGreen,
                            size: 22,
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                widget.singleSelectMode
                                    ? (hasApplied
                                        ? 'Change Coupon'
                                        : 'Apply Coupon')
                                    : (hasApplied
                                        ? 'Manage Coupons ($totalSelectedCount)'
                                        : 'Apply Coupons'),
                                style: GoogleFonts.inter(
                                  fontSize: 17.5,
                                  fontWeight: FontWeight.w800,
                                  color: AppConstants.posTextDark,
                                ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                              ),
                              Text(
                                widget.singleSelectMode
                                    ? (hasApplied
                                        ? 'Select a different coupon, enter a new code, or remove the active coupon'
                                        : 'Select an available coupon or enter a coupon code below')
                                    : 'Add multiple coupons or increase quantity of the same coupon, then tap Done',
                                style: GoogleFonts.inter(
                                  fontSize: 12,
                                  color: AppConstants.posTextMedium,
                                ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                              ),
                            ],
                          ),
                        ),
                        IconButton(
                          onPressed: _isApplying
                              ? null
                              : () => Navigator.of(context).pop(),
                          icon: const Icon(
                            Icons.close_rounded,
                            color: AppConstants.posTextLight,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),

                    // Cart Eligibility Banner
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 9,
                      ),
                      decoration: BoxDecoration(
                        color: const Color(0xFFF9FAFB),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: const Color(0xFFE5E7EB)),
                      ),
                      child: Wrap(
                        spacing: 14,
                        runSpacing: 6,
                        children: [
                          _metricPill(
                            'Cart Subtotal',
                            formatCurrency(widget.subtotal),
                            AppConstants.posTextDark,
                          ),
                          _metricPill(
                            'Items',
                            '${widget.totalQuantity}',
                            AppConstants.posTextDark,
                          ),
                          if (widget.normalDiscountAmount > 0)
                            _metricPill(
                              'Normal Discount',
                              '-${formatCurrency(widget.normalDiscountAmount)}',
                              AppConstants.posRed,
                            ),
                          _metricPill(
                            'Remaining Eligible',
                            formatCurrency(_remainingEligible),
                            AppConstants.posGreenDark,
                          ),
                        ],
                      ),
                    ),

                    if (widget.singleSelectMode && applied != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 10),
                        child: _buildCurrentlyAppliedBanner(applied),
                      )
                    else if (!widget.singleSelectMode &&
                        _selectedCoupons.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 10),
                        child:
                            _buildSelectedCouponsSummaryRow(totalSelectedCount),
                      )
                    else
                      const SizedBox.shrink(),
                    const SizedBox(height: 12),

                    // Manual Code Entry
                    Row(
                      key: const ValueKey('apply_coupon_manual_code_row'),
                      children: [
                        Expanded(
                          child: TextField(
                            controller: _codeCtrl,
                            focusNode: _codeFocusNode,
                            textCapitalization: TextCapitalization.characters,
                            enabled: !_isApplying,
                            cursorColor: AppConstants.posGreen,
                            scrollPadding: const EdgeInsets.only(bottom: 24),
                            onSubmitted: (val) =>
                                _attemptApply(manualCode: val),
                            style: GoogleFonts.inter(
                              fontSize: 14,
                              fontWeight: FontWeight.w700,
                              letterSpacing: 0.8,
                              color: AppConstants.posTextDark,
                            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                            decoration: InputDecoration(
                              hintText: 'Enter coupon code (e.g., DIWALI20)',
                              hintStyle: GoogleFonts.inter(
                                fontSize: 13,
                                fontWeight: FontWeight.w400,
                                color: AppConstants.posTextLight,
                                letterSpacing: 0,
                              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                              prefixIcon: const Icon(
                                Icons.qr_code_2_rounded,
                                color: AppConstants.posTextMedium,
                                size: 20,
                              ),
                              filled: true,
                              fillColor: const Color(0xFFF9FAFB),
                              contentPadding: const EdgeInsets.symmetric(
                                horizontal: 12,
                                vertical: 12,
                              ),
                              border: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(10),
                                borderSide: const BorderSide(
                                  color: Color(0xFFE5E7EB),
                                ),
                              ),
                              enabledBorder: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(10),
                                borderSide: const BorderSide(
                                  color: Color(0xFFE5E7EB),
                                ),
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
                        ),
                        const SizedBox(width: 10),
                        SizedBox(
                          height: 46,
                          child: ElevatedButton(
                            onPressed: _isApplying
                                ? null
                                : () =>
                                    _attemptApply(manualCode: _codeCtrl.text),
                            style: ElevatedButton.styleFrom(
                              backgroundColor: AppConstants.posGreen,
                              foregroundColor: Colors.white,
                              disabledBackgroundColor:
                                  AppConstants.posGreen.withValues(alpha: 0.6),
                              disabledForegroundColor: Colors.white,
                              elevation: 0,
                              padding:
                                  const EdgeInsets.symmetric(horizontal: 20),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(10),
                              ),
                            ),
                            child: _isApplying
                                ? const SizedBox(
                                    width: 18,
                                    height: 18,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                      color: Colors.white,
                                    ),
                                  )
                                : Text(
                                    'Apply Code',
                                    style: GoogleFonts.inter(
                                      fontWeight: FontWeight.w700,
                                      fontSize: 13.5,
                                    ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                  ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),

                    // Available Coupons Header
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            'Available Coupons (${_availableCoupons.length})',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: GoogleFonts.inter(
                              fontSize: 13,
                              fontWeight: FontWeight.w700,
                              color: AppConstants.posTextDark,
                            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                          ),
                        ),
                        const SizedBox(width: 8),
                        TextButton.icon(
                          onPressed: _isLoadingList ? null : _loadCoupons,
                          icon: const Icon(Icons.refresh_rounded, size: 16),
                          label: Text(
                            'Refresh',
                            style: GoogleFonts.inter(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                          ),
                          style: TextButton.styleFrom(
                            foregroundColor: AppConstants.posGreenDark,
                            disabledForegroundColor: AppConstants.posTextLight,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 4,
                            ),
                            minimumSize: Size.zero,
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),

                    // Available Coupons List
                    SizedBox(
                      height: listHeight,
                      child: _buildCouponsBody(),
                    ),
                        ],
                      ),
                    ),
                  ),

                  const SizedBox(height: 10),
                  const Divider(height: 1, color: Color(0xFFE5E7EB)),
                  const SizedBox(height: 10),
                  SizedBox(
                    width: double.infinity,
                    child: Wrap(
                      alignment: WrapAlignment.spaceBetween,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        if (!widget.singleSelectMode &&
                            _selectedCoupons.isNotEmpty)
                          TextButton.icon(
                            onPressed:
                                _isApplying ? null : _handleRemoveCurrentCoupon,
                            icon: const Icon(
                              Icons.delete_sweep_outlined,
                              size: 16,
                            ),
                            label: Text(
                              'Clear All',
                              style: GoogleFonts.inter(
                                fontWeight: FontWeight.w700,
                                color: AppConstants.posRed,
                              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                            ),
                            style: TextButton.styleFrom(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 8,
                              ),
                              minimumSize: Size.zero,
                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            ),
                          )
                        else
                          const SizedBox.shrink(),
                        Wrap(
                          spacing: 8,
                          runSpacing: 6,
                          alignment: WrapAlignment.end,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            TextButton(
                              onPressed: _isApplying
                                  ? null
                                  : () => Navigator.of(context).pop(),
                              style: TextButton.styleFrom(
                                foregroundColor: AppConstants.posTextMedium,
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                  vertical: 8,
                                ),
                                minimumSize: Size.zero,
                                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                              ),
                              child: Text(
                                'Cancel',
                                style: GoogleFonts.inter(
                                  fontWeight: FontWeight.w600,
                                  color: AppConstants.posTextMedium,
                                ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                              ),
                            ),
                            if (!widget.singleSelectMode)
                              ElevatedButton(
                                onPressed: _isApplying
                                    ? null
                                    : _handleConfirmMultiCoupons,
                                style: ElevatedButton.styleFrom(
                                  backgroundColor: AppConstants.posGreen,
                                  foregroundColor: Colors.white,
                                  elevation: 0,
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 20,
                                    vertical: 10,
                                  ),
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(10),
                                  ),
                                ),
                                child: Text(
                                  _selectedCoupons.isEmpty
                                      ? 'Done'
                                      : 'Done ($totalSelectedCount Applied)',
                                  style: GoogleFonts.inter(
                                    fontWeight: FontWeight.w700,
                                    fontSize: 13.5,
                                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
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
          },
        ),
      ),
    );
  }

  Future<void> _openViewCouponsDialog() async {
    if (_isApplying || _selectedCoupons.isEmpty) return;
    await showDialog<void>(
      context: context,
      builder: (_) => _ViewAppliedCouponsDialog(
        subtotal: widget.subtotal,
        initialEntries: List<AppliedCouponEntry>.from(_selectedCoupons),
        onIncrement: (entry, dialogCtx) async {
          await _attemptApply(
            selectedCoupon: entry.coupon,
            targetQuantity: entry.quantity + 1,
            validationDialogContext: dialogCtx,
          );
          return List<AppliedCouponEntry>.from(_selectedCoupons);
        },
        onDecrement: (entry) {
          _decrementOrRemoveEntry(entry);
          return List<AppliedCouponEntry>.from(_selectedCoupons);
        },
        onRemove: (entry) {
          _removeEntryCompletely(entry);
          return List<AppliedCouponEntry>.from(_selectedCoupons);
        },
        onClearAll: () {
          _handleRemoveCurrentCoupon();
          return List<AppliedCouponEntry>.from(_selectedCoupons);
        },
      ),
    );
  }

  Widget _buildSelectedCouponsSummaryRow(int totalSelectedCount) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: AppConstants.posGreenLight,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppConstants.posGreenBorder),
      ),
      child: Wrap(
        spacing: 10,
        runSpacing: 8,
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 32,
                height: 32,
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: AppConstants.posGreenBorder),
                ),
                child: const Icon(
                  Icons.confirmation_number_rounded,
                  size: 17,
                  color: AppConstants.posGreenDark,
                ),
              ),
              const SizedBox(width: 10),
              Flexible(
                child: Text(
                  'Applied Coupons ($totalSelectedCount)',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: GoogleFonts.inter(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w700,
                    color: AppConstants.posGreenDark,
                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                ),
              ),
            ],
          ),
          Wrap(
            spacing: 10,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                '-${formatCurrency(_totalCouponsDiscount)}',
                style: GoogleFonts.inter(
                  fontSize: 14,
                  fontWeight: FontWeight.w800,
                  color: AppConstants.posGreenDark,
                ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
              ),
              OutlinedButton.icon(
                onPressed: _isApplying ? null : _openViewCouponsDialog,
                icon: const Icon(Icons.visibility_outlined, size: 15),
                label: Text(
                  'View Coupons',
                  style: GoogleFonts.inter(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                ),
                style: OutlinedButton.styleFrom(
                  foregroundColor: AppConstants.posGreenDark,
                  backgroundColor: Colors.white,
                  side: const BorderSide(color: AppConstants.posGreen),
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  minimumSize: const Size(0, 34),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(9),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildCurrentlyAppliedBanner(CouponModel applied) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
      decoration: BoxDecoration(
        color: AppConstants.posGreenLight,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: AppConstants.posGreenBorder),
      ),
      child: Row(
        children: [
          const Icon(
            Icons.check_circle_rounded,
            size: 18,
            color: AppConstants.posGreenDark,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Currently Applied: ${applied.couponName} (${applied.couponCode})',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: GoogleFonts.inter(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                    color: AppConstants.posGreenDark,
                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                ),
                Text(
                  '${applied.formattedDiscountValue} OFF • ${applied.gstTimingShortLabel}',
                  style: GoogleFonts.inter(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
                    color: AppConstants.posTextMedium,
                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                ),
              ],
            ),
          ),
          if (widget.onRemoveCoupon != null) ...[
            const SizedBox(width: 8),
            TextButton.icon(
              onPressed: _isApplying ? null : _handleRemoveCurrentCoupon,
              icon: const Icon(Icons.close_rounded, size: 15),
              label: Text(
                'Remove',
                style: GoogleFonts.inter(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
              ),
              style: TextButton.styleFrom(
                foregroundColor: AppConstants.posRed,
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                minimumSize: Size.zero,
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _metricPill(String label, String value, Color valueColor) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Flexible(
          child: Text(
            '$label: ',
            overflow: TextOverflow.ellipsis,
            style: GoogleFonts.inter(
              fontSize: 12,
              color: AppConstants.posTextMedium,
              fontWeight: FontWeight.w500,
            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
          ),
        ),
        Text(
          value,
          style: GoogleFonts.inter(
            fontSize: 12.5,
            color: valueColor,
            fontWeight: FontWeight.w700,
          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
        ),
      ],
    );
  }

  Widget _buildCouponsBody() {
    if (_isLoadingList) {
      return const Center(
        child: CircularProgressIndicator(color: AppConstants.posGreen),
      );
    }

    if (_loadError != null) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(
              Icons.cloud_off_rounded,
              color: AppConstants.posRed,
              size: 36,
            ),
            const SizedBox(height: 8),
            Text(
              _loadError!,
              textAlign: TextAlign.center,
              style: GoogleFonts.inter(
                fontSize: 13,
                color: AppConstants.posTextMedium,
              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
            ),
            const SizedBox(height: 10),
            OutlinedButton.icon(
              onPressed: _loadCoupons,
              icon: const Icon(Icons.refresh_rounded, size: 16),
              label: const Text('Retry'),
              style: OutlinedButton.styleFrom(
                foregroundColor: AppConstants.posGreenDark,
                side: const BorderSide(color: AppConstants.posGreen),
              ),
            ),
          ],
        ),
      );
    }

    if (_availableCoupons.isEmpty) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(
              Icons.confirmation_number_outlined,
              size: 40,
              color: AppConstants.posTextLight,
            ),
            const SizedBox(height: 8),
            Text(
              'No coupons available right now',
              style: GoogleFonts.inter(
                fontSize: 13.5,
                fontWeight: FontWeight.w600,
                color: AppConstants.posTextMedium,
              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
            ),
            const SizedBox(height: 4),
            Text(
              'You can still enter a valid coupon code above.',
              style: GoogleFonts.inter(
                fontSize: 12,
                color: AppConstants.posTextLight,
              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
            ),
          ],
        ),
      );
    }

    return ListView.separated(
      itemCount: _availableCoupons.length,
      separatorBuilder: (_, _) => const SizedBox(height: 8),
      itemBuilder: (_, index) => _buildCouponCard(_availableCoupons[index]),
    );
  }

  Widget _buildCouponCard(CouponModel coupon) {
    final selectedEntry = _findSelectedEntry(coupon);
    final isCurrentlyApplied = widget.singleSelectMode
        ? _isSameCoupon(coupon)
        : selectedEntry != null;
    final otherSelected = selectedEntry == null
        ? _selectedCoupons
        : _selectedCoupons
            .where((e) => e.uniqueKey != selectedEntry.uniqueKey)
            .toList();
    final previewTargetQty =
        widget.singleSelectMode ? 1 : (selectedEntry != null ? selectedEntry.quantity + 1 : 1);

    final localCheck = OrderPricing.validateCouponLocally(
      coupon: coupon,
      subtotal: widget.subtotal,
      totalQuantity: widget.totalQuantity,
      normalDiscountType: widget.normalDiscountType,
      normalDiscountValue: widget.normalDiscountValue,
      normalDiscountAmountOverride: widget.normalDiscountAmount,
      existingCoupons: widget.singleSelectMode ? const [] : otherSelected,
      targetQuantity: previewTargetQty,
      taxPercentage: widget.taxPercentage,
      taxGroup: widget.taxGroup,
      items: widget.items,
    );

    final Color typeBg;
    final Color typeFg;
    switch (coupon.couponType) {
      case 'Voucher':
        typeBg = const Color(0xFFF3E8FF);
        typeFg = const Color(0xFF7C3AED);
        break;
      case 'Promo Code':
        typeBg = const Color(0xFFFFF7ED);
        typeFg = const Color(0xFFD97706);
        break;
      default:
        typeBg = const Color(0xFFEFF6FF);
        typeFg = const Color(0xFF2563EB);
        break;
    }

    return Material(
      color: isCurrentlyApplied ? AppConstants.posGreenLight : Colors.white,
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        onTap: (_isApplying || (widget.singleSelectMode && isCurrentlyApplied))
            ? null
            : () => _attemptApply(selectedCoupon: coupon),
        borderRadius: BorderRadius.circular(12),
        child: Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: isCurrentlyApplied
                  ? AppConstants.posGreen
                  : const Color(0xFFE5E7EB),
              width: isCurrentlyApplied ? 1.5 : 1.0,
            ),
          ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // Name + Code + Type badge
                  Wrap(
                    spacing: 8,
                    runSpacing: 4,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text(
                        coupon.couponName,
                        style: GoogleFonts.inter(
                          fontSize: 14.5,
                          fontWeight: FontWeight.w800,
                          color: AppConstants.posTextDark,
                        ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                      ),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 7,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: const Color(0xFFF3F4F6),
                          borderRadius: BorderRadius.circular(6),
                          border: Border.all(color: const Color(0xFFD1D5DB)),
                        ),
                        child: Text(
                          coupon.couponCode,
                          style: GoogleFonts.inter(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w800,
                            letterSpacing: 0.6,
                            color: AppConstants.posTextDark,
                          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                        ),
                      ),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 7,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: typeBg,
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Text(
                          '${coupon.couponType} • ${coupon.gstTimingShortLabel}',
                          style: GoogleFonts.inter(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            color: typeFg,
                          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),

                  // Discount & conditions
                  Wrap(
                    spacing: 12,
                    runSpacing: 3,
                    children: [
                      Text(
                        'Value: ${coupon.formattedDiscountValue} OFF',
                        style: GoogleFonts.inter(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w700,
                          color: AppConstants.posGreenDark,
                        ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                      ),
                      Text(
                        'Min Purchase: ${formatCurrency(coupon.minPurchaseAmount)}',
                        style: GoogleFonts.inter(
                          fontSize: 12,
                          color: AppConstants.posTextMedium,
                        ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                      ),
                      Text(
                        'Min Qty: ${coupon.minQuantity}',
                        style: GoogleFonts.inter(
                          fontSize: 12,
                          color: AppConstants.posTextMedium,
                        ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                      ),
                      Text(
                        'Left: ${coupon.remainingQuantity}/${coupon.totalQuantity}',
                        style: GoogleFonts.inter(
                          fontSize: 12,
                          color: AppConstants.posTextMedium,
                        ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                      ),
                    ],
                  ),
                  const SizedBox(height: 3),

                  // Validity
                  Text(
                    'Valid: ${coupon.validityPeriodSummary}',
                    style: GoogleFonts.inter(
                      fontSize: 11.5,
                      color: AppConstants.posTextLight,
                    ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                  ),

                  if (!localCheck.ok) ...[
                    const SizedBox(height: 4),
                    Text(
                      localCheck.isExceedsRemainingDiscount
                          ? 'Exceeds remaining eligible amount (${formatCurrency(_remainingEligible)})'
                          : (localCheck.title == 'Coupon Limit Reached'
                              ? localCheck.message
                              : localCheck.title),
                      style: GoogleFonts.inter(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                        color: AppConstants.posRed,
                      ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(width: 10),
            if (widget.singleSelectMode && isCurrentlyApplied)
              ElevatedButton.icon(
                onPressed: null,
                icon: const Icon(Icons.check_circle_rounded, size: 15),
                label: Text(
                  'Applied',
                  style: GoogleFonts.inter(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                ),
                style: ElevatedButton.styleFrom(
                  disabledBackgroundColor: AppConstants.posGreenDark,
                  disabledForegroundColor: Colors.white,
                  elevation: 0,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 10,
                  ),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(9),
                  ),
                ),
              )
            else if (!widget.singleSelectMode && selectedEntry != null)
              _CouponQuantityStepper(
                quantity: selectedEntry.quantity,
                enabled: !_isApplying,
                onDecrement: () => _decrementOrRemoveEntry(selectedEntry),
                onIncrement: () => _attemptApply(
                  selectedCoupon: coupon,
                  targetQuantity: selectedEntry.quantity + 1,
                ),
              )
            else
              ElevatedButton(
                onPressed: _isApplying
                    ? null
                    : () => _attemptApply(selectedCoupon: coupon),
                style: ElevatedButton.styleFrom(
                  backgroundColor: localCheck.ok
                      ? AppConstants.posGreen
                      : const Color(0xFFF3F4F6),
                  foregroundColor:
                      localCheck.ok ? Colors.white : AppConstants.posTextDark,
                  disabledBackgroundColor: const Color(0xFFE5E7EB),
                  disabledForegroundColor: AppConstants.posTextLight,
                  elevation: 0,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 10,
                  ),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(9),
                  ),
                ),
                child: Text(
                  'Apply',
                  style: GoogleFonts.inter(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                ),
              ),
          ],
        ),
      ),
      ),
    );
  }
}

/// Modal popup opened via the `View Coupons` button showing applied coupons in a
/// neat expandable list (up to 6 visible items, with vertical scrollbar beyond 6).
class _ViewAppliedCouponsDialog extends StatefulWidget {
  final double subtotal;
  final List<AppliedCouponEntry> initialEntries;
  final Future<List<AppliedCouponEntry>> Function(
    AppliedCouponEntry entry,
    BuildContext dialogContext,
  ) onIncrement;
  final List<AppliedCouponEntry> Function(AppliedCouponEntry entry) onDecrement;
  final List<AppliedCouponEntry> Function(AppliedCouponEntry entry) onRemove;
  final List<AppliedCouponEntry> Function() onClearAll;

  const _ViewAppliedCouponsDialog({
    required this.subtotal,
    required this.initialEntries,
    required this.onIncrement,
    required this.onDecrement,
    required this.onRemove,
    required this.onClearAll,
  });

  @override
  State<_ViewAppliedCouponsDialog> createState() =>
      _ViewAppliedCouponsDialogState();
}

class _ViewAppliedCouponsDialogState extends State<_ViewAppliedCouponsDialog> {
  final ScrollController _scrollController = ScrollController();
  late List<AppliedCouponEntry> _entries;
  final Set<String> _expandedKeys = <String>{};
  bool _isBusy = false;

  @override
  void initState() {
    super.initState();
    _entries = List<AppliedCouponEntry>.from(widget.initialEntries);
  }

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  int get _totalCount => _entries.fold<int>(0, (sum, e) => sum + e.quantity);

  double get _totalDiscount => OrderPricing.round2(
        _entries.fold<double>(
          0.0,
          (sum, e) => sum + e.totalDiscountForSubtotal(widget.subtotal),
        ),
      );

  Future<void> _handleIncrement(AppliedCouponEntry entry) async {
    if (_isBusy) return;
    setState(() => _isBusy = true);
    final updated = await widget.onIncrement(entry, context);
    if (!mounted) return;
    setState(() {
      _entries = updated;
      _isBusy = false;
    });
  }

  void _handleDecrement(AppliedCouponEntry entry) {
    if (_isBusy) return;
    final updated = widget.onDecrement(entry);
    setState(() {
      _entries = updated;
      if (entry.quantity <= 1) {
        _expandedKeys.remove(entry.uniqueKey);
      }
    });
  }

  void _handleRemove(AppliedCouponEntry entry) {
    if (_isBusy) return;
    final updated = widget.onRemove(entry);
    setState(() {
      _entries = updated;
      _expandedKeys.remove(entry.uniqueKey);
    });
  }

  void _handleClearAll() {
    if (_isBusy) return;
    final updated = widget.onClearAll();
    setState(() {
      _entries = updated;
      _expandedKeys.clear();
    });
  }

  void _toggleExpanded(AppliedCouponEntry entry) {
    setState(() {
      if (_expandedKeys.contains(entry.uniqueKey)) {
        _expandedKeys.remove(entry.uniqueKey);
      } else {
        _expandedKeys.add(entry.uniqueKey);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: Colors.white,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 620, maxHeight: 660),
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Container(
                        width: 38,
                        height: 38,
                        decoration: BoxDecoration(
                          color: AppConstants.posGreenLight,
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: const Icon(
                          Icons.confirmation_number_rounded,
                          color: AppConstants.posGreenDark,
                          size: 20,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Applied Coupons ($_totalCount)',
                              style: GoogleFonts.inter(
                                fontSize: 16.5,
                                fontWeight: FontWeight.w800,
                                color: AppConstants.posTextDark,
                              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                            ),
                            Text(
                              'Discount: before GST · Voucher & Promo Code: after GST',
                              style: GoogleFonts.inter(
                                fontSize: 11.5,
                                color: AppConstants.posTextMedium,
                              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                            ),
                          ],
                        ),
                      ),
                      if (_entries.isNotEmpty) ...[
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 5,
                          ),
                          decoration: BoxDecoration(
                            color: AppConstants.posGreenLight,
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(
                              color: AppConstants.posGreenBorder,
                            ),
                          ),
                          child: Text(
                            '-${formatCurrency(_totalDiscount)}',
                            style: GoogleFonts.inter(
                              fontSize: 13,
                              fontWeight: FontWeight.w800,
                              color: AppConstants.posGreenDark,
                            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                          ),
                        ),
                        const SizedBox(width: 6),
                      ],
                      IconButton(
                        onPressed:
                            _isBusy ? null : () => Navigator.of(context).pop(),
                        icon: const Icon(
                          Icons.close_rounded,
                          color: AppConstants.posTextLight,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  const Divider(height: 1, color: Color(0xFFE5E7EB)),
                  const SizedBox(height: 12),
                  if (_entries.isEmpty)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 28),
                      child: Center(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(
                              Icons.confirmation_number_outlined,
                              size: 36,
                              color: AppConstants.posTextLight,
                            ),
                            const SizedBox(height: 8),
                            Text(
                              'No coupons currently applied',
                              style: GoogleFonts.inter(
                                fontSize: 13.5,
                                fontWeight: FontWeight.w600,
                                color: AppConstants.posTextMedium,
                              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                            ),
                          ],
                        ),
                      ),
                    )
                  else
                    Flexible(
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxHeight: 460),
                        child: Scrollbar(
                          controller: _scrollController,
                          thumbVisibility: true,
                          radius: const Radius.circular(6),
                          child: ListView.separated(
                            controller: _scrollController,
                            shrinkWrap: true,
                            padding: const EdgeInsets.only(right: 6),
                            itemCount: _entries.length,
                            separatorBuilder: (_, _) => const SizedBox(height: 8),
                            itemBuilder: (_, index) {
                              final entry = _entries[index];
                              return _ExpandableAppliedCouponTile(
                                entry: entry,
                                subtotal: widget.subtotal,
                                isExpanded:
                                    _expandedKeys.contains(entry.uniqueKey),
                                enabled: !_isBusy,
                                onToggleExpand: () => _toggleExpanded(entry),
                                onIncrement: () => _handleIncrement(entry),
                                onDecrement: () => _handleDecrement(entry),
                                onRemove: () => _handleRemove(entry),
                              );
                            },
                          ),
                        ),
                      ),
                    ),
                  const SizedBox(height: 14),
                  Row(
                    children: [
                      if (_entries.isNotEmpty)
                        TextButton.icon(
                          onPressed: _isBusy ? null : _handleClearAll,
                          icon: const Icon(Icons.delete_sweep_outlined, size: 16),
                          label: Text(
                            'Clear All',
                            style: GoogleFonts.inter(
                              fontWeight: FontWeight.w700,
                              color: AppConstants.posRed,
                            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                          ),
                        ),
                      const Spacer(),
                      ElevatedButton(
                        onPressed:
                            _isBusy ? null : () => Navigator.of(context).pop(),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: AppConstants.posGreen,
                          foregroundColor: Colors.white,
                          elevation: 0,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 20,
                            vertical: 10,
                          ),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(10),
                          ),
                        ),
                        child: Text(
                          'Close',
                          style: GoogleFonts.inter(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w700,
                          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
      ),
    );
  }
}

class _ExpandableAppliedCouponTile extends StatelessWidget {
  final AppliedCouponEntry entry;
  final double subtotal;
  final bool isExpanded;
  final bool enabled;
  final VoidCallback onToggleExpand;
  final VoidCallback onIncrement;
  final VoidCallback onDecrement;
  final VoidCallback onRemove;

  const _ExpandableAppliedCouponTile({
    required this.entry,
    required this.subtotal,
    required this.isExpanded,
    required this.enabled,
    required this.onToggleExpand,
    required this.onIncrement,
    required this.onDecrement,
    required this.onRemove,
  });

  @override
  Widget build(BuildContext context) {
    final coupon = entry.coupon;
    final unitAmt = entry.unitDiscountForSubtotal(subtotal);
    final totalAmt = entry.totalDiscountForSubtotal(subtotal);
    final isBeforeGst = coupon.isBeforeGst;

    final Color timingBg;
    final Color timingFg;
    final Color timingBorder;
    switch (coupon.couponType) {
      case 'Voucher':
        timingBg = const Color(0xFFF3E8FF);
        timingFg = const Color(0xFF7C3AED);
        timingBorder = const Color(0xFFDDD6FE);
        break;
      case 'Promo Code':
        timingBg = const Color(0xFFFFF7ED);
        timingFg = const Color(0xFFC2410C);
        timingBorder = const Color(0xFFFED7AA);
        break;
      default:
        timingBg = const Color(0xFFEFF6FF);
        timingFg = const Color(0xFF1D4ED8);
        timingBorder = const Color(0xFFBFDBFE);
        break;
    }

    final timingLabel = isBeforeGst
        ? '${coupon.couponType} · Applied Before GST'
        : '${coupon.couponType} · Applied After GST';

    return Container(
      decoration: BoxDecoration(
        color: isExpanded ? const Color(0xFFF8FAFC) : Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: isExpanded ? AppConstants.posGreen : const Color(0xFFE5E7EB),
        ),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          InkWell(
            onTap: onToggleExpand,
            borderRadius: BorderRadius.circular(12),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              child: Row(
                children: [
                  Icon(
                    isExpanded
                        ? Icons.keyboard_arrow_up_rounded
                        : Icons.keyboard_arrow_down_rounded,
                    size: 20,
                    color: AppConstants.posTextMedium,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Wrap(
                          spacing: 6,
                          runSpacing: 4,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            Text(
                              coupon.couponName,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: GoogleFonts.inter(
                                fontSize: 13.5,
                                fontWeight: FontWeight.w700,
                                color: AppConstants.posTextDark,
                              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                            ),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 6,
                                vertical: 1.5,
                              ),
                              decoration: BoxDecoration(
                                color: const Color(0xFFF3F4F6),
                                borderRadius: BorderRadius.circular(5),
                                border: Border.all(
                                  color: const Color(0xFFD1D5DB),
                                ),
                              ),
                              child: Text(
                                coupon.couponCode,
                                style: GoogleFonts.inter(
                                  fontSize: 10.5,
                                  fontWeight: FontWeight.w800,
                                  letterSpacing: 0.5,
                                  color: AppConstants.posTextDark,
                                ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 4),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 7,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: timingBg,
                            borderRadius: BorderRadius.circular(6),
                            border: Border.all(color: timingBorder),
                          ),
                          child: Text(
                            timingLabel,
                            style: GoogleFonts.inter(
                              fontSize: 10.5,
                              fontWeight: FontWeight.w700,
                              color: timingFg,
                            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  _CouponQuantityStepper(
                    quantity: entry.quantity,
                    enabled: enabled,
                    compact: true,
                    onDecrement: onDecrement,
                    onIncrement: onIncrement,
                  ),
                  const SizedBox(width: 10),
                  SizedBox(
                    width: 78,
                    child: Text(
                      '-${formatCurrency(totalAmt)}',
                      textAlign: TextAlign.right,
                      style: GoogleFonts.inter(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w800,
                        color: AppConstants.posRed,
                      ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                    ),
                  ),
                  const SizedBox(width: 4),
                  IconButton(
                    onPressed: enabled ? onRemove : null,
                    icon: const Icon(Icons.delete_outline_rounded, size: 18),
                    color: AppConstants.posRed,
                    disabledColor: AppConstants.posTextLight,
                    constraints:
                        const BoxConstraints(minWidth: 30, minHeight: 30),
                    padding: EdgeInsets.zero,
                    tooltip: 'Remove coupon',
                  ),
                ],
              ),
            ),
          ),
          if (isExpanded)
            Container(
              width: double.infinity,
              margin: const EdgeInsets.fromLTRB(12, 0, 12, 12),
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(9),
                border: Border.all(color: const Color(0xFFE5E7EB)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _detailRow('Coupon Title', coupon.couponName),
                  const SizedBox(height: 4),
                  _detailRow('Coupon Code', coupon.couponCode),
                  const SizedBox(height: 4),
                  _detailRow(
                    'Discount Type',
                    '${coupon.couponType} (${coupon.isPercentage ? 'Percentage · ${coupon.formattedDiscountValue}' : 'Fixed · ${coupon.formattedDiscountValue}'})',
                  ),
                  const SizedBox(height: 4),
                  _detailRow(
                    'GST Application',
                    isBeforeGst
                        ? 'Discount applied before GST'
                        : 'Discount applied after GST',
                    valueColor: timingFg,
                  ),
                  const SizedBox(height: 4),
                  _detailRow(
                    'Discount Amount',
                    '${entry.quantity} × ${formatCurrency(unitAmt)} = -${formatCurrency(totalAmt)}',
                    valueColor: AppConstants.posRed,
                  ),
                  const SizedBox(height: 4),
                  _detailRow(
                    'Conditions',
                    'Min Purchase ${formatCurrency(coupon.minPurchaseAmount)} · Min Qty ${coupon.minQuantity}',
                  ),
                  const SizedBox(height: 4),
                  _detailRow('Validity', coupon.validityPeriodSummary),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _detailRow(String label, String value, {Color? valueColor}) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: 118,
          child: Text(
            label,
            style: GoogleFonts.inter(
              fontSize: 11.5,
              fontWeight: FontWeight.w500,
              color: AppConstants.posTextMedium,
            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            value,
            style: GoogleFonts.inter(
              fontSize: 11.5,
              fontWeight: FontWeight.w700,
              color: valueColor ?? AppConstants.posTextDark,
            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
          ),
        ),
      ],
    );
  }
}
