import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../constants/app_constants.dart';

/// Form chrome shared by the Account page and the Change Password screen, so
/// the two read as one feature rather than two screens that happen to have
/// text fields.

/// The white surface both screens build their sections on.
BoxDecoration accountCardDecoration() {
  return BoxDecoration(
    color: Colors.white,
    borderRadius: BorderRadius.circular(16),
    border: Border.all(color: const Color(0xFFE5E7EB)),
    boxShadow: [
      BoxShadow(
        color: Colors.black.withValues(alpha: 0.02),
        blurRadius: 10,
        offset: const Offset(0, 4),
      ),
    ],
  );
}

OutlineInputBorder accountFieldBorder(Color color, {double width = 1}) {
  return OutlineInputBorder(
    borderRadius: BorderRadius.circular(10),
    borderSide: BorderSide(color: color, width: width),
  );
}

/// A labelled text input.
///
/// Set [isReadOnly] for system-managed values: it renders on a tinted, locked
/// surface and — because it is a plain [Text] rather than a disabled field —
/// there is no input to focus, paste into, or re-enable from the widget tree.
class AccountTextField extends StatelessWidget {
  final String label;
  final TextEditingController? controller;
  final String? value;
  final String? helper;
  final String? Function(String?)? validator;
  final bool obscureText;
  final Widget? suffixIcon;
  final TextInputType? keyboardType;
  final bool isReadOnly;
  final IconData? icon;
  final ValueChanged<String>? onChanged;

  const AccountTextField({
    super.key,
    required this.label,
    this.controller,
    this.value,
    this.helper,
    this.validator,
    this.obscureText = false,
    this.suffixIcon,
    this.keyboardType,
    this.isReadOnly = false,
    this.icon,
    this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Text(
              label,
              style: GoogleFonts.inter(
                fontSize: 13,
                fontWeight: FontWeight.w700,
                color: AppConstants.posTextDark,
              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
            ),
            if (isReadOnly) ...[
              const SizedBox(width: 6),
              const Icon(Icons.lock_outline_rounded,
                  size: 13, color: AppConstants.posTextLight),
            ],
          ],
        ),
        const SizedBox(height: 8),
        if (isReadOnly) _buildReadOnlyValue() else _buildInput(),
        if (helper != null) ...[
          const SizedBox(height: 6),
          Text(
            helper!,
            style: GoogleFonts.inter(
              fontSize: 11.5,
              color: AppConstants.posTextLight,
            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
          ),
        ],
      ],
    );
  }

  Widget _buildReadOnlyValue() {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
      decoration: BoxDecoration(
        color: const Color(0xFFF8FAFC),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: AppConstants.posBorderMedium),
      ),
      child: Row(
        children: [
          if (icon != null) ...[
            Icon(icon, size: 17, color: AppConstants.posTextMedium),
            const SizedBox(width: 10),
          ],
          Expanded(
            child: Text(
              (value == null || value!.isEmpty) ? '—' : value!,
              style: GoogleFonts.inter(
                fontSize: 14,
                fontWeight: FontWeight.w600,
                color: AppConstants.posTextMedium,
              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildInput() {
    return TextFormField(
      controller: controller,
      obscureText: obscureText,
      validator: validator,
      keyboardType: keyboardType,
      onChanged: onChanged,
      autovalidateMode: AutovalidateMode.onUserInteraction,
      style: GoogleFonts.inter(fontSize: 14, color: AppConstants.posTextDark).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
      decoration: InputDecoration(
        isDense: true,
        filled: true,
        fillColor: Colors.white,
        contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
        prefixIcon: icon == null
            ? null
            : Icon(icon, size: 18, color: AppConstants.posTextLight),
        suffixIcon: suffixIcon,
        border: accountFieldBorder(AppConstants.posBorderMedium),
        enabledBorder: accountFieldBorder(AppConstants.posBorderMedium),
        focusedBorder: accountFieldBorder(AppConstants.posGreen, width: 1.6),
        errorBorder: accountFieldBorder(AppConstants.posRed),
        focusedErrorBorder: accountFieldBorder(AppConstants.posRed, width: 1.6),
        errorStyle:
            GoogleFonts.inter(fontSize: 11.5, fontWeight: FontWeight.w600).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
      ),
    );
  }
}

/// Inline success / error message used in card footers and banners.
class AccountFeedback extends StatelessWidget {
  final String message;
  final bool isError;

  /// Draws the message on a tinted, bordered surface — for standalone banners
  /// rather than a footer line.
  final bool asBanner;

  const AccountFeedback({
    super.key,
    required this.message,
    this.isError = false,
    this.asBanner = false,
  });

  @override
  Widget build(BuildContext context) {
    final color = isError ? AppConstants.posRed : AppConstants.posGreenDark;

    final row = Row(
      children: [
        Icon(
          isError
              ? Icons.error_outline_rounded
              : Icons.check_circle_outline_rounded,
          size: asBanner ? 18 : 16,
          color: color,
        ),
        SizedBox(width: asBanner ? 10 : 7),
        Expanded(
          child: Text(
            message,
            style: GoogleFonts.inter(
              fontSize: 12.5,
              fontWeight: FontWeight.w600,
              color: color,
            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
          ),
        ),
      ],
    );

    if (!asBanner) return row;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: isError ? AppConstants.posRedLight : AppConstants.posGreenLight,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: color.withValues(alpha: 0.35)),
      ),
      child: row,
    );
  }
}
