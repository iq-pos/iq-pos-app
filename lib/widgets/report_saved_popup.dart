import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import '../services/report_storage_service.dart';
import 'marquee_filename_text.dart';

/// Compact, professional confirmation popup shown after a report is successfully
/// generated and saved.
///
/// Design: IQ POS Green + Black theme
///   - Green outer border
///   - Light green content area
///   - Black primary text, green secondary text
///   - Top-right red X close button
///   - View PDF (light-green), Open Reports Folder (solid green), Close (green text)
///   - Long filenames display as a smooth marquee/ticker
///
/// Show it with:
/// ```dart
/// showDialog(
///   context: context,
///   builder: (_) => ReportSavedPopup(
///     fileName: savedItem.name,
///     filePath: savedItem.path,
///     onViewPdf: () { ... },
///   ),
/// );
/// ```
class ReportSavedPopup extends StatelessWidget {
  final String fileName;
  final String filePath;
  final VoidCallback onViewPdf;

  const ReportSavedPopup({
    super.key,
    required this.fileName,
    required this.filePath,
    required this.onViewPdf,
  });

  // ── Palette ────────────────────────────────────────
  static const _green = Color(0xFF10B981);
  static const _greenDark = Color(0xFF059669);
  static const _greenBg = Color(0xFFF0FDF4);
  static const _greenBorder = Color(0xFFA7F3D0);
  static const _greenFilenameBg = Color(0xFFD1FAE5);
  static const _black = Color(0xFF0F172A);
  static const _redBg = Color(0xFFFEE2E2);
  static const _red = Color(0xFFEF4444);

  @override
  Widget build(BuildContext context) {
    final screen = MediaQuery.sizeOf(context);

    // ~40% width, ~40% height, with sensible clamps
    final width = (screen.width * 0.40).clamp(420.0, 600.0);
    final height = (screen.height * 0.40).clamp(300.0, 480.0);

    return Dialog(
      backgroundColor: Colors.transparent,
      insetPadding: EdgeInsets.zero,
      child: Center(
        child: SizedBox(
          width: width,
          height: height,
          child: Container(
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: _green, width: 2),
              boxShadow: [
                BoxShadow(
                  color: _green.withValues(alpha: 0.2),
                  blurRadius: 24,
                  offset: const Offset(0, 8),
                ),
              ],
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                _buildHeader(context),
                Expanded(child: _buildBody(context)),
                _buildFooter(context),
              ],
            ),
          ),
        ),
      ),
    );
  }

  // ── Header ──────────────────────────────────────────
  Widget _buildHeader(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(20, 16, 12, 16),
      decoration: const BoxDecoration(
        color: _greenBg,
        borderRadius: BorderRadius.vertical(top: Radius.circular(14)),
        border: Border(bottom: BorderSide(color: _greenBorder, width: 1)),
      ),
      child: Row(
        children: [
          // Green checkmark badge
          Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(
              color: _green,
              borderRadius: BorderRadius.circular(8),
            ),
            child: const Icon(Icons.check_rounded, color: Colors.white, size: 20),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              'Report Saved',
              style: GoogleFonts.inter(
                fontSize: 17,
                fontWeight: FontWeight.w700,
                color: _black,
              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
            ),
          ),
          // Top-right red X close button
          GestureDetector(
            onTap: () => Navigator.of(context).pop(),
            child: Container(
              width: 32,
              height: 32,
              decoration: BoxDecoration(
                color: _redBg,
                borderRadius: BorderRadius.circular(8),
              ),
              child: const Icon(Icons.close_rounded, color: _red, size: 18),
            ),
          ),
        ],
      ),
    );
  }

  // ── Body ────────────────────────────────────────────
  Widget _buildBody(BuildContext context) {
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Status text
          Text(
            'Your PDF report has been generated and saved successfully.',
            style: GoogleFonts.inter(
              fontSize: 13,
              color: const Color(0xFF475569),
            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
          ),
          const SizedBox(height: 14),

          // Saved Location
          _buildInfoRow(
            icon: Icons.folder_rounded,
            label: 'Saved Location',
            valueWidget: Text(
              _formatSavedLocation(filePath),
              style: GoogleFonts.inter(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: _greenDark,
              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
            ),
          ),
          const SizedBox(height: 10),

          // Filename field with marquee ticker
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Filename',
                style: GoogleFonts.inter(
                  fontSize: 11,
                  fontWeight: FontWeight.w500,
                  color: const Color(0xFF64748B),
                ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
              ),
              const SizedBox(height: 4),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                decoration: BoxDecoration(
                  color: _greenFilenameBg,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: _greenBorder),
                ),
                child: Row(
                  children: [
                    const Icon(
                      Icons.picture_as_pdf_rounded,
                      color: _greenDark,
                      size: 16,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: MarqueeFilenameText(
                        text: fileName,
                        style: GoogleFonts.jetBrainsMono(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: const Color(0xFF064E3B),
                        ).copyWith(fontFamilyFallback: const ['JetBrains Mono', 'NotoSansTamil']),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  // ── Footer (Buttons) ────────────────────────────────
  Widget _buildFooter(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 16),
      child: Column(
        children: [
          const Divider(color: _greenBorder, height: 1),
          const SizedBox(height: 12),
          Row(
            children: [
              // View PDF — light green style
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: () {
                    Navigator.of(context).pop();
                    onViewPdf();
                  },
                  icon: const Icon(Icons.visibility_rounded, size: 16),
                  label: const Text('View PDF'),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: _greenDark,
                    backgroundColor: _greenFilenameBg,
                    side: const BorderSide(color: _green, width: 1.5),
                    padding: const EdgeInsets.symmetric(vertical: 11),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(8),
                    ),
                    textStyle: GoogleFonts.inter(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                    ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              // Open Reports Folder — solid green
              Expanded(
                child: ElevatedButton.icon(
                  onPressed: () async {
                    await ReportStorageService.instance.openNativeFolder();
                  },
                  icon: const Icon(Icons.folder_open_rounded, size: 16),
                  label: const Text('Open Folder'),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: _green,
                    foregroundColor: Colors.white,
                    elevation: 0,
                    padding: const EdgeInsets.symmetric(vertical: 11),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(8),
                    ),
                    textStyle: GoogleFonts.inter(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                    ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          // Bottom Close — green text only, no background
          Center(
            child: TextButton(
              onPressed: () => Navigator.of(context).pop(),
              style: TextButton.styleFrom(
                foregroundColor: _greenDark,
                padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 8),
                textStyle: GoogleFonts.inter(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
              ),
              child: const Text('Close'),
            ),
          ),
        ],
      ),
    );
  }

  String _formatSavedLocation(String path) {
    if (path.isEmpty) return 'Analytics Report/';
    final normalized = path.replaceAll('\\', '/');
    final lastSlash = normalized.lastIndexOf('/');
    final dir = lastSlash != -1 ? normalized.substring(0, lastSlash) : normalized;
    if (dir.contains('Analytics Report')) {
      final idx = dir.indexOf('Analytics Report');
      return '${dir.substring(idx)}/';
    }
    if (dir.contains('IQ POS')) {
      final idx = dir.indexOf('IQ POS');
      return '${dir.substring(idx)}/';
    }
    if (dir.contains('Reports')) {
      final idx = dir.indexOf('Reports');
      return '${dir.substring(idx)}/';
    }
    if (dir.contains('IQPOS')) {
      final idx = dir.indexOf('IQPOS');
      return '${dir.substring(idx)}/';
    }
    return '$dir/';
  }

  // ── Helper ──────────────────────────────────────────
  Widget _buildInfoRow({
    required IconData icon,
    required String label,
    required Widget valueWidget,
  }) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, color: _green, size: 16),
        const SizedBox(width: 8),
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              label,
              style: GoogleFonts.inter(
                fontSize: 11,
                fontWeight: FontWeight.w500,
                color: const Color(0xFF64748B),
              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
            ),
            valueWidget,
          ],
        ),
      ],
    );
  }
}
