import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import '../constants/app_constants.dart';
import '../utils/sales_commission_helpers.dart';
import 'app_dropdown.dart';
import 'date_range_picker_popup.dart';

/// Shared palette and Printer-Settings-consistent typography helpers for
/// both Sales Commission and Staff Sales Commission screens.
abstract final class SalesCommissionColors {
  static const Color pageBg = AppConstants.posBackground;
  static const Color cardBg = Colors.white;
  static const Color textPrimary = AppConstants.posTextDark;
  static const Color textMuted = AppConstants.posTextMedium;
  static const Color textLight = AppConstants.posTextLight;
  static const Color border = AppConstants.posBorderMedium;
  static const Color rowDivider = Color(0xFFF1F5F9);
  static const Color cellBorder = Color(0xFFE5E7EB);

  static const Color greenPrimary = AppConstants.posGreen;
  static const Color greenDark = AppConstants.posGreenDark;
  static const Color greenSoftBg = AppConstants.posGreenLight;
  static const Color greenBorder = AppConstants.posGreenBorder;
  static const Color greenLightDot = Color(0xFF86EFAC);

  // Colored KPI accents for the Specific Staff summary cards
  static const Color blueBg = Color(0xFFEFF6FF);
  static const Color blueBorder = Color(0xFFBFDBFE);
  static const Color blueText = Color(0xFF1D4ED8);

  static const Color orangeBg = Color(0xFFFFFBEB);
  static const Color orangeBorder = Color(0xFFFDE68A);
  static const Color orangeText = Color(0xFFB45309);

  static const Color purpleBg = Color(0xFFFAF0FF);
  static const Color purpleBorder = Color(0xFFE9C5FF);
  static const Color purpleText = Color(0xFF9333EA);

  static const Color greenCardBg = Color(0xFFEDF8EF);
}

/// Opens the app's existing [CompactDateRangePickerPopup] and returns the
/// selected [DateTimeRange], or null if dismissed.
Future<DateTimeRange?> showCommissionDateRangeDialog(
  BuildContext context, {
  required DateTimeRange? currentRange,
}) {
  final now = DateTime.now();
  final initialStart =
      currentRange?.start ?? DateTime(now.year, now.month, now.day);
  final initialEnd =
      currentRange?.end ?? DateTime(now.year, now.month, now.day);

  return showDialog<DateTimeRange>(
    context: context,
    barrierDismissible: true,
    builder: (_) => Dialog(
      backgroundColor: Colors.transparent,
      elevation: 0,
      insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
      child: CompactDateRangePickerPopup(
        initialStartDate: initialStart,
        initialEndDate: initialEnd,
        singleDateOnly: false,
      ),
    ),
  );
}

/// Reuses the app's existing Quick-Range Dropdown + Date-Range Trigger UI
/// pattern from Reports / Cash Shifts / Sales History, restricted strictly to:
/// Today, Yesterday, Last 7 Days, and Custom Date.
class SalesCommissionFilterControls extends StatelessWidget {
  const SalesCommissionFilterControls({
    super.key,
    required this.selectedFilter,
    required this.customRange,
    required this.onFilterChanged,
    required this.onOpenCustomDatePicker,
    required this.onRefresh,
    this.isLoading = false,
    this.showRefreshButton = true,
  });

  final CommissionDateFilter selectedFilter;
  final DateTimeRange? customRange;
  final ValueChanged<CommissionDateFilter> onFilterChanged;
  final VoidCallback onOpenCustomDatePicker;
  final VoidCallback onRefresh;
  final bool isLoading;
  final bool showRefreshButton;

  @override
  Widget build(BuildContext context) {
    final triggerLabel = formatCommissionDateTriggerLabel(
      selectedFilter,
      customRange: customRange,
    );
    final isCustomActive = selectedFilter == CommissionDateFilter.customDate;

    return Wrap(
      spacing: 10,
      runSpacing: 10,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        AppDropdown<CommissionDateFilter>(
          key: const ValueKey('commission_date_filter_dropdown'),
          value: selectedFilter,
          hint: 'Select Range',
          icon: Icons.today_rounded,
          width: 170,
          height: 44,
          maxVisibleItems: CommissionDateFilter.values.length,
          items: CommissionDateFilter.values
              .map(
                (f) => AppDropdownItem<CommissionDateFilter>(
                  value: f,
                  label: f.label,
                ),
              )
              .toList(growable: false),
          onChanged: onFilterChanged,
        ),
        MouseRegion(
          cursor:
              isLoading ? SystemMouseCursors.basic : SystemMouseCursors.click,
          child: GestureDetector(
            key: const ValueKey('commission_date_range_trigger'),
            onTap: isLoading ? null : onOpenCustomDatePicker,
            child: Container(
              height: 44,
              padding: const EdgeInsets.symmetric(horizontal: 13),
              decoration: BoxDecoration(
                color: isCustomActive
                    ? AppConstants.posGreenLight
                    : AppConstants.posSurface,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(
                  color: isCustomActive
                      ? AppConstants.posGreen
                      : AppConstants.posGreenBorder,
                  width: isCustomActive ? 1.4 : 1.0,
                ),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(
                    Icons.date_range_rounded,
                    size: 17,
                    color: AppConstants.posGreenDark,
                  ),
                  const SizedBox(width: 8),
                  Text(
                    triggerLabel,
                    style: GoogleFonts.inter(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: AppConstants.posTextDark,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                  ),
                  const SizedBox(width: 8),
                  const Icon(
                    Icons.keyboard_arrow_down_rounded,
                    size: 20,
                    color: AppConstants.posGreenDark,
                  ),
                ],
              ),
            ),
          ),
        ),
        if (showRefreshButton)
          SizedBox(
            height: 44,
            child: OutlinedButton.icon(
              onPressed: isLoading ? null : onRefresh,
              icon: const Icon(Icons.refresh_rounded, size: 17),
              label: Text(
                'Refresh',
                style: GoogleFonts.inter(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
              ),
              style: OutlinedButton.styleFrom(
                foregroundColor: AppConstants.posGreenDark,
                backgroundColor: AppConstants.posGreenLight,
                side: const BorderSide(color: AppConstants.posGreenBorder),
                padding: const EdgeInsets.symmetric(horizontal: 14),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

/// Outlined soft-green button styled consistently with Printer Settings row actions.
class SalesCommissionSecondaryButton extends StatelessWidget {
  const SalesCommissionSecondaryButton({
    super.key,
    required this.label,
    required this.icon,
    required this.onPressed,
    this.borderColor = AppConstants.posGreenBorder,
    this.padding = const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
    this.borderRadius = 8,
    this.fontSize = 12.5,
    this.fontWeight = FontWeight.w700,
    this.height,
  });

  final String label;
  final IconData icon;
  final VoidCallback? onPressed;
  final Color borderColor;
  final EdgeInsetsGeometry padding;
  final double borderRadius;
  final double fontSize;
  final FontWeight fontWeight;
  final double? height;

  @override
  Widget build(BuildContext context) {
    return OutlinedButton.icon(
      onPressed: onPressed,
      style: OutlinedButton.styleFrom(
        backgroundColor: AppConstants.posGreenLight,
        foregroundColor: AppConstants.posGreenDark,
        elevation: 0,
        padding: padding,
        minimumSize: height != null ? Size(0, height!) : Size.zero,
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        side: BorderSide(color: borderColor, width: 1),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(borderRadius),
        ),
        textStyle: GoogleFonts.inter(
          fontSize: fontSize,
          fontWeight: fontWeight,
        ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
      ),
      icon: Icon(icon, size: fontSize + 3),
      label: Text(label),
    );
  }
}

/// Compact pill role badge sized consistently with Printer Settings status chips.
class SalesCommissionRoleBadge extends StatelessWidget {
  const SalesCommissionRoleBadge({
    super.key,
    required this.role,
    this.showBorder = false,
  });

  final String role;
  final bool showBorder;

  @override
  Widget build(BuildContext context) {
    final trimmed = role.trim();
    final label = trimmed.isEmpty
        ? 'Staff'
        : '${trimmed[0].toUpperCase()}${trimmed.substring(1)}';
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: AppConstants.posGreenLight,
        borderRadius: BorderRadius.circular(20),
        border: showBorder
            ? Border.all(color: AppConstants.posGreenBorder)
            : null,
      ),
      child: Text(
        label,
        textAlign: TextAlign.center,
        style: GoogleFonts.inter(
          color: AppConstants.posGreenDark,
          fontSize: 11.5,
          fontWeight: FontWeight.w700,
        ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
      ),
    );
  }
}

/// Two-dot chart legend row.
class SalesCommissionChartLegend extends StatelessWidget {
  const SalesCommissionChartLegend({
    super.key,
    this.primaryLabel = 'Commission Amount',
    this.secondaryLabel = 'Commission %',
  });

  final String primaryLabel;
  final String secondaryLabel;

  @override
  Widget build(BuildContext context) {
    return Wrap(
      spacing: 14,
      runSpacing: 6,
      children: [
        _LegendDotItem(
          color: AppConstants.posGreen,
          label: primaryLabel,
        ),
        _LegendDotItem(
          color: SalesCommissionColors.greenLightDot,
          label: secondaryLabel,
        ),
      ],
    );
  }
}

class _LegendDotItem extends StatelessWidget {
  const _LegendDotItem({required this.color, required this.label});

  final Color color;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 10,
          height: 10,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        ),
        const SizedBox(width: 6),
        Text(
          label,
          style: GoogleFonts.inter(
            fontSize: 11.5,
            fontWeight: FontWeight.w500,
            color: AppConstants.posTextDark,
          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
        ),
      ],
    );
  }
}

/// Inline retryable error banner.
class SalesCommissionErrorBanner extends StatelessWidget {
  const SalesCommissionErrorBanner({
    super.key,
    required this.message,
    required this.onRetry,
  });

  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: const Color(0xFFFEF2F2),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFFFECACA)),
      ),
      child: Row(
        children: [
          const Icon(
            Icons.error_outline_rounded,
            color: Color(0xFFDC2626),
            size: 18,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              message,
              style: GoogleFonts.inter(
                color: const Color(0xFF991B1B),
                fontSize: 12.5,
                fontWeight: FontWeight.w500,
              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
            ),
          ),
          const SizedBox(width: 10),
          TextButton(
            onPressed: onRetry,
            child: Text(
              'Retry',
              style: GoogleFonts.inter(
                fontSize: 12.5,
                fontWeight: FontWeight.w700,
              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
            ),
          ),
        ],
      ),
    );
  }
}
