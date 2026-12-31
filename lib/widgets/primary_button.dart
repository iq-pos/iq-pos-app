import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import '../constants/app_constants.dart';

/// The primary action button for the auth screens.
///
/// Carries the POS green through all four states — resting, hovered, pressed
/// and disabled — so the call to action looks the same here as everywhere else
/// in the app.
class PrimaryButton extends StatefulWidget {
  final String text;
  final VoidCallback? onPressed;
  final bool isLoading;
  final double? width;

  /// Optional leading icon, drawn in the button's foreground colour.
  final IconData? icon;

  const PrimaryButton({
    super.key,
    required this.text,
    required this.onPressed,
    this.isLoading = false,
    this.width,
    this.icon,
  });

  @override
  State<PrimaryButton> createState() => _PrimaryButtonState();
}

class _PrimaryButtonState extends State<PrimaryButton>
    with SingleTickerProviderStateMixin {
  late AnimationController _controller;
  bool _isHovered = false;

  bool get _isDisabled => widget.isLoading || widget.onPressed == null;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 120),
      lowerBound: 0.97,
      upperBound: 1.0,
      value: 1.0,
    );
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _onTapDown(_) => _controller.reverse();
  void _onTapUp(_) => _controller.forward();
  void _onTapCancel() => _controller.forward();

  @override
  Widget build(BuildContext context) {
    final background = _isDisabled
        ? const Color(0xFFE5E7EB)
        : (_isHovered ? AppConstants.posGreenDark : AppConstants.posGreen);
    final foreground =
        _isDisabled ? AppConstants.posTextLight : Colors.white;

    return MouseRegion(
      cursor:
          _isDisabled ? SystemMouseCursors.basic : SystemMouseCursors.click,
      onEnter: (_) => setState(() => _isHovered = true),
      onExit: (_) => setState(() => _isHovered = false),
      child: GestureDetector(
        onTapDown: _isDisabled ? null : _onTapDown,
        onTapUp: _isDisabled ? null : _onTapUp,
        onTapCancel: _isDisabled ? null : _onTapCancel,
        onTap: _isDisabled ? null : widget.onPressed,
        child: ScaleTransition(
          scale: _controller,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 200),
            curve: Curves.easeOut,
            width: widget.width ?? double.infinity,
            height: 52,
            decoration: BoxDecoration(
              color: background,
              borderRadius: BorderRadius.circular(12),
              boxShadow: _isDisabled
                  ? []
                  : [
                      BoxShadow(
                        color: AppConstants.posGreen
                            .withValues(alpha: _isHovered ? 0.36 : 0.22),
                        blurRadius: _isHovered ? 18 : 12,
                        offset: Offset(0, _isHovered ? 7 : 4),
                      ),
                    ],
            ),
            child: Center(
              child: widget.isLoading
                  ? const SizedBox(
                      width: 22,
                      height: 22,
                      child: CircularProgressIndicator(
                        strokeWidth: 2.5,
                        valueColor: AlwaysStoppedAnimation<Color>(Colors.white),
                      ),
                    )
                  : Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        if (widget.icon != null) ...[
                          Icon(widget.icon, size: 19, color: foreground),
                          const SizedBox(width: 10),
                        ],
                        Text(
                          widget.text,
                          style: GoogleFonts.inter(
                            color: foreground,
                            fontSize: 15,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 0.2,
                          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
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
