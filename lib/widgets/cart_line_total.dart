import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../constants/app_constants.dart';
import '../utils/currency.dart';
import '../utils/proportional_price.dart';
import 'custom_numeric_keypad.dart';

/// The tappable line total shown at the right of a cart row, plus the popup it
/// opens for editing that total directly.
///
/// Dine-In and Quick Sale render the same cart row, so both drive this widget
/// rather than keeping two copies of the dialog in step.

/// Fixed width of the total. The cart row must not reflow when a value grows,
/// so the slot is a constant and the text scales down inside it instead.
const double kCartLineTotalWidth = 112;

/// Fixed width of the quantity readout, for the same reason: 1 and 99 have to
/// occupy the same space or every row jitters as staff tap +/-.
const double kCartQtyWidth = 40;

class CartLineTotal extends StatelessWidget {
  /// Current line total — unit price times quantity.
  final double total;

  /// Called with the new line total once the user confirms the popup.
  final ValueChanged<double> onTotalChanged;

  /// Shown in the popup so the user knows which line they are editing.
  final String productName;

  /// Drives the popup's "x xx = yy" readout and the derived unit price.
  final int quantity;

  final double fontSize;

  /// Optional original base price & modifiers used solely to render a live
  /// proportional breakdown preview inside the Update Price popup.
  final double? originalBasePrice;
  final List<ProportionalModInput> proportionalModifiers;

  const CartLineTotal({
    super.key,
    required this.total,
    required this.onTotalChanged,
    required this.productName,
    required this.quantity,
    this.fontSize = 16.5,
    this.originalBasePrice,
    this.proportionalModifiers = const [],
  });

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: kCartLineTotalWidth,
      height: 38,
      child: InkWell(
        onTap: () async {
          final updated = await showPriceUpdateDialog(
            context,
            productName: productName,
            quantity: quantity,
            currentTotal: total,
            originalBasePrice: originalBasePrice,
            proportionalModifiers: proportionalModifiers,
          );
          if (updated != null) onTotalChanged(updated);
        },
        borderRadius: BorderRadius.circular(10),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              // scaleDown rather than ellipsis: a long total stays readable
              // and, more importantly, never widens the row.
              Flexible(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerRight,
                  child: Text(
                    formatCurrency(total),
                    maxLines: 1,
                    style: GoogleFonts.inter(
                      fontSize: fontSize,
                      fontWeight: FontWeight.w700,
                      color: AppConstants.posTextDark,
                    ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                  ),
                ),
              ),
              const SizedBox(width: 4),
              // A pencil affordance indicating this figure is editable.
              const Icon(
                Icons.edit_outlined,
                size: 16,
                color: AppConstants.posTextLight,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Opens the Price Update popup with split details & custom numeric keypad.
///
/// Returns the new **line total**, or null if the user cancelled.
Future<double?> showPriceUpdateDialog(
  BuildContext context, {
  required String productName,
  required int quantity,
  required double currentTotal,
  double? originalBasePrice,
  List<ProportionalModInput> proportionalModifiers = const [],
}) {
  return showDialog<double>(
    context: context,
    builder: (ctx) => _PriceUpdateDialog(
      productName: productName,
      quantity: quantity,
      currentTotal: currentTotal,
      originalBasePrice: originalBasePrice,
      proportionalModifiers: proportionalModifiers,
    ),
  );
}

class _PriceUpdateDialog extends StatefulWidget {
  final String productName;
  final int quantity;
  final double currentTotal;
  final double? originalBasePrice;
  final List<ProportionalModInput> proportionalModifiers;

  const _PriceUpdateDialog({
    required this.productName,
    required this.quantity,
    required this.currentTotal,
    this.originalBasePrice,
    this.proportionalModifiers = const [],
  });

  @override
  State<_PriceUpdateDialog> createState() => _PriceUpdateDialogState();
}

class _PriceUpdateDialogState extends State<_PriceUpdateDialog> {
  late final TextEditingController _controller;
  bool _isFirstInput = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(
      text: widget.currentTotal.toStringAsFixed(2),
    );
    _controller.selection = TextSelection(
      baseOffset: 0,
      extentOffset: _controller.text.length,
    );
    _controller.addListener(_onControllerChanged);
  }

  void _onControllerChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _controller.removeListener(_onControllerChanged);
    _controller.dispose();
    super.dispose();
  }

  void _onKeyPress(String key) {
    setState(() {
      _error = null;
      final next = CustomNumericKeypad.appendKey(
        _controller.text,
        key,
        isFirstInput: _isFirstInput,
        maxDecimalPlaces: 2,
      );
      _controller.value = TextEditingValue(
        text: next,
        selection: TextSelection.collapsed(offset: next.length),
      );
      _isFirstInput = false;
    });
  }

  void _onBackspace() {
    setState(() {
      _error = null;
      final next = CustomNumericKeypad.handleBackspace(_controller.text);
      _controller.value = TextEditingValue(
        text: next,
        selection: TextSelection.collapsed(offset: next.length),
      );
      _isFirstInput = false;
    });
  }

  void _onClear() {
    setState(() {
      _error = null;
      _controller.text = '';
      _isFirstInput = false;
    });
  }

  void _submit() {
    final raw = _controller.text.trim();
    if (raw.isEmpty) {
      setState(() => _error = 'Enter a valid amount');
      return;
    }
    final value = double.tryParse(raw);
    if (value == null) {
      setState(() => _error = 'Enter a valid amount');
      return;
    }
    if (value < 0) {
      setState(() => _error = 'Amount cannot be negative');
      return;
    }
    Navigator.pop(context, value);
  }

  @override
  Widget build(BuildContext context) {
    final parsed = double.tryParse(_controller.text.trim());
    final derivedUnit = (parsed != null && widget.quantity > 0)
        ? parsed / widget.quantity
        : null;

    final qty = widget.quantity;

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
                      color: const Color(0xFFDCFCE7),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: const Icon(
                      Icons.sell_outlined,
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
                          'Update Price',
                          style: GoogleFonts.inter(
                            fontSize: 18,
                            fontWeight: FontWeight.w800,
                            color: AppConstants.posTextDark,
                          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                        ),
                        Text(
                          widget.productName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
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
                          Text(
                            'Total for $qty ${qty == 1 ? 'item' : 'items'}',
                            style: GoogleFonts.inter(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: AppConstants.posTextMedium,
                            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                          ),
                          const SizedBox(height: 6),
                          TextField(
                            controller: _controller,
                            autofocus: true,
                            showCursor: true,
                            keyboardType: TextInputType.none,
                            onChanged: (_) => setState(() => _error = null),
                            onSubmitted: (_) => _submit(),
                            style: GoogleFonts.inter(
                              fontSize: 22,
                              fontWeight: FontWeight.w800,
                              color: AppConstants.posTextDark,
                            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                            decoration: InputDecoration(
                              prefixText: '₹ ',
                              prefixStyle: GoogleFonts.inter(
                                fontSize: 22,
                                fontWeight: FontWeight.w800,
                                color: AppConstants.posTextMedium,
                              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                              errorText: _error,
                              filled: true,
                              fillColor: const Color(0xFFF9FAFB),
                              contentPadding: const EdgeInsets.symmetric(
                                horizontal: 14,
                                vertical: 14,
                              ),
                              suffixIcon: _controller.text.isNotEmpty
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

                          // Calculation info box
                          Container(
                            padding: const EdgeInsets.all(12),
                            decoration: BoxDecoration(
                              color: const Color(0xFFF9FAFB),
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(color: const Color(0xFFF3F4F6)),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    const Icon(
                                      Icons.info_outline_rounded,
                                      size: 16,
                                      color: AppConstants.posGreen,
                                    ),
                                    const SizedBox(width: 8),
                                    Expanded(
                                      child: Text(
                                        derivedUnit == null
                                            ? 'Enter the new total for this line.'
                                            : '${formatCurrency(roundMoney2(derivedUnit))} each × $qty',
                                        style: GoogleFonts.inter(
                                          fontSize: 13,
                                          fontWeight: FontWeight.w600,
                                          color: AppConstants.posTextDark,
                                        ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                      ),
                                    ),
                                  ],
                                ),
                                if (derivedUnit != null &&
                                    derivedUnit >= 0 &&
                                    widget.proportionalModifiers.isNotEmpty) ...[
                                  const SizedBox(height: 8),
                                  Builder(
                                    builder: (_) {
                                      final split = allocateProportionalItemPrice(
                                        originalBasePrice:
                                            widget.originalBasePrice ?? 0.0,
                                        originalModifiers:
                                            widget.proportionalModifiers,
                                        targetUnitPrice: roundMoney2(derivedUnit),
                                      );
                                      final parts = <String>[
                                        'Base ${formatCurrency(split.basePrice)}',
                                        for (var i = 0;
                                            i < widget.proportionalModifiers.length;
                                            i++)
                                          '${widget.proportionalModifiers[i].name} ${formatCurrency(roundMoney2(split.modifierUnitPrices[i] * (widget.proportionalModifiers[i].quantity < 1 ? 1 : widget.proportionalModifiers[i].quantity)))}',
                                      ];
                                      return Text(
                                        parts.join('  •  '),
                                        maxLines: 3,
                                        overflow: TextOverflow.ellipsis,
                                        style: GoogleFonts.inter(
                                          fontSize: 11.5,
                                          fontWeight: FontWeight.w500,
                                          color: AppConstants.posTextMedium,
                                        ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                      );
                                    },
                                  ),
                                ],
                              ],
                            ),
                          ),

                          const Spacer(),

                          // Bottom actions
                          Row(
                            mainAxisAlignment: MainAxisAlignment.end,
                            children: [
                              TextButton(
                                onPressed: () => Navigator.of(context).pop(),
                                child: Text(
                                  'Cancel',
                                  style: GoogleFonts.inter(
                                    fontWeight: FontWeight.w600,
                                    color: AppConstants.posTextMedium,
                                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                ),
                              ),
                              const SizedBox(width: 8),
                              ElevatedButton(
                                onPressed: _submit,
                                style: ElevatedButton.styleFrom(
                                  backgroundColor: AppConstants.posGreen,
                                  foregroundColor: Colors.white,
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 22,
                                    vertical: 12,
                                  ),
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(10),
                                  ),
                                  elevation: 0,
                                ),
                                child: Text(
                                  'Update',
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

                    // ── RIGHT SIDE (CUSTOM KEYPAD) ──────────
                    Expanded(
                      flex: 10,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Enter Price / Keypad',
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
}
