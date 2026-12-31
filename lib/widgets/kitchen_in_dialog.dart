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

/// Shows the Send to Kitchen popup immediately with a loading indicator.
///
/// While the API request is processing, displays only a loader inside the popup.
/// Once the API response is received successfully, displays the Send to Kitchen details
/// inside the same popup without changing its dimensions.
/// If the API request fails, displays "Something went wrong. Please try again."
Future<void> showKitchenInDialog({
  required BuildContext context,
  required String tableName,
  String? floorName,
  required String initialOrderNum,
  required double initialTotal,
  required int itemCount,
  required Future<Map<String, dynamic>> Function() onSendToKitchen,
  required VoidCallback onFinish,
}) {
  return showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) => KitchenInDialog(
      tableName: tableName,
      floorName: floorName,
      initialOrderNum: initialOrderNum,
      initialTotal: initialTotal,
      itemCount: itemCount,
      onSendToKitchen: onSendToKitchen,
      onFinish: onFinish,
    ),
  );
}

class KitchenInDialog extends StatefulWidget {
  final String tableName;
  final String? floorName;
  final String initialOrderNum;
  final double initialTotal;
  final int itemCount;
  final Future<Map<String, dynamic>> Function() onSendToKitchen;
  final VoidCallback onFinish;

  const KitchenInDialog({
    super.key,
    required this.tableName,
    this.floorName,
    required this.initialOrderNum,
    required this.initialTotal,
    required this.itemCount,
    required this.onSendToKitchen,
    required this.onFinish,
  });

  @override
  State<KitchenInDialog> createState() => _KitchenInDialogState();
}

class _KitchenInDialogState extends State<KitchenInDialog> {
  bool _isLoading = true;
  bool _isExecuting = false;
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
    _runKitchenIn();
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
          actionTitle: 'Kitchen In',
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

  Future<void> _runKitchenIn() async {
    if (_isExecuting) return;
    _isExecuting = true;

    setState(() {
      _isLoading = true;
      _errorMessage = null;
      _isSyncRequired = false;
    });

    try {
      final res = await widget.onSendToKitchen();
      if (!mounted) return;

      if (res['success'] == true) {
        setState(() {
          _isLoading = false;
          _orderNum = res['order_number'] as String? ?? widget.initialOrderNum;
          _savedTotal = res['grand_total'] != null
              ? AppConstants.parseDouble(res['grand_total'])
              : widget.initialTotal;
        });
      } else {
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
        } else {
          final msg = res['message']?.toString() ?? '';
          final sanitized = ApiErrorHelper.sanitizeFailureMessage(msg);
          ApiErrorToaster.showIfStandardFailure(context, result: res);
          setState(() {
            _isLoading = false;
            _isSyncRequired = false;
            _errorMessage = sanitized;
          });
        }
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
    } finally {
      _isExecuting = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: Colors.white,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
      ),
      insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
      child: SizedBox(
        width: 360,
        height: 310,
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
            color: Color(0xFFF59E0B),
          ),
        ),
      );
    }

    if (_errorMessage != null) {
      return Padding(
        padding: const EdgeInsets.all(22),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: AppConstants.posRedLight,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: const Icon(
                    Icons.error_outline_rounded,
                    color: AppConstants.posRed,
                    size: 22,
                  ),
                ),
                const SizedBox(width: 12),
                Text(
                  'Send to Kitchen',
                  style: GoogleFonts.inter(
                    fontWeight: FontWeight.w700,
                    fontSize: 16,
                    color: AppConstants.posTextDark,
                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                ),
              ],
            ),
            const SizedBox(height: 24),
            Text(
              _errorMessage!,
              style: GoogleFonts.inter(
                fontSize: 14,
                fontWeight: FontWeight.w600,
                color: AppConstants.posRed,
              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
            ),
            if (!ApiErrorHelper.shouldShowStandardError(_errorMessage)) ...[
              const SizedBox(height: 8),
              Text(
                'Could not send the order to the kitchen. Please check connection and try again.',
                style: GoogleFonts.inter(
                  fontSize: 12,
                  color: AppConstants.posTextMedium,
                ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
              ),
            ],
            const Spacer(),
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
                      : (_isSyncRequired ? _handleUpdateProduct : _runKitchenIn),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: _isSyncRequired
                        ? AppConstants.posGreen
                        : const Color(0xFFF59E0B),
                    foregroundColor: Colors.white,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 8,
                    ),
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

    // Success state - exact Send to Kitchen popup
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
                  color: const Color(0xFFFFF7ED),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: const Icon(
                  Icons.kitchen_rounded,
                  color: Color(0xFFF59E0B),
                  size: 22,
                ),
              ),
              const SizedBox(width: 12),
              Text(
                'Sent to Kitchen!',
                style: GoogleFonts.inter(
                  fontWeight: FontWeight.w700,
                  fontSize: 16,
                  color: AppConstants.posTextDark,
                ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Text(
            'Order: ${_orderNum ?? widget.initialOrderNum}',
            style: GoogleFonts.inter(
              fontWeight: FontWeight.w700,
              fontSize: 15,
              color: Colors.black,
            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
          ),
          const SizedBox(height: 4),
          Text(
            'Table: ${widget.tableName}',
            style: GoogleFonts.inter(
              color: AppConstants.posTextDark,
              fontSize: 13,
            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
          ),
          if (widget.floorName != null) ...[
            const SizedBox(height: 2),
            Text(
              'Floor: ${widget.floorName}',
              style: GoogleFonts.inter(
                color: AppConstants.posTextMedium,
                fontSize: 12,
              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
            ),
          ],
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              color: const Color(0xFFF8FAFC),
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: AppConstants.posBorder),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  'Items in Order',
                  style: GoogleFonts.inter(
                    fontSize: 12,
                    color: AppConstants.posTextMedium,
                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                ),
                Text(
                  '${widget.itemCount} items',
                  style: GoogleFonts.inter(
                    fontWeight: FontWeight.w700,
                    fontSize: 13,
                    color: AppConstants.posTextDark,
                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              color: const Color(0xFFF8FAFC),
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: AppConstants.posBorder),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  'Total Amount',
                  style: GoogleFonts.inter(
                    fontSize: 12,
                    color: AppConstants.posTextMedium,
                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                ),
                Text(
                  formatCurrency(_savedTotal ?? widget.initialTotal),
                  style: GoogleFonts.inter(
                    fontWeight: FontWeight.w800,
                    fontSize: 14,
                    color: const Color(0xFFF59E0B),
                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                ),
              ],
            ),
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
                backgroundColor: const Color(0xFFF59E0B),
                foregroundColor: Colors.white,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10),
                ),
                padding: const EdgeInsets.symmetric(
                  horizontal: 24,
                  vertical: 12,
                ),
                elevation: 0,
              ),
              child: Text(
                'Done',
                style: GoogleFonts.inter(
                  fontWeight: FontWeight.w600,
                  color: Colors.white,
                ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
