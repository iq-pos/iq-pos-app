import 'dart:async';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import '../main.dart';
import '../screens/pdf_viewer_screen.dart';
import '../services/report_storage_service.dart';
import 'marquee_filename_text.dart';

/// Global top notification manager that displays an animated floating banner
/// across any page when a report completes in the background.
class ReportTopNotification {
  static OverlayEntry? _currentEntry;
  static Timer? _dismissTimer;

  /// Shows the neat floating notification banner at the top of the active screen.
  static void show({
    BuildContext? context,
    required String fileName,
    required String filePath,
    VoidCallback? onViewReport,
    VoidCallback? onOpenFolder,
  }) {
    dismiss();

    final overlayState = context != null
        ? Overlay.maybeOf(context)
        : POSApp.navigatorKey.currentState?.overlay;

    if (overlayState == null) return;

    _currentEntry = OverlayEntry(
      builder: (ctx) => _TopNotificationBanner(
        fileName: fileName,
        filePath: filePath,
        onViewReport: () {
          dismiss();
          if (onViewReport != null) {
            onViewReport();
          } else {
            final nav = POSApp.navigatorKey.currentState;
            if (nav != null) {
              nav.push(
                MaterialPageRoute(
                  builder: (_) => PdfViewerScreen(
                    filePath: filePath,
                    title: fileName,
                  ),
                ),
              );
            }
          }
        },
        onOpenFolder: () {
          if (onOpenFolder != null) {
            onOpenFolder();
          } else {
            ReportStorageService.instance.openNativeFolder();
          }
        },
        onClose: dismiss,
      ),
    );

    overlayState.insert(_currentEntry!);

    // Auto-dismiss after 12 seconds
    _dismissTimer = Timer(const Duration(seconds: 12), () {
      dismiss();
    });
  }

  /// Dismisses any currently visible top notification banner.
  static void dismiss() {
    _dismissTimer?.cancel();
    _dismissTimer = null;
    _currentEntry?.remove();
    _currentEntry = null;
  }
}

class _TopNotificationBanner extends StatefulWidget {
  final String fileName;
  final String filePath;
  final VoidCallback onViewReport;
  final VoidCallback onOpenFolder;
  final VoidCallback onClose;

  const _TopNotificationBanner({
    required this.fileName,
    required this.filePath,
    required this.onViewReport,
    required this.onOpenFolder,
    required this.onClose,
  });

  @override
  State<_TopNotificationBanner> createState() => _TopNotificationBannerState();
}

class _TopNotificationBannerState extends State<_TopNotificationBanner>
    with SingleTickerProviderStateMixin {
  late AnimationController _animController;
  late Animation<Offset> _slideAnimation;
  late Animation<double> _fadeAnimation;

  @override
  void initState() {
    super.initState();
    _animController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 400),
    );

    _slideAnimation = Tween<Offset>(
      begin: const Offset(0, -0.8),
      end: Offset.zero,
    ).animate(
      CurvedAnimation(parent: _animController, curve: Curves.easeOutBack),
    );

    _fadeAnimation = CurvedAnimation(
      parent: _animController,
      curve: Curves.easeIn,
    );

    _animController.forward();
  }

  @override
  void dispose() {
    _animController.dispose();
    super.dispose();
  }

  Future<void> _handleDismiss() async {
    await _animController.reverse();
    widget.onClose();
  }

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final screenWidth = media.size.width;
    final bannerWidth = (screenWidth * 0.88).clamp(460.0, 860.0);

    return Positioned(
      top: media.padding.top + 16,
      left: (screenWidth - bannerWidth) / 2,
      child: Material(
        color: Colors.transparent,
        child: SlideTransition(
          position: _slideAnimation,
          child: FadeTransition(
            opacity: _fadeAnimation,
            child: Container(
              width: bannerWidth,
              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
              decoration: BoxDecoration(
                color: const Color(0xFF0F172A), // Premium dark slate
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: const Color(0xFF10B981), width: 1.8),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.45),
                    blurRadius: 20,
                    offset: const Offset(0, 8),
                  ),
                  BoxShadow(
                    color: const Color(0xFF10B981).withValues(alpha: 0.15),
                    blurRadius: 12,
                    offset: const Offset(0, 2),
                  ),
                ],
              ),
              child: Row(
                children: [
                  // Green check badge
                  Container(
                    width: 42,
                    height: 42,
                    decoration: BoxDecoration(
                      color: const Color(0xFF10B981).withValues(alpha: 0.18),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                        color: const Color(0xFF10B981).withValues(alpha: 0.4),
                      ),
                    ),
                    child: const Icon(
                      Icons.check_circle_rounded,
                      color: Color(0xFF10B981),
                      size: 24,
                    ),
                  ),
                  const SizedBox(width: 14),

                  // Text content (Title, location, filename)
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Wrap(
                          spacing: 8,
                          runSpacing: 4,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            Text(
                              'Report Generated & Saved Successfully',
                              overflow: TextOverflow.ellipsis,
                              maxLines: 2,
                              style: GoogleFonts.inter(
                                fontSize: 13.5,
                                fontWeight: FontWeight.w700,
                                color: Colors.white,
                              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                            ),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 6,
                                vertical: 2,
                              ),
                              decoration: BoxDecoration(
                                color: const Color(0xFF10B981).withValues(alpha: 0.2),
                                borderRadius: BorderRadius.circular(4),
                              ),
                              child: Text(
                                'Analytics Report/',
                                style: GoogleFonts.inter(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w600,
                                  color: const Color(0xFF34D399),
                                ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 5),
                        MarqueeFilenameText(
                          text: widget.fileName,
                          style: GoogleFonts.jetBrainsMono(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w600,
                            color: const Color(0xFFA7F3D0),
                          ).copyWith(fontFamilyFallback: const ['JetBrains Mono', 'NotoSansTamil']),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 16),

                  // Action buttons: View Report & Open Folder
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      // View Report button
                      ElevatedButton.icon(
                        onPressed: widget.onViewReport,
                        icon: const Icon(Icons.visibility_rounded, size: 15),
                        label: Text(
                          'View Report',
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
                            vertical: 10,
                          ),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(8),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),

                      // Open Folder button
                      OutlinedButton.icon(
                        onPressed: widget.onOpenFolder,
                        icon: const Icon(Icons.folder_open_rounded, size: 15),
                        label: Text(
                          'Open Folder',
                          style: GoogleFonts.inter(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                        ),
                        style: OutlinedButton.styleFrom(
                          foregroundColor: const Color(0xFFE2E8F0),
                          side: const BorderSide(color: Color(0xFF475569)),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 10,
                          ),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(8),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),

                      // Close icon
                      GestureDetector(
                        onTap: _handleDismiss,
                        child: Container(
                          padding: const EdgeInsets.all(4),
                          decoration: BoxDecoration(
                            color: Colors.white.withValues(alpha: 0.08),
                            shape: BoxShape.circle,
                          ),
                          child: const Icon(
                            Icons.close_rounded,
                            size: 16,
                            color: Color(0xFF94A3B8),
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
      ),
    );
  }
}
