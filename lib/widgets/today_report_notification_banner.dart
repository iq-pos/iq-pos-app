import 'dart:io';

import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../constants/app_constants.dart';
import '../screens/pdf_viewer_screen.dart';
import '../services/today_report_background_service.dart';
import '../services/today_report_storage.dart';

/// Persistent top notification banner rendered inside `MainScreen` whenever a
/// background report finishes generating.
///
/// Remains visible across all POS screens until the user taps **View** or **Close**.
class TodayReportNotificationBanner extends StatelessWidget {
  final SavedTodayReportData report;
  final VoidCallback onView;
  final VoidCallback onClose;

  const TodayReportNotificationBanner({
    super.key,
    required this.report,
    required this.onView,
    required this.onClose,
  });

  /// Opens the locally generated and saved PDF directly from local storage
  /// without regenerating it on the server.
  static Future<void> openLocalPdf(
    BuildContext context, {
    SavedTodayReportData? report,
  }) async {
    final svc = TodayReportBackgroundService.instance;
    final stored = report ?? svc.bannerReport ?? svc.completedReport;
    if (!context.mounted) return;

    if (stored == null ||
        stored.pdfPath.isEmpty ||
        !File(stored.pdfPath).existsSync()) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Generated PDF file could not be found in local storage.',
            style: GoogleFonts.inter(fontWeight: FontWeight.w600).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
          ),
          backgroundColor: AppConstants.posRed,
          behavior: SnackBarBehavior.floating,
        ),
      );
      return;
    }

    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => PdfViewerScreen(
          filePath: stored.pdfPath,
          title: stored.pdfFileName.isNotEmpty
              ? stored.pdfFileName
              : '${stored.reportType.displayName}.pdf',
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final rangeLabel = report.startDate == report.endDate
        ? report.startDate
        : '${report.startDate} to ${report.endDate}';

    return Material(
      key: const Key('today_report_top_notification_banner'),
      color: const Color(0xFF0F172A),
      elevation: 4,
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
        decoration: const BoxDecoration(
          border: Border(
            bottom: BorderSide(color: Color(0xFF10B981), width: 2),
          ),
        ),
        child: Wrap(
          spacing: 14,
          runSpacing: 8,
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 34,
                  height: 34,
                  decoration: BoxDecoration(
                    color: const Color(0xFF10B981).withValues(alpha: 0.2),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(
                      color: const Color(0xFF10B981).withValues(alpha: 0.5),
                    ),
                  ),
                  child: const Icon(
                    Icons.check_circle_rounded,
                    color: Color(0xFF10B981),
                    size: 20,
                  ),
                ),
                const SizedBox(width: 12),
                Flexible(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        '${report.reportType.displayName} generated successfully',
                        style: GoogleFonts.inter(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w700,
                          color: Colors.white,
                        ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                      ),
                      Text(
                        '$rangeLabel  •  ${report.pdfFileName}',
                        overflow: TextOverflow.ellipsis,
                        maxLines: 1,
                        style: GoogleFonts.inter(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w500,
                          color: const Color(0xFFA7F3D0),
                        ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                ElevatedButton.icon(
                  key: const Key('today_report_banner_view_btn'),
                  onPressed: onView,
                  icon: const Icon(Icons.visibility_rounded, size: 15),
                  label: Text(
                    'View',
                    style: GoogleFonts.inter(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700,
                    ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                  ),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF10B981),
                    foregroundColor: Colors.white,
                    elevation: 0,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 8,
                    ),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(8),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                IconButton(
                  key: const Key('today_report_banner_close_btn'),
                  tooltip: 'Close',
                  onPressed: onClose,
                  icon: const Icon(
                    Icons.close_rounded,
                    size: 18,
                    color: Color(0xFFCBD5E1),
                  ),
                  style: IconButton.styleFrom(
                    backgroundColor: Colors.white.withValues(alpha: 0.08),
                    minimumSize: const Size(34, 34),
                    padding: const EdgeInsets.all(6),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
