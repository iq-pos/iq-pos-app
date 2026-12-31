import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import '../constants/app_constants.dart';

/// Placeholder content screen rendered inside MainScreen for
/// navigation items that are not yet implemented.
class PlaceholderScreen extends StatelessWidget {
  final String title;
  final IconData icon;

  const PlaceholderScreen({
    super.key,
    required this.title,
    this.icon = Icons.construction_rounded,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      color: AppConstants.posBackground,
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 88,
              height: 88,
              decoration: BoxDecoration(
                color: AppConstants.posGreenLight,
                borderRadius: BorderRadius.circular(22),
                border: Border.all(color: AppConstants.posGreenBorder),
              ),
              child: Icon(icon, size: 42, color: AppConstants.posGreen),
            ),
            const SizedBox(height: 22),
            Text(
              title,
              style: GoogleFonts.inter(
                fontSize: 24,
                fontWeight: FontWeight.w700,
                color: AppConstants.posTextDark,
              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
            ),
            const SizedBox(height: 10),
            Text(
              'This section is coming soon.',
              style: GoogleFonts.inter(
                fontSize: 15,
                color: AppConstants.posTextMedium,
              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
            ),
          ],
        ),
      ),
    );
  }
}
