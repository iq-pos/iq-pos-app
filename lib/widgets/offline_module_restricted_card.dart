import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../constants/app_constants.dart';
import '../constants/pos_sections.dart';
import 'offline_mode_dialog.dart';

/// Modules that require Online Mode and show [OfflineModuleRestrictedCard]
/// when the POS is operating in Offline Mode.
const Set<PosSection> kOfflineRestrictedSections = {
  PosSection.dashboard,
  PosSection.kitchenIn,
  PosSection.kitchenInT,
  PosSection.smartOrdering,
  PosSection.delivery,
  PosSection.cashShifts,
  PosSection.salesHistory,
  PosSection.reports,
  PosSection.analysis,
  PosSection.salesCommission,
};

/// Consistent information card displayed instead of restricted POS modules
/// whenever the application is in Offline Mode.
class OfflineModuleRestrictedCard extends StatelessWidget {
  final String moduleName;
  final IconData moduleIcon;
  final VoidCallback? onOpenOfflineHistory;
  final VoidCallback? onOpenQuickSale;

  const OfflineModuleRestrictedCard({
    super.key,
    required this.moduleName,
    required this.moduleIcon,
    this.onOpenOfflineHistory,
    this.onOpenQuickSale,
  });

  static const String offlineMessage =
      'The POS is currently offline. Please switch to Online Mode to access this module.';

  /// Friendly module label shown inside the restriction card badge.
  static String labelForSection(PosSection section) {
    if (section == PosSection.cashShifts) {
      return 'Cash Register Shifts & Reports';
    }
    return section.title;
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      key: const Key('offline_module_restricted_view'),
      width: double.infinity,
      height: double.infinity,
      color: AppConstants.posBackground,
      child: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 480),
            child: Container(
              width: double.infinity,
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: AppConstants.posBorderMedium),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.05),
                    blurRadius: 22,
                    offset: const Offset(0, 8),
                  ),
                ],
              ),
              clipBehavior: Clip.antiAlias,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // Subtle amber accent bar matching the Offline Mode header pill
                  Container(
                    height: 4,
                    color: const Color(0xFFF59E0B),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(30, 32, 30, 26),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Container(
                          width: 72,
                          height: 72,
                          decoration: BoxDecoration(
                            color: const Color(0xFFFFFBEB),
                            shape: BoxShape.circle,
                            border: Border.all(
                              color: const Color(0xFFFDE68A),
                              width: 1.5,
                            ),
                          ),
                          child: const Icon(
                            Icons.cloud_off_rounded,
                            size: 34,
                            color: Color(0xFFB45309),
                          ),
                        ),
                        const SizedBox(height: 18),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 5,
                          ),
                          decoration: BoxDecoration(
                            color: const Color(0xFFF1F5F9),
                            borderRadius: BorderRadius.circular(999),
                            border: Border.all(
                              color: AppConstants.posBorderMedium,
                            ),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                moduleIcon,
                                size: 14,
                                color: AppConstants.posTextMedium,
                              ),
                              const SizedBox(width: 6),
                              Flexible(
                                child: Text(
                                  moduleName,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: GoogleFonts.inter(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w700,
                                    color: AppConstants.posTextDark,
                                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 14),
                        Text(
                          'Offline Mode Active',
                          textAlign: TextAlign.center,
                          style: GoogleFonts.inter(
                            fontSize: 20,
                            fontWeight: FontWeight.w800,
                            color: AppConstants.posTextDark,
                            letterSpacing: -0.3,
                          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                        ),
                        const SizedBox(height: 10),
                        Text(
                          offlineMessage,
                          textAlign: TextAlign.center,
                          style: GoogleFonts.inter(
                            fontSize: 14,
                            height: 1.5,
                            fontWeight: FontWeight.w500,
                            color: AppConstants.posTextMedium,
                          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                        ),
                        const SizedBox(height: 24),
                        const Divider(
                          height: 1,
                          color: AppConstants.posBorder,
                        ),
                        const SizedBox(height: 20),
                        Wrap(
                          spacing: 10,
                          runSpacing: 10,
                          alignment: WrapAlignment.center,
                          children: [
                            SizedBox(
                              height: 44,
                              child: ElevatedButton.icon(
                                key: const Key('offline_restricted_switch_online_btn'),
                                onPressed: () => showSwitchPosModeDialog(
                                  context,
                                  onOpenOfflineHistory: onOpenOfflineHistory,
                                ),
                                style: ElevatedButton.styleFrom(
                                  backgroundColor: AppConstants.posGreen,
                                  foregroundColor: Colors.white,
                                  elevation: 0,
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 18,
                                  ),
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(11),
                                  ),
                                ),
                                icon: const Icon(
                                  Icons.cloud_done_rounded,
                                  size: 18,
                                ),
                                label: Text(
                                  'Switch to Online Mode',
                                  style: GoogleFonts.inter(
                                    fontSize: 13.5,
                                    fontWeight: FontWeight.w700,
                                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                ),
                              ),
                            ),
                            if (onOpenQuickSale != null)
                              SizedBox(
                                height: 44,
                                child: OutlinedButton.icon(
                                  key: const Key('offline_restricted_quick_sale_btn'),
                                  onPressed: onOpenQuickSale,
                                  style: OutlinedButton.styleFrom(
                                    foregroundColor: AppConstants.posTextDark,
                                    backgroundColor: Colors.white,
                                    side: const BorderSide(
                                      color: AppConstants.posBorderMedium,
                                    ),
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 16,
                                    ),
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(11),
                                    ),
                                  ),
                                  icon: const Icon(
                                    Icons.point_of_sale_rounded,
                                    size: 18,
                                  ),
                                  label: Text(
                                    'Open Quick Sale',
                                    style: GoogleFonts.inter(
                                      fontSize: 13.5,
                                      fontWeight: FontWeight.w600,
                                    ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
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
          ),
        ),
      ),
    );
  }
}
