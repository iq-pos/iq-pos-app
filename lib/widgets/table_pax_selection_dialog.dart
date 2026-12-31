import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../constants/app_constants.dart';

/// Table Selection Popup displayed when clicking an Available Dine-In table,
/// or when updating the Pax Count from the Dine-In cart header before placing an order.
class TablePaxSelectionDialog extends StatefulWidget {
  final String tableName;
  final String? floorName;
  final int tablePax;
  final int initialPax;
  final bool isEditing;

  const TablePaxSelectionDialog({
    super.key,
    required this.tableName,
    this.floorName,
    required this.tablePax,
    this.initialPax = 1,
    this.isEditing = false,
  });

  @override
  State<TablePaxSelectionDialog> createState() => _TablePaxSelectionDialogState();
}

class _TablePaxSelectionDialogState extends State<TablePaxSelectionDialog> {
  late int _currentPax;

  int? get _maxAllowed => widget.tablePax > 0 ? widget.tablePax : null;

  @override
  void initState() {
    super.initState();
    final max = _maxAllowed;
    if (max != null && widget.initialPax > max) {
      _currentPax = max;
    } else {
      _currentPax = widget.initialPax > 0 ? widget.initialPax : 1;
    }
  }

  void _decrease() {
    if (_currentPax > 1) {
      setState(() {
        _currentPax--;
      });
    }
  }

  void _increase() {
    final max = _maxAllowed;
    if (max != null && _currentPax >= max) {
      return;
    }
    setState(() {
      _currentPax++;
    });
  }

  @override
  Widget build(BuildContext context) {
    final max = _maxAllowed;
    final isAtMax = max != null && _currentPax >= max;
    final isAtMin = _currentPax <= 1;

    return Dialog(
      backgroundColor: Colors.transparent,
      insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
      child: Center(
        child: Container(
          width: 360,
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(20),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.14),
                blurRadius: 24,
                offset: const Offset(0, 8),
              ),
            ],
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // ── Top Header ──────────────────────────────────────
              Container(
                padding: const EdgeInsets.fromLTRB(20, 18, 16, 16),
                decoration: const BoxDecoration(
                  color: Color(0xFFF8FAFC),
                  borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
                  border: Border(bottom: BorderSide(color: Color(0xFFE2E8F0))),
                ),
                child: Row(
                  children: [
                    Container(
                      width: 44,
                      height: 44,
                      decoration: BoxDecoration(
                        color: const Color(0xFFECFDF5),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: const Color(0xFFA7F3D0)),
                      ),
                      child: const Icon(
                        Icons.table_restaurant_rounded,
                        color: AppConstants.posGreenDark,
                        size: 24,
                      ),
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            widget.tableName,
                            style: GoogleFonts.inter(
                              fontSize: 18,
                              fontWeight: FontWeight.w800,
                              color: AppConstants.posTextDark,
                            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            widget.floorName != null && widget.floorName!.isNotEmpty
                                ? widget.floorName!
                                : 'Dine-In Table',
                            style: GoogleFonts.inter(
                              fontSize: 12.5,
                              color: AppConstants.posTextMedium,
                              fontWeight: FontWeight.w500,
                            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      icon: const Icon(Icons.close_rounded, size: 20, color: Color(0xFF94A3B8)),
                      splashRadius: 20,
                      onPressed: () => Navigator.pop(context, null),
                      tooltip: 'Close',
                    ),
                  ],
                ),
              ),

              // ── Dialog Body ─────────────────────────────────────
              Padding(
                padding: const EdgeInsets.fromLTRB(24, 20, 24, 16),
                child: Column(
                  children: [
                    // Capacity info badge (if table has configured pax)
                    if (widget.tablePax > 0)
                      Container(
                        margin: const EdgeInsets.only(bottom: 16),
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                        decoration: BoxDecoration(
                          color: const Color(0xFFF1F5F9),
                          borderRadius: BorderRadius.circular(20),
                          border: Border.all(color: const Color(0xFFE2E8F0)),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(Icons.group_outlined, size: 15, color: Color(0xFF475569)),
                            const SizedBox(width: 6),
                            Text(
                              'Table Capacity: ${widget.tablePax} Pax',
                              style: GoogleFonts.inter(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                color: const Color(0xFF334155),
                              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                            ),
                          ],
                        ),
                      ),

                    Text(
                      widget.isEditing ? 'Update Pax Count' : 'Select Pax Count',
                      style: GoogleFonts.inter(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                        color: AppConstants.posTextDark,
                      ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                    ),
                    const SizedBox(height: 16),

                    // ── Pax Counter Row (+ and - buttons) ─────────
                    Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        // Minus Button
                        Material(
                          color: Colors.transparent,
                          child: InkWell(
                            onTap: isAtMin ? null : _decrease,
                            borderRadius: BorderRadius.circular(14),
                            child: AnimatedContainer(
                              duration: const Duration(milliseconds: 150),
                              width: 52,
                              height: 52,
                              decoration: BoxDecoration(
                                color: isAtMin ? const Color(0xFFF1F5F9) : Colors.white,
                                borderRadius: BorderRadius.circular(14),
                                border: Border.all(
                                  color: isAtMin ? const Color(0xFFE2E8F0) : AppConstants.posBorderMedium,
                                  width: 1.5,
                                ),
                                boxShadow: isAtMin
                                    ? null
                                    : [
                                        BoxShadow(
                                          color: Colors.black.withValues(alpha: 0.05),
                                          blurRadius: 6,
                                          offset: const Offset(0, 2),
                                        ),
                                      ],
                              ),
                              child: Icon(
                                Icons.remove_rounded,
                                size: 26,
                                color: isAtMin ? const Color(0xFFCBD5E1) : AppConstants.posTextDark,
                              ),
                            ),
                          ),
                        ),

                        const SizedBox(width: 20),

                        // Current Pax Count Display
                        Container(
                          width: 100,
                          padding: const EdgeInsets.symmetric(vertical: 10),
                          decoration: BoxDecoration(
                            color: const Color(0xFFECFDF5),
                            borderRadius: BorderRadius.circular(16),
                            border: Border.all(
                              color: isAtMax ? const Color(0xFFF59E0B) : const Color(0xFFA7F3D0),
                              width: 2,
                            ),
                          ),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                '$_currentPax',
                                style: GoogleFonts.inter(
                                  fontSize: 34,
                                  fontWeight: FontWeight.w800,
                                  color: isAtMax ? const Color(0xFFB45309) : AppConstants.posGreenDark,
                                  height: 1.1,
                                ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                              ),
                              Text(
                                _currentPax == 1 ? 'Guest' : 'Guests',
                                style: GoogleFonts.inter(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w600,
                                  color: isAtMax ? const Color(0xFFB45309) : AppConstants.posGreenDark,
                                ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                              ),
                            ],
                          ),
                        ),

                        const SizedBox(width: 20),

                        // Plus Button
                        Material(
                          color: Colors.transparent,
                          child: InkWell(
                            onTap: _increase,
                            borderRadius: BorderRadius.circular(14),
                            child: AnimatedContainer(
                              duration: const Duration(milliseconds: 150),
                              width: 52,
                              height: 52,
                              decoration: BoxDecoration(
                                color: isAtMax ? const Color(0xFFFFFBEB) : Colors.white,
                                borderRadius: BorderRadius.circular(14),
                                border: Border.all(
                                  color: isAtMax ? const Color(0xFFFDE68A) : AppConstants.posBorderMedium,
                                  width: 1.5,
                                ),
                                boxShadow: isAtMax
                                    ? null
                                    : [
                                        BoxShadow(
                                          color: Colors.black.withValues(alpha: 0.05),
                                          blurRadius: 6,
                                          offset: const Offset(0, 2),
                                        ),
                                      ],
                              ),
                              child: Icon(
                                Icons.add_rounded,
                                size: 26,
                                color: isAtMax ? const Color(0xFFD97706) : AppConstants.posGreenDark,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),

                    const SizedBox(height: 14),

                    // Max Pax Block Warning Banner
                    if (isAtMax)
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                        decoration: BoxDecoration(
                          color: const Color(0xFFFFFBEB),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: const Color(0xFFFDE68A)),
                        ),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            const Icon(
                              Icons.block_rounded,
                              size: 16,
                              color: Color(0xFFD97706),
                            ),
                            const SizedBox(width: 6),
                            Flexible(
                              child: Text(
                                'Only $max pax allowed for this table',
                                style: GoogleFonts.inter(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w700,
                                  color: const Color(0xFFB45309),
                                ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                textAlign: TextAlign.center,
                              ),
                            ),
                          ],
                        ),
                      )
                    else
                      const SizedBox(height: 32),
                  ],
                ),
              ),

              // ── Action Buttons ──────────────────────────────────
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
                child: Row(
                  children: [
                    Expanded(
                      flex: 4,
                      child: OutlinedButton(
                        onPressed: () => Navigator.pop(context, null),
                        style: OutlinedButton.styleFrom(
                          foregroundColor: AppConstants.posTextDark,
                          side: const BorderSide(color: Color(0xFFCBD5E1)),
                          padding: const EdgeInsets.symmetric(vertical: 13),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                        ),
                        child: Text(
                          'Cancel',
                          style: GoogleFonts.inter(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w600,
                          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      flex: 6,
                      child: ElevatedButton(
                        onPressed: () => Navigator.pop(context, _currentPax),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: AppConstants.posGreen,
                          foregroundColor: Colors.white,
                          elevation: 0,
                          padding: const EdgeInsets.symmetric(vertical: 13),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                        ),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Text(
                              widget.isEditing ? 'Update Pax' : 'Proceed',
                              style: GoogleFonts.inter(
                                fontSize: 13.5,
                                fontWeight: FontWeight.w700,
                              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                            ),
                            const SizedBox(width: 6),
                            const Icon(Icons.arrow_forward_rounded, size: 16),
                          ],
                        ),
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
