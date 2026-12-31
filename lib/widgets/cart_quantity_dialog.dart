import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import '../constants/app_constants.dart';
import '../utils/currency.dart';
import '../utils/proportional_price.dart';
import 'cart_line_total.dart';
import 'custom_numeric_keypad.dart';

/// Shared cart row header pairing a product name with [CartItemControls].
///
/// Keeps both side by side on wide POS carts and drops controls cleanly below
/// the name on narrow panels so neither text nor card ever overflows.
class CartItemHeaderRow extends StatelessWidget {
  const CartItemHeaderRow({
    super.key,
    required this.productName,
    required this.controls,
    this.onNameTap,
    this.itemNote,
    this.onNoteTap,
  });

  final String productName;
  final Widget controls;
  final VoidCallback? onNameTap;
  final String? itemNote;
  final VoidCallback? onNoteTap;

  @override
  Widget build(BuildContext context) {
    final hasNote = itemNote != null && itemNote!.trim().isNotEmpty;

    Widget titleContent = Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Flexible(
          child: Text(
            productName,
            style: GoogleFonts.inter(
              fontSize: 15.5,
              fontWeight: FontWeight.w700,
              color: AppConstants.posTextDark,
            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
        ),
        if (hasNote) ...[
          const SizedBox(width: 5),
          Tooltip(
            message: 'View note: ${itemNote!.trim()}',
            child: InkWell(
              key: const ValueKey('cart_item_note_icon'),
              onTap: onNoteTap ?? onNameTap,
              borderRadius: BorderRadius.circular(6),
              child: Container(
                padding: const EdgeInsets.all(3),
                decoration: BoxDecoration(
                  color: const Color(0xFFFEF3C7),
                  borderRadius: BorderRadius.circular(6),
                  border: Border.all(color: const Color(0xFFFCD34D)),
                ),
                child: const Icon(
                  Icons.sticky_note_2_rounded,
                  size: 14,
                  color: Color(0xFFD97706),
                ),
              ),
            ),
          ),
        ],
      ],
    );

    if (onNameTap != null) {
      titleContent = Tooltip(
        message: hasNote ? 'Tap to edit item note' : 'Tap to add item note',
        child: InkWell(
          key: const ValueKey('cart_item_name_tap'),
          onTap: onNameTap,
          borderRadius: BorderRadius.circular(6),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 2, horizontal: 2),
            child: titleContent,
          ),
        ),
      );
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth < 390) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              titleContent,
              const SizedBox(height: 8),
              Align(alignment: Alignment.centerRight, child: controls),
            ],
          );
        }
        return Row(
          children: [
            Expanded(child: titleContent),
            const SizedBox(width: 8),
            controls,
          ],
        );
      },
    );
  }
}

/// Unified cart row action pill matching the Cart inner buttons design:
/// `[ - ] [ qty ] [ + ] | ₹total [ 🗑 ]` wrapped cleanly in a rounded border.
///
/// Reused identically across Quick Sale and Dine-In carts so both maintain
/// fixed slot widths and consistent Update Quantity / Update Price popups.
class CartItemControls extends StatelessWidget {
  const CartItemControls({
    super.key,
    required this.productName,
    required this.quantity,
    required this.unitPrice,
    required this.lineTotal,
    required this.onDecrement,
    required this.onIncrement,
    required this.onQuantityChanged,
    required this.onTotalChanged,
    required this.onRemove,
    this.maxQuantity,
    this.originalBasePrice,
    this.proportionalModifiers = const [],
  });

  final String productName;
  final int quantity;
  final double unitPrice;
  final double lineTotal;
  final VoidCallback onDecrement;
  final VoidCallback onIncrement;
  final ValueChanged<int> onQuantityChanged;
  final ValueChanged<double> onTotalChanged;
  final VoidCallback onRemove;
  final int? maxQuantity;
  final double? originalBasePrice;
  final List<ProportionalModInput> proportionalModifiers;

  Future<void> _openQuantityDialog(BuildContext context) async {
    final updatedQty = await showQuantityUpdateDialog(
      context,
      productName: productName,
      currentQuantity: quantity,
      unitPrice: unitPrice,
      maxQuantity: maxQuantity,
    );
    if (updatedQty != null) {
      onQuantityChanged(updatedQty);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFFE2E8F0)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _buildIconBtn(
            icon: Icons.remove,
            bgColor: const Color(0xFFEEF2FE),
            iconColor: AppConstants.posTextDark,
            onTap: onDecrement,
            tooltip: 'Decrease quantity',
          ),
          const SizedBox(width: 4),
          Tooltip(
            message: 'Tap to update quantity',
            child: InkWell(
              key: const ValueKey('cart_qty_box'),
              onTap: () => _openQuantityDialog(context),
              borderRadius: BorderRadius.circular(10),
              child: Container(
                width: kCartQtyWidth,
                height: 38,
                padding: const EdgeInsets.symmetric(horizontal: 2),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: const Color(0xFFD1D5DB),
                    width: 1.1,
                  ),
                ),
                alignment: Alignment.center,
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    '$quantity',
                    maxLines: 1,
                    textAlign: TextAlign.center,
                    style: GoogleFonts.inter(
                      fontSize: 16,
                      fontWeight: FontWeight.w800,
                      color: AppConstants.posTextDark,
                    ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(width: 4),
          _buildIconBtn(
            icon: Icons.add,
            bgColor: AppConstants.posGreenLight,
            iconColor: AppConstants.posGreen,
            onTap: onIncrement,
            tooltip: 'Increase quantity',
          ),
          const SizedBox(width: 6),
          Container(
            width: 1,
            height: 28,
            color: const Color(0xFFE2E8F0),
          ),
          const SizedBox(width: 4),
          CartLineTotal(
            total: lineTotal,
            productName: productName,
            quantity: quantity,
            onTotalChanged: onTotalChanged,
            originalBasePrice: originalBasePrice,
            proportionalModifiers: proportionalModifiers,
          ),
          const SizedBox(width: 4),
          _buildIconBtn(
            icon: Icons.delete_outline_rounded,
            bgColor: AppConstants.posRedLight,
            iconColor: AppConstants.posRed,
            onTap: onRemove,
            tooltip: 'Remove item',
            iconSize: 20,
          ),
        ],
      ),
    );
  }

  Widget _buildIconBtn({
    required IconData icon,
    required Color bgColor,
    required Color iconColor,
    required VoidCallback onTap,
    required String tooltip,
    double iconSize = 20,
  }) {
    return Tooltip(
      message: tooltip,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(10),
          child: Ink(
            width: 38,
            height: 38,
            decoration: BoxDecoration(
              color: bgColor,
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(icon, size: iconSize, color: iconColor),
          ),
        ),
      ),
    );
  }
}

/// Opens the Update Quantity modal designed identically to the Discount /
/// Price split-screen dialog with a live line-total preview and numeric keypad.
///
/// Returns the validated positive integer quantity, or `null` if cancelled.
Future<int?> showQuantityUpdateDialog(
  BuildContext context, {
  required String productName,
  required int currentQuantity,
  required double unitPrice,
  int? maxQuantity,
}) {
  return showDialog<int>(
    context: context,
    builder: (ctx) => _UpdateQuantityDialog(
      productName: productName,
      initialQuantity: currentQuantity,
      unitPrice: unitPrice,
      maxQuantity: maxQuantity,
    ),
  );
}

class _UpdateQuantityDialog extends StatefulWidget {
  const _UpdateQuantityDialog({
    required this.productName,
    required this.initialQuantity,
    required this.unitPrice,
    this.maxQuantity,
  });

  final String productName;
  final int initialQuantity;
  final double unitPrice;
  final int? maxQuantity;

  @override
  State<_UpdateQuantityDialog> createState() => _UpdateQuantityDialogState();
}

class _UpdateQuantityDialogState extends State<_UpdateQuantityDialog> {
  late final TextEditingController _ctrl;
  bool _isFirstInput = true;
  String? _error;

  static const List<String> _kPresets = ['1', '2', '3', '5', '10', '20'];

  @override
  void initState() {
    super.initState();
    _ctrl = TextEditingController(text: '${widget.initialQuantity}');
    _ctrl.selection = TextSelection(
      baseOffset: 0,
      extentOffset: _ctrl.text.length,
    );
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

  int? get _parsedQty => int.tryParse(_ctrl.text.trim());

  double get _previewLineTotal {
    final q = _parsedQty ?? 0;
    return q > 0 ? q * widget.unitPrice : 0.0;
  }

  void _onKeyPress(String key) {
    if (key == '.') return;
    setState(() {
      _error = null;
      _ctrl.text = CustomNumericKeypad.appendKey(
        _ctrl.text,
        key,
        isFirstInput: _isFirstInput,
        maxDecimalPlaces: 0,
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
    final clean = preset.replaceAll(RegExp(r'[^0-9]'), '');
    setState(() {
      _error = null;
      _ctrl.text = clean;
      _isFirstInput = false;
    });
  }

  void _submit() {
    final raw = _ctrl.text.trim();
    final qty = int.tryParse(raw);
    if (qty == null || qty < 1) {
      setState(() => _error = 'Enter a valid quantity (min 1)');
      return;
    }
    if (widget.maxQuantity != null && qty > widget.maxQuantity!) {
      setState(
        () => _error = 'Only ${widget.maxQuantity} available in stock',
      );
      return;
    }
    Navigator.of(context).pop(qty);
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
                      Icons.pin_outlined,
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
                          'Update Quantity',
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
                    icon: const Icon(
                      Icons.close_rounded,
                      color: AppConstants.posTextLight,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              const Divider(height: 1, color: Color(0xFFF3F4F6)),
              const SizedBox(height: 16),

              // Split Body: Left (Quantity & Summary) | Right (Custom Keypad)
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
                            'Item Quantity',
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
                            onSubmitted: (_) => _submit(),
                            style: GoogleFonts.inter(
                              fontSize: 22,
                              fontWeight: FontWeight.w800,
                              color: AppConstants.posTextDark,
                            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                            decoration: InputDecoration(
                              suffixText: ' qty',
                              suffixStyle: GoogleFonts.inter(
                                fontSize: 16,
                                fontWeight: FontWeight.w700,
                                color: AppConstants.posTextMedium,
                              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                              hintText: '1',
                              errorText: _error,
                              filled: true,
                              fillColor: const Color(0xFFF9FAFB),
                              contentPadding: const EdgeInsets.symmetric(
                                horizontal: 14,
                                vertical: 14,
                              ),
                              suffixIcon: _ctrl.text.isNotEmpty
                                  ? IconButton(
                                      icon: const Icon(
                                        Icons.cancel_rounded,
                                        size: 18,
                                        color: AppConstants.posTextLight,
                                      ),
                                      onPressed: _onClear,
                                    )
                                  : null,
                              border: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(12),
                                borderSide: const BorderSide(
                                  color: Color(0xFFE5E7EB),
                                ),
                              ),
                              enabledBorder: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(12),
                                borderSide: const BorderSide(
                                  color: Color(0xFFE5E7EB),
                                ),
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
                                  mainAxisAlignment:
                                      MainAxisAlignment.spaceBetween,
                                  children: [
                                    Expanded(
                                      child: Text(
                                        'Unit Price:',
                                        style: GoogleFonts.inter(
                                          fontSize: 12,
                                          color: AppConstants.posTextMedium,
                                        ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                      ),
                                    ),
                                    Flexible(
                                      child: FittedBox(
                                        fit: BoxFit.scaleDown,
                                        child: Text(
                                          formatCurrency(widget.unitPrice),
                                          style: GoogleFonts.inter(
                                            fontSize: 13,
                                            fontWeight: FontWeight.w700,
                                            color: AppConstants.posTextDark,
                                          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 6),
                                const Divider(
                                  height: 1,
                                  color: Color(0xFFE5E7EB),
                                ),
                                const SizedBox(height: 6),
                                Row(
                                  mainAxisAlignment:
                                      MainAxisAlignment.spaceBetween,
                                  children: [
                                    Expanded(
                                      child: Text(
                                        'New Line Total:',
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
                                          formatCurrency(_previewLineTotal),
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
                                if (widget.maxQuantity != null) ...[
                                  const SizedBox(height: 6),
                                  Align(
                                    alignment: Alignment.centerLeft,
                                    child: Text(
                                      'Max available: ${widget.maxQuantity}',
                                      style: GoogleFonts.inter(
                                        fontSize: 11.5,
                                        color: AppConstants.posTextMedium,
                                      ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ),

                          const Spacer(),

                          // Left Bottom Action Buttons
                          Row(
                            mainAxisAlignment: MainAxisAlignment.end,
                            children: [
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
                                  'Apply',
                                  style: GoogleFonts.inter(
                                    fontWeight: FontWeight.w700,
                                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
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
                            presets: _kPresets,
                            onPresetSelected: _onPreset,
                            allowDecimal: false,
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
