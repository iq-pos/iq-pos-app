import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import '../../constants/app_constants.dart';
import '../../screens/terminal_selection_screen.dart';
import '../../services/app_mode_controller.dart';
import '../../services/cash_float_service.dart';
import '../../services/session.dart';
import '../../services/terminal_service.dart';
import 'open_shift_dialog.dart';

/// Informational modal displayed on Terminal Selection when selecting a Subterminal
/// before an active Cash Register shift has been opened on the Primary Terminal.
class RegisterClosedDialog extends StatelessWidget {
  final String? customMessage;

  const RegisterClosedDialog({super.key, this.customMessage});

  static const String setupRequiredMessage =
      'Please set up the Cash Register before proceeding.';

  /// Displays the informational register closed dialog on Terminal Selection.
  static Future<void> show(BuildContext context, {String? customMessage}) {
    return showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => RegisterClosedDialog(customMessage: customMessage),
    );
  }

  /// Displays the in-app Cash Register validation popup with `Close` and `Open Register` actions.
  static Future<void> showSetupPrompt(BuildContext context) {
    return showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => const CashRegisterSetupDialog(),
    );
  }

  /// Tears down the active terminal selection/session (keeping auth intact) and
  /// navigates to Terminal Selection (`/terminal`) where the Primary Terminal can
  /// be selected and the Cash Register opened.
  static Future<void> navigateToTerminalSelection(BuildContext context) async {
    final navigator = Navigator.of(context, rootNavigator: true);
    final app = context.findAncestorWidgetOfExactType<MaterialApp>();
    final hasTerminalRoute = app?.routes?.containsKey('/terminal') ?? false;
    await leaveTerminalSession();
    if (hasTerminalRoute) {
      navigator.pushNamedAndRemoveUntil('/terminal', (route) => false);
    } else {
      navigator.pushAndRemoveUntil(
        MaterialPageRoute<void>(
          builder: (_) => const TerminalSelectionScreen(),
          settings: const RouteSettings(name: '/terminal'),
        ),
        (route) => false,
      );
    }
  }

  /// In Offline Mode, checks the Cash Register Open/Closed status directly from
  /// local SQLite (`cash_shifts_local`) without making any API call. Shows
  /// [CashRegisterSetupDialog] and returns `false` when closed.
  ///
  /// In Online Mode, returns `true` so existing API-based validation runs unchanged.
  static Future<bool> checkOfflineRegisterFromSqlite(
    BuildContext context,
  ) async {
    if (!AppModeController.instance.isOfflineMode) return true;
    final isOpen =
        await CashFloatService.instance.validateOfflineCashRegisterFromSqlite();
    if (!isOpen) {
      if (context.mounted) {
        await showSetupPrompt(context);
      }
      return false;
    }
    return true;
  }

  /// Guards in-app POS order, payment, and refund actions when no Cash Register shift is open.
  ///
  /// Returns `true` when [CashFloatService.isOpen.value] is true.
  /// When closed, blocks the transaction (for both Cash and non-cash methods),
  /// displays [CashRegisterSetupDialog], and returns `false`.
  static bool checkCanTransact({
    required BuildContext context,
    String paymentMethod = 'Cash',
  }) {
    final isOpen = CashFloatService.instance.isOpen.value;

    if (!isOpen) {
      showSetupPrompt(context);
      return false;
    }

    return true;
  }

  /// Handles a backend `{ "register_closed": true }` error payload on POS terminals.
  ///
  /// Syncs local register state (`isOpen = false`, `currentShift = null`), then
  /// displays [CashRegisterSetupDialog] directing the operator to Terminal Selection
  /// (`Open Register`) rather than opening a shift inline from the POS screen.
  static Future<void> handleRegisterClosedResponse(
    BuildContext context, {
    String? customMessage,
  }) {
    CashFloatService.instance.isOpen.value = false;
    CashFloatService.instance.currentShift.value = null;
    return showSetupPrompt(context);
  }

  @override
  Widget build(BuildContext context) {
    const defaultMsg =
        'Cash Register is not opened for today. Please open the Cash Register '
        'from the Primary Terminal before proceeding with cash sales.';

    return PopScope(
      canPop: false,
      child: AlertDialog(
        backgroundColor: Colors.white,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      titlePadding: const EdgeInsets.fromLTRB(24, 24, 24, 12),
      contentPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 8),
      actionsPadding: const EdgeInsets.fromLTRB(24, 16, 24, 20),
      title: Row(
        children: [
          Container(
            width: 44,
            height: 44,
            decoration: BoxDecoration(
              color: const Color(0xFFFEF3C7),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: const Color(0xFFFDE68A)),
            ),
            child: const Icon(
              Icons.lock_outline_rounded,
              color: Color(0xFFD97706),
              size: 24,
            ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Cash Register Closed',
                  style: GoogleFonts.inter(
                    fontWeight: FontWeight.w700,
                    fontSize: 16.5,
                    color: AppConstants.posTextDark,
                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                ),
                const SizedBox(height: 2),
                Text(
                  'Action required on Primary Terminal',
                  style: GoogleFonts.inter(
                    fontSize: 12,
                    color: AppConstants.posTextLight,
                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                ),
              ],
            ),
          ),
        ],
      ),
      content: SizedBox(
        width: 380,
        child: Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: const Color(0xFFF9FAFB),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: const Color(0xFFE5E7EB)),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Icon(
                Icons.info_outline_rounded,
                color: Color(0xFFB45309),
                size: 20,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  customMessage ?? defaultMsg,
                  style: GoogleFonts.inter(
                    fontSize: 13,
                    color: AppConstants.posTextDark,
                    height: 1.45,
                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                ),
              ),
            ],
          ),
        ),
      ),
      actions: [
        ElevatedButton(
          onPressed: () => Navigator.pop(context),
          style: ElevatedButton.styleFrom(
            backgroundColor: AppConstants.posGreen,
            foregroundColor: Colors.white,
            elevation: 0,
            padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 12),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(10),
            ),
          ),
          child: Text(
            'Understood',
            style: GoogleFonts.inter(
              fontWeight: FontWeight.w600,
              fontSize: 13.5,
            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
          ),
        ),
      ],
      ),
    );
  }
}

/// Validation popup shown inside the POS when the Cash Register is closed.
///
/// Provides:
/// - `Close`: Dismisses the dialog and keeps the operator on the current screen.
/// - `Open Register`: Returns to the Terminal Selection page (`/terminal`) so the
///   operator can select the Primary Terminal and open the Cash Register.
class CashRegisterSetupDialog extends StatefulWidget {
  const CashRegisterSetupDialog({super.key});

  @override
  State<CashRegisterSetupDialog> createState() =>
      _CashRegisterSetupDialogState();
}

class _CashRegisterSetupDialogState extends State<CashRegisterSetupDialog> {
  bool _isNavigating = false;

  Future<void> _onOpenRegister() async {
    if (_isNavigating) return;
    setState(() => _isNavigating = true);
    try {
      // In Offline Mode on a Primary terminal, keep the saved terminal bound
      // and open the offline register directly rather than kicking the cashier
      // back to Select Your Terminal.
      if (AppModeController.instance.isOfflineMode &&
          TerminalService.instance.current?.isPrimary == true) {
        final rootNavigator = Navigator.of(context, rootNavigator: true);
        final hostContext = rootNavigator.context;
        Navigator.of(context).pop();
        await OpenShiftDialog.show(hostContext);
        return;
      }
      await RegisterClosedDialog.navigateToTerminalSelection(context);
    } catch (_) {
      if (mounted) {
        setState(() => _isNavigating = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      child: AlertDialog(
        backgroundColor: Colors.white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
        titlePadding: const EdgeInsets.fromLTRB(24, 24, 24, 12),
        contentPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 8),
        actionsPadding: const EdgeInsets.fromLTRB(24, 16, 24, 20),
        title: Row(
          children: [
            Container(
              width: 44,
              height: 44,
              decoration: BoxDecoration(
                color: const Color(0xFFFEF3C7),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: const Color(0xFFFDE68A)),
              ),
              child: const Icon(
                Icons.point_of_sale_rounded,
                color: Color(0xFFD97706),
                size: 24,
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Cash Register Closed',
                    style: GoogleFonts.inter(
                      fontWeight: FontWeight.w700,
                      fontSize: 16.5,
                      color: AppConstants.posTextDark,
                    ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    'Setup required on Primary Terminal',
                    style: GoogleFonts.inter(
                      fontSize: 12,
                      color: AppConstants.posTextLight,
                    ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                  ),
                ],
              ),
            ),
          ],
        ),
        content: SizedBox(
          width: 380,
          child: Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: const Color(0xFFF9FAFB),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: const Color(0xFFE5E7EB)),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Icon(
                  Icons.info_outline_rounded,
                  color: Color(0xFFB45309),
                  size: 20,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    RegisterClosedDialog.setupRequiredMessage,
                    style: GoogleFonts.inter(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w500,
                      color: AppConstants.posTextDark,
                      height: 1.45,
                    ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                  ),
                ),
              ],
            ),
          ),
        ),
        actions: [
          OutlinedButton(
            onPressed: _isNavigating ? null : () => Navigator.of(context).pop(),
            style: OutlinedButton.styleFrom(
              foregroundColor: AppConstants.posTextDark,
              side: const BorderSide(color: AppConstants.posBorderMedium),
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(10),
              ),
            ),
            child: Text(
              'Close',
              style: GoogleFonts.inter(
                fontWeight: FontWeight.w600,
                fontSize: 13.5,
              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
            ),
          ),
          ElevatedButton(
            onPressed: _isNavigating ? null : _onOpenRegister,
            style: ElevatedButton.styleFrom(
              backgroundColor: AppConstants.posGreen,
              foregroundColor: Colors.white,
              elevation: 0,
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(10),
              ),
            ),
            child: _isNavigating
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(
                      color: Colors.white,
                      strokeWidth: 2,
                    ),
                  )
                : Text(
                    'Open Register',
                    style: GoogleFonts.inter(
                      fontWeight: FontWeight.w600,
                      fontSize: 13.5,
                    ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                  ),
          ),
        ],
      ),
    );
  }
}

