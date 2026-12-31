import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../constants/app_constants.dart';
import '../services/offline_sync_service.dart';

/// Three-option conflict resolution dialog displayed ONLY when switching
/// Offline -> Online detects an actual Primary vs Sub-Terminal order conflict.
///
/// Options:
/// 1. **Merge Orders** — Combine Primary + Sub-Terminal items without duplicates.
/// 2. **Accept Sub-Terminal Order** — Keep latest server order and discard Primary offline edits.
/// 3. **Accept Primary Terminal Order** — Replace server order with Primary's offline order.
class OfflineSyncConflictDialog extends StatelessWidget {
  final OfflineOmittedOrderInfo conflict;
  final int index;
  final int total;

  const OfflineSyncConflictDialog({
    super.key,
    required this.conflict,
    required this.index,
    required this.total,
  });

  static Future<OrderConflictResolution?> show(
    BuildContext context, {
    required OfflineOmittedOrderInfo conflict,
    required int index,
    required int total,
  }) {
    return showDialog<OrderConflictResolution>(
      context: context,
      barrierDismissible: false,
      barrierColor: Colors.black.withValues(alpha: 0.56),
      builder: (_) => OfflineSyncConflictDialog(
        conflict: conflict,
        index: index,
        total: total,
      ),
    );
  }

  Widget _buildItemPreviewList(List<Map<String, dynamic>> items, String emptyText) {
    if (items.isEmpty) {
      return Text(
        emptyText,
        style: GoogleFonts.inter(
          fontSize: 11.5,
          color: AppConstants.posTextMedium,
          fontStyle: FontStyle.italic,
        ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final it in items.take(5))
          Padding(
            padding: const EdgeInsets.only(bottom: 3),
            child: Builder(
              builder: (_) {
                final qty = AppConstants.parseInt(it['quantity'], 1);
                final name = (it['product_name'] ?? 'Item')
                    .toString()
                    .split('\n')
                    .first
                    .trim();
                final price = AppConstants.parseDouble(it['price']);
                final hasPrice = it.containsKey('price') && it['price'] != null;
                final line = hasPrice
                    ? '• ${qty}x $name — ₹${price.toStringAsFixed(2)}'
                    : '• ${qty}x $name';
                return Text(
                  line,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: GoogleFonts.inter(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w500,
                    color: AppConstants.posTextDark,
                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                );
              },
            ),
          ),
        if (items.length > 5)
          Text(
            '+ ${items.length - 5} more item(s)',
            style: GoogleFonts.inter(
              fontSize: 11,
              color: AppConstants.posTextMedium,
            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final primaryTotal = AppConstants.parseDouble(
      conflict.primaryOrder?['payable_amount'] ??
          conflict.primaryOrder?['grand_total'],
    );
    final subTotal = AppConstants.parseDouble(
      conflict.serverOrder?['payable_amount'] ??
          conflict.serverOrder?['grand_total'],
    );
    final subTerminalName =
        conflict.serverOrder?['last_terminal_name']?.toString().trim();
    final subLabel = (subTerminalName != null && subTerminalName.isNotEmpty)
        ? subTerminalName
        : 'Sub-Terminal (Server)';
    final primaryPreview = conflict.primaryAddedItems.isNotEmpty
        ? conflict.primaryAddedItems
        : ((conflict.primaryOrder?['items'] as List? ?? const [])
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .toList());
    final subPreview = conflict.subAddedItems.isNotEmpty
        ? conflict.subAddedItems
        : ((conflict.serverOrder?['items'] as List? ?? const [])
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .toList());

    return Dialog(
      backgroundColor: Colors.white,
      surfaceTintColor: Colors.white,
      insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 580),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Header
            Container(
              padding: const EdgeInsets.fromLTRB(22, 18, 22, 16),
              decoration: const BoxDecoration(
                color: Color(0xFFFFFBEB),
                borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
                border: Border(
                  bottom: BorderSide(color: Color(0xFFFDE68A), width: 1),
                ),
              ),
              child: Row(
                children: [
                  Container(
                    width: 44,
                    height: 44,
                    decoration: BoxDecoration(
                      color: const Color(0xFFFEF3C7),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: const Color(0xFFFCD34D)),
                    ),
                    child: const Icon(
                      Icons.compare_arrows_rounded,
                      color: Color(0xFFB45309),
                      size: 24,
                    ),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                'Order Conflict Detected',
                                style: GoogleFonts.inter(
                                  fontSize: 17,
                                  fontWeight: FontWeight.w800,
                                  color: AppConstants.posTextDark,
                                ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                              ),
                            ),
                            if (total > 1)
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 9,
                                  vertical: 3,
                                ),
                                decoration: BoxDecoration(
                                  color: Colors.white,
                                  borderRadius: BorderRadius.circular(999),
                                  border: Border.all(
                                    color: const Color(0xFFFCD34D),
                                  ),
                                ),
                                child: Text(
                                  'Conflict $index of $total',
                                  style: GoogleFonts.inter(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w700,
                                    color: const Color(0xFF92400E),
                                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                ),
                              ),
                          ],
                        ),
                        const SizedBox(height: 2),
                        Text(
                          '${conflict.tableName} • Order ${conflict.occupiedByOrder.isNotEmpty ? conflict.occupiedByOrder : conflict.orderNumber}',
                          style: GoogleFonts.inter(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            color: const Color(0xFF92400E),
                          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),

            // Body
            Flexible(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(22, 18, 22, 16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      conflict.error.isNotEmpty
                          ? conflict.error
                          : 'Both the Primary Terminal (Offline) and another terminal modified this table order. Choose how to synchronize it:',
                      style: GoogleFonts.inter(
                        fontSize: 13,
                        height: 1.4,
                        color: AppConstants.posTextMedium,
                      ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                    ),
                    const SizedBox(height: 14),
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        // Primary Offline Card
                        Expanded(
                          child: Container(
                            padding: const EdgeInsets.all(12),
                            decoration: BoxDecoration(
                              color: const Color(0xFFF8FAFC),
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(
                                color: AppConstants.posBorderMedium,
                              ),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'Primary Terminal (Offline)',
                                  style: GoogleFonts.inter(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w800,
                                    color: AppConstants.posTextDark,
                                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  '${conflict.primaryItemCount} product(s) • ₹${primaryTotal.toStringAsFixed(2)}',
                                  style: GoogleFonts.inter(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w700,
                                    color: const Color(0xFFB45309),
                                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                ),
                                const Divider(height: 14),
                                Text(
                                  conflict.primaryAddedItems.isNotEmpty
                                      ? 'Offline additions:'
                                      : 'Items:',
                                  style: GoogleFonts.inter(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w700,
                                    color: AppConstants.posTextMedium,
                                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                ),
                                const SizedBox(height: 4),
                                _buildItemPreviewList(
                                  primaryPreview,
                                  'No offline item additions',
                                ),
                              ],
                            ),
                          ),
                        ),
                        const SizedBox(width: 12),
                        // Sub-Terminal Online Card
                        Expanded(
                          child: Container(
                            padding: const EdgeInsets.all(12),
                            decoration: BoxDecoration(
                              color: const Color(0xFFEFF6FF),
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(
                                color: const Color(0xFFBFDBFE),
                              ),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  subLabel,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: GoogleFonts.inter(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w800,
                                    color: const Color(0xFF1E3A8A),
                                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  '${conflict.subItemCount} product(s) • ₹${subTotal.toStringAsFixed(2)}',
                                  style: GoogleFonts.inter(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w700,
                                    color: const Color(0xFF1D4ED8),
                                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                ),
                                const Divider(height: 14),
                                Text(
                                  conflict.subAddedItems.isNotEmpty
                                      ? 'Online additions:'
                                      : 'Current server items:',
                                  style: GoogleFonts.inter(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w700,
                                    color: const Color(0xFF1E40AF),
                                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                ),
                                const SizedBox(height: 4),
                                _buildItemPreviewList(
                                  subPreview,
                                  'No extra server items',
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 10,
                      ),
                      decoration: BoxDecoration(
                        color: AppConstants.posGreenLight,
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: AppConstants.posGreenBorder),
                      ),
                      child: Row(
                        children: [
                          const Icon(
                            Icons.merge_type_rounded,
                            size: 18,
                            color: AppConstants.posGreenDark,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              'Merging combines both orders without duplicates (${conflict.mergedItemCount} total product(s)).',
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
            ),

            // 3 Resolution Action Buttons
            Container(
              padding: const EdgeInsets.fromLTRB(22, 14, 22, 18),
              decoration: const BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.vertical(bottom: Radius.circular(18)),
                border: Border(
                  top: BorderSide(color: AppConstants.posBorder, width: 1),
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SizedBox(
                    height: 44,
                    child: ElevatedButton.icon(
                      key: const Key('conflict_merge_btn'),
                      onPressed: () => Navigator.of(context)
                          .pop(OrderConflictResolution.merge),
                      icon: const Icon(Icons.merge_type_rounded, size: 19),
                      label: Text(
                        'Merge Orders (${conflict.mergedItemCount} products)',
                        style: GoogleFonts.inter(
                          fontWeight: FontWeight.w700,
                          fontSize: 13.5,
                        ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                      ),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppConstants.posGreen,
                        foregroundColor: Colors.white,
                        elevation: 0,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(10),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: SizedBox(
                          height: 42,
                          child: OutlinedButton(
                            key: const Key('conflict_accept_sub_btn'),
                            onPressed: () => Navigator.of(context)
                                .pop(OrderConflictResolution.acceptSub),
                            style: OutlinedButton.styleFrom(
                              foregroundColor: const Color(0xFF1D4ED8),
                              side: const BorderSide(color: Color(0xFF93C5FD)),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(10),
                              ),
                            ),
                            child: Text(
                              'Accept Sub-Terminal (${conflict.subItemCount})',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: GoogleFonts.inter(
                                fontWeight: FontWeight.w700,
                                fontSize: 12.5,
                              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: SizedBox(
                          height: 42,
                          child: OutlinedButton(
                            key: const Key('conflict_accept_primary_btn'),
                            onPressed: () => Navigator.of(context)
                                .pop(OrderConflictResolution.acceptPrimary),
                            style: OutlinedButton.styleFrom(
                              foregroundColor: const Color(0xFFB45309),
                              side: const BorderSide(color: Color(0xFFFCD34D)),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(10),
                              ),
                            ),
                            child: Text(
                              'Accept Primary (${conflict.primaryItemCount})',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: GoogleFonts.inter(
                                fontWeight: FontWeight.w700,
                                fontSize: 12.5,
                              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
