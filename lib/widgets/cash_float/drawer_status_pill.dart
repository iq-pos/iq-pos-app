import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import '../../constants/app_constants.dart';
import '../../models/cash_shift_model.dart';
import '../../services/cash_float_service.dart';
import '../../services/terminal_service.dart';
import '../../utils/currency.dart';
import '../api_error_toaster.dart';
import 'cash_movement_dialog.dart';
import 'close_shift_dialog.dart';
import 'register_closed_dialog.dart';
import '../../screens/cash_shifts_screen.dart';

/// Interactive Header pill displaying real-time cash drawer status and balance.
///
/// Clicking pops up the Quick Drawer Management menu.
class DrawerStatusPill extends StatelessWidget {
  final bool showLabel;

  const DrawerStatusPill({super.key, this.showLabel = true});

  /// Opens the Cash Register Overview sheet immediately with a green loading
  /// indicator, then populates the latest register details once the backend
  /// responds (or closes the sheet and shows the offline toaster / register
  /// closed setup prompt when appropriate).
  static Future<void> openMenu(
    BuildContext context, {
    CashShiftModel? shift,
    bool? isPrimary,
  }) async {
    final resolvedPrimary =
        isPrimary ?? (TerminalService.instance.current?.isPrimary ?? false);

    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (ctx) => _DrawerActionSheet(
        parentContext: context,
        isPrimary: resolvedPrimary,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final terminal = TerminalService.instance.current;
    final isPrimary = terminal?.isPrimary ?? false;

    return ValueListenableBuilder<CashShiftModel?>(
      valueListenable: CashFloatService.instance.currentShift,
      builder: (context, shift, _) {
        final isOpen = shift != null;
        final balance = shift?.expectedCash ?? 0.0;

        Color bg;
        Color border;
        Color fg;

        if (isOpen) {
          bg = AppConstants.posGreenLight;
          border = AppConstants.posGreenBorder;
          fg = AppConstants.posGreenDark;
        } else {
          bg = const Color(0xFFFEF3C7);
          border = const Color(0xFFFDE68A);
          fg = const Color(0xFFB45309);
        }

        return InkWell(
          onTap: () => DrawerStatusPill.openMenu(
            context,
            shift: shift,
            isPrimary: isPrimary,
          ),
          borderRadius: BorderRadius.circular(12),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 180),
            height: 44,
            padding: EdgeInsets.symmetric(horizontal: showLabel ? 14 : 10),
            decoration: BoxDecoration(
              color: bg,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: border),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  isOpen ? Icons.point_of_sale_rounded : Icons.lock_outline_rounded,
                  size: 19,
                  color: fg,
                ),
                if (showLabel) ...[
                  const SizedBox(width: 8),
                  Text(
                    isOpen ? 'Drawer: ${formatCurrency(balance)}' : 'Drawer: Closed',
                    style: GoogleFonts.inter(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: fg,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                  ),
                ],
              ],
            ),
          ),
        );
      },
    );
  }
}

class _DrawerActionSheet extends StatefulWidget {
  final BuildContext parentContext;
  final bool isPrimary;

  const _DrawerActionSheet({
    required this.parentContext,
    required this.isPrimary,
  });

  @override
  State<_DrawerActionSheet> createState() => _DrawerActionSheetState();
}

class _DrawerActionSheetState extends State<_DrawerActionSheet> {
  bool _isLoading = true;
  CashShiftModel? _loadedShift;

  @override
  void initState() {
    super.initState();
    _loadShiftDetails();
  }

  Future<void> _loadShiftDetails() async {
    final result = await CashFloatService.instance.fetchCurrentShiftWithStatus();
    if (!mounted) return;

    final isCurrentRoute = ModalRoute.of(context)?.isCurrent ?? true;

    // 1. If API request failed due to connectivity / backend issues:
    if (!result.requestSucceeded) {
      if (isCurrentRoute) Navigator.of(context).pop();
      if (widget.parentContext.mounted) {
        ApiErrorToaster.show(
          widget.parentContext,
          message: result.errorMessage,
          isOffline: result.isOffline,
        );
      }
      return;
    }

    // 2. Only show "Please Open the Register" when API responds and confirms register is closed:
    if (!result.isOpen || result.shift == null) {
      if (isCurrentRoute) Navigator.of(context).pop();
      if (widget.parentContext.mounted) {
        RegisterClosedDialog.showSetupPrompt(widget.parentContext);
      }
      return;
    }

    // 3. Register is Open and latest data received:
    setState(() {
      _loadedShift = result.shift;
      _isLoading = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final parentContext = widget.parentContext;
    final isPrimary = widget.isPrimary;

    return Container(
      decoration: const BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      padding: const EdgeInsets.fromLTRB(24, 20, 24, 28),
      child: _isLoading
          ? Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Center(
                  child: Container(
                    width: 44,
                    height: 4,
                    decoration: BoxDecoration(
                      color: AppConstants.posBorderMedium,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
                const SizedBox(height: 18),
                Text(
                  'Cash Register Overview',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: GoogleFonts.inter(
                    fontSize: 18,
                    fontWeight: FontWeight.w800,
                    color: AppConstants.posTextDark,
                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                ),
                const SizedBox(height: 4),
                Text(
                  'Fetching latest register details...',
                  style: GoogleFonts.inter(
                    fontSize: 12.5,
                    color: AppConstants.posTextMedium,
                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                ),
                const SizedBox(height: 28),
                Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const SizedBox(
                        key: Key('cash_register_overview_loader'),
                        width: 34,
                        height: 34,
                        child: CircularProgressIndicator(
                          strokeWidth: 3,
                          color: AppConstants.posGreen,
                        ),
                      ),
                      const SizedBox(height: 14),
                      Text(
                        'Loading cash drawer...',
                        style: GoogleFonts.inter(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          color: AppConstants.posTextMedium,
                        ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 24),
              ],
            )
          : ValueListenableBuilder<CashShiftModel?>(
              valueListenable: CashFloatService.instance.currentShift,
              builder: (context, liveShift, _) {
                final shift = liveShift ?? _loadedShift!;
                return Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Center(
                      child: Container(
                        width: 44,
                        height: 4,
                        decoration: BoxDecoration(
                          color: AppConstants.posBorderMedium,
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                    ),
                    const SizedBox(height: 18),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Cash Register Overview',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: GoogleFonts.inter(fontSize: 18, fontWeight: FontWeight.w800, color: AppConstants.posTextDark).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                              ),
                              Text(
                                'Shift #${shift.shiftNumber} • ${shift.terminalName}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: GoogleFonts.inter(fontSize: 12.5, color: AppConstants.posTextMedium).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 12),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                          decoration: BoxDecoration(
                            color: AppConstants.posGreenLight,
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(color: AppConstants.posGreenBorder),
                          ),
                          child: Text(
                            formatCurrency(shift.expectedCash),
                            style: GoogleFonts.inter(fontSize: 17, fontWeight: FontWeight.w900, color: AppConstants.posGreenDark).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 18),

                    // Breakdown stats
                    Container(
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: AppConstants.posSurface,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: AppConstants.posBorderMedium),
                      ),
                      child: Row(
                        children: [
                          _statCol('Opening Float', formatCurrency(shift.openingFloat)),
                          _vDivider(),
                          _statCol('Cash Sales', formatCurrency(shift.totalCashSales)),
                          _vDivider(),
                          _statCol('Cash In', formatCurrency(shift.totalCashIn)),
                          _vDivider(),
                          _statCol('Cash Out', formatCurrency(shift.totalCashOut)),
                          _vDivider(),
                          _statCol('Refunds', formatCurrency(shift.totalCashRefunds)),
                        ],
                      ),
                    ),
                    const SizedBox(height: 20),

                    Text('Quick Actions', style: GoogleFonts.inter(fontSize: 13, fontWeight: FontWeight.w700, color: AppConstants.posTextDark).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil'])),
                    const SizedBox(height: 10),

                    if (isPrimary) ...[
                      Row(
                        children: [
                          Expanded(
                            child: _actionBtn(
                              context,
                              icon: Icons.add_circle_outline_rounded,
                              label: 'Cash In',
                              color: AppConstants.posGreen,
                              onTap: () {
                                Navigator.pop(context);
                                if (parentContext.mounted) {
                                  CashMovementDialog.show(parentContext, initialType: 'Cash In');
                                }
                              },
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: _actionBtn(
                              context,
                              icon: Icons.remove_circle_outline_rounded,
                              label: 'Cash Out',
                              color: const Color(0xFFDC2626),
                              onTap: () {
                                Navigator.pop(context);
                                if (parentContext.mounted) {
                                  CashMovementDialog.show(parentContext, initialType: 'Cash Out');
                                }
                              },
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: _actionBtn(
                              context,
                              icon: Icons.archive_outlined,
                              label: 'Safe Drop',
                              color: const Color(0xFFD97706),
                              onTap: () {
                                Navigator.pop(context);
                                if (parentContext.mounted) {
                                  CashMovementDialog.show(parentContext, initialType: 'Safe Drop');
                                }
                              },
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: _actionBtn(
                              context,
                              icon: Icons.lock_open_rounded,
                              label: 'No Sale',
                              color: AppConstants.posTextDark,
                              onTap: () {
                                Navigator.pop(context);
                                if (parentContext.mounted) {
                                  CashMovementDialog.show(parentContext, initialType: 'No Sale');
                                }
                              },
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      SizedBox(
                        width: double.infinity,
                        child: ElevatedButton.icon(
                          onPressed: () {
                            Navigator.pop(context);
                            if (parentContext.mounted) {
                              CloseShiftDialog.show(parentContext);
                            }
                          },
                          icon: const Icon(Icons.lock_clock_rounded, size: 18),
                          label: Text('Close Sale & End Shift (Z-Report)', style: GoogleFonts.inter(fontWeight: FontWeight.w700).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil'])),
                          style: ElevatedButton.styleFrom(
                            backgroundColor: const Color(0xFFB45309),
                            foregroundColor: Colors.white,
                            padding: const EdgeInsets.symmetric(vertical: 14),
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                          ),
                        ),
                      ),
                    ] else ...[
                      Container(
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          color: const Color(0xFFF9FAFB),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: const Color(0xFFE5E7EB)),
                        ),
                        child: Row(
                          children: [
                            const Icon(Icons.info_outline_rounded, color: AppConstants.posTextMedium),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Text(
                                'Subterminals operate in read-only drawer mode. All cash sales from this station are credited to the Primary Terminal till.',
                                style: GoogleFonts.inter(fontSize: 12.5, color: AppConstants.posTextDark).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                    const SizedBox(height: 12),
                    SizedBox(
                      width: double.infinity,
                      child: OutlinedButton.icon(
                        onPressed: () {
                          final navigator = Navigator.of(parentContext);
                          Navigator.pop(context);
                          navigator.push(
                            MaterialPageRoute(builder: (_) => const CashShiftsScreen()),
                          );
                        },
                        icon: const Icon(Icons.history_rounded, size: 18),
                        label: Text(
                          'View Shift History & Consolidated Reports',
                          style: GoogleFonts.inter(fontWeight: FontWeight.w700, fontSize: 13).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                        ),
                        style: OutlinedButton.styleFrom(
                          foregroundColor: AppConstants.posTextDark,
                          side: const BorderSide(color: Color(0xFFD1D5DB)),
                          padding: const EdgeInsets.symmetric(vertical: 12),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                        ),
                      ),
                    ),
                  ],
                );
              },
            ),
    );
  }

  Widget _statCol(String label, String value) {
    return Expanded(
      child: Column(
        children: [
          Text(label, style: GoogleFonts.inter(fontSize: 10.5, fontWeight: FontWeight.w600, color: AppConstants.posTextMedium).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil'])),
          const SizedBox(height: 3),
          Text(value, style: GoogleFonts.inter(fontSize: 12.5, fontWeight: FontWeight.w800, color: AppConstants.posTextDark).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil'])),
        ],
      ),
    );
  }

  Widget _vDivider() {
    return Container(
      width: 1,
      height: 26,
      color: AppConstants.posBorderMedium,
      margin: const EdgeInsets.symmetric(horizontal: 4),
    );
  }

  Widget _actionBtn(
    BuildContext context, {
    required IconData icon,
    required String label,
    required Color color,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 12),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: AppConstants.posBorderMedium),
        ),
        child: Column(
          children: [
            Icon(icon, size: 20, color: color),
            const SizedBox(height: 4),
            Text(label, style: GoogleFonts.inter(fontSize: 11.5, fontWeight: FontWeight.w700, color: AppConstants.posTextDark).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil'])),
          ],
        ),
      ),
    );
  }
}

