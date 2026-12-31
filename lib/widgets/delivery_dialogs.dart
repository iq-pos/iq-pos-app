import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import '../constants/app_constants.dart';

/// Shared visual helpers, status styles, item tiles, and polished modals
/// for the POS Food Delivery module.
class DeliveryUiHelper {
  DeliveryUiHelper._();

  static const List<String> orderedStatuses = [
    'Pending',
    'Accepted',
    'Started',
    'OutForDelivery',
    'Completed',
  ];

  static String formatDateTime(dynamic raw) {
    if (raw == null) return '—';
    final dt = DateTime.tryParse(raw.toString())?.toLocal();
    if (dt == null) return raw.toString();
    const months = [
      'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
      'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
    ];
    final hour12 = dt.hour % 12 == 0 ? 12 : dt.hour % 12;
    final ampm = dt.hour >= 12 ? 'PM' : 'AM';
    final min = dt.minute.toString().padLeft(2, '0');
    return '${dt.day} ${months[dt.month - 1]} ${dt.year}, $hour12:$min $ampm';
  }

  static String statusLabel(String status) {
    switch (status) {
      case 'Pending':
        return 'Pending';
      case 'Accepted':
        return 'Order Accepted';
      case 'Started':
        return 'Started';
      case 'OutForDelivery':
        return 'Out for Delivery';
      case 'Completed':
        return 'Completed';
      case 'Cancelled':
        return 'Cancelled';
      default:
        return status;
    }
  }

  static String statusDescription(String status) {
    switch (status) {
      case 'Pending':
        return 'Customer placed delivery order';
      case 'Accepted':
        return 'Delivery partner accepted / start order';
      case 'Started':
        return 'Kitchen / dispatch preparation started';
      case 'OutForDelivery':
        return 'Picked up by partner & on the way';
      case 'Completed':
        return 'Delivered to customer (moves to Sales History)';
      case 'Cancelled':
        return 'Order cancelled before delivery';
      default:
        return '';
    }
  }

  static IconData statusIcon(String status) {
    switch (status) {
      case 'Pending':
        return Icons.hourglass_top_rounded;
      case 'Accepted':
        return Icons.check_circle_outline_rounded;
      case 'Started':
        return Icons.restaurant_rounded;
      case 'OutForDelivery':
        return Icons.local_shipping_rounded;
      case 'Completed':
        return Icons.verified_rounded;
      case 'Cancelled':
        return Icons.cancel_rounded;
      default:
        return Icons.info_outline_rounded;
    }
  }

  static Color statusBg(String status) {
    switch (status) {
      case 'Pending':
        return const Color(0xFFFEF3C7);
      case 'Accepted':
        return const Color(0xFFDBEAFE);
      case 'Started':
        return const Color(0xFFE0E7FF);
      case 'OutForDelivery':
        return const Color(0xFFDCFCE7);
      case 'Completed':
        return const Color(0xFFD1FAE5);
      case 'Cancelled':
        return const Color(0xFFFEE2E2);
      default:
        return const Color(0xFFF1F5F9);
    }
  }

  static Color statusFg(String status) {
    switch (status) {
      case 'Pending':
        return const Color(0xFFB45309);
      case 'Accepted':
        return const Color(0xFF1D4ED8);
      case 'Started':
        return const Color(0xFF4338CA);
      case 'OutForDelivery':
        return const Color(0xFF15803D);
      case 'Completed':
        return const Color(0xFF065F46);
      case 'Cancelled':
        return const Color(0xFFDC2626);
      default:
        return const Color(0xFF475569);
    }
  }

  static Color statusBorder(String status) {
    switch (status) {
      case 'Pending':
        return const Color(0xFFFDE68A);
      case 'Accepted':
        return const Color(0xFFBFDBFE);
      case 'Started':
        return const Color(0xFFC7D2FE);
      case 'OutForDelivery':
        return const Color(0xFFBBF7D0);
      case 'Completed':
        return const Color(0xFFA7F3D0);
      case 'Cancelled':
        return const Color(0xFFFECACA);
      default:
        return const Color(0xFFE2E8F0);
    }
  }

  static List<Map<String, dynamic>> extractItems(Map<String, dynamic> ord) {
    final raw = ord['order_items'];
    if (raw is List) {
      return raw.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
    }
    return const [];
  }

  static Widget buildStatusBadge(String status) {
    final fg = statusFg(status);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: statusBg(status),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: statusBorder(status)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(statusIcon(status), size: 13.5, color: fg),
          const SizedBox(width: 5),
          Text(
            statusLabel(status),
            style: GoogleFonts.inter(
              fontSize: 12,
              fontWeight: FontWeight.w700,
              color: fg,
            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
          ),
        ],
      ),
    );
  }

  static Widget buildPaymentBadge(String paymentMethod, String paymentStatus) {
    final isPaid = paymentStatus.trim().toLowerCase() == 'paid';
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: isPaid ? const Color(0xFFECFDF5) : const Color(0xFFFFFBEB),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(
          color: isPaid ? const Color(0xFFA7F3D0) : const Color(0xFFFDE68A),
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            isPaid ? Icons.check_circle_rounded : Icons.schedule_rounded,
            size: 13.5,
            color: isPaid ? const Color(0xFF047857) : const Color(0xFFB45309),
          ),
          const SizedBox(width: 5),
          Text(
            '$paymentMethod · $paymentStatus',
            style: GoogleFonts.inter(
              fontSize: 11.5,
              fontWeight: FontWeight.w700,
              color: isPaid ? const Color(0xFF065F46) : const Color(0xFF92400E),
            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
          ),
        ],
      ),
    );
  }

  /// Renders an individual delivery order line item neatly with quantity badge,
  /// variations, modifiers, combos, notes, unit price math, and total.
  static Widget buildDeliveryItemTile(
    Map<String, dynamic> item, {
    bool compact = false,
  }) {
    final qty = AppConstants.parseInt(item['quantity'], 1).clamp(1, 99999);
    final unitPrice = AppConstants.parseDouble(item['price']);
    final lineTotal = item['total'] != null
        ? AppConstants.parseDouble(item['total'])
        : unitPrice * qty;
    final name = item['product_name']?.toString().trim().isNotEmpty == true
        ? item['product_name'].toString().trim()
        : 'Product';
    final varLabel = item['variation_label']?.toString().trim() ?? '';
    final notes = item['notes']?.toString().trim() ?? '';

    final rawMods = item['modifiers'] ?? item['resolved_modifiers'];
    final modLabels = <String>[];
    if (rawMods is List) {
      for (final m in rawMods) {
        if (m is Map) {
          final mName = (m['name'] ?? m['modifier_name'] ?? '').toString().trim();
          final mOpt = (m['option_name'] ?? '').toString().trim();
          if (mName.isNotEmpty) {
            modLabels.add(mOpt.isNotEmpty ? '$mName: $mOpt' : mName);
          }
        } else if (m != null && m.toString().trim().isNotEmpty) {
          modLabels.add(m.toString().trim());
        }
      }
    }

    final rawCombos = item['combo_items'];
    final comboLabels = <String>[];
    if (rawCombos is List) {
      for (final c in rawCombos) {
        if (c is Map) {
          final cName = (c['product_name'] ?? c['name'] ?? '').toString().trim();
          final cQty = AppConstants.parseInt(c['quantity'], 1);
          if (cName.isNotEmpty) {
            comboLabels.add(cQty > 1 ? '$cName ×$cQty' : cName);
          }
        }
      }
    }

    return Padding(
      padding: EdgeInsets.symmetric(
        horizontal: compact ? 10 : 12,
        vertical: compact ? 8 : 11,
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            constraints: const BoxConstraints(minWidth: 32),
            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 4),
            decoration: BoxDecoration(
              color: AppConstants.posGreenLight,
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: AppConstants.posGreenBorder),
            ),
            alignment: Alignment.center,
            child: Text(
              '$qty×',
              style: GoogleFonts.inter(
                fontSize: compact ? 11.5 : 12.5,
                fontWeight: FontWeight.w800,
                color: AppConstants.posGreenDark,
              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  name,
                  style: GoogleFonts.inter(
                    fontSize: compact ? 13 : 14,
                    fontWeight: FontWeight.w700,
                    color: const Color(0xFF0F172A),
                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                ),
                if (varLabel.isNotEmpty) ...[
                  const SizedBox(height: 3),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                    decoration: BoxDecoration(
                      color: const Color(0xFFF1F5F9),
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Text(
                      varLabel,
                      style: GoogleFonts.inter(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        color: const Color(0xFF475569),
                      ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                    ),
                  ),
                ],
                if (comboLabels.isNotEmpty) ...[
                  const SizedBox(height: 3),
                  Text(
                    'Combo: ${comboLabels.join(', ')}',
                    style: GoogleFonts.inter(
                      fontSize: 11.5,
                      color: const Color(0xFF475569),
                    ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                  ),
                ],
                if (modLabels.isNotEmpty) ...[
                  const SizedBox(height: 3),
                  Wrap(
                    spacing: 5,
                    runSpacing: 4,
                    children: modLabels
                        .map(
                          (m) => Container(
                            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                            decoration: BoxDecoration(
                              color: const Color(0xFFECFDF5),
                              borderRadius: BorderRadius.circular(5),
                            ),
                            child: Text(
                              '+ $m',
                              style: GoogleFonts.inter(
                                fontSize: 11,
                                fontWeight: FontWeight.w600,
                                color: const Color(0xFF047857),
                              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                            ),
                          ),
                        )
                        .toList(),
                  ),
                ],
                if (notes.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Icon(Icons.sticky_note_2_outlined, size: 13, color: Color(0xFFD97706)),
                      const SizedBox(width: 4),
                      Expanded(
                        child: Text(
                          notes,
                          style: GoogleFonts.inter(
                            fontSize: 11.5,
                            fontStyle: FontStyle.italic,
                            color: const Color(0xFF92400E),
                          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                        ),
                      ),
                    ],
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(width: 12),
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text(
                '${AppConstants.currencySymbol}${lineTotal.toStringAsFixed(2)}',
                style: GoogleFonts.inter(
                  fontSize: compact ? 13 : 14,
                  fontWeight: FontWeight.w800,
                  color: const Color(0xFF0F172A),
                ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
              ),
              if (qty > 1 || !compact)
                Text(
                  '${AppConstants.currencySymbol}${unitPrice.toStringAsFixed(2)} each',
                  style: GoogleFonts.inter(
                    fontSize: 11,
                    color: const Color(0xFF64748B),
                    fontWeight: FontWeight.w500,
                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Polished Assign / Change Delivery Partner modal. Returns selected partner ID or null.
Future<int?> showDeliveryPartnerDialog({
  required BuildContext context,
  required Map<String, dynamic> order,
  required List<Map<String, dynamic>> partners,
}) async {
  final currentPartnerId = order['delivery_partner_id'] != null
      ? AppConstants.parseInt(order['delivery_partner_id'])
      : null;
  final isChanging = currentPartnerId != null && currentPartnerId > 0;
  int? selectedPartnerId = currentPartnerId ??
      (partners.isNotEmpty ? AppConstants.parseInt(partners.first['id']) : null);
  String query = '';

  return showDialog<int>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setDialogState) {
        final filtered = query.trim().isEmpty
            ? partners
            : partners.where((p) {
                final q = query.trim().toLowerCase();
                final name = (p['name'] ?? '').toString().toLowerCase();
                final phone = (p['phone'] ?? '').toString().toLowerCase();
                return name.contains(q) || phone.contains(q);
              }).toList();

        return Dialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
          backgroundColor: Colors.white,
          insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 460),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Header
                Container(
                  padding: const EdgeInsets.fromLTRB(20, 18, 16, 16),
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
                          color: AppConstants.posGreenLight,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: AppConstants.posGreenBorder),
                        ),
                        child: const Icon(
                          Icons.person_pin_circle_rounded,
                          color: AppConstants.posGreenDark,
                          size: 22,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              isChanging ? 'Change Delivery Partner' : 'Assign Delivery Partner',
                              style: GoogleFonts.inter(
                                fontSize: 16.5,
                                fontWeight: FontWeight.w800,
                                color: const Color(0xFF0F172A),
                              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              'Order #${order['order_number'] ?? order['id']} · Select an active branch rider',
                              style: GoogleFonts.inter(
                                fontSize: 12.5,
                                color: const Color(0xFF64748B),
                                fontWeight: FontWeight.w500,
                              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                            ),
                          ],
                        ),
                      ),
                      IconButton(
                        onPressed: () => Navigator.pop(ctx),
                        icon: const Icon(Icons.close_rounded, color: Color(0xFF64748B)),
                        tooltip: 'Close',
                      ),
                    ],
                  ),
                ),

                // Content
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 16, 20, 16),
                  child: partners.isEmpty
                      ? Container(
                          padding: const EdgeInsets.all(18),
                          decoration: BoxDecoration(
                            color: const Color(0xFFFFFBEB),
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(color: const Color(0xFFFDE68A)),
                          ),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Icon(Icons.info_outline_rounded, color: Color(0xFFD97706), size: 22),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Text(
                                  'No active delivery partners found for this business location. Please add active partners in Admin Panel → Food Delivery → Delivery Partners.',
                                  style: GoogleFonts.inter(
                                    fontSize: 13,
                                    color: const Color(0xFF92400E),
                                    height: 1.45,
                                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                ),
                              ),
                            ],
                          ),
                        )
                      : Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (partners.length > 4) ...[
                              SizedBox(
                                height: 42,
                                child: TextField(
                                  onChanged: (v) => setDialogState(() => query = v),
                                  style: GoogleFonts.inter(
                                    fontSize: 13.5,
                                    fontWeight: FontWeight.w500,
                                    color: Colors.black,
                                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                  cursorColor: Colors.black,
                                  textAlignVertical: TextAlignVertical.center,
                                  decoration: InputDecoration(
                                    hintText: 'Search partner by name or phone...',
                                    hintStyle: GoogleFonts.inter(
                                      fontSize: 13,
                                      color: const Color(0xFF64748B),
                                    ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                    prefixIcon: const Icon(
                                      Icons.search_rounded,
                                      size: 18,
                                      color: Color(0xFF475569),
                                    ),
                                    prefixIconConstraints: const BoxConstraints(
                                      minWidth: 38,
                                      minHeight: 38,
                                    ),
                                    isDense: true,
                                    filled: true,
                                    fillColor: const Color(0xFFF8FAFC),
                                    contentPadding: const EdgeInsets.symmetric(
                                      horizontal: 12,
                                      vertical: 10,
                                    ),
                                    border: OutlineInputBorder(
                                      borderRadius: BorderRadius.circular(11),
                                      borderSide: const BorderSide(color: Color(0xFFE2E8F0)),
                                    ),
                                    enabledBorder: OutlineInputBorder(
                                      borderRadius: BorderRadius.circular(11),
                                      borderSide: const BorderSide(color: Color(0xFFE2E8F0)),
                                    ),
                                    focusedBorder: OutlineInputBorder(
                                      borderRadius: BorderRadius.circular(11),
                                      borderSide: const BorderSide(
                                        color: AppConstants.posGreenDark,
                                        width: 1.4,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                              const SizedBox(height: 12),
                            ],
                            ConstrainedBox(
                              constraints: const BoxConstraints(maxHeight: 320),
                              child: filtered.isEmpty
                                  ? Padding(
                                      padding: const EdgeInsets.symmetric(vertical: 24),
                                      child: Text(
                                        'No matching delivery partners.',
                                        style: GoogleFonts.inter(fontSize: 13, color: const Color(0xFF64748B)).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                      ),
                                    )
                                  : ListView.separated(
                                      shrinkWrap: true,
                                      itemCount: filtered.length,
                                      separatorBuilder: (_, _) => const SizedBox(height: 8),
                                      itemBuilder: (context, idx) {
                                        final p = filtered[idx];
                                        final pid = AppConstants.parseInt(p['id']);
                                        final name = p['name']?.toString().trim() ?? 'Partner';
                                        final phone = p['phone']?.toString().trim() ?? '—';
                                        final isSelected = selectedPartnerId == pid;
                                        final isCurrent = currentPartnerId == pid;
                                        final initial = name.isNotEmpty ? name[0].toUpperCase() : 'P';

                                        return InkWell(
                                          onTap: () => setDialogState(() => selectedPartnerId = pid),
                                          borderRadius: BorderRadius.circular(13),
                                          child: AnimatedContainer(
                                            duration: const Duration(milliseconds: 180),
                                            curve: Curves.easeOutCubic,
                                            padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 11),
                                            decoration: BoxDecoration(
                                              color: isSelected
                                                  ? const Color(0xFFF0FDF4)
                                                  : const Color(0xFFFFFFFF),
                                              borderRadius: BorderRadius.circular(13),
                                              border: Border.all(
                                                color: isSelected
                                                    ? AppConstants.posGreen
                                                    : const Color(0xFFE2E8F0),
                                                width: isSelected ? 1.8 : 1.2,
                                              ),
                                              boxShadow: isSelected
                                                  ? [
                                                      BoxShadow(
                                                        color: AppConstants.posGreen.withValues(alpha: 0.12),
                                                        blurRadius: 8,
                                                        offset: const Offset(0, 2),
                                                      ),
                                                    ]
                                                  : null,
                                            ),
                                            child: Row(
                                              children: [
                                                CircleAvatar(
                                                  radius: 19,
                                                  backgroundColor: isSelected
                                                      ? AppConstants.posGreenDark
                                                      : const Color(0xFFE2E8F0),
                                                  child: Text(
                                                    initial,
                                                    style: GoogleFonts.inter(
                                                      fontWeight: FontWeight.w800,
                                                      fontSize: 14,
                                                      color: isSelected ? Colors.white : const Color(0xFF475569),
                                                    ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                                  ),
                                                ),
                                                const SizedBox(width: 12),
                                                Expanded(
                                                  child: Column(
                                                    crossAxisAlignment: CrossAxisAlignment.start,
                                                    children: [
                                                      Row(
                                                        children: [
                                                          Flexible(
                                                            child: Text(
                                                              name,
                                                              maxLines: 1,
                                                              overflow: TextOverflow.ellipsis,
                                                              style: GoogleFonts.inter(
                                                                fontSize: 14,
                                                                fontWeight: FontWeight.w700,
                                                                color: const Color(0xFF0F172A),
                                                              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                                            ),
                                                          ),
                                                          if (isCurrent) ...[
                                                            const SizedBox(width: 6),
                                                            Container(
                                                              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                                              decoration: BoxDecoration(
                                                                color: const Color(0xFFDBEAFE),
                                                                borderRadius: BorderRadius.circular(999),
                                                              ),
                                                              child: Text(
                                                                'Current',
                                                                style: GoogleFonts.inter(
                                                                  fontSize: 10.5,
                                                                  fontWeight: FontWeight.w700,
                                                                  color: const Color(0xFF1D4ED8),
                                                                ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                                              ),
                                                            ),
                                                          ],
                                                        ],
                                                      ),
                                                      const SizedBox(height: 2),
                                                      Row(
                                                        children: [
                                                          const Icon(Icons.phone_outlined, size: 13, color: Color(0xFF64748B)),
                                                          const SizedBox(width: 4),
                                                          Text(
                                                            phone,
                                                            style: GoogleFonts.inter(
                                                              fontSize: 12.5,
                                                              color: const Color(0xFF64748B),
                                                              fontWeight: FontWeight.w500,
                                                            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                                          ),
                                                        ],
                                                      ),
                                                    ],
                                                  ),
                                                ),
                                                AnimatedScale(
                                                  duration: const Duration(milliseconds: 160),
                                                  scale: isSelected ? 1.0 : 0.9,
                                                  child: Icon(
                                                    isSelected
                                                        ? Icons.check_circle_rounded
                                                        : Icons.radio_button_unchecked_rounded,
                                                    color: isSelected
                                                        ? AppConstants.posGreenDark
                                                        : const Color(0xFFCBD5E1),
                                                    size: 22,
                                                  ),
                                                ),
                                              ],
                                            ),
                                          ),
                                        );
                                      },
                                    ),
                            ),
                          ],
                        ),
                ),

                // Footer
                Container(
                  padding: const EdgeInsets.fromLTRB(20, 12, 20, 16),
                  decoration: const BoxDecoration(
                    color: Color(0xFFF8FAFC),
                    borderRadius: BorderRadius.vertical(bottom: Radius.circular(20)),
                    border: Border(top: BorderSide(color: Color(0xFFE2E8F0))),
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      OutlinedButton(
                        onPressed: () => Navigator.pop(ctx),
                        style: OutlinedButton.styleFrom(
                          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                        ),
                        child: Text('Cancel', style: GoogleFonts.inter(fontWeight: FontWeight.w600).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil'])),
                      ),
                      if (partners.isNotEmpty) ...[
                        const SizedBox(width: 10),
                        ElevatedButton.icon(
                          onPressed: selectedPartnerId == null
                              ? null
                              : () => Navigator.pop(ctx, selectedPartnerId),
                          style: ElevatedButton.styleFrom(
                            backgroundColor: AppConstants.posGreenDark,
                            foregroundColor: Colors.white,
                            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                          ),
                          icon: const Icon(Icons.check_rounded, size: 18),
                          label: Text(
                            isChanging ? 'Update Partner' : 'Assign Partner',
                            style: GoogleFonts.inter(fontWeight: FontWeight.w700).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                          ),
                        ),
                      ],
                    ],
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

/// Polished Update Delivery Status popup. Returns chosen target status string or null.
Future<String?> showDeliveryStatusDialog({
  required BuildContext context,
  required Map<String, dynamic> order,
  required List<String> nextChoices,
}) async {
  String chosen = nextChoices.first;
  final currentStatus = order['delivery_status']?.toString() ?? 'Pending';
  final partnerName = order['partner_name']?.toString().trim() ?? 'Partner';

  return showDialog<String>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setDialogState) => Dialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        backgroundColor: Colors.white,
        insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 480),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Header
              Container(
                padding: const EdgeInsets.fromLTRB(20, 18, 16, 16),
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
                        color: AppConstants.posGreenLight,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: AppConstants.posGreenBorder),
                      ),
                      child: const Icon(
                        Icons.sync_alt_rounded,
                        color: AppConstants.posGreenDark,
                        size: 22,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Update Delivery Status',
                            style: GoogleFonts.inter(
                              fontSize: 16.5,
                              fontWeight: FontWeight.w800,
                              color: const Color(0xFF0F172A),
                            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                          ),
                          const SizedBox(height: 3),
                          Row(
                            children: [
                              Text(
                                'Order #${order['order_number'] ?? order['id']} · ',
                                style: GoogleFonts.inter(
                                  fontSize: 12.5,
                                  color: const Color(0xFF64748B),
                                  fontWeight: FontWeight.w600,
                                ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                              ),
                              DeliveryUiHelper.buildStatusBadge(currentStatus),
                            ],
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      onPressed: () => Navigator.pop(ctx),
                      icon: const Icon(Icons.close_rounded, color: Color(0xFF64748B)),
                    ),
                  ],
                ),
              ),

              // Body
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 16, 20, 16),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // Assigned Partner banner
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                      decoration: BoxDecoration(
                        color: const Color(0xFFECFDF5),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: const Color(0xFFA7F3D0)),
                      ),
                      child: Row(
                        children: [
                          const Icon(Icons.delivery_dining_rounded, size: 18, color: AppConstants.posGreenDark),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              'Assigned Partner: $partnerName',
                              style: GoogleFonts.inter(
                                fontSize: 13,
                                fontWeight: FontWeight.w700,
                                color: const Color(0xFF065F46),
                              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 14),
                    Text(
                      'Select the next delivery stage:',
                      style: GoogleFonts.inter(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w700,
                        color: const Color(0xFF475569),
                      ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                    ),
                    const SizedBox(height: 10),
                    ...nextChoices.map((st) {
                      final isSelected = chosen == st;
                      final fg = DeliveryUiHelper.statusFg(st);
                      final bg = DeliveryUiHelper.statusBg(st);
                      return Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: InkWell(
                          onTap: () => setDialogState(() => chosen = st),
                          borderRadius: BorderRadius.circular(13),
                          child: AnimatedContainer(
                            duration: const Duration(milliseconds: 180),
                            curve: Curves.easeOutCubic,
                            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                            decoration: BoxDecoration(
                              color: isSelected ? const Color(0xFFF0FDF4) : Colors.white,
                              borderRadius: BorderRadius.circular(13),
                              border: Border.all(
                                color: isSelected ? AppConstants.posGreen : const Color(0xFFE2E8F0),
                                width: isSelected ? 1.8 : 1.2,
                              ),
                              boxShadow: isSelected
                                  ? [
                                      BoxShadow(
                                        color: AppConstants.posGreen.withValues(alpha: 0.12),
                                        blurRadius: 8,
                                        offset: const Offset(0, 2),
                                      ),
                                    ]
                                  : null,
                            ),
                            child: Row(
                              children: [
                                Container(
                                  width: 36,
                                  height: 36,
                                  decoration: BoxDecoration(
                                    color: bg,
                                    borderRadius: BorderRadius.circular(10),
                                  ),
                                  child: Icon(DeliveryUiHelper.statusIcon(st), color: fg, size: 19),
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        DeliveryUiHelper.statusLabel(st),
                                        style: GoogleFonts.inter(
                                          fontSize: 14,
                                          fontWeight: FontWeight.w700,
                                          color: const Color(0xFF0F172A),
                                        ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                      ),
                                      const SizedBox(height: 2),
                                      Text(
                                        DeliveryUiHelper.statusDescription(st),
                                        style: GoogleFonts.inter(
                                          fontSize: 12,
                                          color: const Color(0xFF64748B),
                                        ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                      ),
                                    ],
                                  ),
                                ),
                                Icon(
                                  isSelected
                                      ? Icons.check_circle_rounded
                                      : Icons.radio_button_unchecked_rounded,
                                  color: isSelected
                                      ? AppConstants.posGreenDark
                                      : const Color(0xFFCBD5E1),
                                  size: 22,
                                ),
                              ],
                            ),
                          ),
                        ),
                      );
                    }),
                  ],
                ),
              ),

              // Footer
              Container(
                padding: const EdgeInsets.fromLTRB(20, 12, 20, 16),
                decoration: const BoxDecoration(
                  color: Color(0xFFF8FAFC),
                  borderRadius: BorderRadius.vertical(bottom: Radius.circular(20)),
                  border: Border(top: BorderSide(color: Color(0xFFE2E8F0))),
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    OutlinedButton(
                      onPressed: () => Navigator.pop(ctx),
                      style: OutlinedButton.styleFrom(
                        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                      ),
                      child: Text('Cancel', style: GoogleFonts.inter(fontWeight: FontWeight.w600).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil'])),
                    ),
                    const SizedBox(width: 10),
                    ElevatedButton.icon(
                      onPressed: () => Navigator.pop(ctx, chosen),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppConstants.posGreenDark,
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                      ),
                      icon: const Icon(Icons.check_rounded, size: 18),
                      label: Text('Confirm Status', style: GoogleFonts.inter(fontWeight: FontWeight.w700).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil'])),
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

/// Shared clean confirmation dialog for Cancel & Delete delivery order actions.
Future<bool> showDeliveryConfirmActionDialog({
  required BuildContext context,
  required Map<String, dynamic> order,
  required bool isDelete,
}) async {
  final accent = isDelete ? AppConstants.posRed : const Color(0xFFD97706);
  final softBg = isDelete ? const Color(0xFFFEF2F2) : const Color(0xFFFFFBEB);
  final borderCol = isDelete ? const Color(0xFFFECACA) : const Color(0xFFFDE68A);
  final icon = isDelete ? Icons.delete_forever_rounded : Icons.cancel_rounded;
  final title = isDelete ? 'Delete Delivery Order' : 'Cancel Delivery Order';
  final description = isDelete
      ? 'This will permanently remove this delivery order from the system. This action cannot be undone.'
      : 'This delivery order will be marked Cancelled, removed from the active Delivery screen, and excluded from Sales History.';
  final confirmLabel = isDelete ? 'Yes, Delete Order' : 'Yes, Cancel Order';
  final keepLabel = isDelete ? 'Keep Order' : 'Go Back';

  final res = await showDialog<bool>(
    context: context,
    builder: (ctx) => Dialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      backgroundColor: Colors.white,
      insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 430),
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 58,
                height: 58,
                decoration: BoxDecoration(
                  color: softBg,
                  shape: BoxShape.circle,
                  border: Border.all(color: borderCol, width: 1.5),
                ),
                child: Icon(icon, size: 30, color: accent),
              ),
              const SizedBox(height: 14),
              Text(
                title,
                textAlign: TextAlign.center,
                style: GoogleFonts.inter(
                  fontSize: 18,
                  fontWeight: FontWeight.w800,
                  color: const Color(0xFF0F172A),
                ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
              ),
              const SizedBox(height: 8),
              Text(
                description,
                textAlign: TextAlign.center,
                style: GoogleFonts.inter(
                  fontSize: 13.5,
                  color: const Color(0xFF64748B),
                  height: 1.45,
                ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
              ),
              const SizedBox(height: 16),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                decoration: BoxDecoration(
                  color: const Color(0xFFF8FAFC),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: const Color(0xFFE2E8F0)),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '#${order['order_number'] ?? order['id']}',
                            style: GoogleFonts.inter(
                              fontSize: 14,
                              fontWeight: FontWeight.w800,
                              color: const Color(0xFF0F172A),
                            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            '${order['customer_name'] ?? 'Customer'}${order['customer_phone'] != null ? ' · ${order['customer_phone']}' : ''}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: GoogleFonts.inter(
                              fontSize: 12,
                              color: const Color(0xFF64748B),
                            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                          ),
                        ],
                      ),
                    ),
                    Text(
                      '${AppConstants.currencySymbol}${AppConstants.parseDouble(order['grand_total']).toStringAsFixed(2)}',
                      style: GoogleFonts.inter(
                        fontSize: 15,
                        fontWeight: FontWeight.w800,
                        color: const Color(0xFF0F172A),
                      ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 22),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: () => Navigator.pop(ctx, false),
                      style: OutlinedButton.styleFrom(
                        padding: const EdgeInsets.symmetric(vertical: 13),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(11)),
                        side: const BorderSide(color: Color(0xFFCBD5E1)),
                      ),
                      child: Text(
                        keepLabel,
                        style: GoogleFonts.inter(
                          fontWeight: FontWeight.w700,
                          color: const Color(0xFF334155),
                        ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: ElevatedButton(
                      onPressed: () => Navigator.pop(ctx, true),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: accent,
                        foregroundColor: Colors.white,
                        elevation: 0,
                        padding: const EdgeInsets.symmetric(vertical: 13),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(11)),
                      ),
                      child: Text(
                        confirmLabel,
                        style: GoogleFonts.inter(fontWeight: FontWeight.w700).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    ),
  );
  return res == true;
}
