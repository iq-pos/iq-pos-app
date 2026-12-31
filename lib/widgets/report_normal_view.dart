import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../constants/app_constants.dart';
import '../models/tax_model.dart';
import '../services/receipt_service.dart';
import '../utils/currency.dart';

// ── Shared Parsing Helpers (mirror esc_pos.dart display rules without altering calculations) ──

double _num(dynamic val) {
  if (val == null) return 0.0;
  if (val is num) return val.toDouble();
  return double.tryParse(val.toString()) ?? 0.0;
}

double? _nullableNum(dynamic val) {
  if (val == null) return null;
  if (val is num) return val.toDouble();
  return double.tryParse(val.toString());
}

int _int(dynamic val) {
  if (val == null) return 0;
  if (val is int) return val;
  if (val is num) return val.toInt();
  return int.tryParse(val.toString()) ?? 0;
}

String _shortTs(dynamic raw) {
  if (raw == null) return '-';
  final s = raw.toString().trim();
  if (s.isEmpty) return '-';
  final hasZone = s.endsWith('Z') || RegExp(r'[+-]\d{2}:?\d{2}$').hasMatch(s);
  final parsed = DateTime.tryParse(s);
  if (parsed != null) {
    final dt = hasZone ? parsed.toLocal() : parsed;
    final y = dt.year.toString().padLeft(4, '0');
    final m = dt.month.toString().padLeft(2, '0');
    final d = dt.day.toString().padLeft(2, '0');
    final hh = dt.hour.toString().padLeft(2, '0');
    final mm = dt.minute.toString().padLeft(2, '0');
    return '$y-$m-$d $hh:$mm';
  }
  return s.length >= 16 ? s.substring(0, 16) : s;
}

({String title, List<String> variationLines}) _extractVariationMeta(
  Map<String, dynamic> prod,
) {
  final rawProductName = (prod['product_name']?.toString() ?? 'Product').trim();
  final rawParentName = prod['parent_product_name']?.toString().trim() ?? '';
  final rawVarLabel = prod['variation_label']?.toString().trim() ?? '';
  final rawOptions = prod['variation_options'];

  final variationLines = <String>[];
  if (rawOptions is List) {
    for (final entry in rawOptions.whereType<Map>()) {
      final attr =
          (entry['attribute_name'] ?? entry['name'] ?? '').toString().trim();
      final opt =
          (entry['option_name'] ?? entry['value'] ?? '').toString().trim();
      if (opt.isEmpty) continue;
      variationLines.add(attr.isNotEmpty ? '$attr: $opt' : opt);
    }
  }
  if (variationLines.isEmpty && rawVarLabel.isNotEmpty) {
    variationLines.add(rawVarLabel);
  }

  String title = rawParentName.isNotEmpty ? rawParentName : rawProductName;
  if (rawParentName.isEmpty &&
      variationLines.isNotEmpty &&
      rawVarLabel.isNotEmpty) {
    final suffix = '($rawVarLabel)';
    if (title.endsWith(suffix)) {
      title = title.substring(0, title.length - suffix.length).trim();
    }
  }
  return (
    title: title.isEmpty ? rawProductName : title,
    variationLines: variationLines,
  );
}

String _qtyText(num val) =>
    val == val.toInt() ? '${val.toInt()}' : val.toStringAsFixed(1);

// ── Shared Visual Building Blocks ───────────────────────────────────────────

const TextStyle _tabular = TextStyle(fontFeatures: [FontFeature.tabularFigures()]);

class _ReportBannerCard extends StatelessWidget {
  final ReportHeaderInfo headerInfo;
  final String title;
  final String subtitle;
  final IconData icon;
  final List<Widget> metaItems;

  const _ReportBannerCard({
    required this.headerInfo,
    required this.title,
    required this.subtitle,
    required this.icon,
    this.metaItems = const [],
  });

  @override
  Widget build(BuildContext context) {
    final addressParts = <String>[
      if (headerInfo.address != null && headerInfo.address!.trim().isNotEmpty)
        headerInfo.address!.trim(),
      if (headerInfo.addrLine1 != null &&
          headerInfo.addrLine1!.trim().isNotEmpty &&
          headerInfo.addrLine1!.trim() != headerInfo.address?.trim())
        headerInfo.addrLine1!.trim(),
      if (headerInfo.addrLine2 != null &&
          headerInfo.addrLine2!.trim().isNotEmpty)
        headerInfo.addrLine2!.trim(),
    ];

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppConstants.posBorder),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.03),
            blurRadius: 10,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          LayoutBuilder(
            builder: (context, constraints) {
              final stacked = constraints.maxWidth < 600;
              final left = Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Container(
                    width: 44,
                    height: 44,
                    decoration: BoxDecoration(
                      color: AppConstants.posGreenLight,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: AppConstants.posGreenBorder),
                    ),
                    child: Icon(
                      icon,
                      color: AppConstants.posGreenDark,
                      size: 22,
                    ),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          title,
                          style: GoogleFonts.inter(
                            fontSize: 18,
                            fontWeight: FontWeight.w800,
                            color: AppConstants.posTextDark,
                          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          subtitle,
                          style: GoogleFonts.inter(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w500,
                            color: AppConstants.posTextMedium,
                          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                        ),
                      ],
                    ),
                  ),
                ],
              );

              final right = Column(
                crossAxisAlignment: stacked
                    ? CrossAxisAlignment.start
                    : CrossAxisAlignment.end,
                children: [
                  if (headerInfo.businessName.trim().isNotEmpty)
                    Text(
                      headerInfo.businessName.trim(),
                      textAlign: stacked ? TextAlign.left : TextAlign.right,
                      style: GoogleFonts.inter(
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                        color: AppConstants.posTextDark,
                      ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                    ),
                  if (addressParts.isNotEmpty)
                    Text(
                      addressParts.join(', '),
                      textAlign: stacked ? TextAlign.left : TextAlign.right,
                      style: GoogleFonts.inter(
                        fontSize: 11.5,
                        color: AppConstants.posTextLight,
                      ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                    ),
                  if (headerInfo.phoneNumber != null &&
                      headerInfo.phoneNumber!.trim().isNotEmpty)
                    Text(
                      'Tel: ${headerInfo.phoneNumber!.trim()}',
                      textAlign: stacked ? TextAlign.left : TextAlign.right,
                      style: GoogleFonts.inter(
                        fontSize: 11.5,
                        color: AppConstants.posTextLight,
                      ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                    ),
                ],
              );

              if (stacked) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    left,
                    const SizedBox(height: 12),
                    right,
                  ],
                );
              }
              return Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(flex: 3, child: left),
                  const SizedBox(width: 16),
                  Expanded(flex: 2, child: right),
                ],
              );
            },
          ),
          if (metaItems.isNotEmpty) ...[
            const SizedBox(height: 14),
            const Divider(height: 1, color: AppConstants.posBorder),
            const SizedBox(height: 12),
            Wrap(
              spacing: 12,
              runSpacing: 8,
              children: metaItems,
            ),
          ],
        ],
      ),
    );
  }
}

class _MetaPill extends StatelessWidget {
  final String label;
  final String value;
  final bool highlight;

  const _MetaPill({
    required this.label,
    required this.value,
    this.highlight = false,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: highlight ? AppConstants.posGreenLight : const Color(0xFFF8FAFC),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(
          color: highlight ? AppConstants.posGreenBorder : AppConstants.posBorder,
        ),
      ),
      child: RichText(
        text: TextSpan(
          style: GoogleFonts.inter(fontSize: 12, color: AppConstants.posTextMedium).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
          children: [
            TextSpan(
              text: '$label: ',
              style: const TextStyle(fontWeight: FontWeight.w500),
            ),
            TextSpan(
              text: value,
              style: TextStyle(
                fontWeight: FontWeight.w700,
                color: highlight
                    ? AppConstants.posGreenDark
                    : AppConstants.posTextDark,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _KpiCard extends StatelessWidget {
  final String label;
  final String value;
  final String? caption;
  final Color? accentColor;
  final bool emphasize;

  const _KpiCard({
    required this.label,
    required this.value,
    this.caption,
    this.accentColor,
    this.emphasize = false,
  });

  @override
  Widget build(BuildContext context) {
    final fg = accentColor ??
        (emphasize ? AppConstants.posGreenDark : AppConstants.posTextDark);

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      decoration: BoxDecoration(
        color: emphasize ? AppConstants.posGreenLight : Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: emphasize ? AppConstants.posGreenBorder : AppConstants.posBorder,
          width: emphasize ? 1.4 : 1,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: GoogleFonts.inter(
              fontSize: 11.5,
              fontWeight: FontWeight.w600,
              color: emphasize
                  ? AppConstants.posGreenDark
                  : AppConstants.posTextMedium,
            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
          ),
          const SizedBox(height: 6),
          Text(
            value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: GoogleFonts.inter(
              fontSize: 19,
              fontWeight: FontWeight.w800,
              color: fg,
            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']).merge(_tabular),
          ),
          if (caption != null && caption!.isNotEmpty) ...[
            const SizedBox(height: 3),
            Text(
              caption!,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: GoogleFonts.inter(
                fontSize: 11,
                color: AppConstants.posTextLight,
              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
            ),
          ],
        ],
      ),
    );
  }
}

class _KpiGrid extends StatelessWidget {
  final List<Widget> children;

  const _KpiGrid({required this.children});

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        const spacing = 12.0;
        final width = constraints.maxWidth;
        final cols = width >= 960
            ? (children.length >= 6 ? 6 : children.length)
            : width >= 620
                ? 3
                : 2;
        final itemWidth = (width - spacing * (cols - 1)) / cols;

        return Wrap(
          spacing: spacing,
          runSpacing: spacing,
          children: [
            for (final child in children)
              SizedBox(width: itemWidth, child: child),
          ],
        );
      },
    );
  }
}

class _SectionCard extends StatelessWidget {
  final String title;
  final IconData icon;
  final Widget? trailing;
  final Widget child;

  const _SectionCard({
    required this.title,
    required this.icon,
    this.trailing,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppConstants.posBorder),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 13),
            decoration: const BoxDecoration(
              color: Color(0xFFF8FAFC),
              borderRadius: BorderRadius.vertical(top: Radius.circular(13)),
              border: Border(bottom: BorderSide(color: AppConstants.posBorder)),
            ),
            child: Row(
              children: [
                Icon(icon, size: 18, color: AppConstants.posGreenDark),
                const SizedBox(width: 9),
                Expanded(
                  child: Text(
                    title,
                    style: GoogleFonts.inter(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w800,
                      color: AppConstants.posTextDark,
                    ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                  ),
                ),
                ?trailing,
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(16),
            child: child,
          ),
        ],
      ),
    );
  }
}

class _KeyValueRow extends StatelessWidget {
  final String label;
  final String value;
  final bool bold;
  final bool indent;
  final Color? valueColor;
  final bool dividerAbove;

  const _KeyValueRow({
    required this.label,
    required this.value,
    this.bold = false,
    this.indent = false,
    this.valueColor,
    this.dividerAbove = false,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (dividerAbove) ...[
          const SizedBox(height: 6),
          const Divider(height: 1, color: AppConstants.posBorder),
          const SizedBox(height: 8),
        ],
        Padding(
          padding: EdgeInsets.only(
            left: indent ? 14 : 0,
            top: 4,
            bottom: 4,
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Text(
                  label,
                  style: GoogleFonts.inter(
                    fontSize: bold ? 13 : 12.5,
                    fontWeight: bold ? FontWeight.w700 : FontWeight.w500,
                    color: bold
                        ? AppConstants.posTextDark
                        : AppConstants.posTextMedium,
                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                ),
              ),
              const SizedBox(width: 12),
              Text(
                value,
                style: GoogleFonts.inter(
                  fontSize: bold ? 13.5 : 12.5,
                  fontWeight: bold ? FontWeight.w800 : FontWeight.w600,
                  color: valueColor ?? AppConstants.posTextDark,
                ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']).merge(_tabular),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _TwoColumnGrid extends StatelessWidget {
  final Widget left;
  final Widget right;

  const _TwoColumnGrid({required this.left, required this.right});

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth < 760) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              left,
              const SizedBox(height: 14),
              right,
            ],
          );
        }
        return Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(child: left),
            const SizedBox(width: 14),
            Expanded(child: right),
          ],
        );
      },
    );
  }
}

class _EmptyStateCard extends StatelessWidget {
  final IconData icon;
  final String message;

  const _EmptyStateCard({required this.icon, required this.message});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 36),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppConstants.posBorder),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 36, color: AppConstants.posTextLight),
          const SizedBox(height: 10),
          Text(
            message,
            textAlign: TextAlign.center,
            style: GoogleFonts.inter(
              fontSize: 13.5,
              fontWeight: FontWeight.w600,
              color: AppConstants.posTextMedium,
            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
          ),
        ],
      ),
    );
  }
}

// ════════════════════════════════════════════════════════════════════════════
//  1. TODAY'S REPORT — FULL-WIDTH NORMAL VIEW
// ════════════════════════════════════════════════════════════════════════════

class TodayReportNormalView extends StatelessWidget {
  final ReportHeaderInfo headerInfo;
  final Map<String, dynamic> summary;
  final ScrollController scrollController;

  const TodayReportNormalView({
    super.key,
    required this.headerInfo,
    required this.summary,
    required this.scrollController,
  });

  List<Map<String, dynamic>> _parseList(dynamic raw) {
    if (raw is! List) return const [];
    return raw.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
  }

  @override
  Widget build(BuildContext context) {
    final shiftNumber = summary['shift_number']?.toString() ?? 'SHIFT-UNKNOWN';
    final terminalName = summary['terminal_name']?.toString() ?? 'Primary Terminal';
    final terminalType = summary['terminal_type']?.toString() ?? 'Primary';
    final isTerminalReport = summary['is_terminal_report'] == true;
    final isOpenShift = summary['status']?.toString() == 'Open';
    final openedBy = summary['opened_by']?.toString() ?? 'Staff';
    final closedBy = summary['closed_by']?.toString() ??
        (isOpenShift ? 'Active' : 'Staff');
    final openedAt = _shortTs(summary['opened_at']);
    final closedAt = summary['closed_at'] != null
        ? _shortTs(summary['closed_at'])
        : (isOpenShift ? 'In Progress' : '-');

    final cashSales = _num(summary['cash_sales']);
    final cashOrders = _int(summary['cash_order_count']);
    final cashRefunds = _num(summary['cash_refunds']);
    final cashRefundCnt = _int(summary['cash_refund_count']);
    final cardSales = _num(summary['card_sales']);
    final cardOrders = _int(summary['card_order_count']);
    final upiSales = _num(summary['upi_sales']);
    final upiOrders = _int(summary['upi_order_count']);
    final creditsSales = _num(
      summary['credits_sales'] ??
          summary['total_credits_sales'] ??
          summary['credits'],
    );
    final pointsSales = _num(
      summary['points_sales'] ??
          summary['total_points_sales'] ??
          summary['points'],
    );
    final otherSales = _num(summary['other_sales']);
    final otherOrders = _int(summary['other_order_count']);
    final breakdownList = _parseList(summary['payment_breakdown']);

    final grossSales = _nullableNum(summary['gross_sales']) ??
        (cashSales + cardSales + upiSales + creditsSales + pointsSales + otherSales);
    final totalRefunds = _nullableNum(summary['total_refunds']) ?? cashRefunds;
    final netSales = _nullableNum(summary['net_sales']) ?? (grossSales - totalRefunds);

    final rawZRev = summary['z_report_revenue'];
    final rev = rawZRev is Map
        ? Map<String, dynamic>.from(rawZRev)
        : <String, dynamic>{};
    final hasRev = rev.isNotEmpty;

    final revGrossSales = hasRev ? _num(rev['gross_sales']) : grossSales;
    final revDiscount = hasRev ? _num(rev['discount']) : _num(summary['discount']);
    final revGst = hasRev ? _num(rev['gst']) : _num(summary['gst']);
    final revTbForProd = (rev['tax_breakdown'] is List &&
            (rev['tax_breakdown'] as List).isNotEmpty)
        ? rev['tax_breakdown']
        : summary['tax_breakdown'];
    final revProductBasedTax = rev.containsKey('product_based_tax')
        ? _num(rev['product_based_tax'])
        : (summary.containsKey('product_based_tax')
            ? _num(summary['product_based_tax'])
            : OrderTaxBreakdownItem.parseList(revTbForProd)
                .where((t) => t.taxSource == 'product_wise')
                .fold<double>(0.0, (s, t) => s + t.taxAmount));

    final rawCb = rev['coupon_breakdown'] ?? summary['coupon_breakdown'];
    final cb = rawCb is Map
        ? Map<String, dynamic>.from(rawCb)
        : <String, dynamic>{};

    final discountItems = _parseList(cb['discount_items']);
    final promoItems = _parseList(cb['promo_code_items']);
    final voucherItems = _parseList(cb['voucher_items']);

    final totalCouponDiscount = cb.containsKey('total_coupon_discount')
        ? _num(cb['total_coupon_discount'])
        : discountItems.fold<double>(0.0, (s, e) => s + _num(e['amount']));
    final totalCouponPromoCode = cb.containsKey('total_coupon_promo_code')
        ? _num(cb['total_coupon_promo_code'])
        : promoItems.fold<double>(0.0, (s, e) => s + _num(e['amount']));
    final totalCouponVoucher = cb.containsKey('total_coupon_voucher')
        ? _num(cb['total_coupon_voucher'])
        : voucherItems.fold<double>(0.0, (s, e) => s + _num(e['amount']));

    final computedTotalCoupons =
        totalCouponDiscount + totalCouponPromoCode + totalCouponVoucher;
    final totalCoupons = cb.containsKey('total_coupons')
        ? _num(cb['total_coupons'])
        : (hasRev ? _num(rev['coupons']) : computedTotalCoupons);
    final revCoupons = hasRev ? _num(rev['coupons']) : totalCoupons;

    final hasComponentSales = hasRev &&
        (rev.containsKey('gross_sales') ||
            rev.containsKey('discount') ||
            rev.containsKey('coupons') ||
            rawCb != null);
    final revNetSales = hasComponentSales
        ? (revGrossSales - revDiscount - revCoupons)
        : (hasRev && rev.containsKey('net_sales')
            ? _num(rev['net_sales'])
            : netSales);
    final roundUp = hasRev && rev.containsKey('round_up')
        ? _num(rev['round_up'])
        : _num(summary['round_up']);
    final roundDown = hasRev && rev.containsKey('round_down')
        ? _num(rev['round_down'])
        : _num(summary['round_down']);
    final roundOff = hasRev && rev.containsKey('round_off')
        ? _num(rev['round_off'])
        : (summary.containsKey('round_off')
            ? _num(summary['round_off'])
            : (roundUp + roundDown));
    final revCredits = hasRev && rev.containsKey('credits')
        ? _num(rev['credits'])
        : (summary.containsKey('credits')
            ? _num(summary['credits'])
            : (summary.containsKey('total_credits_sales')
                ? _num(summary['total_credits_sales'])
                : creditsSales));
    final revPoints = hasRev && rev.containsKey('points')
        ? _num(rev['points'])
        : (summary.containsKey('points')
            ? _num(summary['points'])
            : (summary.containsKey('total_points_sales')
                ? _num(summary['total_points_sales'])
                : pointsSales));
    final revTotalCollection = (hasComponentSales ||
            (hasRev && (rev.containsKey('gst') || rev.containsKey('round_off'))) ||
            summary.containsKey('round_off'))
        ? (revNetSales + revGst + roundOff)
        : (hasRev && rev.containsKey('total_collection')
            ? _num(rev['total_collection'])
            : (summary.containsKey('total_collection')
                ? _num(summary['total_collection'])
                : (revNetSales + revGst + roundOff)));

    final refundBreakdownList = _parseList(summary['refund_breakdown']);
    final nonCashRefunds = _num(summary['non_cash_refunds']);
    final totalRefundCnt = _int(summary['total_refund_count']);
    final totalRefundedOrders = _int(
      summary['total_refunded_orders'] ??
          summary['refunded_order_count'] ??
          summary['total_refund_count'] ??
          totalRefundCnt,
    );

    final parsedTaxBreakdown = OrderTaxBreakdownItem.parseList(
      (rev['tax_breakdown'] is List && (rev['tax_breakdown'] as List).isNotEmpty)
          ? rev['tax_breakdown']
          : summary['tax_breakdown'],
    );
    final showTaxLines = hasDetailedTaxBreakdown(parsedTaxBreakdown);

    final customMethods = breakdownList.where((item) {
      final pm = (item['payment_method']?.toString() ?? '').trim().toLowerCase();
      return pm.isNotEmpty &&
          pm != 'cash' &&
          !pm.contains('card') &&
          !pm.contains('upi') &&
          !pm.contains('qr') &&
          !pm.contains('credit') &&
          !pm.contains('point');
    }).toList();

    final denoms = summary['denominations'];
    final hasDenoms = denoms is Map &&
        denoms.entries.any((e) => (int.tryParse(e.value.toString()) ?? 0) > 0);
    final closingNotes = summary['closing_notes']?.toString().trim() ?? '';

    String roundOffText = formatCurrency(0);
    if (roundOff > 0) {
      roundOffText = '+${formatCurrency(roundOff)}';
    } else if (roundOff < 0) {
      roundOffText = '-${formatCurrency(roundOff.abs())}';
    }

    return Scrollbar(
      controller: scrollController,
      thumbVisibility: true,
      child: SingleChildScrollView(
        key: const Key('reports_normal_view_scroll'),
        controller: scrollController,
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _ReportBannerCard(
              headerInfo: headerInfo,
              title: isTerminalReport ? 'Terminal Z-Report' : "Today's Report",
              subtitle: isTerminalReport
                  ? 'Terminal Shift ($terminalType)'
                  : 'End of Shift Reconciliation',
              icon: Icons.today_rounded,
              metaItems: [
                _MetaPill(label: 'Shift #', value: shiftNumber, highlight: true),
                _MetaPill(
                  label: 'Terminal',
                  value: isTerminalReport
                      ? '$terminalName ($terminalType)'
                      : terminalName,
                ),
                _MetaPill(label: 'Opened At', value: openedAt),
                _MetaPill(label: 'Closed At', value: closedAt),
                _MetaPill(label: 'Opened By', value: openedBy),
                _MetaPill(label: 'Closed By', value: closedBy),
              ],
            ),
            const SizedBox(height: 16),

            _KpiGrid(
              children: [
                _KpiCard(
                  label: 'Gross Sales',
                  value: formatCurrency(revGrossSales),
                ),
                _KpiCard(
                  label: 'Discount',
                  value: formatCurrency(revDiscount),
                  accentColor: revDiscount > 0 ? AppConstants.posRed : null,
                ),
                _KpiCard(
                  label: 'Coupons',
                  value: formatCurrency(revCoupons),
                  accentColor: revCoupons > 0 ? AppConstants.posRed : null,
                ),
                _KpiCard(
                  label: 'GST',
                  value: formatCurrency(revGst),
                ),
                _KpiCard(
                  label: 'Net Sales',
                  value: formatCurrency(revNetSales),
                ),
                _KpiCard(
                  label: 'Total Collection',
                  value: formatCurrency(revTotalCollection),
                  emphasize: true,
                ),
              ],
            ),
            const SizedBox(height: 16),

            _TwoColumnGrid(
              left: _SectionCard(
                title: 'Cash Reconciliation',
                icon: Icons.point_of_sale_rounded,
                child: Column(
                  children: [
                    _KeyValueRow(
                      label: 'Cash Sales ($cashOrders orders)',
                      value: formatCurrency(cashSales),
                      bold: true,
                      valueColor: AppConstants.posGreenDark,
                    ),
                    _KeyValueRow(
                      label: 'Cash Refunds ($cashRefundCnt refunds)',
                      value: formatCurrency(cashRefunds),
                      valueColor: cashRefunds > 0 ? AppConstants.posRed : null,
                    ),
                  ],
                ),
              ),
              right: _SectionCard(
                title: isTerminalReport
                    ? 'Payment Details'
                    : 'Other Payment Methods',
                icon: Icons.payments_rounded,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (isTerminalReport) ...[
                      if (breakdownList.isNotEmpty)
                        for (final item in breakdownList)
                          _KeyValueRow(
                            label:
                                '${item['payment_method'] ?? 'Cash'} (${_int(item['order_count'])} orders)',
                            value: formatCurrency(_num(item['total_amount'])),
                          )
                      else if (cashOrders > 0 ||
                          cardOrders > 0 ||
                          upiOrders > 0 ||
                          otherOrders > 0 ||
                          grossSales > 0) ...[
                        if (cashSales > 0 || cashOrders > 0)
                          _KeyValueRow(
                            label: 'Cash ($cashOrders orders)',
                            value: formatCurrency(cashSales),
                          ),
                        if (cardSales > 0 || cardOrders > 0)
                          _KeyValueRow(
                            label: 'Credit Card ($cardOrders orders)',
                            value: formatCurrency(cardSales),
                          ),
                        if (upiSales > 0 || upiOrders > 0)
                          _KeyValueRow(
                            label: 'UPI / QR Pay ($upiOrders orders)',
                            value: formatCurrency(upiSales),
                          ),
                        if (otherSales > 0 || otherOrders > 0)
                          _KeyValueRow(
                            label: otherOrders > 0
                                ? 'Other Non-Cash ($otherOrders orders)'
                                : 'Other Non-Cash',
                            value: formatCurrency(otherSales),
                          ),
                      ] else
                        Text(
                          'No payments recorded on terminal',
                          style: GoogleFonts.inter(
                            fontSize: 12.5,
                            color: AppConstants.posTextLight,
                          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                        ),
                    ] else ...[
                      if (customMethods.isNotEmpty)
                        for (final item in customMethods)
                          _KeyValueRow(
                            label:
                                '${item['payment_method']} (${_int(item['order_count'])} orders)',
                            value: formatCurrency(_num(item['total_amount'])),
                          )
                      else if (otherSales > 0 || otherOrders > 0)
                        _KeyValueRow(
                          label: otherOrders > 0
                              ? 'Other Non-Cash ($otherOrders orders)'
                              : 'Other Non-Cash',
                          value: formatCurrency(otherSales),
                        )
                      else
                        Text(
                          'None',
                          style: GoogleFonts.inter(
                            fontSize: 12.5,
                            color: AppConstants.posTextLight,
                          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                        ),
                    ],
                  ],
                ),
              ),
            ),
            const SizedBox(height: 16),

            _TwoColumnGrid(
              left: _SectionCard(
                title: 'Total Refunds',
                icon: Icons.assignment_return_rounded,
                trailing: _MetaPill(
                  label: 'Orders',
                  value: '$totalRefundedOrders',
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _KeyValueRow(
                      label: 'Total Refunded Orders',
                      value: '$totalRefundedOrders',
                    ),
                    if (refundBreakdownList.isNotEmpty)
                      for (final item in refundBreakdownList)
                        _KeyValueRow(
                          label: '${item['payment_method'] ?? 'Cash'}',
                          value: formatCurrency(
                            _num(item['total_amount'] ?? item['refund_amount']),
                          ),
                        )
                    else if (totalRefunds > 0) ...[
                      if (cashRefunds > 0)
                        _KeyValueRow(
                          label: 'Cash',
                          value: formatCurrency(cashRefunds),
                        ),
                      if (nonCashRefunds > 0)
                        _KeyValueRow(
                          label: 'Non-Cash',
                          value: formatCurrency(nonCashRefunds),
                        ),
                    ] else
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 4),
                        child: Text(
                          'No refunds recorded',
                          style: GoogleFonts.inter(
                            fontSize: 12.5,
                            color: AppConstants.posTextLight,
                          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                        ),
                      ),
                    _KeyValueRow(
                      label: 'Total Refund Amount',
                      value: formatCurrency(totalRefunds),
                      bold: true,
                      dividerAbove: true,
                      valueColor: totalRefunds > 0 ? AppConstants.posRed : null,
                    ),
                  ],
                ),
              ),
              right: _SectionCard(
                title: 'Discounts, Credits, Points & Round Off',
                icon: Icons.tune_rounded,
                child: Column(
                  children: [
                    _KeyValueRow(
                      label: 'Discount',
                      value: formatCurrency(revDiscount),
                      bold: true,
                    ),
                    _KeyValueRow(
                      label: 'Total Credits',
                      value: formatCurrency(revCredits),
                      bold: true,
                    ),
                    _KeyValueRow(
                      label: 'Total Points',
                      value: formatCurrency(revPoints),
                      bold: true,
                    ),
                    _KeyValueRow(
                      label: 'Round Off',
                      value: roundOffText,
                      bold: true,
                      dividerAbove: true,
                    ),
                    _KeyValueRow(
                      label: 'Round Up',
                      value: formatCurrency(roundUp),
                    ),
                    _KeyValueRow(
                      label: 'Round Down',
                      value: roundDown == 0
                          ? formatCurrency(0)
                          : '-${formatCurrency(roundDown.abs())}',
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 16),

            _TwoColumnGrid(
              left: _SectionCard(
                title: 'Coupons Breakdown',
                icon: Icons.confirmation_number_outlined,
                trailing: Text(
                  formatCurrency(totalCoupons),
                  style: GoogleFonts.inter(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w800,
                    color: AppConstants.posGreenDark,
                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']).merge(_tabular),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '1. Coupon Discount',
                      style: GoogleFonts.inter(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w700,
                        color: AppConstants.posTextDark,
                      ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                    ),
                    for (final item in discountItems)
                      _KeyValueRow(
                        label: item['title']?.toString() ?? 'Coupon Discount',
                        value: formatCurrency(_num(item['amount'])),
                        indent: true,
                      ),
                    _KeyValueRow(
                      label: 'Total Coupon Discount',
                      value: formatCurrency(totalCouponDiscount),
                      bold: true,
                      indent: true,
                    ),
                    const SizedBox(height: 8),
                    Text(
                      '2. Coupon Promo Code',
                      style: GoogleFonts.inter(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w700,
                        color: AppConstants.posTextDark,
                      ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                    ),
                    for (final item in promoItems)
                      _KeyValueRow(
                        label: item['title']?.toString() ?? 'Promo Code',
                        value: formatCurrency(_num(item['amount'])),
                        indent: true,
                      ),
                    _KeyValueRow(
                      label: 'Total Coupon Promo Code',
                      value: formatCurrency(totalCouponPromoCode),
                      bold: true,
                      indent: true,
                    ),
                    const SizedBox(height: 8),
                    Text(
                      '3. Coupon Voucher',
                      style: GoogleFonts.inter(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w700,
                        color: AppConstants.posTextDark,
                      ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                    ),
                    for (final item in voucherItems)
                      _KeyValueRow(
                        label: item['title']?.toString() ?? 'Voucher',
                        value: formatCurrency(_num(item['amount'])),
                        indent: true,
                      ),
                    _KeyValueRow(
                      label: 'Total Coupon Voucher',
                      value: formatCurrency(totalCouponVoucher),
                      bold: true,
                      indent: true,
                    ),
                    _KeyValueRow(
                      label: 'Total Coupons',
                      value: formatCurrency(totalCoupons),
                      bold: true,
                      dividerAbove: true,
                      valueColor: AppConstants.posGreenDark,
                    ),
                  ],
                ),
              ),
              right: _SectionCard(
                title: 'Sales Summary',
                icon: Icons.analytics_outlined,
                child: Column(
                  children: [
                    _KeyValueRow(
                      label: 'Gross Sales',
                      value: formatCurrency(revGrossSales),
                      bold: true,
                    ),
                    _KeyValueRow(
                      label: 'Discount',
                      value: formatCurrency(revDiscount),
                    ),
                    _KeyValueRow(
                      label: 'Coupons',
                      value: formatCurrency(revCoupons),
                    ),
                    _KeyValueRow(
                      label: 'Credits',
                      value: formatCurrency(revCredits),
                    ),
                    _KeyValueRow(
                      label: 'Points',
                      value: formatCurrency(revPoints),
                    ),
                    _KeyValueRow(
                      label: 'GST',
                      value: formatCurrency(revGst),
                    ),
                    if (showTaxLines)
                      for (final t in parsedTaxBreakdown)
                        _KeyValueRow(
                          label: t.displayLabel,
                          value: formatCurrency(t.taxAmount),
                          indent: true,
                        ),
                    _KeyValueRow(
                      label: 'Product Based Tax',
                      value: formatCurrency(revProductBasedTax),
                    ),
                    _KeyValueRow(
                      label: 'Net Sales',
                      value: formatCurrency(revNetSales),
                      bold: true,
                      dividerAbove: true,
                    ),
                    _KeyValueRow(
                      label: 'Total Collection',
                      value: formatCurrency(revTotalCollection),
                      bold: true,
                      valueColor: AppConstants.posGreenDark,
                    ),
                  ],
                ),
              ),
            ),

            if (hasDenoms) ...[
              const SizedBox(height: 16),
              _SectionCard(
                title: 'Denomination Breakdown',
                icon: Icons.money_rounded,
                child: Column(
                  children: [
                    for (final entry in denoms.entries)
                      if ((int.tryParse(entry.value.toString()) ?? 0) > 0)
                        _KeyValueRow(
                          label: '₹${entry.key} × ${entry.value}',
                          value: formatCurrency(
                            (double.tryParse(entry.key.toString()) ?? 0) *
                                (int.tryParse(entry.value.toString()) ?? 0),
                          ),
                        ),
                  ],
                ),
              ),
            ],

            if (closingNotes.isNotEmpty) ...[
              const SizedBox(height: 16),
              _SectionCard(
                title: 'Notes',
                icon: Icons.sticky_note_2_outlined,
                child: Text(
                  closingNotes,
                  style: GoogleFonts.inter(
                    fontSize: 13,
                    height: 1.5,
                    color: AppConstants.posTextDark,
                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                ),
              ),
            ],

            const SizedBox(height: 16),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 22),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: AppConstants.posBorder),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Container(width: 180, height: 1, color: AppConstants.posBorderMedium),
                        const SizedBox(height: 6),
                        Text(
                          'Cashier Signature',
                          style: GoogleFonts.inter(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: AppConstants.posTextMedium,
                          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                        ),
                      ],
                    ),
                  ),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Container(width: 180, height: 1, color: AppConstants.posBorderMedium),
                      const SizedBox(height: 6),
                      Text(
                        'Manager Signature',
                        style: GoogleFonts.inter(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: AppConstants.posTextMedium,
                        ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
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

// ════════════════════════════════════════════════════════════════════════════
//  2. PRODUCT REPORT — FULL-WIDTH NORMAL VIEW
// ════════════════════════════════════════════════════════════════════════════

class ProductReportNormalView extends StatelessWidget {
  final ReportHeaderInfo headerInfo;
  final String targetDate;
  final String printedAt;
  final List<Map<String, dynamic>> categories;
  final Map<String, dynamic> summary;
  final bool showProductWithModifier;
  final ScrollController scrollController;

  const ProductReportNormalView({
    super.key,
    required this.headerInfo,
    required this.targetDate,
    required this.printedAt,
    required this.categories,
    required this.summary,
    required this.showProductWithModifier,
    required this.scrollController,
  });

  @override
  Widget build(BuildContext context) {
    final totalCategories = summary['total_categories'] ?? categories.length;
    final totalProducts = summary['total_products'] ?? 0;
    final totalQtySold = _num(summary['total_qty'] ?? summary['total_qty_sold']);
    final totalRefundQty = _int(summary['total_refund_qty']);
    final totalNetQty = _num(summary['total_net_qty']);
    final totalProductSales = _num(summary['total_product_sales']);

    return Scrollbar(
      controller: scrollController,
      thumbVisibility: true,
      child: SingleChildScrollView(
        key: const Key('reports_normal_view_scroll'),
        controller: scrollController,
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _ReportBannerCard(
              headerInfo: headerInfo,
              title: 'Product Report',
              subtitle: 'Category & Product Sales Summary',
              icon: Icons.inventory_2_rounded,
              metaItems: [
                _MetaPill(label: 'Date', value: targetDate, highlight: true),
                if (printedAt.isNotEmpty)
                  _MetaPill(label: 'Printed At', value: printedAt),
              ],
            ),
            const SizedBox(height: 16),

            _KpiGrid(
              children: [
                _KpiCard(
                  label: 'Total Categories',
                  value: '$totalCategories',
                ),
                _KpiCard(
                  label: 'Total Products',
                  value: '$totalProducts',
                ),
                _KpiCard(
                  label: 'Total Sold Qty',
                  value: totalQtySold.toStringAsFixed(1),
                ),
                _KpiCard(
                  label: 'Total Returned Qty',
                  value: '$totalRefundQty',
                  accentColor: totalRefundQty > 0 ? AppConstants.posRed : null,
                ),
                _KpiCard(
                  label: 'Total Net Qty',
                  value: totalNetQty.toStringAsFixed(1),
                ),
                _KpiCard(
                  label: 'Total Product Sales',
                  value: formatCurrency(totalProductSales),
                  emphasize: true,
                ),
              ],
            ),
            const SizedBox(height: 16),

            if (categories.isEmpty)
              const _EmptyStateCard(
                icon: Icons.inventory_2_outlined,
                message: 'No product sales recorded for this period.',
              )
            else
              for (var cIdx = 0; cIdx < categories.length; cIdx++) ...[
                if (cIdx > 0) const SizedBox(height: 14),
                _ProductCategoryTableCard(
                  category: categories[cIdx],
                  showProductWithModifier: showProductWithModifier,
                  isCategoryReportMode: false,
                ),
              ],
          ],
        ),
      ),
    );
  }
}

// ════════════════════════════════════════════════════════════════════════════
//  3. CATEGORY REPORT — FULL-WIDTH NORMAL VIEW
// ════════════════════════════════════════════════════════════════════════════

class CategoryReportNormalView extends StatelessWidget {
  final ReportHeaderInfo headerInfo;
  final String targetDate;
  final String printedAt;
  final List<Map<String, dynamic>> categories;
  final Map<String, dynamic> summary;
  final ScrollController scrollController;

  const CategoryReportNormalView({
    super.key,
    required this.headerInfo,
    required this.targetDate,
    required this.printedAt,
    required this.categories,
    required this.summary,
    required this.scrollController,
  });

  @override
  Widget build(BuildContext context) {
    var totalQtySold = _num(summary['total_qty'] ?? summary['total_qty_sold']);
    var totalRefundQty = _int(summary['total_refund_qty']);
    var totalSales = _num(
      summary['total_product_sales'] ??
          summary['subtotal'] ??
          summary['total_sales'],
    );

    if (totalQtySold == 0 && categories.isNotEmpty) {
      for (final cat in categories) {
        final rawProds = cat['products'] as List? ?? const [];
        for (final p in rawProds.whereType<Map>()) {
          totalQtySold += _num(p['qty_sold']);
          totalRefundQty += _int(p['refund_qty']);
          totalSales += _num(p['net_amount']);
        }
      }
    }

    return Scrollbar(
      controller: scrollController,
      thumbVisibility: true,
      child: SingleChildScrollView(
        key: const Key('reports_normal_view_scroll'),
        controller: scrollController,
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _ReportBannerCard(
              headerInfo: headerInfo,
              title: 'Category Report',
              subtitle: 'Category Sales Summary',
              icon: Icons.category_rounded,
              metaItems: [
                _MetaPill(label: 'Date', value: targetDate, highlight: true),
                if (printedAt.isNotEmpty)
                  _MetaPill(label: 'Printed At', value: printedAt),
              ],
            ),
            const SizedBox(height: 16),

            _KpiGrid(
              children: [
                _KpiCard(
                  label: 'Categories',
                  value: '${categories.length}',
                ),
                _KpiCard(
                  label: 'Total Qty',
                  value: totalQtySold.toStringAsFixed(1),
                ),
                _KpiCard(
                  label: 'Total Return Qty',
                  value: '$totalRefundQty',
                  accentColor: totalRefundQty > 0 ? AppConstants.posRed : null,
                ),
                _KpiCard(
                  label: 'Sub Total',
                  value: formatCurrency(totalSales),
                  emphasize: true,
                ),
              ],
            ),
            const SizedBox(height: 16),

            if (categories.isEmpty)
              const _EmptyStateCard(
                icon: Icons.category_outlined,
                message: 'No category sales recorded for this period.',
              )
            else
              for (var cIdx = 0; cIdx < categories.length; cIdx++) ...[
                if (cIdx > 0) const SizedBox(height: 14),
                _ProductCategoryTableCard(
                  category: categories[cIdx],
                  showProductWithModifier: true,
                  isCategoryReportMode: true,
                ),
              ],

            const SizedBox(height: 16),
            _SectionCard(
              title: 'Overall Summary',
              icon: Icons.summarize_outlined,
              child: Column(
                children: [
                  _KeyValueRow(
                    label: 'Total Qty',
                    value: totalQtySold.toStringAsFixed(1),
                  ),
                  _KeyValueRow(
                    label: 'Total Return Qty',
                    value: '$totalRefundQty',
                    valueColor: totalRefundQty > 0 ? AppConstants.posRed : null,
                  ),
                  _KeyValueRow(
                    label: 'Sub Total',
                    value: formatCurrency(totalSales),
                    bold: true,
                    dividerAbove: true,
                    valueColor: AppConstants.posGreenDark,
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

class _ProductCategoryTableCard extends StatelessWidget {
  final Map<String, dynamic> category;
  final bool showProductWithModifier;
  final bool isCategoryReportMode;

  const _ProductCategoryTableCard({
    required this.category,
    required this.showProductWithModifier,
    required this.isCategoryReportMode,
  });

  @override
  Widget build(BuildContext context) {
    final catName = category['category_name']?.toString() ?? 'General';
    final rawProducts = category['products'] as List? ?? const [];
    final products = rawProducts
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e))
        .toList();

    var catQtySold = _num(category['total_qty']);
    var catRefundQty = _int(category['total_refund_qty']);
    var catSubTotal = _num(category['total_amount'] ?? category['total_sales']);

    if (catQtySold == 0 && products.isNotEmpty) {
      for (final p in products) {
        catQtySold += _num(p['qty_sold']);
        catRefundQty += _int(p['refund_qty']);
        catSubTotal += _num(p['net_amount']);
      }
    }

    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppConstants.posBorder),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Category Header
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 13),
            decoration: const BoxDecoration(
              color: Color(0xFFF8FAFC),
              borderRadius: BorderRadius.vertical(top: Radius.circular(13)),
              border: Border(bottom: BorderSide(color: AppConstants.posBorder)),
            ),
            child: Row(
              children: [
                Expanded(
                  child: Wrap(
                    spacing: 10,
                    runSpacing: 6,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text(
                        catName,
                        style: GoogleFonts.inter(
                          fontSize: 14.5,
                          fontWeight: FontWeight.w800,
                          color: AppConstants.posTextDark,
                        ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                      ),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: AppConstants.posGreenLight,
                          borderRadius: BorderRadius.circular(999),
                          border: Border.all(color: AppConstants.posGreenBorder),
                        ),
                        child: Text(
                          'Qty: ${_qtyText(catQtySold)}',
                          style: GoogleFonts.inter(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            color: AppConstants.posGreenDark,
                          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']).merge(_tabular),
                        ),
                      ),
                    ],
                  ),
                ),
                Text(
                  formatCurrency(catSubTotal),
                  style: GoogleFonts.inter(
                    fontSize: 14,
                    fontWeight: FontWeight.w800,
                    color: AppConstants.posGreenDark,
                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']).merge(_tabular),
                ),
              ],
            ),
          ),

          // Table Column Headers
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
            decoration: const BoxDecoration(
              color: Color(0xFFFDFDFE),
              border: Border(bottom: BorderSide(color: AppConstants.posBorder)),
            ),
            child: Row(
              children: [
                SizedBox(
                  width: 64,
                  child: Text(
                    'Qty',
                    style: GoogleFonts.inter(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w700,
                      color: AppConstants.posTextMedium,
                    ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                  ),
                ),
                SizedBox(
                  width: 72,
                  child: Text(
                    'Return',
                    style: GoogleFonts.inter(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w700,
                      color: AppConstants.posTextMedium,
                    ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                  ),
                ),
                Expanded(
                  child: Text(
                    'Item',
                    style: GoogleFonts.inter(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w700,
                      color: AppConstants.posTextMedium,
                    ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                  ),
                ),
                SizedBox(
                  width: 116,
                  child: Text(
                    'Net Amount',
                    textAlign: TextAlign.right,
                    style: GoogleFonts.inter(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w700,
                      color: AppConstants.posTextMedium,
                    ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                  ),
                ),
              ],
            ),
          ),

          // Product Rows
          for (var i = 0; i < products.length; i++)
            _buildProductRow(products[i], isEven: i.isEven),

          // Category Footer
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
            decoration: const BoxDecoration(
              color: Color(0xFFF8FAFC),
              borderRadius: BorderRadius.vertical(bottom: Radius.circular(13)),
              border: Border(top: BorderSide(color: AppConstants.posBorder)),
            ),
            child: Wrap(
              spacing: 18,
              runSpacing: 6,
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Wrap(
                  spacing: 16,
                  runSpacing: 4,
                  children: [
                    Text(
                      'Total Qty: ${catQtySold.toStringAsFixed(1)}',
                      style: GoogleFonts.inter(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                        color: AppConstants.posTextMedium,
                      ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']).merge(_tabular),
                    ),
                    Text(
                      'Total Return Qty: $catRefundQty',
                      style: GoogleFonts.inter(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                        color: catRefundQty > 0
                            ? AppConstants.posRed
                            : AppConstants.posTextMedium,
                      ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']).merge(_tabular),
                    ),
                  ],
                ),
                Text(
                  isCategoryReportMode
                      ? 'Sub Total ($catName): ${formatCurrency(catSubTotal)}'
                      : 'Sub Total: ${formatCurrency(catSubTotal)}',
                  style: GoogleFonts.inter(
                    fontSize: 13,
                    fontWeight: FontWeight.w800,
                    color: AppConstants.posTextDark,
                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']).merge(_tabular),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildProductRow(Map<String, dynamic> prod, {required bool isEven}) {
    final meta = _extractVariationMeta(prod);
    final qty = _int(prod['qty_sold']);
    final rqty = _int(prod['refund_qty']);
    final netAmount = _num(prod['net_amount']);
    final rawMods = prod['modifiers'];
    final mods = rawMods is List
        ? rawMods.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList()
        : const <Map<String, dynamic>>[];

    final modsTotal = mods.fold<double>(
      0.0,
      (sum, m) => sum + _num(m['net_amount'] ?? m['amount'] ?? m['total']),
    );
    final baseAmount = prod['base_net_amount'] != null
        ? _num(prod['base_net_amount'])
        : ((netAmount - modsTotal) > 0 ? (netAmount - modsTotal) : 0.0);

    final double displayAmount = isCategoryReportMode
        ? (mods.isNotEmpty
            ? (netAmount > 0 ? netAmount : (baseAmount + modsTotal))
            : netAmount)
        : ((showProductWithModifier && mods.isNotEmpty)
            ? baseAmount
            : netAmount);

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 11),
      decoration: BoxDecoration(
        color: isEven ? Colors.white : const Color(0xFFFAFCFB),
        border: const Border(
          bottom: BorderSide(color: AppConstants.posBorder, width: 0.7),
        ),
      ),
      child: Column(
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: 64,
                child: Text(
                  '$qty',
                  style: GoogleFonts.inter(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: AppConstants.posTextDark,
                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']).merge(_tabular),
                ),
              ),
              SizedBox(
                width: 72,
                child: Text(
                  '$rqty',
                  style: GoogleFonts.inter(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: rqty > 0
                        ? AppConstants.posRed
                        : AppConstants.posTextMedium,
                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']).merge(_tabular),
                ),
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      meta.title,
                      style: GoogleFonts.inter(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: AppConstants.posTextDark,
                      ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                    ),
                    if (meta.variationLines.isNotEmpty) ...[
                      const SizedBox(height: 3),
                      Wrap(
                        spacing: 6,
                        runSpacing: 4,
                        children: [
                          for (final vLine in meta.variationLines)
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 7,
                                vertical: 2,
                              ),
                              decoration: BoxDecoration(
                                color: const Color(0xFFF1F5F9),
                                borderRadius: BorderRadius.circular(5),
                              ),
                              child: Text(
                                vLine,
                                style: GoogleFonts.inter(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w600,
                                  color: AppConstants.posTextMedium,
                                ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                              ),
                            ),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
              SizedBox(
                width: 116,
                child: Text(
                  formatCurrency(displayAmount),
                  textAlign: TextAlign.right,
                  style: GoogleFonts.inter(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: AppConstants.posTextDark,
                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']).merge(_tabular),
                ),
              ),
            ],
          ),
          if (isCategoryReportMode && mods.isNotEmpty) ...[
            const SizedBox(height: 5),
            _subDetailRow(
              qtyText: '',
              label: 'Base',
              amount: formatCurrency(baseAmount),
            ),
          ],
          if (showProductWithModifier && mods.isNotEmpty)
            for (final mod in mods) ...[
              const SizedBox(height: 4),
              _subDetailRow(
                qtyText: '${_int(mod['qty_sold'] ?? mod['net_qty'] ?? mod['qty'])}',
                label: '▸ ${(mod['modifier_name'] ?? mod['name'] ?? 'Modifier').toString().trim()}',
                amount: formatCurrency(
                  _num(mod['net_amount'] ?? mod['amount'] ?? mod['total']),
                ),
              ),
            ],
        ],
      ),
    );
  }

  Widget _subDetailRow({
    required String qtyText,
    required String label,
    required String amount,
  }) {
    return Row(
      children: [
        SizedBox(
          width: 64,
          child: Text(
            qtyText,
            style: GoogleFonts.inter(
              fontSize: 12,
              color: AppConstants.posTextMedium,
            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']).merge(_tabular),
          ),
        ),
        const SizedBox(width: 72),
        Expanded(
          child: Padding(
            padding: const EdgeInsets.only(left: 10),
            child: Text(
              label,
              style: GoogleFonts.inter(
                fontSize: 12,
                color: AppConstants.posTextMedium,
              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
            ),
          ),
        ),
        SizedBox(
          width: 116,
          child: Text(
            amount,
            textAlign: TextAlign.right,
            style: GoogleFonts.inter(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: AppConstants.posTextMedium,
            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']).merge(_tabular),
          ),
        ),
      ],
    );
  }
}

// ════════════════════════════════════════════════════════════════════════════
//  4. HOURLY REPORT — FULL-WIDTH NORMAL VIEW
// ════════════════════════════════════════════════════════════════════════════

class HourlyReportNormalView extends StatelessWidget {
  final ReportHeaderInfo headerInfo;
  final String targetDate;
  final String printedAt;
  final List<Map<String, dynamic>> hours;
  final Map<String, dynamic> summary;
  final ScrollController scrollController;

  const HourlyReportNormalView({
    super.key,
    required this.headerInfo,
    required this.targetDate,
    required this.printedAt,
    required this.hours,
    required this.summary,
    required this.scrollController,
  });

  @override
  Widget build(BuildContext context) {
    final totalOrders = _int(summary['total_orders']);
    final totalGross = _num(summary['gross_sales']);
    final totalGst = _num(summary['gst']);
    final totalDiscount = _num(summary['discount']);
    final totalCoupon = _num(summary['coupon']);
    final totalCredits = _num(summary['credits'] ?? summary['total_credits']);
    final totalPoints = _num(summary['points'] ?? summary['total_points']);
    final totalNet = _num(summary['net_sales']);

    return Scrollbar(
      controller: scrollController,
      thumbVisibility: true,
      child: SingleChildScrollView(
        key: const Key('reports_normal_view_scroll'),
        controller: scrollController,
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _ReportBannerCard(
              headerInfo: headerInfo,
              title: 'Hourly Report',
              subtitle: "Today's Hourly Sales Breakdown",
              icon: Icons.schedule_rounded,
              metaItems: [
                _MetaPill(label: 'Date', value: targetDate, highlight: true),
                _MetaPill(label: 'Active Hours', value: '${hours.length}'),
                if (printedAt.isNotEmpty)
                  _MetaPill(label: 'Printed At', value: printedAt),
              ],
            ),
            const SizedBox(height: 16),

            _KpiGrid(
              children: [
                _KpiCard(
                  label: 'Active Hours',
                  value: '${hours.length}',
                ),
                _KpiCard(
                  label: 'Total Orders',
                  value: '$totalOrders',
                ),
                _KpiCard(
                  label: 'Total Gross Sales',
                  value: formatCurrency(totalGross),
                ),
                _KpiCard(
                  label: 'Total GST',
                  value: formatCurrency(totalGst),
                ),
                _KpiCard(
                  label: 'Discount / Coupon',
                  value: formatCurrency(totalDiscount + totalCoupon),
                  caption:
                      'Disc ${formatCurrency(totalDiscount)} • Cpn ${formatCurrency(totalCoupon)}',
                ),
                _KpiCard(
                  label: 'Total Net Sales',
                  value: formatCurrency(totalNet),
                  emphasize: true,
                ),
              ],
            ),
            const SizedBox(height: 16),

            if (hours.isEmpty)
              const _EmptyStateCard(
                icon: Icons.schedule_outlined,
                message: 'No sales recorded for today.',
              )
            else
              Container(
                width: double.infinity,
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: AppConstants.posBorder),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 18,
                        vertical: 13,
                      ),
                      decoration: const BoxDecoration(
                        color: Color(0xFFF8FAFC),
                        borderRadius:
                            BorderRadius.vertical(top: Radius.circular(13)),
                        border: Border(
                          bottom: BorderSide(color: AppConstants.posBorder),
                        ),
                      ),
                      child: Row(
                        children: [
                          const Icon(
                            Icons.table_chart_outlined,
                            size: 18,
                            color: AppConstants.posGreenDark,
                          ),
                          const SizedBox(width: 9),
                          Text(
                            'Hour-by-Hour Sales Breakdown',
                            style: GoogleFonts.inter(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w800,
                              color: AppConstants.posTextDark,
                            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                          ),
                        ],
                      ),
                    ),
                    LayoutBuilder(
                      builder: (context, constraints) {
                        const minTableWidth = 860.0;
                        final tableWidth = constraints.maxWidth > minTableWidth
                            ? constraints.maxWidth
                            : minTableWidth;

                        return SingleChildScrollView(
                          scrollDirection: Axis.horizontal,
                          child: SizedBox(
                            width: tableWidth,
                            child: Column(
                              children: [
                                // Header row
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 18,
                                    vertical: 11,
                                  ),
                                  decoration: const BoxDecoration(
                                    color: Color(0xFFFDFDFE),
                                    border: Border(
                                      bottom: BorderSide(
                                        color: AppConstants.posBorder,
                                      ),
                                    ),
                                  ),
                                  child: _hourlyRow(
                                    isHeader: true,
                                    slot: 'Time Slot',
                                    orders: 'Orders',
                                    gross: 'Gross Sales',
                                    gst: 'GST',
                                    discount: 'Discount',
                                    coupon: 'Coupon',
                                    credits: 'Credits',
                                    points: 'Points',
                                    net: 'Net Sales',
                                  ),
                                ),
                                for (var i = 0; i < hours.length; i++)
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 18,
                                      vertical: 12,
                                    ),
                                    decoration: BoxDecoration(
                                      color: i.isEven
                                          ? Colors.white
                                          : const Color(0xFFFAFCFB),
                                      border: const Border(
                                        bottom: BorderSide(
                                          color: AppConstants.posBorder,
                                          width: 0.7,
                                        ),
                                      ),
                                    ),
                                    child: _hourlyRow(
                                      slot: hours[i]['label']?.toString() ??
                                          '${hours[i]['hour']}:00',
                                      orders: '${_int(hours[i]['order_count'])}',
                                      gross: formatCurrency(
                                        _num(hours[i]['gross_sales']),
                                      ),
                                      gst: formatCurrency(_num(hours[i]['gst'])),
                                      discount: formatCurrency(
                                        _num(hours[i]['discount']),
                                      ),
                                      coupon: formatCurrency(
                                        _num(hours[i]['coupon']),
                                      ),
                                      credits: formatCurrency(
                                        _num(hours[i]['credits']),
                                      ),
                                      points: formatCurrency(
                                        _num(hours[i]['points']),
                                      ),
                                      net: formatCurrency(
                                        _num(hours[i]['net_sales']),
                                      ),
                                    ),
                                  ),
                                // Daily Totals row
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 18,
                                    vertical: 13,
                                  ),
                                  decoration: const BoxDecoration(
                                    color: AppConstants.posGreenLight,
                                    borderRadius: BorderRadius.vertical(
                                      bottom: Radius.circular(13),
                                    ),
                                    border: Border(
                                      top: BorderSide(
                                        color: AppConstants.posGreenBorder,
                                      ),
                                    ),
                                  ),
                                  child: _hourlyRow(
                                    isTotal: true,
                                    slot: 'Daily Totals',
                                    orders: '$totalOrders',
                                    gross: formatCurrency(totalGross),
                                    gst: formatCurrency(totalGst),
                                    discount: formatCurrency(totalDiscount),
                                    coupon: formatCurrency(totalCoupon),
                                    credits: formatCurrency(totalCredits),
                                    points: formatCurrency(totalPoints),
                                    net: formatCurrency(totalNet),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        );
                      },
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _hourlyRow({
    required String slot,
    required String orders,
    required String gross,
    required String gst,
    required String discount,
    required String coupon,
    required String credits,
    required String points,
    required String net,
    bool isHeader = false,
    bool isTotal = false,
  }) {
    final style = GoogleFonts.inter(
      fontSize: isHeader ? 11.5 : (isTotal ? 13 : 12.5),
      fontWeight: isHeader || isTotal ? FontWeight.w800 : FontWeight.w600,
      color: isHeader
          ? AppConstants.posTextMedium
          : (isTotal ? AppConstants.posGreenDark : AppConstants.posTextDark),
    ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']).merge(_tabular);

    return Row(
      children: [
        Expanded(flex: 16, child: Text(slot, style: style)),
        Expanded(
          flex: 8,
          child: Text(orders, textAlign: TextAlign.right, style: style),
        ),
        Expanded(
          flex: 13,
          child: Text(gross, textAlign: TextAlign.right, style: style),
        ),
        Expanded(
          flex: 10,
          child: Text(gst, textAlign: TextAlign.right, style: style),
        ),
        Expanded(
          flex: 11,
          child: Text(discount, textAlign: TextAlign.right, style: style),
        ),
        Expanded(
          flex: 11,
          child: Text(coupon, textAlign: TextAlign.right, style: style),
        ),
        Expanded(
          flex: 11,
          child: Text(credits, textAlign: TextAlign.right, style: style),
        ),
        Expanded(
          flex: 11,
          child: Text(points, textAlign: TextAlign.right, style: style),
        ),
        Expanded(
          flex: 13,
          child: Text(
            net,
            textAlign: TextAlign.right,
            style: isHeader
                ? style
                : style.copyWith(
                    fontWeight: FontWeight.w800,
                    color: AppConstants.posGreenDark,
                  ),
          ),
        ),
      ],
    );
  }
}
