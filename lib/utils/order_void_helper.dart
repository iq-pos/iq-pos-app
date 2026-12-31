import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../constants/app_constants.dart';
import '../models/receipt_model.dart';
import '../services/auth_service.dart';
import '../services/floor_table_service.dart';
import '../services/order_service.dart';
import '../services/receipt_service.dart';
import '../services/settings_service.dart';
import '../state/floor_plan_state.dart';
import 'api_error_helper.dart';

/// Display summary for a previously voided kitchen item shown inside the
/// Void Order confirmation dialog.
class VoidItemSummary {
  final String productName;
  final int quantity;
  final List<String> comboItemNames;
  final List<String> modifierNames;

  const VoidItemSummary({
    required this.productName,
    required this.quantity,
    this.comboItemNames = const [],
    this.modifierNames = const [],
  });

  factory VoidItemSummary.fromOrderJson(Map<String, dynamic> json) {
    final rawName = json['product_name'] as String? ?? 'Product';
    final explicitCombos = (json['combo_item_names'] as List<dynamic>?)
            ?.map((e) => e.toString())
            .toList() ??
        const <String>[];
    final explicitModifiers = (json['modifier_names'] as List<dynamic>?)
            ?.map((e) => e.toString())
            .toList() ??
        const <String>[];

    if (explicitCombos.isNotEmpty || explicitModifiers.isNotEmpty) {
      return VoidItemSummary(
        productName: rawName.split('\n').first.trim(),
        quantity: AppConstants.parseInt(json['quantity'], 1),
        comboItemNames: explicitCombos,
        modifierNames: explicitModifiers,
      );
    }

    final lines = rawName.split('\n');
    final mainName = lines.isEmpty ? rawName : lines.first.trim();
    final combos = <String>[];
    final modifiers = <String>[];
    for (var i = 1; i < lines.length; i++) {
      final line = lines[i].trim();
      if (line.isEmpty) continue;
      if (line.startsWith('>')) {
        combos.add(line.substring(1).trim());
      } else if (line.startsWith('•')) {
        modifiers.add(line.substring(1).trim());
      } else {
        modifiers.add(line);
      }
    }

    return VoidItemSummary(
      productName: mainName,
      quantity: AppConstants.parseInt(json['quantity'], 1),
      comboItemNames: combos,
      modifierNames: modifiers,
    );
  }

  static List<VoidItemSummary> listFromOrderMap(Map<String, dynamic> order) {
    final raw = order['void_items'];
    if (raw is! List || raw.isEmpty) return const [];
    final items = <VoidItemSummary>[];
    for (final entry in raw) {
      if (entry is Map) {
        final summary = VoidItemSummary.fromOrderJson(
          Map<String, dynamic>.from(entry),
        );
        if (summary.quantity > 0) items.add(summary);
      }
    }
    return items;
  }
}

/// Shared Void functionality reused across Dine-In table carts, Kitchen In,
/// and Kitchen In (T) so KitchenIn void behaviour remains identical everywhere.
class OrderVoidHelper {
  OrderVoidHelper._();

  static Future<String> resolveEffectiveBusinessId({
    String? primaryBusinessId,
    String? secondaryBusinessId,
  }) async {
    final primary = primaryBusinessId?.trim() ?? '';
    if (primary.isNotEmpty) return primary;

    final secondary = secondaryBusinessId?.trim() ?? '';
    if (secondary.isNotEmpty) return secondary;

    final current = await SettingsService.resolveCurrentBusinessId();
    if (current.trim().isNotEmpty) return current.trim();

    return (await AuthService.instance.getBusinessId())?.trim() ?? '';
  }

  /// Displays the exact Dine-In "Void Order" confirmation popup.
  static Future<bool> showVoidOrderConfirmDialog(
    BuildContext context, {
    required String orderNumber,
    String? tableName,
    List<VoidItemSummary> voidedItems = const [],
  }) async {
    final cleanTable = tableName?.trim() ?? '';
    final hasTable = cleanTable.isNotEmpty && cleanTable != '—';
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: Colors.white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        titlePadding: const EdgeInsets.fromLTRB(20, 20, 20, 0),
        contentPadding: const EdgeInsets.fromLTRB(20, 14, 20, 0),
        actionsPadding: const EdgeInsets.fromLTRB(16, 16, 16, 16),
        title: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: AppConstants.posRed.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(10),
              ),
              child: const Icon(
                Icons.remove_shopping_cart_rounded,
                color: AppConstants.posRed,
                size: 22,
              ),
            ),
            const SizedBox(width: 12),
            Text(
              'Void Order',
              style: GoogleFonts.inter(
                fontSize: 17,
                fontWeight: FontWeight.w700,
                color: AppConstants.posTextDark,
              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
            ),
          ],
        ),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                hasTable
                    ? 'Are you sure you want to void this order for $cleanTable?'
                    : 'Are you sure you want to void this order?',
                style: GoogleFonts.inter(
                  fontSize: 14,
                  color: AppConstants.posTextDark,
                ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
              ),
              const SizedBox(height: 12),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 10,
                ),
                decoration: BoxDecoration(
                  color: const Color(0xFFFEF2F2),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: const Color(0xFFFECACA)),
                ),
                child: Row(
                  children: [
                    Text(
                      'Order Number: ',
                      style: GoogleFonts.inter(
                        fontSize: 13,
                        color: AppConstants.posTextMedium,
                      ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                    ),
                    Text(
                      orderNumber,
                      style: GoogleFonts.inter(
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                        color: AppConstants.posRed,
                      ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                    ),
                  ],
                ),
              ),
              if (voidedItems.isNotEmpty) ...[
                const SizedBox(height: 12),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: const Color(0xFFFEF2F2),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: const Color(0xFFFECACA)),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          const Icon(
                            Icons.remove_shopping_cart_rounded,
                            size: 14,
                            color: AppConstants.posRed,
                          ),
                          const SizedBox(width: 6),
                          Text(
                            'Void',
                            style: GoogleFonts.inter(
                              fontSize: 13,
                              fontWeight: FontWeight.w700,
                              color: AppConstants.posRed,
                            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                          ),
                          const Spacer(),
                          Text(
                            '${voidedItems.fold<int>(0, (s, i) => s + i.quantity)} voided',
                            style: GoogleFonts.inter(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w600,
                              color: AppConstants.posRed,
                            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      const Divider(height: 1, color: Color(0xFFFECACA)),
                      const SizedBox(height: 6),
                      for (final item in voidedItems)
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 3),
                          child: Row(
                            children: [
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      item.productName,
                                      style: GoogleFonts.inter(
                                        fontSize: 12.5,
                                        fontWeight: FontWeight.w600,
                                        color: const Color(0xFF991B1B),
                                      ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                    ),
                                    for (final c in item.comboItemNames)
                                      Text(
                                        '> $c',
                                        style: GoogleFonts.inter(
                                          fontSize: 11,
                                          color: const Color(0xFFD97706),
                                        ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                      ),
                                    for (final m in item.modifierNames)
                                      Text(
                                        '• $m',
                                        style: GoogleFonts.inter(
                                          fontSize: 11,
                                          color: AppConstants.posTextMedium,
                                        ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                      ),
                                  ],
                                ),
                              ),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 7,
                                  vertical: 2,
                                ),
                                decoration: BoxDecoration(
                                  color: Colors.white,
                                  borderRadius: BorderRadius.circular(4),
                                  border: Border.all(
                                    color: const Color(0xFFFCA5A5),
                                  ),
                                ),
                                child: Text(
                                  'Qty: ${item.quantity}',
                                  style: GoogleFonts.inter(
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.w700,
                                    color: AppConstants.posRed,
                                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                ),
                              ),
                            ],
                          ),
                        ),
                    ],
                  ),
                ),
              ],
              const SizedBox(height: 10),
              Text(
                hasTable
                    ? 'All items in this order will be cleared and the table will be released. This cannot be undone.'
                    : 'All items in this order will be cleared. This cannot be undone.',
                style: GoogleFonts.inter(
                  fontSize: 12.5,
                  color: AppConstants.posTextMedium,
                ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
              ),
            ],
          ),
        ),
        actions: [
          OutlinedButton(
            onPressed: () => Navigator.pop(ctx, false),
            style: OutlinedButton.styleFrom(
              side: const BorderSide(color: AppConstants.posBorderMedium),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(8),
              ),
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
            ),
            child: Text(
              'Cancel',
              style: GoogleFonts.inter(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: AppConstants.posTextDark,
              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
            ),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: ElevatedButton.styleFrom(
              backgroundColor: AppConstants.posRed,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(8),
              ),
              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
              elevation: 0,
            ),
            child: Text(
              'Void Order',
              style: GoogleFonts.inter(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: Colors.white,
              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
            ),
          ),
        ],
      ),
    );
    return confirmed == true;
  }

  /// Directly deletes a Pending ticket/order without executing the Dine-In
  /// confirmation dialog or printing kitchen void tickets.
  static Future<Map<String, dynamic>> deletePendingOrder({
    required Map<String, dynamic> order,
  }) async {
    final orderId = AppConstants.parseInt(order['id'] ?? order['order_id']);
    if (orderId == 0) {
      return {'success': false, 'message': 'Invalid order ID.'};
    }

    final effectiveBizId = await resolveEffectiveBusinessId(
      primaryBusinessId: order['business_id']?.toString(),
    );

    final res = await OrderService.instance.deleteOrder(
      orderId,
      businessId: effectiveBizId,
    );

    if (res['success'] == true && order['table_id'] != null) {
      final tableId = AppConstants.parseInt(order['table_id']);
      if (tableId > 0) {
        try {
          await FloorTableService.instance.updateTableStatus(
            tableId,
            'Available',
          );
          await FloorPlanState.instance.onTableReleased(tableId: tableId);
        } catch (e) {
          debugPrint('Pending Void: Failed to release table: $e');
        }
      }
    }

    return res;
  }

  /// Executes the full Dine-In table-cart Void flow for an order that is in
  /// KitchenIn status (fetches kitchen/active items, prints kitchen VOID
  /// tickets, deletes the order and kitchen tickets, and releases any table).
  static Future<Map<String, dynamic>> voidKitchenInOrder({
    required Map<String, dynamic> order,
    String? primaryBusinessId,
    String? secondaryBusinessId,
    List<ReceiptItem> Function(Map<String, dynamic> fullOrder)?
    localFallbackItemsBuilder,
    bool abortIfDeleteFails = false,
  }) async {
    final orderId = AppConstants.parseInt(order['id'] ?? order['order_id']);
    final orderType = order['order_type'] as String? ?? 'DineIn';
    final tableId = order['table_id'] != null
        ? AppConstants.parseInt(order['table_id'])
        : null;

    final effectiveBizId = await resolveEffectiveBusinessId(
      primaryBusinessId: primaryBusinessId ?? order['business_id']?.toString(),
      secondaryBusinessId: secondaryBusinessId,
    );

    Map<String, dynamic> deleteResult = {'success': true};

    if (orderId != 0) {
      // 1. Send void information for products from the latest Kitchen In to kitchen printers
      try {
        final seedOrder = Map<String, dynamic>.from(order)
          ..['id'] = orderId
          ..['order_type'] = orderType;
        if (effectiveBizId.isNotEmpty) {
          seedOrder['business_id'] = effectiveBizId;
        }
        final fullOrder = await ReceiptService.fetchFullOrder(seedOrder);

        final voidItemsToPrint = <ReceiptItem>[];

        // Priority 1: order.kitchen_sent_items (from order_kitchen_items on the server)
        final sentRaw = fullOrder['kitchen_sent_items'];
        if (sentRaw is List && sentRaw.isNotEmpty) {
          for (var i = 0; i < sentRaw.length; i++) {
            final entry = sentRaw[i];
            if (entry is Map) {
              final qty = AppConstants.parseInt(entry['quantity'], 0);
              if (qty > 0) {
                voidItemsToPrint.add(
                  ReceiptItem.fromOrderItem(Map<String, dynamic>.from(entry), i),
                );
              }
            }
          }
        }

        // Priority 2: caller-provided local fallback (e.g. Dine-In cartState)
        if (voidItemsToPrint.isEmpty && localFallbackItemsBuilder != null) {
          voidItemsToPrint.addAll(localFallbackItemsBuilder(fullOrder));
        }

        // Priority 3: fallback to active items in order payload
        if (voidItemsToPrint.isEmpty) {
          final rawItems = fullOrder['items'] ?? order['items'];
          if (rawItems is List) {
            for (var i = 0; i < rawItems.length; i++) {
              final entry = rawItems[i];
              if (entry is Map) {
                final qty = AppConstants.parseInt(entry['quantity'], 0);
                if (qty > 0) {
                  voidItemsToPrint.add(
                    ReceiptItem.fromOrderItem(
                      Map<String, dynamic>.from(entry),
                      i,
                    ),
                  );
                }
              }
            }
          }
        }

        if (voidItemsToPrint.isNotEmpty) {
          await ReceiptService.printKitchenVoidTicket(
            order: fullOrder,
            voidedItems: voidItemsToPrint,
          );
        }
      } catch (e) {
        debugPrint('OrderVoid: Error printing void to kitchen printers: $e');
      }

      // 2. Delete order in backend (deletes kitchen ticket, batches, and order)
      try {
        deleteResult = await OrderService.instance.deleteOrder(
          orderId,
          businessId: effectiveBizId,
        );
        if (deleteResult['success'] != true) {
          debugPrint(
            'OrderVoid: Failed to delete order #$orderId on void: ${deleteResult['message']}',
          );
          if (abortIfDeleteFails) {
            return deleteResult;
          }
        }
      } catch (e) {
        debugPrint('OrderVoid: Error deleting order #$orderId on void: $e');
        if (abortIfDeleteFails) {
          return ApiErrorHelper.fromException(e);
        }
      }
    }

    // 3. Release Dine-In table in backend and local state
    if (tableId != null && tableId > 0) {
      try {
        await FloorTableService.instance.updateTableStatus(tableId, 'Available');
        await FloorPlanState.instance.onTableReleased(tableId: tableId);
      } catch (e) {
        debugPrint('OrderVoid: Failed to release table: $e');
      }
    }

    return deleteResult;
  }
}
