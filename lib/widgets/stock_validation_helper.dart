import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../constants/app_constants.dart';
import '../models/product_model.dart';
import '../models/product_variation_model.dart';
import '../models/stock_record_model.dart';
import '../services/app_mode_controller.dart';
import '../services/product_service.dart';
import '../services/stock_service.dart';
import '../state/stock_store.dart';
import '../utils/api_error_helper.dart';

/// Thrown during in-popup pre-order checks when the cash register is closed.
class RegisterClosedPreCheckException implements Exception {
  const RegisterClosedPreCheckException();
}

/// Thrown during in-popup pre-order checks when tracked items lack stock.
class InsufficientStockPreCheckException implements Exception {
  final String message;
  final List<StockValidationInsufficientItem> insufficientItems;

  const InsufficientStockPreCheckException({
    required this.message,
    this.insufficientItems = const [],
  });

  @override
  String toString() => message;
}

/// Returns true when an API response represents HTTP `409` Out of Stock.
bool isOutOfStockErrorResult(Map<String, dynamic> res) {
  final code = res['code']?.toString().trim().toUpperCase();
  final status = AppConstants.parseInt(res['statusCode']);
  return code == 'OUT_OF_STOCK' || status == 409;
}

/// Formats a user-facing summary of insufficient stock items from an order or
/// validation API error map.
String buildOutOfStockErrorMessage(Map<String, dynamic> res) {
  final rawList = res['insufficient_items'];
  if (rawList is List && rawList.isNotEmpty) {
    final lines = <String>[];
    for (final raw in rawList) {
      if (raw is! Map) continue;
      final item = StockValidationInsufficientItem.fromJson(
        Map<String, dynamic>.from(raw),
      );
      lines.add(
        '${item.displayName} (requested ${item.requestedStock}, available ${item.availableStock})',
      );
    }
    if (lines.isNotEmpty) {
      return 'Out of stock: ${lines.join(', ')}';
    }
  }
  final msg = res['message']?.toString().trim() ?? '';
  return msg.isNotEmpty ? msg : 'Insufficient stock for one or more items.';
}

/// Performs stock validation without displaying a dialog so callers running
/// inside an already-open loading popup can decide how to present errors.
Future<({
  bool valid,
  String? message,
  List<StockValidationInsufficientItem> insufficientItems,
})> validateCartStocksData(
  Iterable<({
    ProductModel product,
    ProductVariationModel? variation,
    int quantity,
  })> lines, {
  int? excludeOrderId,
  Map<String, int> existingSentByScopeKey = const {},
}) async {
  final lineList = lines.toList(growable: false);
  final payload = StockService.buildTrackedValidationPayload(
    lineList,
    existingSentByScopeKey: existingSentByScopeKey,
  );

  // Req 6: If all items have Track Stock disabled (or zero net additions), skip API.
  if (payload.isEmpty) {
    return (
      valid: true,
      message: null,
      insufficientItems: const <StockValidationInsufficientItem>[],
    );
  }

  if (AppModeController.instance.isLocalQueueMode) {
    await StockStore.instance.ensureLoaded();
    final metaByScope = <String, ({String name, String? varLabel, String? sku})>{};
    for (final l in lineList) {
      final k = StockRecord.scopeKey(l.product.id, variationId: l.variation?.id);
      metaByScope.putIfAbsent(
        k,
        () => (
          name: l.product.name,
          varLabel: l.variation?.displayLabel,
          sku: l.variation?.sku ?? l.product.sku,
        ),
      );
    }

    final insufficient = <StockValidationInsufficientItem>[];
    for (final entry in payload) {
      final pid = AppConstants.parseInt(entry['product_id']);
      final vid = entry['variation_id'] != null
          ? AppConstants.parseInt(entry['variation_id'])
          : null;
      final reqQty = AppConstants.parseInt(entry['stock']);
      final key = StockRecord.scopeKey(pid, variationId: vid);
      final hasRec = StockStore.instance.hasStockRecord(pid, variationId: vid);
      final available = StockStore.instance.stockFor(pid, variationId: vid) ?? 0;
      if (!hasRec || available < reqQty) {
        final meta = metaByScope[key];
        insufficient.add(
          StockValidationInsufficientItem(
            productId: pid,
            variationId: vid,
            productName: meta?.name ?? 'Product #$pid',
            variationLabel: meta?.varLabel,
            sku: meta?.sku,
            requestedStock: reqQty,
            availableStock: hasRec ? available : 0,
            reason: hasRec ? 'INSUFFICIENT_STOCK' : 'MISSING_STOCK_RECORD',
          ),
        );
      }
    }

    if (insufficient.isEmpty) {
      return (
        valid: true,
        message: null,
        insufficientItems: const <StockValidationInsufficientItem>[],
      );
    }
    return (
      valid: false,
      message: 'Some items do not have sufficient offline stock.',
      insufficientItems: insufficient,
    );
  }

  final result = await StockService.instance.validateTrackedItems(
    items: payload,
    excludeOrderId: excludeOrderId,
  );
  if (result.valid) {
    return (
      valid: true,
      message: null,
      insufficientItems: const <StockValidationInsufficientItem>[],
    );
  }
  return (
    valid: false,
    message: result.message ??
        'Some items are out of stock or have insufficient quantity.',
    insufficientItems: result.insufficientItems,
  );
}

/// Runs unified pre-order checks (single `sync-status` call + cash register
/// check + tracked stock validation) **inside** an already-open popup loader
/// so the popup appears immediately on button press with zero duplicate API calls.
Future<void> runPreOrderChecksInPopup({
  required String actionTitle,
  required Iterable<({
    ProductModel product,
    ProductVariationModel? variation,
    int quantity,
  })> lines,
  int? excludeOrderId,
  Map<String, int> existingSentByScopeKey = const {},
}) async {
  if (!AppModeController.instance.isOfflineMode) {
    final status = await ProductService.instance.checkSyncStatus();
    if (!status.reachable) {
      final isOfflineErr = status.failureReason == 'offline';
      throw Exception(
        isOfflineErr
            ? ApiErrorHelper.internetUnavailableMessage
            : ApiErrorHelper.standardErrorMessage,
      );
    }
    if (status.syncRequired) {
      throw ProductSyncRequiredException(
        message: status.message?.isNotEmpty == true
            ? status.message!
            : 'Some products have been updated in the Admin Panel. Please update products before $actionTitle.',
        pendingProductIds: status.pendingProductIds,
        pendingModifierIds: status.pendingModifierIds,
        pendingModifierSetIds: status.pendingModifierSetIds,
        pendingCount: status.pendingCount,
      );
    }
    if (!status.isRegisterOpen) {
      throw const RegisterClosedPreCheckException();
    }
  }

  final stockRes = await validateCartStocksData(
    lines,
    excludeOrderId: excludeOrderId,
    existingSentByScopeKey: existingSentByScopeKey,
  );
  if (!stockRes.valid) {
    throw InsufficientStockPreCheckException(
      message: stockRes.message ??
          'Some items are out of stock or have insufficient quantity.',
      insufficientItems: stockRes.insufficientItems,
    );
  }
}

/// Validates cart items against `POST /api/stocks/validate` (when online)
/// or SQLite `stocks` (when offline).
///
/// Strictly filters payload to Track-Stock-enabled items ONLY, aggregates
/// quantities by `(product_id, variation_id)`, and **skips the validation API
/// call completely when no items have Track Stock enabled**.
Future<bool> validateCartStocksBeforeOrder(
  BuildContext context,
  Iterable<({
    ProductModel product,
    ProductVariationModel? variation,
    int quantity,
  })> lines, {
  int? excludeOrderId,
  Map<String, int> existingSentByScopeKey = const {},
}) async {
  final res = await validateCartStocksData(
    lines,
    excludeOrderId: excludeOrderId,
    existingSentByScopeKey: existingSentByScopeKey,
  );
  if (res.valid) return true;
  if (!context.mounted) return false;

  await showOutOfStockDialog(
    context,
    message: res.message ??
        'Some items are out of stock or have insufficient quantity.',
    insufficientItems: res.insufficientItems,
  );
  return false;
}

/// Modal alert displaying insufficient/missing stock items cleanly.
Future<void> showOutOfStockDialog(
  BuildContext context, {
  required String message,
  List<StockValidationInsufficientItem> insufficientItems = const [],
}) {
  return showDialog<void>(
    context: context,
    barrierDismissible: true,
    builder: (ctx) => AlertDialog(
      backgroundColor: Colors.white,
      surfaceTintColor: Colors.white,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      title: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: const Color(0xFFFFE5E8),
              borderRadius: BorderRadius.circular(8),
            ),
            child: const Icon(
              Icons.inventory_2_outlined,
              color: Color(0xFFD60018),
              size: 20,
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              'Insufficient Stock',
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
        constraints: const BoxConstraints(maxWidth: 420),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                message,
                style: GoogleFonts.inter(
                  fontSize: 13,
                  color: AppConstants.posTextMedium,
                ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
              ),
              if (insufficientItems.isNotEmpty) ...[
                const SizedBox(height: 12),
                for (final item in insufficientItems)
                  Container(
                    margin: const EdgeInsets.only(bottom: 8),
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: const Color(0xFFFFF5F6),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: const Color(0xFFFFD5DC)),
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                item.displayName,
                                style: GoogleFonts.inter(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w700,
                                  color: AppConstants.posTextDark,
                                ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                              ),
                              if (item.sku != null && item.sku!.isNotEmpty)
                                Text(
                                  'SKU: ${item.sku}',
                                  style: GoogleFonts.inter(
                                    fontSize: 11,
                                    color: AppConstants.posTextLight,
                                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 10),
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: [
                            Text(
                              'Available: ${item.availableStock}',
                              style: GoogleFonts.inter(
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                                color: const Color(0xFFD60018),
                              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                            ),
                            Text(
                              'Requested: ${item.requestedStock}',
                              style: GoogleFonts.inter(
                                fontSize: 11,
                                color: AppConstants.posTextMedium,
                              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        ElevatedButton(
          onPressed: () => Navigator.of(ctx).pop(),
          style: ElevatedButton.styleFrom(
            backgroundColor: AppConstants.posGreen,
            foregroundColor: Colors.white,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(8),
            ),
          ),
          child: const Text('OK'),
        ),
      ],
    ),
  );
}
