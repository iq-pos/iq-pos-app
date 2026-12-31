import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../constants/app_constants.dart';
import '../services/license_reminder_service.dart';

/// Daily renewal reminder popup shown once per day when 7 days or fewer remain
/// on the business license.
class LicenseExpirationReminderDialog extends StatelessWidget {
  final String expirationDate;
  final int remainingDays;
  final String businessName;

  const LicenseExpirationReminderDialog({
    super.key,
    required this.expirationDate,
    required this.remainingDays,
    this.businessName = '',
  });

  static const _months = <String>[
    'Jan',
    'Feb',
    'Mar',
    'Apr',
    'May',
    'Jun',
    'Jul',
    'Aug',
    'Sep',
    'Oct',
    'Nov',
    'Dec',
  ];

  String _formatReadableDate(String raw) {
    final parsed = LicenseReminderService.parseCalendarDate(raw);
    if (parsed == null) return raw;
    final day = parsed.day.toString().padLeft(2, '0');
    final month = _months[parsed.month - 1];
    return '$day $month ${parsed.year} ($raw)';
  }

  String _remainingLabel() {
    if (remainingDays < 0) {
      final overdue = remainingDays.abs();
      return 'Expired $overdue ${overdue == 1 ? 'day' : 'days'} ago';
    }
    if (remainingDays == 0) {
      return 'Expires today (0 days remaining)';
    }
    if (remainingDays == 1) {
      return '1 day remaining';
    }
    return '$remainingDays days remaining';
  }

  @override
  Widget build(BuildContext context) {
    final isCritical = remainingDays <= 2;
    final accentColor = isCritical
        ? AppConstants.posRed
        : AppConstants.posOrange;
    final accentBg = isCritical
        ? AppConstants.posRedLight
        : const Color(0xFFFFFBEB);
    final accentBorder = isCritical
        ? const Color(0xFFFECACA)
        : const Color(0xFFFDE68A);

    return Dialog(
      backgroundColor: Colors.transparent,
      insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 440),
        child: Material(
          color: AppConstants.posSurface,
          borderRadius: BorderRadius.circular(18),
          elevation: 16,
          shadowColor: Colors.black.withValues(alpha: 0.18),
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(22),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      width: 44,
                      height: 44,
                      decoration: BoxDecoration(
                        color: accentBg,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: accentBorder),
                      ),
                      child: Icon(
                        Icons.notifications_active_rounded,
                        color: accentColor,
                        size: 24,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'License Expiration Reminder',
                            style: GoogleFonts.inter(
                              fontSize: 17,
                              fontWeight: FontWeight.w700,
                              color: AppConstants.posTextDark,
                              height: 1.2,
                            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                          ),
                          const SizedBox(height: 3),
                          Text(
                            businessName.isNotEmpty
                                ? businessName
                                : 'POS Subscription License',
                            style: GoogleFonts.inter(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w500,
                              color: AppConstants.posTextMedium,
                            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      onPressed: () => Navigator.of(context).pop(),
                      tooltip: 'Close',
                      splashRadius: 18,
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints(
                        minWidth: 32,
                        minHeight: 32,
                      ),
                      icon: const Icon(
                        Icons.close_rounded,
                        size: 20,
                        color: AppConstants.posTextMedium,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: AppConstants.posBackground,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: AppConstants.posBorderMedium),
                  ),
                  child: Column(
                    children: [
                      _InfoIconRow(
                        icon: Icons.event_available_rounded,
                        iconColor: const Color(0xFF2563EB),
                        iconBg: const Color(0xFFEFF6FF),
                        label: 'Expiration Date',
                        value: _formatReadableDate(expirationDate),
                      ),
                      const Padding(
                        padding: EdgeInsets.symmetric(vertical: 10),
                        child: Divider(
                          height: 1,
                          color: AppConstants.posBorderMedium,
                        ),
                      ),
                      _InfoIconRow(
                        icon: isCritical
                            ? Icons.warning_amber_rounded
                            : Icons.hourglass_bottom_rounded,
                        iconColor: accentColor,
                        iconBg: accentBg,
                        label: 'Remaining Days',
                        value: _remainingLabel(),
                        valueColor: accentColor,
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: const Color(0xFFEEF2FF),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: const Color(0xFFC7D2FE)),
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Container(
                        width: 36,
                        height: 36,
                        decoration: BoxDecoration(
                          color: AppConstants.primary.withValues(alpha: 0.14),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: const Icon(
                          Icons.support_agent_rounded,
                          color: AppConstants.primary,
                          size: 20,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Contact Super Admin',
                              style: GoogleFonts.inter(
                                fontSize: 13.5,
                                fontWeight: FontWeight.w700,
                                color: AppConstants.posTextDark,
                              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                            ),
                            const SizedBox(height: 3),
                            Text(
                              'Please contact your Super Admin to renew your POS license before expiration to prevent service interruption.',
                              style: GoogleFonts.inter(
                                fontSize: 12.2,
                                fontWeight: FontWeight.w500,
                                color: AppConstants.posTextMedium,
                                height: 1.4,
                              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 18),
                SizedBox(
                  height: 42,
                  child: ElevatedButton.icon(
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.check_circle_outline_rounded, size: 18),
                    label: Text(
                      'Close',
                      style: GoogleFonts.inter(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w600,
                      ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                    ),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppConstants.posTextDark,
                      foregroundColor: Colors.white,
                      elevation: 0,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10),
                      ),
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
}

class _InfoIconRow extends StatelessWidget {
  final IconData icon;
  final Color iconColor;
  final Color iconBg;
  final String label;
  final String value;
  final Color? valueColor;

  const _InfoIconRow({
    required this.icon,
    required this.iconColor,
    required this.iconBg,
    required this.label,
    required this.value,
    this.valueColor,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Container(
          width: 34,
          height: 34,
          decoration: BoxDecoration(
            color: iconBg,
            borderRadius: BorderRadius.circular(9),
          ),
          child: Icon(icon, color: iconColor, size: 19),
        ),
        const SizedBox(width: 11),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                label,
                style: GoogleFonts.inter(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w600,
                  color: AppConstants.posTextMedium,
                ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
              ),
              const SizedBox(height: 2),
              Text(
                value,
                style: GoogleFonts.inter(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w700,
                  color: valueColor ?? AppConstants.posTextDark,
                ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
