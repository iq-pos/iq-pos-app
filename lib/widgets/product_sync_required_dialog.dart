import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../constants/app_constants.dart';
import '../services/app_mode_controller.dart';
import '../services/product_service.dart';
import '../state/product_catalog.dart';
import '../utils/api_error_helper.dart';
import 'api_error_toaster.dart';
import 'cash_float/register_closed_dialog.dart';

/// Outcome of checking whether the terminal must synchronize products before
/// proceeding with Dine-In (Kitchen In / Complete Order) or Quick Sale
/// (Pending Order / Complete Order).
enum ProductSyncGateResult {
  /// No pending product updates for this terminal — proceed immediately.
  upToDate,

  /// Pending updates were detected and the user successfully synchronized
  /// local SQLite + product images via "Update Products".
  synced,

  /// User cancelled or closed the dialog without synchronizing — block payment.
  cancelled,
}

/// Checks `product_sync_tracking` on the backend for the active terminal.
/// If pending updates exist (or if [forcePrompt] is true after a backend 409
/// `PRODUCT_SYNC_REQUIRED` response), shows [ProductSyncRequiredDialog] and
/// blocks payment until synchronization succeeds.
Future<ProductSyncGateResult> checkProductSyncBeforeProceeding(
  BuildContext context, {
  String? actionTitle,
  int? pendingCount,
  String? message,
  List<int>? pendingProductIds,
  List<int>? pendingModifierIds,
  List<int>? pendingModifierSetIds,
  bool hasModifierChanges = false,
  bool forcePrompt = false,
}) async {
  int count = pendingCount ?? 0;
  String? promptMessage = message;
  List<int>? pIds = pendingProductIds;
  List<int>? mIds = pendingModifierIds;
  List<int>? sIds = pendingModifierSetIds;
  bool modChanges = hasModifierChanges ||
      (mIds != null && mIds.isNotEmpty) ||
      (sIds != null && sIds.isNotEmpty);

  if (!forcePrompt) {
    if (AppModeController.instance.isOfflineMode) {
      return ProductSyncGateResult.upToDate;
    }
    final status = await ProductService.instance.checkSyncStatus();

    // 1. Connectivity & API Error Handling (non-disruptive, never collapse UI)
    if (!status.reachable) {
      if (context.mounted) {
        final isOfflineErr = status.failureReason == 'offline';
        ApiErrorToaster.show(
          context,
          message: isOfflineErr
              ? ApiErrorHelper.internetUnavailableMessage
              : ApiErrorHelper.standardErrorMessage,
          isOffline: isOfflineErr,
        );
      }
      return ProductSyncGateResult.cancelled;
    }

    // 2. Check if product / modifier / modifier set updates are required
    if (status.syncRequired) {
      count = status.pendingCount;
      promptMessage = status.message;
      pIds = status.pendingProductIds;
      mIds = status.pendingModifierIds;
      sIds = status.pendingModifierSetIds;
      modChanges = modChanges || status.hasModifierUpdates;

      if (!context.mounted) return ProductSyncGateResult.cancelled;

      final updated = await showDialog<bool>(
        context: context,
        barrierDismissible: false,
        builder: (_) => ProductSyncRequiredDialog(
          title: actionTitle,
          pendingCount: count,
          message: promptMessage,
          pendingProductIds: pIds,
          pendingModifierIds: mIds,
          pendingModifierSetIds: sIds,
          hasModifierChanges: modChanges,
        ),
      );

      if (updated == true && context.mounted) {
        await showProductUpdateSuccessDialog(
          context,
          actionTitle: actionTitle,
        );
        return ProductSyncGateResult.synced;
      }

      return ProductSyncGateResult.cancelled;
    }

    // 3. Cash Register Status Validation from the same unified response
    if (!status.isRegisterOpen) {
      if (context.mounted) {
        await RegisterClosedDialog.showSetupPrompt(context);
      }
      return ProductSyncGateResult.cancelled;
    }

    return ProductSyncGateResult.upToDate;
  }

  if (!context.mounted) return ProductSyncGateResult.cancelled;

  final updated = await showDialog<bool>(
    context: context,
    barrierDismissible: false,
    builder: (_) => ProductSyncRequiredDialog(
      title: actionTitle,
      pendingCount: count,
      message: promptMessage,
      pendingProductIds: pIds,
      pendingModifierIds: mIds,
      pendingModifierSetIds: sIds,
      hasModifierChanges: modChanges,
    ),
  );

  if (updated == true && context.mounted) {
    await showProductUpdateSuccessDialog(
      context,
      actionTitle: actionTitle,
    );
    return ProductSyncGateResult.synced;
  }

  return ProductSyncGateResult.cancelled;
}

/// Displays a neat success popup confirming that products have been updated,
/// with an "Okay" button.
Future<void> showProductUpdateSuccessDialog(
  BuildContext context, {
  String? actionTitle,
  String? message,
}) {
  return showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) => ProductUpdateSuccessDialog(
      actionTitle: actionTitle,
      message: message,
    ),
  );
}

/// Neat popup dialog displayed after product synchronization completes successfully.
class ProductUpdateSuccessDialog extends StatelessWidget {
  final String? actionTitle;
  final String? message;

  const ProductUpdateSuccessDialog({
    super.key,
    this.actionTitle,
    this.message,
  });

  @override
  Widget build(BuildContext context) {
    final detailText = message != null && message!.trim().isNotEmpty
        ? message!
        : (actionTitle != null && actionTitle!.trim().isNotEmpty
            ? 'Latest product information has been synchronized with the local database. Please click $actionTitle again to proceed.'
            : 'Latest product information has been synchronized with the local database.');

    return Dialog(
      backgroundColor: Colors.white,
      surfaceTintColor: Colors.white,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 400),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 26),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Container(
                width: 58,
                height: 58,
                decoration: BoxDecoration(
                  color: AppConstants.posGreenLight,
                  shape: BoxShape.circle,
                  border: Border.all(color: AppConstants.posGreenBorder, width: 2),
                ),
                child: const Icon(
                  Icons.check_circle_rounded,
                  size: 34,
                  color: AppConstants.posGreen,
                ),
              ),
              const SizedBox(height: 18),
              Text(
                'Products Updated Successfully',
                textAlign: TextAlign.center,
                style: GoogleFonts.inter(
                  fontSize: 17.5,
                  fontWeight: FontWeight.w800,
                  color: AppConstants.posTextDark,
                ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
              ),
              const SizedBox(height: 10),
              Text(
                detailText,
                textAlign: TextAlign.center,
                style: GoogleFonts.inter(
                  fontSize: 13.5,
                  height: 1.48,
                  color: AppConstants.posTextMedium,
                ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
              ),
              const SizedBox(height: 24),
              SizedBox(
                width: double.infinity,
                height: 46,
                child: ElevatedButton(
                  key: const Key('product_sync_success_ok_btn'),
                  onPressed: () => Navigator.of(context).pop(),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppConstants.posGreen,
                    foregroundColor: Colors.white,
                    elevation: 0,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                  child: Text(
                    'Okay',
                    style: GoogleFonts.inter(
                      fontSize: 14.5,
                      fontWeight: FontWeight.w700,
                      color: Colors.white,
                    ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class ProductSyncRequiredDialog extends StatefulWidget {
  final String? title;
  final int pendingCount;
  final String? message;
  final List<int>? pendingProductIds;
  final List<int>? pendingModifierIds;
  final List<int>? pendingModifierSetIds;
  final bool hasModifierChanges;

  const ProductSyncRequiredDialog({
    super.key,
    this.title,
    this.pendingCount = 0,
    this.message,
    this.pendingProductIds,
    this.pendingModifierIds,
    this.pendingModifierSetIds,
    this.hasModifierChanges = false,
  });

  @override
  State<ProductSyncRequiredDialog> createState() =>
      _ProductSyncRequiredDialogState();
}

class _ProductSyncRequiredDialogState extends State<ProductSyncRequiredDialog> {
  bool _syncing = false;
  String? _error;

  Future<void> _handleUpdateProducts() async {
    if (_syncing) return;
    setState(() {
      _syncing = true;
      _error = null;
    });

    final hasModOrSetChanges = widget.hasModifierChanges ||
        (widget.pendingModifierIds?.isNotEmpty ?? false) ||
        (widget.pendingModifierSetIds?.isNotEmpty ?? false);

    // Incremental synchronization: fetches ONLY changed products or delta modifiers/sets
    final ok = !hasModOrSetChanges &&
            widget.pendingProductIds != null &&
            widget.pendingProductIds!.isNotEmpty
        ? await ProductCatalog.instance.syncUpdatedProducts(widget.pendingProductIds!)
        : await ProductCatalog.instance.syncUpdatedProducts(
            widget.pendingProductIds,
            modifierIds: widget.pendingModifierIds,
            modifierSetIds: widget.pendingModifierSetIds,
            syncModifiersToo: true,
          );
    if (!mounted) return;

    if (ok) {
      Navigator.of(context).pop(true);
    } else {
      final errMsg = ApiErrorHelper.sanitizeFailureMessage(
        ProductCatalog.instance.lastError,
      );
      ApiErrorToaster.showIfStandardFailure(context, message: errMsg);
      setState(() {
        _syncing = false;
        _error = errMsg;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final badgeText = widget.pendingCount > 0
        ? '${widget.pendingCount} ${widget.pendingCount == 1 ? 'update' : 'updates'} pending'
        : 'Updates pending';

    return Dialog(
      backgroundColor: Colors.white,
      surfaceTintColor: Colors.white,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 440),
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Header icon + title
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    width: 46,
                    height: 46,
                    decoration: BoxDecoration(
                      color: AppConstants.posGreenLight,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: AppConstants.posGreenBorder),
                    ),
                    child: const Icon(
                      Icons.sync_rounded,
                      size: 24,
                      color: AppConstants.posGreen,
                    ),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          widget.title?.trim().isNotEmpty == true
                              ? widget.title!
                              : 'Product Synchronization Required',
                          style: GoogleFonts.inter(
                            fontSize: 16.5,
                            fontWeight: FontWeight.w800,
                            color: AppConstants.posTextDark,
                          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                        ),
                        const SizedBox(height: 6),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 4,
                          ),
                          decoration: BoxDecoration(
                            color: const Color(0xFFFFF7ED),
                            borderRadius: BorderRadius.circular(20),
                            border: Border.all(color: const Color(0xFFFED7AA)),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Icon(
                                Icons.schedule_rounded,
                                size: 13,
                                color: Color(0xFFD97706),
                              ),
                              const SizedBox(width: 5),
                              Text(
                                badgeText,
                                style: GoogleFonts.inter(
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w700,
                                  color: const Color(0xFFB45309),
                                ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),

              Text(
                widget.message?.trim().isNotEmpty == true
                    ? widget.message!
                    : 'Some products have been updated in the Admin Panel.\nPlease synchronize the latest product information\nbefore proceeding.',
                style: GoogleFonts.inter(
                  fontSize: 13.5,
                  height: 1.48,
                  color: AppConstants.posTextMedium,
                ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
              ),

              if (_error != null) ...[
                const SizedBox(height: 14),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 10,
                  ),
                  decoration: BoxDecoration(
                    color: AppConstants.posRedLight,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(
                      color: AppConstants.posRed.withValues(alpha: 0.35),
                    ),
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
                          _error!,
                          style: GoogleFonts.inter(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: AppConstants.posRed,
                          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                        ),
                      ),
                    ],
                  ),
                ),
              ],

              const SizedBox(height: 22),

              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      key: const Key('sync_required_close_btn'),
                      onPressed:
                          _syncing ? null : () => Navigator.of(context).pop(false),
                      style: OutlinedButton.styleFrom(
                        side: const BorderSide(color: AppConstants.posBorderMedium),
                        padding: const EdgeInsets.symmetric(vertical: 13),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(10),
                        ),
                      ),
                      child: Text(
                        'Close',
                        style: GoogleFonts.inter(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w600,
                          color: AppConstants.posTextDark,
                        ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    flex: 2,
                    child: ElevatedButton.icon(
                      key: const Key('sync_required_update_btn'),
                      onPressed: _syncing ? null : _handleUpdateProducts,
                      icon: _syncing
                          ? const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: Colors.white,
                              ),
                            )
                          : const Icon(
                              Icons.refresh_rounded,
                              size: 18,
                              color: Colors.white,
                            ),
                      label: Text(
                        _syncing ? 'Updating…' : 'Update Product',
                        style: GoogleFonts.inter(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w700,
                          color: Colors.white,
                        ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                      ),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppConstants.posGreen,
                        foregroundColor: Colors.white,
                        elevation: 0,
                        padding: const EdgeInsets.symmetric(vertical: 13),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(10),
                        ),
                      ),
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
