import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';

import '../constants/app_constants.dart';
import '../utils/currency.dart';

/// Widths are fixed rather than intrinsic so the row never reflows.
///
/// A quantity going 9 → 10, or a total going ₹99 → ₹100, changes the width of
/// the rendered text; with intrinsic sizing that shift propagates back into the
/// name column and the whole line jumps. Reserving constant space — plus
/// tabular figures, so every digit is the same width — keeps the name, the
/// stepper and the total on the same x-positions for every row and every value.
const double _kStepperWidth = 122;
const double _kTotalWidth = 106;
const double _kRemoveWidth = 34;

/// Digits that do not change width as the value changes.
const List<FontFeature> _kTabular = [FontFeature.tabularFigures()];

/// One line in the Dine-In / Quick Sale cart: name, quantity stepper, and a
/// tappable line total.
///
/// The line total is the editable figure — tapping it opens [showPriceUpdateDialog]
/// so staff edit what they actually quote the customer ("that's ₹30"), rather
/// than doing per-unit arithmetic in their head.
class CartLineTile extends StatelessWidget {
  /// Product name. Wraps to two lines before ellipsising.
  final String name;

  final int quantity;

  /// Unit price × quantity, including any modifiers.
  final double lineTotal;

  final VoidCallback onIncrement;
  final VoidCallback onDecrement;
  final VoidCallback onRemove;

  /// Called with the new **line total** after the user edits it. The caller
  /// converts back to a unit price.
  final ValueChanged<double> onLineTotalChanged;

  /// Combo contents and chosen modifiers, rendered under the main row.
  final List<Widget> details;

  const CartLineTile({
    super.key,
    required this.name,
    required this.quantity,
    required this.lineTotal,
    required this.onIncrement,
    required this.onDecrement,
    required this.onRemove,
    required this.onLineTotalChanged,
    this.details = const [],
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              // Name takes all the slack — every other column is fixed.
              Expanded(
                child: Text(
                  name,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: GoogleFonts.inter(
                    fontSize: 15.5,
                    fontWeight: FontWeight.w700,
                    height: 1.25,
                    color: AppConstants.posTextDark,
                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                ),
              ),
              const SizedBox(width: 8),

              SizedBox(width: _kStepperWidth, child: _stepper()),
              const SizedBox(width: 6),

              SizedBox(
                width: _kTotalWidth,
                child: _EditableTotal(
                  lineTotal: lineTotal,
                  quantity: quantity,
                  name: name,
                  onChanged: onLineTotalChanged,
                ),
              ),
              const SizedBox(width: 6),

              SizedBox(
                width: _kRemoveWidth,
                child: GestureDetector(
                  onTap: onRemove,
                  child: Container(
                    width: _kRemoveWidth,
                    height: _kRemoveWidth,
                    decoration: BoxDecoration(
                      color: AppConstants.posRedLight,
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: const Color(0xFFFBD5D5)),
                    ),
                    child: const Icon(
                      Icons.delete_outline_rounded,
                      size: 18,
                      color: AppConstants.posRed,
                    ),
                  ),
                ),
              ),
            ],
          ),
          ...details,
        ],
      ),
    );
  }

  Widget _stepper() {
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        _stepButton(
          Icons.remove,
          onDecrement,
          const Color(0xFFF3F4F6),
          AppConstants.posTextDark,
        ),
        // Fixed width: without it the row shifts when the count reaches 10.
        SizedBox(
          width: 38,
          child: Text(
            '$quantity',
            textAlign: TextAlign.center,
            style: GoogleFonts.inter(
              fontSize: 15,
              fontWeight: FontWeight.w800,
              color: AppConstants.posTextDark,
              fontFeatures: _kTabular,
            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
          ),
        ),
        _stepButton(
          Icons.add,
          onIncrement,
          AppConstants.posGreenLight,
          AppConstants.posGreen,
        ),
      ],
    );
  }

  Widget _stepButton(
    IconData icon,
    VoidCallback onTap,
    Color bg,
    Color fg,
  ) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(8),
      child: Container(
        width: 34,
        height: 34,
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(8),
        ),
        child: Icon(icon, size: 18, color: fg),
      ),
    );
  }
}

/// The tappable line total, with a quiet affordance that it can be edited.
class _EditableTotal extends StatelessWidget {
  final double lineTotal;
  final int quantity;
  final String name;
  final ValueChanged<double> onChanged;

  const _EditableTotal({
    required this.lineTotal,
    required this.quantity,
    required this.name,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: () async {
        final updated = await showPriceUpdateDialog(
          context,
          productName: name,
          quantity: quantity,
          currentTotal: lineTotal,
        );
        if (updated != null) onChanged(updated);
      },
      borderRadius: BorderRadius.circular(6),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 2),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            Flexible(
              child: Text(
                formatCurrency(lineTotal),
                textAlign: TextAlign.right,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: GoogleFonts.inter(
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                  color: AppConstants.posTextDark,
                  fontFeatures: _kTabular,
                  decoration: TextDecoration.underline,
                  decorationStyle: TextDecorationStyle.dotted,
                  decorationColor: AppConstants.posTextLight,
                ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
              ),
            ),
            const SizedBox(width: 3),
            const Icon(
              Icons.edit_outlined,
              size: 14,
              color: AppConstants.posTextLight,
            ),
          ],
        ),
      ),
    );
  }
}

/// Asks for a new **line total** for a cart item.
///
/// Returns the new total, or null if the user cancelled.
Future<double?> showPriceUpdateDialog(
  BuildContext context, {
  required String productName,
  required int quantity,
  required double currentTotal,
}) {
  return showDialog<double>(
    context: context,
    builder: (_) => _PriceUpdateDialog(
      productName: productName,
      quantity: quantity,
      currentTotal: currentTotal,
    ),
  );
}

class _PriceUpdateDialog extends StatefulWidget {
  final String productName;
  final int quantity;
  final double currentTotal;

  const _PriceUpdateDialog({
    required this.productName,
    required this.quantity,
    required this.currentTotal,
  });

  @override
  State<_PriceUpdateDialog> createState() => _PriceUpdateDialogState();
}

class _PriceUpdateDialogState extends State<_PriceUpdateDialog> {
  late final TextEditingController _ctrl;
  String? _error;

  @override
  void initState() {
    super.initState();
    _ctrl = TextEditingController(
      text: widget.currentTotal.toStringAsFixed(2),
    );
    // Preselected so the first keystroke replaces the old amount — staff
    // usually type a fresh figure rather than editing digits.
    _ctrl.selection = TextSelection(
      baseOffset: 0,
      extentOffset: _ctrl.text.length,
    );
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  void _submit() {
    final raw = _ctrl.text.trim();
    final parsed = double.tryParse(raw);

    if (raw.isEmpty || parsed == null) {
      setState(() => _error = 'Enter a valid amount');
      return;
    }
    if (parsed < 0) {
      setState(() => _error = 'Amount cannot be negative');
      return;
    }

    Navigator.of(context).pop(parsed);
  }

  @override
  Widget build(BuildContext context) {
    final qty = widget.quantity;
    final unit = qty > 0 ? widget.currentTotal / qty : widget.currentTotal;

    return AlertDialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      title: Text(
        'Update Price',
        style: GoogleFonts.inter(fontSize: 17, fontWeight: FontWeight.w800).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
      ),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            widget.productName,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: GoogleFonts.inter(
              fontSize: 13,
              fontWeight: FontWeight.w700,
              color: AppConstants.posTextDark,
            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
          ),
          const SizedBox(height: 4),
          // Spells out the arithmetic being overridden, so it is obvious the
          // field is the line total and not the unit price.
          Text(
            '$qty × ${formatCurrency(unit)} = ${formatCurrency(widget.currentTotal)}',
            style: GoogleFonts.inter(
              fontSize: 12,
              color: AppConstants.posTextMedium,
            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
          ),
          const SizedBox(height: 16),
          TextField(
            controller: _ctrl,
            autofocus: true,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            inputFormatters: [
              FilteringTextInputFormatter.allow(RegExp(r'^\d*\.?\d{0,2}')),
            ],
            onSubmitted: (_) => _submit(),
            style: GoogleFonts.inter(
              fontSize: 20,
              fontWeight: FontWeight.w800,
            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
            decoration: InputDecoration(
              labelText: 'Total for $qty',
              prefixText: '₹ ',
              errorText: _error,
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(10),
              ),
            ),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(
            'Cancel',
            style: GoogleFonts.inter(color: AppConstants.posTextMedium).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
          ),
        ),
        ElevatedButton(
          onPressed: _submit,
          style: ElevatedButton.styleFrom(
            backgroundColor: AppConstants.posGreen,
            foregroundColor: Colors.white,
          ),
          child: Text(
            'Update',
            style: GoogleFonts.inter(fontWeight: FontWeight.w700).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
          ),
        ),
      ],
    );
  }
}
