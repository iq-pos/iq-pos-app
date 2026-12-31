import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import '../../constants/app_constants.dart';
import '../../models/cash_shift_model.dart';
import '../../services/cash_float_service.dart';
import '../../services/terminal_service.dart';
import '../../utils/currency.dart';
import '../api_error_toaster.dart';

/// Modal dialog for mid-shift cash movements:
/// - Cash In (Float addition / change replenishment)
/// - Cash Out (Paid Out / vendor payment / petty cash)
/// - Safe Drop (Excess cash moved to safe)
/// - No Sale (Physical drawer kick for inspection/change)
class CashMovementDialog extends StatefulWidget {
  final String initialType;

  const CashMovementDialog({super.key, this.initialType = 'Cash In'});

  static Future<bool?> show(BuildContext context, {String initialType = 'Cash In'}) {
    return showDialog<bool>(
      context: context,
      barrierDismissible: true,
      barrierColor: Colors.black.withValues(alpha: 0.5),
      builder: (ctx) => CashMovementDialog(initialType: initialType),
    );
  }

  @override
  State<CashMovementDialog> createState() => _CashMovementDialogState();
}

class _CashMovementDialogState extends State<CashMovementDialog> {
  late String _selectedType;
  final _amountController = TextEditingController();
  final _reasonController = TextEditingController();
  final _notesController = TextEditingController();
  bool _isSubmitting = false;
  String? _error;
  Future<CashShiftModel?>? _initialBalanceFuture;

  static const List<String> _cashInReasons = [
    'Change Replenishment',
    'Till Adjustment',
    'Owner Float Top-up',
    'Other',
  ];

  static const List<String> _cashOutReasons = [
    'Petty Cash Expense',
    'Supplier / Vendor Payment',
    'Milk / Dairy Purchase',
    'Vegetable Vendor Payout',
    'Staff Advance / Tip Out',
    'Owner Draw',
    'Other',
  ];

  static const List<String> _safeDropReasons = [
    'Mid-day Safe Skim',
    'High Cash Security Drop',
    'End of Rush Safe Drop',
    'Other',
  ];

  @override
  void initState() {
    super.initState();
    _selectedType = widget.initialType;
    _setDefaultReason();
    _initialBalanceFuture = CashFloatService.instance.fetchCurrentShift().whenComplete(() {
      _initialBalanceFuture = null;
    });
  }

  void _setDefaultReason() {
    if (_selectedType == 'Cash In') {
      _reasonController.text = _cashInReasons.first;
    } else if (_selectedType == 'Cash Out') {
      _reasonController.text = _cashOutReasons.first;
    } else if (_selectedType == 'Safe Drop') {
      _reasonController.text = _safeDropReasons.first;
    } else {
      _reasonController.text = 'No Sale Drawer Kick';
    }
  }

  @override
  void dispose() {
    _amountController.dispose();
    _reasonController.dispose();
    _notesController.dispose();
    super.dispose();
  }

  Future<void> _showInsufficientBalanceDialog() async {
    await showDialog<void>(
      context: context,
      barrierDismissible: true,
      builder: (ctx) => AlertDialog(
        backgroundColor: Colors.white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: const Color(0xFFFEF2F2),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: const Color(0xFFFCA5A5)),
              ),
              child: const Icon(
                Icons.warning_amber_rounded,
                color: Color(0xFFDC2626),
                size: 22,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                'Insufficient Drawer Balance',
                style: GoogleFonts.inter(
                  fontWeight: FontWeight.w800,
                  fontSize: 16,
                  color: AppConstants.posTextDark,
                ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
              ),
            ),
          ],
        ),
        content: Text(
          'The cash drawer does not have sufficient balance.',
          style: GoogleFonts.inter(
            fontSize: 14,
            fontWeight: FontWeight.w500,
            color: AppConstants.posTextDark,
          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
        ),
        actions: [
          ElevatedButton(
            onPressed: () => Navigator.of(ctx).pop(),
            style: ElevatedButton.styleFrom(
              backgroundColor: AppConstants.posGreen,
              foregroundColor: Colors.white,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
            ),
            child: Text('OK', style: GoogleFonts.inter(fontWeight: FontWeight.w700).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil'])),
          ),
        ],
      ),
    );
  }

  Future<void> _submit() async {
    final terminal = TerminalService.instance.current;
    if (terminal == null || !terminal.isPrimary) {
      setState(() => _error = 'Only the Primary Terminal can perform cash movements.');
      return;
    }

    double amt = 0.0;
    if (_selectedType != 'No Sale') {
      final parsed = double.tryParse(_amountController.text.trim());
      if (parsed == null || parsed <= 0) {
        setState(() => _error = 'Please enter a valid amount greater than zero.');
        return;
      }
      amt = parsed;
    }

    final reason = _reasonController.text.trim();
    if (_selectedType != 'No Sale' && reason.isEmpty) {
      setState(() => _error = 'Please specify a reason for this cash movement.');
      return;
    }

    if (_selectedType == 'Cash Out' || _selectedType == 'Safe Drop') {
      if (_initialBalanceFuture != null) {
        await _initialBalanceFuture;
        if (!mounted) return;
      }
      final availableBalance = CashFloatService.instance.currentShift.value?.expectedCash ?? 0.0;
      final requestedPaise = (amt * 100).round();
      final availablePaise = (availableBalance * 100).round();
      if (requestedPaise > availablePaise) {
        setState(() => _error = null);
        await _showInsufficientBalanceDialog();
        return;
      }
    }

    setState(() {
      _isSubmitting = true;
      _error = null;
    });

    final res = await CashFloatService.instance.addTransaction(
      type: _selectedType,
      amount: amt,
      reason: reason,
      notes: _notesController.text.trim(),
    );

    if (!mounted) return;

    if (res['success'] == true) {
      Navigator.of(context).pop(true);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            _selectedType == 'No Sale'
                ? 'Cash drawer opened (No-Sale logged).'
                : '$_selectedType of ${formatCurrency(amt)} recorded and voucher printed.',
            style: GoogleFonts.inter(fontWeight: FontWeight.w600).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
          ),
          backgroundColor: AppConstants.posGreen,
        ),
      );
    } else {
      final isStd = ApiErrorToaster.showIfStandardFailure(context, result: res);
      setState(() {
        _isSubmitting = false;
        _error = isStd ? null : (res['message'] ?? 'Failed to record cash movement.');
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<CashShiftModel?>(
      valueListenable: CashFloatService.instance.currentShift,
      builder: (context, activeShift, _) {
        final expectedCash = activeShift?.expectedCash ?? 0.0;

        return AlertDialog(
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
                  color: _selectedType == 'Cash In'
                      ? AppConstants.posGreenLight
                      : (_selectedType == 'No Sale' ? const Color(0xFFF3F4F6) : const Color(0xFFFEF2F2)),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: _selectedType == 'Cash In'
                        ? AppConstants.posGreenBorder
                        : (_selectedType == 'No Sale' ? const Color(0xFFD1D5DB) : const Color(0xFFFCA5A5)),
                  ),
                ),
                child: Icon(
                  _selectedType == 'Cash In'
                      ? Icons.arrow_downward_rounded
                      : (_selectedType == 'No Sale' ? Icons.lock_open_rounded : Icons.arrow_upward_rounded),
                  color: _selectedType == 'Cash In'
                      ? AppConstants.posGreen
                      : (_selectedType == 'No Sale' ? AppConstants.posTextDark : const Color(0xFFDC2626)),
                  size: 24,
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Cash Drawer Movement',
                      style: GoogleFonts.inter(
                        fontWeight: FontWeight.w800,
                        fontSize: 18,
                        color: AppConstants.posTextDark,
                      ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                    ),
                    Text(
                      'Current Drawer Balance: ${formatCurrency(expectedCash)}',
                      style: GoogleFonts.inter(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                        color: expectedCash > 0 ? AppConstants.posGreen : const Color(0xFFDC2626),
                      ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                    ),
                  ],
                ),
              ),
            ],
          ),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Segmented Type Selector
              Container(
                padding: const EdgeInsets.all(4),
                decoration: BoxDecoration(
                  color: AppConstants.posSurface,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: AppConstants.posBorderMedium),
                ),
                child: Row(
                  children: [
                    _typeTab('Cash In', Icons.add_circle_outline_rounded),
                    _typeTab('Cash Out', Icons.remove_circle_outline_rounded),
                    _typeTab('Safe Drop', Icons.archive_outlined),
                    _typeTab('No Sale', Icons.lock_open_rounded),
                  ],
                ),
              ),
              const SizedBox(height: 16),

              if (_selectedType == 'No Sale') ...[
                Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: const Color(0xFFF9FAFB),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: const Color(0xFFE5E7EB)),
                  ),
                  child: Row(
                    children: [
                      const Icon(Icons.info_outline_rounded, color: AppConstants.posTextMedium, size: 22),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          'No-Sale will kick open the cash drawer immediately and record an audit log without altering cash totals.',
                          style: GoogleFonts.inter(fontSize: 12.5, color: AppConstants.posTextDark).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
              ] else ...[
                // Amount Field
                Text(
                  'Amount (₹)',
                  style: GoogleFonts.inter(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: AppConstants.posTextDark,
                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: _amountController,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  style: GoogleFonts.inter(
                    fontSize: 22,
                    fontWeight: FontWeight.w800,
                    color: _selectedType == 'Cash In' ? AppConstants.posGreen : const Color(0xFFDC2626),
                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                  decoration: InputDecoration(
                    prefixText: '₹ ',
                    prefixStyle: GoogleFonts.inter(
                      fontSize: 22,
                      fontWeight: FontWeight.w800,
                      color: _selectedType == 'Cash In' ? AppConstants.posGreen : const Color(0xFFDC2626),
                    ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                    filled: true,
                    fillColor: _selectedType == 'Cash In' ? AppConstants.posGreenLight : const Color(0xFFFEF2F2),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                      borderSide: BorderSide(
                        color: _selectedType == 'Cash In' ? AppConstants.posGreenBorder : const Color(0xFFFCA5A5),
                      ),
                    ),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                      borderSide: BorderSide(
                        color: _selectedType == 'Cash In' ? AppConstants.posGreenBorder : const Color(0xFFFCA5A5),
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 14),

                // Reason Suggestions Dropdown
                Text(
                  'Reason',
                  style: GoogleFonts.inter(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: AppConstants.posTextDark,
                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                ),
                const SizedBox(height: 6),
                DropdownButtonFormField<String>(
                  key: ValueKey('reason_dropdown_$_selectedType'),
                  initialValue: _currentReasons.contains(_reasonController.text) ? _reasonController.text : null,
                  hint: Text('Select or type reason below', style: GoogleFonts.inter(fontSize: 13).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil'])),
                  isExpanded: true,
                  decoration: InputDecoration(
                    filled: true,
                    fillColor: AppConstants.posSurface,
                    contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(10),
                      borderSide: const BorderSide(color: AppConstants.posBorderMedium),
                    ),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(10),
                      borderSide: const BorderSide(color: AppConstants.posBorderMedium),
                    ),
                  ),
                  items: _currentReasons.map((r) {
                    return DropdownMenuItem(value: r, child: Text(r, style: GoogleFonts.inter(fontSize: 13).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil'])));
                  }).toList(),
                  onChanged: (val) {
                    if (val != null) {
                      setState(() => _reasonController.text = val);
                    }
                  },
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: _reasonController,
                  style: GoogleFonts.inter(fontSize: 13).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                  decoration: InputDecoration(
                    hintText: 'Custom reason or details',
                    hintStyle: GoogleFonts.inter(color: AppConstants.posTextLight, fontSize: 12).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                    filled: true,
                    fillColor: AppConstants.posSurface,
                    contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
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
                const SizedBox(height: 14),
              ],

              // Notes field
              Text(
                'Notes / Voucher Remarks (Optional)',
                style: GoogleFonts.inter(fontSize: 13, fontWeight: FontWeight.w600, color: AppConstants.posTextDark).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
              ),
              const SizedBox(height: 6),
              TextField(
                controller: _notesController,
                maxLines: 2,
                style: GoogleFonts.inter(fontSize: 13).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                decoration: InputDecoration(
                  hintText: 'e.g., Given to Milk Delivery / Recipient signature on slip',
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
      ),
      actions: [
        TextButton(
          onPressed: _isSubmitting ? null : () => Navigator.of(context).pop(false),
          child: Text('Cancel', style: GoogleFonts.inter(color: AppConstants.posTextMedium).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil'])),
        ),
        ElevatedButton(
          onPressed: _isSubmitting ? null : _submit,
          style: ElevatedButton.styleFrom(
            backgroundColor: _selectedType == 'Cash In'
                ? AppConstants.posGreen
                : (_selectedType == 'No Sale' ? AppConstants.posTextDark : const Color(0xFFDC2626)),
            foregroundColor: Colors.white,
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
          ),
          child: _isSubmitting
              ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2))
              : Text(
                  _selectedType == 'No Sale' ? 'Open Drawer (No Sale)' : 'Record & Kick Drawer',
                  style: GoogleFonts.inter(fontWeight: FontWeight.w700).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                ),
        ),
      ],
        );
      },
    );
  }

  Widget _typeTab(String label, IconData icon) {
    final isSelected = _selectedType == label;
    return Expanded(
      child: GestureDetector(
        onTap: () {
          setState(() {
            _selectedType = label;
            _error = null;
            _setDefaultReason();
          });
        },
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          padding: const EdgeInsets.symmetric(vertical: 8),
          decoration: BoxDecoration(
            color: isSelected ? Colors.white : Colors.transparent,
            borderRadius: BorderRadius.circular(9),
            boxShadow: isSelected
                ? [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.06),
                      blurRadius: 4,
                      offset: const Offset(0, 1),
                    ),
                  ]
                : null,
          ),
          child: Column(
            children: [
              Icon(
                icon,
                size: 18,
                color: isSelected
                    ? (label == 'Cash In'
                        ? AppConstants.posGreen
                        : (label == 'No Sale' ? AppConstants.posTextDark : const Color(0xFFDC2626)))
                    : AppConstants.posTextMedium,
              ),
              const SizedBox(height: 3),
              Text(
                label,
                style: GoogleFonts.inter(
                  fontSize: 11,
                  fontWeight: isSelected ? FontWeight.w800 : FontWeight.w600,
                  color: isSelected ? AppConstants.posTextDark : AppConstants.posTextMedium,
                ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
              ),
            ],
          ),
        ),
      ),
    );
  }

  List<String> get _currentReasons {
    if (_selectedType == 'Cash In') return _cashInReasons;
    if (_selectedType == 'Cash Out') return _cashOutReasons;
    if (_selectedType == 'Safe Drop') return _safeDropReasons;
    return const [];
  }
}

