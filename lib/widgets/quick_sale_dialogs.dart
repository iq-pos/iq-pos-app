import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../constants/app_constants.dart';
import '../services/product_service.dart';
import '../state/product_catalog.dart';
import '../utils/api_error_helper.dart';
import '../utils/currency.dart';
import 'api_error_toaster.dart';
import 'cash_float/register_closed_dialog.dart';
import 'product_sync_required_dialog.dart';
import 'stock_validation_helper.dart';

/// Shows the Quick Sale Place Order popup immediately with a loading indicator.
///
/// Initially displays only a loader inside the popup while the pre-check API runs.
/// Once ready, displays the available options: 'pending' and 'complete'.
/// If the request fails, displays an appropriate error message with Retry and Close.
Future<String?> showQuickSalePlaceOrderDialog({
  required BuildContext context,
  required double grandTotal,
  required Future<void> Function() onPreCheck,
}) {
  return showDialog<String>(
    context: context,
    barrierDismissible: false,
    builder: (_) => QuickSalePlaceOrderDialog(
      grandTotal: grandTotal,
      onPreCheck: onPreCheck,
    ),
  );
}

class QuickSalePlaceOrderDialog extends StatefulWidget {
  final double grandTotal;
  final Future<void> Function() onPreCheck;

  const QuickSalePlaceOrderDialog({
    super.key,
    required this.grandTotal,
    required this.onPreCheck,
  });

  @override
  State<QuickSalePlaceOrderDialog> createState() =>
      _QuickSalePlaceOrderDialogState();
}

class _QuickSalePlaceOrderDialogState extends State<QuickSalePlaceOrderDialog> {
  bool _isLoading = true;
  String? _errorMessage;
  bool _isSyncRequired = false;
  List<int> _pendingProductIds = const [];
  List<int> _pendingModifierIds = const [];
  List<int> _pendingModifierSetIds = const [];
  bool _hasModifierChanges = false;
  bool _isUpdating = false;

  @override
  void initState() {
    super.initState();
    _runCheck();
  }

  Future<void> _handleUpdateProduct() async {
    if (_isUpdating) return;
    setState(() {
      _isUpdating = true;
      _errorMessage = null;
    });

    try {
      final success = await ProductCatalog.instance.syncUpdatedProducts(
        _pendingProductIds,
        modifierIds: _pendingModifierIds,
        modifierSetIds: _pendingModifierSetIds,
        syncModifiersToo: _hasModifierChanges,
      );
      if (!mounted) return;
      if (success) {
        setState(() {
          _isUpdating = false;
          _isSyncRequired = false;
        });
        Navigator.of(context).pop();
        await showProductUpdateSuccessDialog(
          context,
          actionTitle: 'Place Order',
        );
      } else {
        ApiErrorToaster.show(context);
        setState(() {
          _isUpdating = false;
          _errorMessage = ApiErrorHelper.standardErrorMessage;
        });
      }
    } catch (e) {
      if (!mounted) return;
      final err = ApiErrorHelper.fromException(e);
      ApiErrorToaster.showIfStandardFailure(context, result: err);
      setState(() {
        _isUpdating = false;
        _errorMessage = err['message']?.toString();
      });
    }
  }

  Future<void> _runCheck() async {
    setState(() {
      _isLoading = true;
      _errorMessage = null;
      _isSyncRequired = false;
    });

    try {
      await widget.onPreCheck();
      if (!mounted) return;
      setState(() {
        _isLoading = false;
        _errorMessage = null;
      });
    } on RegisterClosedPreCheckException {
      if (!mounted) return;
      final nav = Navigator.of(context);
      final hostCtx = nav.context;
      nav.pop();
      if (hostCtx.mounted) {
        await RegisterClosedDialog.showSetupPrompt(hostCtx);
      }
    } on InsufficientStockPreCheckException catch (e) {
      if (!mounted) return;
      final nav = Navigator.of(context);
      final hostCtx = nav.context;
      nav.pop();
      if (hostCtx.mounted) {
        await showOutOfStockDialog(
          hostCtx,
          message: e.message,
          insufficientItems: e.insufficientItems,
        );
      }
    } on ProductSyncRequiredException catch (e) {
      if (!mounted) return;
      setState(() {
        _isLoading = false;
        _isSyncRequired = true;
        _pendingProductIds = e.pendingProductIds;
        _pendingModifierIds = e.pendingModifierIds;
        _pendingModifierSetIds = e.pendingModifierSetIds;
        _hasModifierChanges = e.hasModifierUpdates;
        _errorMessage = e.message;
      });
    } catch (err) {
      if (!mounted) return;
      final msg = err.toString().replaceFirst(RegExp(r'^Exception:\s*'), '');
      final isSync = msg.toLowerCase().contains('out of sync') ||
          msg.toLowerCase().contains('updated in the admin panel');
      final sanitized = isSync
          ? msg
          : ApiErrorHelper.sanitizeFailureMessage(msg);
      if (!isSync) {
        ApiErrorToaster.showIfStandardFailure(context, message: sanitized);
      }
      setState(() {
        _isLoading = false;
        _isSyncRequired = isSync;
        _errorMessage = sanitized;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: Colors.white,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
      ),
      insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
      child: ConstrainedBox(
        constraints: const BoxConstraints(
          minWidth: 320,
          maxWidth: 380,
        ),
        child: _buildContent(),
      ),
    );
  }

  Widget _buildContent() {
    if (_isLoading) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 48),
        child: Center(
          child: SizedBox(
            width: 36,
            height: 36,
            child: CircularProgressIndicator(
              strokeWidth: 3,
              color: AppConstants.posGreen,
            ),
          ),
        ),
      );
    }

    if (_errorMessage != null) {
      final isStandard = ApiErrorHelper.shouldShowStandardError(_errorMessage);
      return Padding(
        padding: const EdgeInsets.all(22),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: isStandard ? const Color(0xFFFEF3C7) : AppConstants.posRedLight,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Icon(
                    isStandard ? Icons.wifi_off_rounded : Icons.error_outline_rounded,
                    color: isStandard ? const Color(0xFFD97706) : AppConstants.posRed,
                    size: 22,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    isStandard ? 'Connection Error' : 'Place Order',
                    style: GoogleFonts.inter(
                      fontWeight: FontWeight.w700,
                      fontSize: 16,
                      color: isStandard ? const Color(0xFFD97706) : AppConstants.posRed,
                    ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            Text(
              _errorMessage!,
              style: GoogleFonts.inter(
                fontSize: 13.5,
                fontWeight: FontWeight.w600,
                color: isStandard ? const Color(0xFF92400E) : AppConstants.posRed,
              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
            ),
            if (!isStandard) ...[
              const SizedBox(height: 6),
              Text(
                'Could not proceed with placing order. Tap Retry to try again.',
                style: GoogleFonts.inter(
                  fontSize: 12,
                  color: AppConstants.posTextMedium,
                ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
              ),
            ],
            const SizedBox(height: 20),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                TextButton(
                  onPressed: () => Navigator.pop(context, null),
                  style: TextButton.styleFrom(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
                    minimumSize: Size.zero,
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  child: Text(
                    'Close',
                    style: GoogleFonts.inter(
                      color: AppConstants.posTextMedium,
                      fontWeight: FontWeight.w600,
                    ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                  ),
                ),
                const SizedBox(width: 8),
                ElevatedButton(
                  onPressed: _isUpdating
                      ? null
                      : (_isSyncRequired ? _handleUpdateProduct : _runCheck),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppConstants.posGreen,
                    foregroundColor: Colors.white,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                    elevation: 0,
                  ),
                  child: _isUpdating
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: Colors.white,
                          ),
                        )
                      : Text(
                          _isSyncRequired ? 'Update Product' : 'Retry',
                          style: GoogleFonts.inter(
                            color: Colors.white,
                            fontWeight: FontWeight.w600,
                          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                        ),
                ),
              ],
            ),
          ],
        ),
      );
    }

    // Options Content
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 18, 20, 16),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  color: AppConstants.posGreenLight,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: const Icon(
                  Icons.receipt_long_rounded,
                  color: AppConstants.posGreen,
                  size: 20,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  'Place Order',
                  style: GoogleFonts.inter(
                    fontWeight: FontWeight.w700,
                    fontSize: 16,
                    color: AppConstants.posTextDark,
                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                ),
              ),
              Text(
                formatCurrency(widget.grandTotal),
                style: GoogleFonts.inter(
                  fontWeight: FontWeight.w800,
                  fontSize: 15,
                  color: AppConstants.posGreenDark,
                ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
              ),
            ],
          ),
          const SizedBox(height: 14),

          // Option: Pending Order
          InkWell(
            onTap: () => Navigator.pop(context, 'pending'),
            borderRadius: BorderRadius.circular(10),
            child: Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 12),
              decoration: BoxDecoration(
                color: const Color(0xFFEFF6FF),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(
                  color: const Color(0xFF3B82F6).withValues(alpha: 0.3),
                ),
              ),
              child: Row(
                children: [
                  const Icon(
                    Icons.pending_actions_rounded,
                    color: Color(0xFF3B82F6),
                    size: 20,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Pending Order',
                          style: GoogleFonts.inter(
                            fontWeight: FontWeight.w700,
                            fontSize: 13.5,
                            color: const Color(0xFF1D4ED8),
                          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                        ),
                        Text(
                          'Save only — no receipt printed.',
                          style: GoogleFonts.inter(
                            fontSize: 11.5,
                            color: AppConstants.posTextMedium,
                          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 10),

          // Option: Complete Order
          InkWell(
            onTap: () => Navigator.pop(context, 'complete'),
            borderRadius: BorderRadius.circular(10),
            child: Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 12),
              decoration: BoxDecoration(
                color: AppConstants.posGreen,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Row(
                children: [
                  const Icon(
                    Icons.check_circle_rounded,
                    color: Colors.white,
                    size: 20,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Complete Order',
                          style: GoogleFonts.inter(
                            fontWeight: FontWeight.w700,
                            fontSize: 13.5,
                            color: Colors.white,
                          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                        ),
                        Text(
                          'Complete and print the receipt.',
                          style: GoogleFonts.inter(
                            fontSize: 11.5,
                            color: Colors.white70,
                          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),

          const SizedBox(height: 14),
          Align(
            alignment: Alignment.centerRight,
            child: TextButton(
              onPressed: () => Navigator.pop(context, null),
              style: TextButton.styleFrom(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                minimumSize: Size.zero,
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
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
          ),
        ],
      ),
    );
  }
}

/// Shows the Order Saved as Pending popup immediately with a loading indicator.
///
/// Initially displays only a loader inside the popup while the pending order API runs.
/// Once the response is received, displays the pending order confirmation details.
/// If the request fails, displays an appropriate error message with Close and Retry.
Future<Map<String, dynamic>?> showQuickSalePendingOrderDialog({
  required BuildContext context,
  required double initialGrandTotal,
  required Future<Map<String, dynamic>> Function() onSavePending,
  required VoidCallback onFinish,
}) {
  return showDialog<Map<String, dynamic>>(
    context: context,
    barrierDismissible: false,
    builder: (_) => QuickSalePendingOrderDialog(
      initialGrandTotal: initialGrandTotal,
      onSavePending: onSavePending,
      onFinish: onFinish,
    ),
  );
}

class QuickSalePendingOrderDialog extends StatefulWidget {
  final double initialGrandTotal;
  final Future<Map<String, dynamic>> Function() onSavePending;
  final VoidCallback onFinish;

  const QuickSalePendingOrderDialog({
    super.key,
    required this.initialGrandTotal,
    required this.onSavePending,
    required this.onFinish,
  });

  @override
  State<QuickSalePendingOrderDialog> createState() =>
      _QuickSalePendingOrderDialogState();
}

class _QuickSalePendingOrderDialogState
    extends State<QuickSalePendingOrderDialog> {
  bool _isLoading = true;
  String? _errorMessage;
  String? _orderNum;
  double? _savedTotal;
  bool _isSyncRequired = false;
  List<int> _pendingProductIds = const [];
  List<int> _pendingModifierIds = const [];
  List<int> _pendingModifierSetIds = const [];
  bool _hasModifierChanges = false;
  bool _isUpdating = false;

  @override
  void initState() {
    super.initState();
    _runPendingSave();
  }

  Future<void> _handleUpdateProduct() async {
    if (_isUpdating) return;
    setState(() {
      _isUpdating = true;
      _errorMessage = null;
    });

    try {
      final success = await ProductCatalog.instance.syncUpdatedProducts(
        _pendingProductIds,
        modifierIds: _pendingModifierIds,
        modifierSetIds: _pendingModifierSetIds,
        syncModifiersToo: _hasModifierChanges,
      );
      if (!mounted) return;
      if (success) {
        setState(() {
          _isUpdating = false;
          _isSyncRequired = false;
        });
        await _runPendingSave();
      } else {
        ApiErrorToaster.show(context);
        setState(() {
          _isUpdating = false;
          _errorMessage = ApiErrorHelper.standardErrorMessage;
        });
      }
    } catch (e) {
      if (!mounted) return;
      final err = ApiErrorHelper.fromException(e);
      ApiErrorToaster.showIfStandardFailure(context, result: err);
      setState(() {
        _isUpdating = false;
        _errorMessage = err['message']?.toString();
      });
    }
  }

  Future<void> _runPendingSave() async {
    setState(() {
      _isLoading = true;
      _errorMessage = null;
      _isSyncRequired = false;
    });

    try {
      final res = await widget.onSavePending();
      if (!mounted) return;

      if (res['success'] == true) {
        setState(() {
          _isLoading = false;
          _orderNum = res['order_number'] as String? ?? 'ORD-0000';
          _savedTotal = res['grand_total'] != null
              ? AppConstants.parseDouble(res['grand_total'])
              : widget.initialGrandTotal;
        });
      } else {
        final errorCode = res['error_code']?.toString() ?? '';
        if (errorCode.isNotEmpty &&
            (errorCode.startsWith('COUPON_') ||
                errorCode == 'EXCEEDS_REMAINING_AFTER_DISCOUNT' ||
                errorCode == 'MIN_PURCHASE_NOT_MET' ||
                errorCode == 'MIN_QUANTITY_NOT_MET')) {
          Navigator.of(context).pop(res);
          return;
        }
        final syncEx = ProductSyncRequiredException.tryFromResponseMap(res);
        if (syncEx != null) {
          setState(() {
            _isLoading = false;
            _isSyncRequired = true;
            _pendingProductIds = syncEx.pendingProductIds;
            _pendingModifierIds = syncEx.pendingModifierIds;
            _pendingModifierSetIds = syncEx.pendingModifierSetIds;
            _hasModifierChanges = syncEx.hasModifierUpdates;
            _errorMessage = syncEx.message;
          });
          return;
        }
        final msg = res['message']?.toString() ?? '';
        final sanitized = ApiErrorHelper.sanitizeFailureMessage(msg);
        ApiErrorToaster.showIfStandardFailure(context, result: res);
        setState(() {
          _isLoading = false;
          _isSyncRequired = false;
          _errorMessage = sanitized;
        });
      }
    } on RegisterClosedPreCheckException {
      if (!mounted) return;
      final nav = Navigator.of(context);
      final hostCtx = nav.context;
      nav.pop();
      if (hostCtx.mounted) {
        await RegisterClosedDialog.showSetupPrompt(hostCtx);
      }
    } on InsufficientStockPreCheckException catch (e) {
      if (!mounted) return;
      final nav = Navigator.of(context);
      final hostCtx = nav.context;
      nav.pop();
      if (hostCtx.mounted) {
        await showOutOfStockDialog(
          hostCtx,
          message: e.message,
          insufficientItems: e.insufficientItems,
        );
      }
    } on ProductSyncRequiredException catch (e) {
      if (!mounted) return;
      setState(() {
        _isLoading = false;
        _isSyncRequired = true;
        _pendingProductIds = e.pendingProductIds;
        _pendingModifierIds = e.pendingModifierIds;
        _pendingModifierSetIds = e.pendingModifierSetIds;
        _hasModifierChanges = e.hasModifierUpdates;
        _errorMessage = e.message;
      });
    } catch (err) {
      if (!mounted) return;
      final msg = err.toString().replaceFirst(RegExp(r'^Exception:\s*'), '');
      final isSync = msg.toLowerCase().contains('out of sync') ||
          msg.toLowerCase().contains('updated in the admin panel');
      final sanitized = isSync
          ? msg
          : ApiErrorHelper.sanitizeFailureMessage(msg);
      if (!isSync) {
        ApiErrorToaster.showIfStandardFailure(context, message: sanitized);
      }
      setState(() {
        _isLoading = false;
        _isSyncRequired = isSync;
        _errorMessage = sanitized;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: Colors.white,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
      ),
      insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
      child: ConstrainedBox(
        constraints: const BoxConstraints(
          minWidth: 340,
          maxWidth: 390,
          minHeight: 250,
          maxHeight: 340,
        ),
        child: _buildContent(),
      ),
    );
  }

  Widget _buildContent() {
    if (_isLoading) {
      return const Center(
        child: SizedBox(
          width: 38,
          height: 38,
          child: CircularProgressIndicator(
            strokeWidth: 3,
            color: AppConstants.posGreen,
          ),
        ),
      );
    }

    if (_errorMessage != null) {
      final isStandard = ApiErrorHelper.shouldShowStandardError(_errorMessage);
      return Padding(
        padding: const EdgeInsets.all(22),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: isStandard ? const Color(0xFFFEF3C7) : AppConstants.posRedLight,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Icon(
                    isStandard ? Icons.wifi_off_rounded : Icons.error_outline_rounded,
                    color: isStandard ? const Color(0xFFD97706) : AppConstants.posRed,
                    size: 22,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    isStandard ? 'Connection Error' : 'Pending Order Error',
                    style: GoogleFonts.inter(
                      fontWeight: FontWeight.w700,
                      fontSize: 16,
                      color: isStandard ? const Color(0xFFD97706) : AppConstants.posRed,
                    ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            Text(
              _errorMessage!,
              style: GoogleFonts.inter(
                fontSize: 13.5,
                fontWeight: FontWeight.w600,
                color: isStandard ? const Color(0xFF92400E) : AppConstants.posRed,
              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
            ),
            if (!isStandard) ...[
              const SizedBox(height: 6),
              Text(
                'Could not save order as pending. Tap Retry to try again.',
                style: GoogleFonts.inter(
                  fontSize: 12,
                  color: AppConstants.posTextMedium,
                ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
              ),
            ],
            const SizedBox(height: 20),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                TextButton(
                  onPressed: () => Navigator.pop(context),
                  style: TextButton.styleFrom(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
                    minimumSize: Size.zero,
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  child: Text(
                    'Close',
                    style: GoogleFonts.inter(
                      color: AppConstants.posTextMedium,
                      fontWeight: FontWeight.w600,
                    ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                  ),
                ),
                const SizedBox(width: 8),
                ElevatedButton(
                  onPressed: _isUpdating
                      ? null
                      : (_isSyncRequired ? _handleUpdateProduct : _runPendingSave),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppConstants.posGreen,
                    foregroundColor: Colors.white,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                    elevation: 0,
                  ),
                  child: _isUpdating
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: Colors.white,
                          ),
                        )
                      : Text(
                          _isSyncRequired ? 'Update Product' : 'Retry',
                          style: GoogleFonts.inter(
                            color: Colors.white,
                            fontWeight: FontWeight.w600,
                          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                        ),
                ),
              ],
            ),
          ],
        ),
      );
    }

    // Success State
    return Padding(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: AppConstants.posGreenLight,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: const Icon(
                  Icons.check_circle_rounded,
                  color: AppConstants.posGreen,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  'Order Saved as Pending',
                  style: GoogleFonts.inter(
                    fontWeight: FontWeight.w700,
                    fontSize: 16,
                    color: AppConstants.posTextDark,
                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Text(
            'Order Number: ${_orderNum ?? "ORD-0000"}',
            style: GoogleFonts.inter(
              fontWeight: FontWeight.w700,
              fontSize: 15,
              color: Colors.black,
            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
          ),
          const SizedBox(height: 4),
          Text(
            'Type: Quick Sale  •  Status: Pending',
            style: GoogleFonts.inter(
              fontSize: 13,
              fontWeight: FontWeight.w500,
              color: Colors.black87,
            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
          ),
          const SizedBox(height: 8),
          Text(
            'Grand Total: ${formatCurrency(_savedTotal ?? widget.initialGrandTotal)}',
            style: GoogleFonts.inter(
              color: AppConstants.posGreenDark,
              fontWeight: FontWeight.w800,
              fontSize: 16,
            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
          ),
          const SizedBox(height: 6),
          Text(
            'Order saved as pending. The receipt prints when you complete it from Sales History.',
            style: GoogleFonts.inter(
              color: Colors.black87,
              fontSize: 12.5,
              height: 1.4,
            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
          ),
          const Spacer(),
          Align(
            alignment: Alignment.centerRight,
            child: ElevatedButton(
              onPressed: () {
                Navigator.pop(context);
                widget.onFinish();
              },
              style: ElevatedButton.styleFrom(
                backgroundColor: AppConstants.posGreen,
                foregroundColor: Colors.white,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10),
                ),
                padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
                elevation: 0,
              ),
              child: Text(
                'Done',
                style: GoogleFonts.inter(
                  color: Colors.white,
                  fontWeight: FontWeight.w600,
                ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
