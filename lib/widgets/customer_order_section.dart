import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../constants/app_constants.dart';
import '../services/customer_service.dart';
import '../utils/currency.dart';
import 'add_customer_dialog.dart';
import 'customer_details_dialog.dart';
import 'dotted_divider.dart';

/// Customer Details section in Dine-In and QuickSale cart footer.
/// Includes:
/// - Top Dotted Divider
/// - Add Customer / Customer Details button on the left
/// - Customer Name & Phone Number (or "Walk-in") on the right
class CustomerOrderSection extends StatelessWidget {
  final int? customerId;
  final String? customerName;
  final String? customerPhone;
  final double? customerCredits;
  final int? customerPoints;
  final ValueChanged<CustomerDialogResult> onCustomerChanged;

  const CustomerOrderSection({
    super.key,
    this.customerId,
    required this.customerName,
    required this.customerPhone,
    this.customerCredits,
    this.customerPoints,
    required this.onCustomerChanged,
  });

  bool get hasCustomer =>
      (customerPhone != null && customerPhone!.trim().isNotEmpty) ||
      (customerName != null &&
          customerName!.trim().isNotEmpty &&
          customerName!.trim().toLowerCase() != 'walk-in');

  Future<void> _openDialog(BuildContext context) async {
    if (hasCustomer) {
      int? resolvedId = (customerId != null && customerId! > 0) ? customerId : null;
      String resolvedName = customerName?.isNotEmpty == true ? customerName! : 'Customer';
      String resolvedPhone = customerPhone ?? '';
      double? resolvedCredits = customerCredits;
      int? resolvedPoints = customerPoints;

      // If customer is attached by phone but ID wasn't hydrated yet, resolve via lookup
      if (resolvedId == null && resolvedPhone.trim().isNotEmpty) {
        try {
          final lookup = await CustomerService.instance.lookupCustomer(resolvedPhone.trim());
          if (lookup['success'] == true && lookup['found'] == true && lookup['customer'] is Map) {
            final cust = Map<String, dynamic>.from(lookup['customer'] as Map);
            final parsedId = AppConstants.parseInt(cust['id']);
            if (parsedId > 0) {
              resolvedId = parsedId;
              resolvedName = cust['name']?.toString().trim().isNotEmpty == true
                  ? cust['name'].toString().trim()
                  : resolvedName;
              resolvedPhone = cust['phone']?.toString().trim().isNotEmpty == true
                  ? cust['phone'].toString().trim()
                  : resolvedPhone;
              resolvedCredits = AppConstants.parseDouble(cust['credits']);
              resolvedPoints = AppConstants.parseInt(cust['points']);
            }
          }
        } catch (_) {}
      }

      if (!context.mounted) return;

      if (resolvedId != null && resolvedId > 0) {
        final result = await showCustomerDetailsDialog(
          context,
          customerId: resolvedId,
          customerName: resolvedName,
          customerPhone: resolvedPhone,
          initialCredits: resolvedCredits,
          initialPoints: resolvedPoints,
        );
        if (result != null) {
          onCustomerChanged(result);
        }
        return;
      }
    }

    final result = await showAddCustomerDialog(
      context,
      currentName: customerName,
      currentPhone: customerPhone,
    );
    if (result != null) {
      onCustomerChanged(result);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // 1. Dotted divider below Discount & Coupon buttons
        const DottedDivider(
          height: 1.0,
          color: Color(0xFFD1D5DB),
          dotRadius: 1.5,
          spacing: 4.0,
        ),
        const SizedBox(height: 10),

        // 2. Customer Action Row: Button on Left, Customer info or "Walk-in" on Right
        Row(
          children: [
            // Left: Add Customer / Customer Details Button
            GestureDetector(
              onTap: () => _openDialog(context),
              child: Container(
                height: 38,
                padding: const EdgeInsets.symmetric(horizontal: 12),
                decoration: BoxDecoration(
                  color: hasCustomer
                      ? AppConstants.posGreenLight
                      : const Color(0xFFF3F4F6),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: hasCustomer
                        ? AppConstants.posGreenBorder
                        : const Color(0xFFE5E7EB),
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      hasCustomer
                          ? Icons.person_rounded
                          : Icons.person_add_alt_1_outlined,
                      size: 16,
                      color: hasCustomer
                          ? AppConstants.posGreenDark
                          : AppConstants.posTextDark,
                    ),
                    const SizedBox(width: 6),
                    Text(
                      hasCustomer ? 'Customer Details' : 'Add Customer',
                      style: GoogleFonts.inter(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: hasCustomer
                            ? AppConstants.posGreenDark
                            : AppConstants.posTextDark,
                      ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(width: 10),

            // Right: Customer Name & Phone OR "Walk-in"
            Expanded(
              child: GestureDetector(
                onTap: () => _openDialog(context),
                behavior: HitTestBehavior.opaque,
                child: Align(
                  alignment: Alignment.centerRight,
                  child: hasCustomer
                      ? Column(
                          crossAxisAlignment: CrossAxisAlignment.end,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              customerName?.isNotEmpty == true
                                  ? customerName!
                                  : 'Customer',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: GoogleFonts.inter(
                                fontSize: 13,
                                fontWeight: FontWeight.w700,
                                color: AppConstants.posTextDark,
                              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                            ),
                            const SizedBox(height: 1),
                            Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                if (customerCredits != null) ...[
                                  Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                                    decoration: BoxDecoration(
                                      color: const Color(0xFFF0FDF4),
                                      borderRadius: BorderRadius.circular(4),
                                      border: Border.all(color: const Color(0xFFBBF7D0), width: 0.8),
                                    ),
                                    child: Text(
                                      'Cr: ${formatCurrency(customerCredits!)}',
                                      style: GoogleFonts.inter(
                                        fontSize: 10.5,
                                        fontWeight: FontWeight.w700,
                                        color: const Color(0xFF15803D),
                                      ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                    ),
                                  ),
                                  const SizedBox(width: 6),
                                ],
                                if (customerPoints != null) ...[
                                  Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                                    decoration: BoxDecoration(
                                      color: const Color(0xFFEFF6FF),
                                      borderRadius: BorderRadius.circular(4),
                                      border: Border.all(color: const Color(0xFFBFDBFE), width: 0.8),
                                    ),
                                    child: Text(
                                      'Pts: $customerPoints',
                                      style: GoogleFonts.inter(
                                        fontSize: 10.5,
                                        fontWeight: FontWeight.w700,
                                        color: const Color(0xFF1D4ED8),
                                      ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                    ),
                                  ),
                                  const SizedBox(width: 6),
                                ],
                                if (customerPhone?.isNotEmpty == true)
                                  Flexible(
                                    child: Text(
                                      customerPhone!,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: GoogleFonts.inter(
                                        fontSize: 11.5,
                                        fontWeight: FontWeight.w500,
                                        color: AppConstants.posTextMedium,
                                      ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                    ),
                                  ),
                              ],
                            ),
                          ],
                        )
                      : Text(
                          'Walk-in',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: GoogleFonts.inter(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            color: AppConstants.posTextMedium,
                          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                        ),
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }
}
