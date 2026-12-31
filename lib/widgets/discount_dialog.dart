import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import '../constants/app_constants.dart';
import '../utils/currency.dart';
import 'custom_numeric_keypad.dart';

// ══════════════════════════════════════════════════════
//  APPLY DISCOUNT DIALOG
//
//  Split-screen popup for applying Fixed or Percentage discounts:
//    • Left side: Discount details, mode selector, calculation
//                 readout, and action buttons.
//    • Right side: Custom numeric keypad with quick presets.
// ══════════════════════════════════════════════════════

class DiscountResult {
  final String type; // 'none' | 'fixed' | 'percentage'
  final double value;
  final bool remove;

  const DiscountResult({
    required this.type,
    required this.value,
    this.remove = false,
  });
}

Future<DiscountResult?> showDiscountDialog(
  BuildContext context, {
  required String currentType,
  required double currentValue,
  required double subtotal,
}) {
  return showDialog<DiscountResult>(
    context: context,
    builder: (ctx) => _DiscountDialog(
      initialType: currentType == 'none' ? 'fixed' : currentType,
      initialValue: currentValue,
      subtotal: subtotal,
    ),
  );
}

class _DiscountDialog extends StatefulWidget {
  final String initialType;
  final double initialValue;
  final double subtotal;

  const _DiscountDialog({
    required this.initialType,
    required this.initialValue,
    required this.subtotal,
  });

  @override
  State<_DiscountDialog> createState() => _DiscountDialogState();
}

class _DiscountDialogState extends State<_DiscountDialog> {
  late String _type;
  late TextEditingController _ctrl;
  bool _isFirstInput = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _type = widget.initialType;
    final valStr = widget.initialValue > 0
        ? (widget.initialValue % 1 == 0
            ? widget.initialValue.toInt().toString()
            : widget.initialValue.toString())
        : '';
    _ctrl = TextEditingController(text: valStr);
    _ctrl.addListener(_onCtrlChanged);
  }

  void _onCtrlChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _ctrl.removeListener(_onCtrlChanged);
    _ctrl.dispose();
    super.dispose();
  }

  double get _enteredValue => double.tryParse(_ctrl.text.trim()) ?? 0.0;

  double get _discountAmount {
    final val = _enteredValue;
    if (_type == 'fixed') {
      return val > widget.subtotal ? widget.subtotal : val;
    } else if (_type == 'percentage') {
      return (widget.subtotal * val / 100).clamp(0.0, widget.subtotal);
    }
    return 0.0;
  }

  double get _newSubtotal => (widget.subtotal - _discountAmount).clamp(0.0, double.infinity);

  void _onKeyPress(String key) {
    setState(() {
      _error = null;
      _ctrl.text = CustomNumericKeypad.appendKey(
        _ctrl.text,
        key,
        isFirstInput: _isFirstInput,
        maxDecimalPlaces: 2,
      );
      _isFirstInput = false;
    });
  }

  void _onBackspace() {
    setState(() {
      _error = null;
      _ctrl.text = CustomNumericKeypad.handleBackspace(_ctrl.text);
      _isFirstInput = false;
    });
  }

  void _onClear() {
    setState(() {
      _error = null;
      _ctrl.text = '';
      _isFirstInput = false;
    });
  }

  void _onPreset(String preset) {
    setState(() {
      _error = null;
      // Strip any '%' or '₹'
      final clean = preset.replaceAll(RegExp(r'[^0-9.]'), '');
      _ctrl.text = clean;
      _isFirstInput = false;
    });
  }

  void _submit() {
    final val = _enteredValue;
    if (val < 0) {
      setState(() => _error = 'Discount cannot be negative');
      return;
    }
    if (_type == 'percentage' && val > 100) {
      setState(() => _error = 'Percentage cannot exceed 100%');
      return;
    }

    Navigator.of(context).pop(
      DiscountResult(
        type: val > 0 ? _type : 'none',
        value: val,
      ),
    );
  }

  List<String> get _currentPresets {
    if (_type == 'percentage') {
      return ['5%', '10%', '15%', '20%', '25%'];
    } else {
      return ['₹10', '₹20', '₹50', '₹100', '₹200'];
    }
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: Colors.white,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
      child: ConstrainedBox(
        constraints: const BoxConstraints(
          maxWidth: 680,
          maxHeight: 520,
        ),
        child: Padding(
          padding: const EdgeInsets.all(22),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              // Dialog Header
              Row(
                children: [
                  Container(
                    width: 40,
                    height: 40,
                    decoration: BoxDecoration(
                      color: AppConstants.posGreenLight,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: const Icon(
                      Icons.local_offer_outlined,
                      color: AppConstants.posGreen,
                      size: 22,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Apply Discount',
                          style: GoogleFonts.inter(
                            fontSize: 18,
                            fontWeight: FontWeight.w800,
                            color: AppConstants.posTextDark,
                          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                        ),
                        Text(
                          'Current Subtotal: ${formatCurrency(widget.subtotal)}',
                          style: GoogleFonts.inter(
                            fontSize: 12,
                            fontWeight: FontWeight.w500,
                            color: AppConstants.posTextMedium,
                          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close_rounded, color: AppConstants.posTextLight),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              const Divider(height: 1, color: Color(0xFFF3F4F6)),
              const SizedBox(height: 16),

              // Split Body: Left (Details & Display) | Right (Custom Keypad)
              Expanded(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // ── LEFT SIDE ───────────────────────────
                    Expanded(
                      flex: 11,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          // Mode Selector (Fixed vs Percentage)
                          Container(
                            padding: const EdgeInsets.all(3),
                            decoration: BoxDecoration(
                              color: const Color(0xFFF3F4F6),
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: Row(
                              children: [
                                Expanded(
                                  child: _buildTypeTab(
                                    type: 'fixed',
                                    label: 'Fixed (₹)',
                                    icon: Icons.currency_rupee_rounded,
                                  ),
                                ),
                                const SizedBox(width: 4),
                                Expanded(
                                  child: _buildTypeTab(
                                    type: 'percentage',
                                    label: 'Percentage (%)',
                                    icon: Icons.percent_rounded,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(height: 14),

                          // Read-only Text field
                          Text(
                            _type == 'fixed' ? 'Discount Amount' : 'Discount Percentage',
                            style: GoogleFonts.inter(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: AppConstants.posTextMedium,
                            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                          ),
                          const SizedBox(height: 6),
                          TextField(
                            controller: _ctrl,
                            autofocus: true,
                            showCursor: true,
                            keyboardType: TextInputType.none,
                            onChanged: (_) => setState(() => _error = null),
                            style: GoogleFonts.inter(
                              fontSize: 22,
                              fontWeight: FontWeight.w800,
                              color: AppConstants.posTextDark,
                            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                            decoration: InputDecoration(
                              prefixText: _type == 'fixed' ? '₹ ' : null,
                              suffixText: _type == 'percentage' ? ' %' : null,
                              prefixStyle: GoogleFonts.inter(
                                fontSize: 22,
                                fontWeight: FontWeight.w800,
                                color: AppConstants.posTextMedium,
                              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                              suffixStyle: GoogleFonts.inter(
                                fontSize: 22,
                                fontWeight: FontWeight.w800,
                                color: AppConstants.posTextMedium,
                              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                              hintText: '0.00',
                              errorText: _error,
                              filled: true,
                              fillColor: const Color(0xFFF9FAFB),
                              contentPadding: const EdgeInsets.symmetric(
                                horizontal: 14,
                                vertical: 14,
                              ),
                              suffixIcon: _ctrl.text.isNotEmpty
                                  ? IconButton(
                                      icon: const Icon(Icons.cancel_rounded, size: 18, color: AppConstants.posTextLight),
                                      onPressed: _onClear,
                                    )
                                  : null,
                              border: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(12),
                                borderSide: const BorderSide(color: Color(0xFFE5E7EB)),
                              ),
                              enabledBorder: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(12),
                                borderSide: const BorderSide(color: Color(0xFFE5E7EB)),
                              ),
                              focusedBorder: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(12),
                                borderSide: const BorderSide(
                                  color: AppConstants.posGreen,
                                  width: 1.6,
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(height: 12),

                          // Live Summary Card
                          Container(
                            padding: const EdgeInsets.all(12),
                            decoration: BoxDecoration(
                              color: const Color(0xFFF9FAFB),
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(color: const Color(0xFFF3F4F6)),
                            ),
                            child: Column(
                              children: [
                                Row(
                                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                  children: [
                                    Expanded(
                                      child: Text(
                                        'Discount Applied:',
                                        style: GoogleFonts.inter(fontSize: 12, color: AppConstants.posTextMedium).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                      ),
                                    ),
                                    Flexible(
                                      child: FittedBox(
                                        fit: BoxFit.scaleDown,
                                        child: Text(
                                          '- ${formatCurrency(_discountAmount)}',
                                          style: GoogleFonts.inter(
                                            fontSize: 13,
                                            fontWeight: FontWeight.w700,
                                            color: AppConstants.posRed,
                                          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 6),
                                const Divider(height: 1, color: Color(0xFFE5E7EB)),
                                const SizedBox(height: 6),
                                Row(
                                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                  children: [
                                    Expanded(
                                      child: Text(
                                        'New Subtotal:',
                                        style: GoogleFonts.inter(
                                          fontSize: 13,
                                          fontWeight: FontWeight.w700,
                                          color: AppConstants.posTextDark,
                                        ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                      ),
                                    ),
                                    Flexible(
                                      child: FittedBox(
                                        fit: BoxFit.scaleDown,
                                        child: Text(
                                          formatCurrency(_newSubtotal),
                                          style: GoogleFonts.inter(
                                            fontSize: 15,
                                            fontWeight: FontWeight.w800,
                                            color: AppConstants.posGreen,
                                          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          ),

                          const Spacer(),

                          // Left Bottom Action Buttons
                          Row(
                            children: [
                              if (widget.initialValue > 0)
                                TextButton(
                                  onPressed: () {
                                    Navigator.of(context).pop(
                                      const DiscountResult(type: 'none', value: 0, remove: true),
                                    );
                                  },
                                  child: Text(
                                    'Remove',
                                    style: GoogleFonts.inter(
                                      color: AppConstants.posRed,
                                      fontWeight: FontWeight.w700,
                                    ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                  ),
                                ),
                              const Spacer(),
                              TextButton(
                                onPressed: () => Navigator.of(context).pop(),
                                child: Text(
                                  'Cancel',
                                  style: GoogleFonts.inter(
                                    color: AppConstants.posTextMedium,
                                    fontWeight: FontWeight.w600,
                                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                ),
                              ),
                              const SizedBox(width: 8),
                              ElevatedButton(
                                onPressed: _submit,
                                style: ElevatedButton.styleFrom(
                                  backgroundColor: AppConstants.posGreen,
                                  foregroundColor: Colors.white,
                                  padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 12),
                                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                                  elevation: 0,
                                ),
                                child: Text(
                                  'Apply',
                                  style: GoogleFonts.inter(fontWeight: FontWeight.w700).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),

                    const SizedBox(width: 18),
                    const VerticalDivider(width: 1, color: Color(0xFFE5E7EB)),
                    const SizedBox(width: 18),

                    // ── RIGHT SIDE (CUSTOM NUMBER PAD) ─────
                    Expanded(
                      flex: 10,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Quick Select / Keypad',
                            style: GoogleFonts.inter(
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                              color: AppConstants.posTextMedium,
                            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                          ),
                          const SizedBox(height: 8),
                          CustomNumericKeypad(
                            onKeyPress: _onKeyPress,
                            onBackspace: _onBackspace,
                            onClear: _onClear,
                            presets: _currentPresets,
                            onPresetSelected: _onPreset,
                            allowDecimal: true,
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildTypeTab({
    required String type,
    required String label,
    required IconData icon,
  }) {
    final isSelected = _type == type;

    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: () {
          setState(() {
            _type = type;
            _error = null;
          });
        },
        borderRadius: BorderRadius.circular(8),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 4),
          decoration: BoxDecoration(
            color: isSelected ? Colors.white : Colors.transparent,
            borderRadius: BorderRadius.circular(8),
            boxShadow: isSelected
                ? const [
                    BoxShadow(
                      color: Color(0x0A000000),
                      blurRadius: 4,
                      offset: Offset(0, 1),
                    ),
                  ]
                : null,
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                icon,
                size: 14,
                color: isSelected ? AppConstants.posGreen : AppConstants.posTextMedium,
              ),
              const SizedBox(width: 4),
              Flexible(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    label,
                    style: GoogleFonts.inter(
                      fontSize: 12,
                      fontWeight: isSelected ? FontWeight.w800 : FontWeight.w600,
                      color: isSelected ? AppConstants.posGreen : AppConstants.posTextMedium,
                    ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
