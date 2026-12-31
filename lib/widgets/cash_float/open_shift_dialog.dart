import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import '../../constants/app_constants.dart';
import '../../services/cash_float_service.dart';
import '../../services/terminal_service.dart';
import '../../utils/currency.dart';
import '../api_error_toaster.dart';

/// Modal dialog prompting the Primary Terminal cashier to open a cash shift
/// and enter the initial Opening Float.
class OpenShiftDialog extends StatefulWidget {
  final bool barrierDismissible;

  const OpenShiftDialog({super.key, this.barrierDismissible = true});

  static Future<bool?> show(
    BuildContext context, {
    bool barrierDismissible = true,
  }) {
    return showDialog<bool>(
      context: context,
      barrierDismissible: barrierDismissible,
      barrierColor: Colors.black.withValues(alpha: 0.5),
      builder: (ctx) => OpenShiftDialog(barrierDismissible: barrierDismissible),
    );
  }

  @override
  State<OpenShiftDialog> createState() => _OpenShiftDialogState();
}

class _OpenShiftDialogState extends State<OpenShiftDialog> {
  final _amountController = TextEditingController(text: '2000');
  final _notesController = TextEditingController();
  bool _isSubmitting = false;
  String? _error;

  static const List<double> _presetFloats = [500, 1000, 2000, 5000];

  @override
  void dispose() {
    _amountController.dispose();
    _notesController.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final terminal = TerminalService.instance.current;
    if (terminal == null) {
      setState(() => _error = 'No terminal selected.');
      return;
    }

    if (!terminal.isPrimary) {
      setState(() => _error = 'Only the Primary Terminal can open a Cash Register.');
      return;
    }

    final amt = double.tryParse(_amountController.text.trim());
    if (amt == null || amt < 0) {
      setState(() => _error = 'Please enter a valid non-negative float amount.');
      return;
    }

    setState(() {
      _isSubmitting = true;
      _error = null;
    });

    final res = await CashFloatService.instance.openShift(
      terminalId: terminal.id,
      openingFloat: amt,
      notes: _notesController.text.trim(),
    );

    if (!mounted) return;

    if (res['success'] == true) {
      Navigator.of(context).pop(true);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Cash Register opened with ${formatCurrency(amt)} float (Shift #${res['shift_number']})',
            style: GoogleFonts.inter(fontWeight: FontWeight.w600).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
          ),
          backgroundColor: AppConstants.posGreen,
        ),
      );
    } else {
      final isStd = ApiErrorToaster.showIfStandardFailure(context, result: res);
      setState(() {
        _isSubmitting = false;
        _error = isStd ? null : (res['message'] ?? 'Failed to open Cash Register.');
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final terminal = TerminalService.instance.current;
    final isPrimary = terminal?.isPrimary ?? false;

    return PopScope(
      canPop: widget.barrierDismissible,
      child: AlertDialog(
      backgroundColor: Colors.white,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      titlePadding: const EdgeInsets.fromLTRB(24, 24, 24, 16),
      contentPadding: const EdgeInsets.symmetric(horizontal: 24),
      actionsPadding: const EdgeInsets.fromLTRB(24, 16, 24, 24),
      title: Row(
        children: [
          Container(
            width: 44,
            height: 44,
            decoration: BoxDecoration(
              color: AppConstants.posGreenLight,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: AppConstants.posGreenBorder),
            ),
            child: const Icon(Icons.point_of_sale_rounded, color: AppConstants.posGreen, size: 24),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Open Cash Register',
                  style: GoogleFonts.inter(
                    fontWeight: FontWeight.w800,
                    fontSize: 18,
                    color: AppConstants.posTextDark,
                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                ),
                Text(
                  'Set initial opening cash float for this till',
                  style: GoogleFonts.inter(fontSize: 12, color: AppConstants.posTextMedium).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                ),
              ],
            ),
          ),
        ],
      ),
      content: SizedBox(
        width: 420,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (!isPrimary) ...[
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: const Color(0xFFFEF2F2),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: const Color(0xFFFCA5A5)),
                ),
                child: Row(
                  children: [
                    const Icon(Icons.error_outline_rounded, color: Color(0xFFDC2626), size: 20),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        'This station is a Subterminal. The Cash Register must be opened from the Primary Terminal.',
                        style: GoogleFonts.inter(fontSize: 12.5, color: const Color(0xFFB91C1C)).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 14),
            ],

            Text(
              'Opening Cash Float Amount (₹)',
              style: GoogleFonts.inter(
                fontSize: 13,
                fontWeight: FontWeight.w700,
                color: AppConstants.posTextDark,
              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
            ),
            const SizedBox(height: 8),

            // Amount field
            TextField(
              controller: _amountController,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              style: GoogleFonts.inter(
                fontSize: 22,
                fontWeight: FontWeight.w800,
                color: AppConstants.posGreen,
              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
              decoration: InputDecoration(
                prefixText: '₹ ',
                prefixStyle: GoogleFonts.inter(
                  fontSize: 22,
                  fontWeight: FontWeight.w800,
                  color: AppConstants.posGreen,
                ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                filled: true,
                fillColor: AppConstants.posGreenLight,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: const BorderSide(color: AppConstants.posGreenBorder),
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: const BorderSide(color: AppConstants.posGreenBorder),
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: const BorderSide(color: AppConstants.posGreen, width: 2),
                ),
              ),
            ),
            const SizedBox(height: 12),

            // Quick preset chips
            Wrap(
              spacing: 8,
              children: _presetFloats.map((preset) {
                return ActionChip(
                  label: Text('₹${preset.toInt()}'),
                  backgroundColor: AppConstants.posSurface,
                  labelStyle: GoogleFonts.inter(
                    fontWeight: FontWeight.w700,
                    fontSize: 12.5,
                    color: AppConstants.posTextDark,
                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                  side: const BorderSide(color: AppConstants.posBorderMedium),
                  onPressed: () {
                    setState(() {
                      _amountController.text = preset.toInt().toString();
                    });
                  },
                );
              }).toList(),
            ),
            const SizedBox(height: 16),

            // Notes field
            Text(
              'Opening Notes (Optional)',
              style: GoogleFonts.inter(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: AppConstants.posTextDark,
              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
            ),
            const SizedBox(height: 6),
            TextField(
              controller: _notesController,
              maxLines: 2,
              style: GoogleFonts.inter(fontSize: 13).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
              decoration: InputDecoration(
                hintText: 'e.g., Morning shift start, handover from safe',
                hintStyle: GoogleFonts.inter(color: AppConstants.posTextLight, fontSize: 12).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                filled: true,
                fillColor: AppConstants.posSurface,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(10),
                  borderSide: const BorderSide(color: AppConstants.posBorderMedium),
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(10),
                  borderSide: const BorderSide(color: AppConstants.posBorderMedium),
                ),
              ),
            ),

            if (_error != null) ...[
              const SizedBox(height: 12),
              Text(
                _error!,
                style: GoogleFonts.inter(fontSize: 12.5, color: const Color(0xFFDC2626), fontWeight: FontWeight.w600).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _isSubmitting ? null : () => Navigator.of(context).pop(false),
          child: Text('Cancel', style: GoogleFonts.inter(color: AppConstants.posTextMedium).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil'])),
        ),
        ElevatedButton(
          onPressed: (_isSubmitting || !isPrimary) ? null : _submit,
          style: ElevatedButton.styleFrom(
            backgroundColor: AppConstants.posGreen,
            foregroundColor: Colors.white,
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
          ),
          child: _isSubmitting
              ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2))
              : Text('Open Register & Kick Drawer', style: GoogleFonts.inter(fontWeight: FontWeight.w700).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil'])),
        ),
      ],
      ),
    );
  }
}

