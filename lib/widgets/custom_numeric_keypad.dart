import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import '../constants/app_constants.dart';

// ══════════════════════════════════════════════════════
//  CUSTOM NUMERIC KEYPAD
//
//  A dedicated on-screen numeric keypad for POS popups.
//  Suppresses native Android virtual keyboard while providing
//  fast, tactile entry for prices, quantities, and discounts.
// ══════════════════════════════════════════════════════

class CustomNumericKeypad extends StatelessWidget {
  final ValueChanged<String> onKeyPress;
  final VoidCallback onBackspace;
  final VoidCallback onClear;
  final List<String>? presets;
  final ValueChanged<String>? onPresetSelected;
  final bool allowDecimal;

  const CustomNumericKeypad({
    super.key,
    required this.onKeyPress,
    required this.onBackspace,
    required this.onClear,
    this.presets,
    this.onPresetSelected,
    this.allowDecimal = true,
  });

  /// Helper to handle digit / punctuation additions to an existing text value
  static String appendKey(
    String current,
    String key, {
    bool isFirstInput = false,
    int maxDecimalPlaces = 2,
  }) {
    if (isFirstInput) {
      if (key == '.') return '0.';
      if (key == '00') return '0';
      return key;
    }

    if (key == '.') {
      if (current.contains('.')) return current;
      if (current.isEmpty) return '0.';
      return '$current.';
    }

    if (key == '00') {
      if (current.isEmpty || current == '0') return '0';
      if (current.contains('.')) {
        final decimals = current.split('.').last;
        if (decimals.length >= maxDecimalPlaces) return current;
        if (decimals.length == maxDecimalPlaces - 1) return '${current}0';
      }
      return '${current}00';
    }

    // Regular digit 0-9
    if (current.contains('.')) {
      final decimals = current.split('.').last;
      if (decimals.length >= maxDecimalPlaces) return current;
    }

    if (current == '0' && key != '.') {
      return key;
    }

    return '$current$key';
  }

  /// Helper to handle backspace on an existing text value
  static String handleBackspace(String current) {
    if (current.isEmpty) return '';
    return current.substring(0, current.length - 1);
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Optional quick preset chips (e.g. 5%, 10%, 15%, 20% or ₹10, ₹20, etc.)
        if (presets != null && presets!.isNotEmpty) ...[
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: presets!.map((preset) {
              return Material(
                color: Colors.transparent,
                child: InkWell(
                  onTap: () => onPresetSelected?.call(preset),
                  borderRadius: BorderRadius.circular(8),
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                    decoration: BoxDecoration(
                      color: const Color(0xFFF3F4F6),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: const Color(0xFFE5E7EB)),
                    ),
                    child: Text(
                      preset,
                      style: GoogleFonts.inter(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: AppConstants.posTextDark,
                      ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                    ),
                  ),
                ),
              );
            }).toList(),
          ),
          const SizedBox(height: 10),
        ],

        // 4x3 Numeric Keypad Grid
        _buildKeyRow(['1', '2', '3']),
        const SizedBox(height: 8),
        _buildKeyRow(['4', '5', '6']),
        const SizedBox(height: 8),
        _buildKeyRow(['7', '8', '9']),
        const SizedBox(height: 8),
        _buildBottomRow(),
      ],
    );
  }

  Widget _buildKeyRow(List<String> keys) {
    return Row(
      children: keys.map((key) {
        return Expanded(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: _buildKeyButton(
              label: key,
              onTap: () => onKeyPress(key),
            ),
          ),
        );
      }).toList(),
    );
  }

  Widget _buildBottomRow() {
    return Row(
      children: [
        // Decimal or Clear button
        Expanded(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: allowDecimal
                ? _buildKeyButton(
                    label: '.',
                    fontSize: 24,
                    onTap: () => onKeyPress('.'),
                  )
                : _buildKeyButton(
                    label: 'C',
                    fgColor: AppConstants.posRed,
                    bgColor: const Color(0xFFFFF1F2),
                    borderColor: const Color(0xFFFECDD3),
                    onTap: onClear,
                  ),
          ),
        ),

        // Zero button
        Expanded(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: _buildKeyButton(
              label: '0',
              onTap: () => onKeyPress('0'),
            ),
          ),
        ),

        // Backspace button
        Expanded(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: _buildIconButton(
              icon: Icons.backspace_outlined,
              iconColor: const Color(0xFF4B5563),
              onTap: onBackspace,
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildKeyButton({
    required String label,
    required VoidCallback onTap,
    Color? bgColor,
    Color? fgColor,
    Color? borderColor,
    double fontSize = 20,
  }) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: Ink(
          height: 52,
          decoration: BoxDecoration(
            color: bgColor ?? const Color(0xFFF9FAFB),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: borderColor ?? const Color(0xFFE5E7EB), width: 1.2),
            boxShadow: const [
              BoxShadow(
                color: Color(0x08000000),
                blurRadius: 3,
                offset: Offset(0, 1),
              ),
            ],
          ),
          child: Center(
            child: Text(
              label,
              style: GoogleFonts.inter(
                fontSize: fontSize,
                fontWeight: FontWeight.w800,
                color: fgColor ?? AppConstants.posTextDark,
              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildIconButton({
    required IconData icon,
    required VoidCallback onTap,
    Color? iconColor,
  }) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: Ink(
          height: 52,
          decoration: BoxDecoration(
            color: const Color(0xFFF9FAFB),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: const Color(0xFFE5E7EB), width: 1.2),
            boxShadow: const [
              BoxShadow(
                color: Color(0x08000000),
                blurRadius: 3,
                offset: Offset(0, 1),
              ),
            ],
          ),
          child: Center(
            child: Icon(
              icon,
              size: 20,
              color: iconColor ?? AppConstants.posTextDark,
            ),
          ),
        ),
      ),
    );
  }
}
