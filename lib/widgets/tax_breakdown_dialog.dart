import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../constants/app_constants.dart';
import '../models/tax_model.dart';
import '../utils/currency.dart';
import '../utils/order_pricing.dart';

/// Displays the individual taxes belonging to the cart's active Tax Group in a
/// clean popup dialog when the cashier taps the Tax Group name in the cart.
Future<void> showCartTaxBreakdownDialog(
  BuildContext context, {
  required String taxGroupName,
  required double taxPercentage,
  required double taxableSubtotal,
  required double totalTaxAmount,
  required List<OrderTaxBreakdownItem> taxBreakdown,
}) {
  return showDialog<void>(
    context: context,
    builder: (ctx) => Dialog(
      backgroundColor: Colors.white,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 400),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 18, 20, 18),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Container(
                    width: 34,
                    height: 34,
                    decoration: BoxDecoration(
                      color: AppConstants.posGreenLight,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: const Icon(
                      Icons.receipt_long_rounded,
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
                          taxGroupName,
                          style: GoogleFonts.inter(
                            fontSize: 15,
                            fontWeight: FontWeight.w700,
                            color: AppConstants.posTextDark,
                          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                        ),
                        Text(
                          'Combined Rate: ${formatTaxPercentLabel(taxPercentage)}%',
                          style: GoogleFonts.inter(
                            fontSize: 12,
                            color: AppConstants.posTextLight,
                          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close_rounded, size: 20),
                    color: AppConstants.posTextLight,
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
                    onPressed: () => Navigator.of(ctx).pop(),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                decoration: BoxDecoration(
                  color: const Color(0xFFF8FAFC),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: const Color(0xFFE5E7EB)),
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      'Taxable Amount',
                      style: GoogleFonts.inter(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w500,
                        color: AppConstants.posTextMedium,
                      ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                    ),
                    Text(
                      formatCurrency(taxableSubtotal),
                      style: GoogleFonts.inter(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w700,
                        color: AppConstants.posTextDark,
                      ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              for (int i = 0; i < taxBreakdown.length; i++) ...[
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 5),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Expanded(
                        child: Row(
                          children: [
                            Flexible(
                              child: Text(
                                taxBreakdown[i].displayLabel,
                                style: GoogleFonts.inter(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w500,
                                  color: AppConstants.posTextDark,
                                ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                              ),
                            ),
                            if (taxBreakdown[i].taxSource == 'product_wise') ...[
                              const SizedBox(width: 6),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 6,
                                  vertical: 2,
                                ),
                                decoration: BoxDecoration(
                                  color: const Color(0xFFECFDF5),
                                  borderRadius: BorderRadius.circular(6),
                                  border: Border.all(
                                    color: const Color(0xFFA7F3D0),
                                  ),
                                ),
                                child: Text(
                                  'Product Tax',
                                  style: GoogleFonts.inter(
                                    fontSize: 10,
                                    fontWeight: FontWeight.w700,
                                    color: AppConstants.posGreenDark,
                                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                      Text(
                        '+ ${formatCurrency(taxBreakdown[i].taxAmount)}',
                        style: GoogleFonts.inter(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          color: AppConstants.posTextDark,
                        ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                      ),
                    ],
                  ),
                ),
                if (i < taxBreakdown.length - 1)
                  const Divider(height: 1, color: Color(0xFFE5E7EB)),
              ],
              const SizedBox(height: 8),
              const Divider(height: 1, color: AppConstants.posBorderMedium),
              const SizedBox(height: 10),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    'Total Tax (${formatTaxPercentLabel(taxPercentage)}%)',
                    style: GoogleFonts.inter(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w700,
                      color: AppConstants.posGreenDark,
                    ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                  ),
                  Text(
                    formatCurrency(totalTaxAmount),
                    style: GoogleFonts.inter(
                      fontSize: 14,
                      fontWeight: FontWeight.w800,
                      color: AppConstants.posGreenDark,
                    ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              SizedBox(
                height: 38,
                child: TextButton(
                  style: TextButton.styleFrom(
                    backgroundColor: AppConstants.posGreenLight,
                    foregroundColor: AppConstants.posGreenDark,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                  ),
                  onPressed: () => Navigator.of(ctx).pop(),
                  child: Text(
                    'Close',
                    style: GoogleFonts.inter(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                    ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

/// Summary row rendered in POS cart panels. When a business/cart [TaxGroupModel]
/// is active (`pricing.hasTaxGroup`), shows only the clickable Tax Group Name
/// which opens [showCartTaxBreakdownDialog] on tap; otherwise shows the fallback
/// single-rate Tax row.
class CartTaxSummaryRow extends StatelessWidget {
  final OrderPricingBreakdown pricing;

  const CartTaxSummaryRow({super.key, required this.pricing});

  @override
  Widget build(BuildContext context) {
    final hasProductWise = pricing.taxBreakdown.any(
      (t) => t.taxSource == 'product_wise',
    );
    final hasPopupGroup = pricing.taxBreakdown.isNotEmpty &&
        (pricing.hasTaxGroup || hasProductWise);
    if (!hasPopupGroup) {
      return Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(
            'Tax (${pricing.taxPercentage.toStringAsFixed(1)}%)',
            style: GoogleFonts.inter(
              fontSize: 12.5,
              color: AppConstants.posTextMedium,
            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
          ),
          Text(
            formatCurrency(pricing.taxAmount),
            style: GoogleFonts.inter(
              fontSize: 12.5,
              fontWeight: FontWeight.w600,
              color: AppConstants.posTextDark,
            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
          ),
        ],
      );
    }

    final groupName = pricing.hasTaxGroup
        ? pricing.taxGroupName!
        : 'Product & Cart Tax';
    final displayTitle = (pricing.hasTaxGroup && hasProductWise)
        ? '$groupName + Product Tax'
        : (pricing.hasTaxGroup
            ? '$groupName (${formatTaxPercentLabel(pricing.taxPercentage)}%)'
            : 'Tax Breakdown (${formatTaxPercentLabel(pricing.taxPercentage)}%)');
    return InkWell(
      borderRadius: BorderRadius.circular(6),
      onTap: () => showCartTaxBreakdownDialog(
        context,
        taxGroupName: (pricing.hasTaxGroup && hasProductWise)
            ? '$groupName + Product-Based Tax'
            : groupName,
        taxPercentage: pricing.taxPercentage,
        taxableSubtotal: pricing.taxableSubtotal,
        totalTaxAmount: pricing.taxAmount,
        taxBreakdown: pricing.taxBreakdown,
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 2),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Flexible(
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Flexible(
                    child: Text(
                      displayTitle,
                      overflow: TextOverflow.ellipsis,
                      style: GoogleFonts.inter(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                        color: AppConstants.posGreenDark,
                        decoration: TextDecoration.underline,
                        decorationColor: AppConstants.posGreenDark,
                      ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                    ),
                  ),
                  const SizedBox(width: 4),
                  const Icon(
                    Icons.info_outline_rounded,
                    size: 14,
                    color: AppConstants.posGreenDark,
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Text(
              formatCurrency(pricing.taxAmount),
              style: GoogleFonts.inter(
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
                color: AppConstants.posTextDark,
              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
            ),
          ],
        ),
      ),
    );
  }
}
