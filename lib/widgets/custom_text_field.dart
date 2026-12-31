import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import '../constants/app_constants.dart';

/// A reusable styled text input for the auth screens.
///
/// Themed to match the POS shell: white field, subtle grey border, green focus
/// state, and a green leading icon. The icon stays green whether or not the
/// field is focused, so a form reads as one consistent set of inputs rather
/// than one highlighted row and several dim ones.
class CustomTextField extends StatefulWidget {
  final String label;
  final String hint;
  final TextEditingController controller;
  final bool isPassword;
  final TextInputType keyboardType;
  final String? Function(String?)? validator;

  /// Leading icon, rendered in green. Pass the bare [IconData] — sizing and
  /// colour are applied here so every field matches.
  final IconData? prefixIcon;

  final bool enabled;
  final int maxLines;

  const CustomTextField({
    super.key,
    required this.label,
    required this.hint,
    required this.controller,
    this.isPassword = false,
    this.keyboardType = TextInputType.text,
    this.validator,
    this.prefixIcon,
    this.enabled = true,
    this.maxLines = 1,
  });

  @override
  State<CustomTextField> createState() => _CustomTextFieldState();
}

class _CustomTextFieldState extends State<CustomTextField> {
  bool _obscure = true;

  OutlineInputBorder _border(Color color, {double width = 1}) {
    return OutlineInputBorder(
      borderRadius: BorderRadius.circular(12),
      borderSide: BorderSide(color: color, width: width),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          widget.label,
          style: GoogleFonts.inter(
            color: AppConstants.posTextDark,
            fontSize: 13,
            fontWeight: FontWeight.w700,
          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
        ),
        const SizedBox(height: 8),
        TextFormField(
          controller: widget.controller,
          obscureText: widget.isPassword && _obscure,
          keyboardType: widget.keyboardType,
          validator: widget.validator,
          enabled: widget.enabled,
          maxLines: widget.isPassword ? 1 : widget.maxLines,
          autovalidateMode: AutovalidateMode.onUserInteraction,
          style: GoogleFonts.inter(
            color: AppConstants.posTextDark,
            fontSize: 14.5,
          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
          decoration: InputDecoration(
            hintText: widget.hint,
            hintStyle: GoogleFonts.inter(
              color: AppConstants.posTextLight,
              fontSize: 14,
            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
            filled: true,
            fillColor: Colors.white,
            prefixIcon: widget.prefixIcon == null
                ? null
                : Icon(widget.prefixIcon, color: AppConstants.posGreen, size: 20),
            prefixIconConstraints:
                const BoxConstraints(minWidth: 48, minHeight: 48),
            suffixIcon: widget.isPassword
                ? IconButton(
                    icon: Icon(
                      _obscure
                          ? Icons.visibility_off_rounded
                          : Icons.visibility_rounded,
                      color: AppConstants.posTextLight,
                      size: 20,
                    ),
                    tooltip: _obscure ? 'Show password' : 'Hide password',
                    onPressed: () => setState(() => _obscure = !_obscure),
                  )
                : null,
            border: _border(AppConstants.posBorderMedium),
            enabledBorder: _border(AppConstants.posBorderMedium),
            focusedBorder: _border(AppConstants.posGreen, width: 1.6),
            errorBorder: _border(AppConstants.posRed),
            focusedErrorBorder: _border(AppConstants.posRed, width: 1.6),
            disabledBorder: _border(AppConstants.posBorder),
            errorStyle: GoogleFonts.inter(
              color: AppConstants.posRed,
              fontSize: 11.5,
              fontWeight: FontWeight.w600,
            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
            contentPadding:
                const EdgeInsets.symmetric(horizontal: 16, vertical: 15),
          ),
        ),
      ],
    );
  }
}
