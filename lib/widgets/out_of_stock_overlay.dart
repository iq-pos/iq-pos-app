import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import '../constants/app_constants.dart';

/// Greys out a product card and stamps "OUT OF STOCK" across it.
///
/// Wraps the card rather than being built into it, so Dine-In and Quick Sale
/// show the same thing without either card layout having to know about
/// availability. When [isOutOfStock] is false it adds nothing at all.
///
/// The card is also made non-interactive here. Blocking the tap at the same
/// place that draws the disabled state is what stops the two drifting apart —
/// a card that looks disabled but still adds to the cart is worse than one
/// that never looked disabled.
class OutOfStockOverlay extends StatelessWidget {
  final bool isOutOfStock;
  final Widget child;

  /// Match the card's own radius so the scrim does not square off its corners.
  final double borderRadius;

  /// Scales the badge for the smaller cards on a phone.
  final bool compact;

  const OutOfStockOverlay({
    super.key,
    required this.isOutOfStock,
    required this.child,
    this.borderRadius = 14,
    this.compact = false,
  });

  /// Drains colour from the card underneath. Luminance weights are the usual
  /// perceptual ones, so a red dish does not stay louder than a beige one.
  static const ColorFilter _greyscale = ColorFilter.matrix(<double>[
    0.2126, 0.7152, 0.0722, 0, 0,
    0.2126, 0.7152, 0.0722, 0, 0,
    0.2126, 0.7152, 0.0722, 0, 0,
    0, 0, 0, 1, 0,
  ]);

  @override
  Widget build(BuildContext context) {
    if (!isOutOfStock) return child;

    return Stack(
      fit: StackFit.passthrough,
      children: [
        // AbsorbPointer, not IgnorePointer: the tap must stop here rather than
        // fall through to whatever sits behind the card.
        AbsorbPointer(
          child: Opacity(
            opacity: 0.55,
            child: ColorFiltered(colorFilter: _greyscale, child: child),
          ),
        ),
        Positioned.fill(
          child: IgnorePointer(
            child: Container(
              decoration: BoxDecoration(
                color: const Color(0xFF9CA3AF).withValues(alpha: 0.18),
                borderRadius: BorderRadius.circular(borderRadius),
              ),
              alignment: Alignment.center,
              child: _buildBadge(),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildBadge() {
    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: compact ? 8 : 11,
        vertical: compact ? 4 : 6,
      ),
      margin: const EdgeInsets.symmetric(horizontal: 6),
      decoration: BoxDecoration(
        color: AppConstants.posRed,
        borderRadius: BorderRadius.circular(7),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.22),
            blurRadius: 8,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Text(
        'OUT OF STOCK',
        textAlign: TextAlign.center,
        style: GoogleFonts.inter(
          fontSize: compact ? 8.5 : 10.5,
          fontWeight: FontWeight.w800,
          color: Colors.white,
          letterSpacing: 0.4,
        ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
      ),
    );
  }
}
