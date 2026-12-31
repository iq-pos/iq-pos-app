import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../constants/app_constants.dart';

/// Popup displayed whenever another physical device is already paired with the
/// selected terminal.
///
/// Returns `true` when the user clicks **Pair This Device** (confirming
/// replacement), or `false` / `null` when the user clicks
/// **Choose Another Terminal**.
class TerminalPairingDialog extends StatelessWidget {
  final String terminalName;
  final String existingDeviceName;
  final String? currentDeviceName;

  const TerminalPairingDialog({
    super.key,
    required this.terminalName,
    required this.existingDeviceName,
    this.currentDeviceName,
  });

  static Future<bool> show(
    BuildContext context, {
    required String terminalName,
    required String existingDeviceName,
    String? currentDeviceName,
  }) async {
    final result = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      barrierColor: Colors.black.withValues(alpha: 0.52),
      builder: (_) => TerminalPairingDialog(
        terminalName: terminalName,
        existingDeviceName: existingDeviceName,
        currentDeviceName: currentDeviceName,
      ),
    );
    return result == true;
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: Colors.white,
      surfaceTintColor: Colors.white,
      insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 460),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(
              padding: const EdgeInsets.fromLTRB(22, 20, 22, 18),
              decoration: const BoxDecoration(
                color: Color(0xFFFFFBEB),
                borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
                border: Border(
                  bottom: BorderSide(color: Color(0xFFFDE68A), width: 1),
                ),
              ),
              child: Row(
                children: [
                  Container(
                    width: 44,
                    height: 44,
                    decoration: BoxDecoration(
                      color: const Color(0xFFFEF3C7),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: const Color(0xFFFCD34D)),
                    ),
                    child: const Icon(
                      Icons.phonelink_lock_rounded,
                      color: Color(0xFFB45309),
                      size: 24,
                    ),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Terminal Already Paired',
                          style: GoogleFonts.inter(
                            fontSize: 17,
                            fontWeight: FontWeight.w800,
                            color: AppConstants.posTextDark,
                          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          terminalName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: GoogleFonts.inter(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            color: const Color(0xFF92400E),
                          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(22, 20, 22, 20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'This terminal is currently registered to another device. Replace the existing pairing to use this device?',
                    style: GoogleFonts.inter(
                      fontSize: 13.5,
                      height: 1.45,
                      color: AppConstants.posTextMedium,
                    ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                  ),
                  const SizedBox(height: 14),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: const Color(0xFFF8FAFC),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: AppConstants.posBorderMedium),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            const Icon(
                              Icons.devices_other_rounded,
                              size: 16,
                              color: Color(0xFFB45309),
                            ),
                            const SizedBox(width: 8),
                            Text(
                              'Currently Paired Device',
                              style: GoogleFonts.inter(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w700,
                                color: AppConstants.posTextMedium,
                              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                            ),
                          ],
                        ),
                        const SizedBox(height: 4),
                        Text(
                          existingDeviceName,
                          style: GoogleFonts.inter(
                            fontSize: 14.5,
                            fontWeight: FontWeight.w700,
                            color: AppConstants.posTextDark,
                          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                        ),
                        if (currentDeviceName != null &&
                            currentDeviceName!.trim().isNotEmpty) ...[
                          const Divider(height: 18),
                          Text(
                            'This Device',
                            style: GoogleFonts.inter(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w700,
                              color: AppConstants.posTextMedium,
                            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                          ),
                          const SizedBox(height: 3),
                          Text(
                            currentDeviceName!,
                            style: GoogleFonts.inter(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w600,
                              color: AppConstants.posGreenDark,
                            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
            ),
            Container(
              padding: const EdgeInsets.fromLTRB(22, 14, 22, 20),
              decoration: const BoxDecoration(
                color: Colors.white,
                borderRadius:
                    BorderRadius.vertical(bottom: Radius.circular(18)),
                border: Border(
                  top: BorderSide(color: AppConstants.posBorder, width: 1),
                ),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: SizedBox(
                      height: 44,
                      child: OutlinedButton(
                        key: const Key('choose_another_terminal_btn'),
                        onPressed: () => Navigator.of(context).pop(false),
                        style: OutlinedButton.styleFrom(
                          foregroundColor: AppConstants.posTextDark,
                          side: const BorderSide(
                            color: AppConstants.posBorderMedium,
                          ),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(10),
                          ),
                        ),
                        child: Text(
                          'Choose Another Terminal',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: GoogleFonts.inter(
                            fontWeight: FontWeight.w600,
                            fontSize: 13,
                          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: SizedBox(
                      height: 44,
                      child: ElevatedButton(
                        key: const Key('pair_this_device_btn'),
                        onPressed: () => Navigator.of(context).pop(true),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: AppConstants.posGreen,
                          foregroundColor: Colors.white,
                          elevation: 0,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(10),
                          ),
                        ),
                        child: Text(
                          'Pair This Device',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: GoogleFonts.inter(
                            fontWeight: FontWeight.w700,
                            fontSize: 13,
                          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Informational modal blocking login for Pending or Rejected terminals.
class TerminalApprovalBlockedDialog extends StatelessWidget {
  final String terminalName;
  final bool isRejected;
  final String? message;

  const TerminalApprovalBlockedDialog({
    super.key,
    required this.terminalName,
    required this.isRejected,
    this.message,
  });

  static Future<void> show(
    BuildContext context, {
    required String terminalName,
    required bool isRejected,
    String? message,
  }) {
    return showDialog<void>(
      context: context,
      barrierDismissible: true,
      barrierColor: Colors.black.withValues(alpha: 0.5),
      builder: (_) => TerminalApprovalBlockedDialog(
        terminalName: terminalName,
        isRejected: isRejected,
        message: message,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final bg = isRejected ? AppConstants.posRedLight : const Color(0xFFFFFBEB);
    final border =
        isRejected ? const Color(0xFFFECACA) : const Color(0xFFFDE68A);
    final badge =
        isRejected ? const Color(0xFFFEE2E2) : const Color(0xFFFEF3C7);
    final accent = isRejected ? AppConstants.posRed : const Color(0xFFB45309);
    final title = isRejected
        ? 'Terminal Rejected'
        : 'Terminal Pending Approval';
    final defaultMsg = isRejected
        ? 'This terminal registration has been rejected by Super Admin and cannot log in, including in Offline Mode.'
        : 'This terminal is awaiting Super Admin approval before it can be used to log in, including in Offline Mode.';

    return Dialog(
      backgroundColor: Colors.white,
      surfaceTintColor: Colors.white,
      insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 440),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(
              padding: const EdgeInsets.fromLTRB(22, 20, 22, 18),
              decoration: BoxDecoration(
                color: bg,
                borderRadius:
                    const BorderRadius.vertical(top: Radius.circular(18)),
                border: Border(bottom: BorderSide(color: border, width: 1)),
              ),
              child: Row(
                children: [
                  Container(
                    width: 44,
                    height: 44,
                    decoration: BoxDecoration(
                      color: badge,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: border),
                    ),
                    child: Icon(
                      isRejected
                          ? Icons.block_rounded
                          : Icons.hourglass_top_rounded,
                      color: accent,
                      size: 24,
                    ),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          title,
                          style: GoogleFonts.inter(
                            fontSize: 17,
                            fontWeight: FontWeight.w800,
                            color: AppConstants.posTextDark,
                          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          terminalName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: GoogleFonts.inter(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            color: accent,
                          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(22, 18, 22, 20),
              child: Text(
                (message != null && message!.trim().isNotEmpty)
                    ? message!
                    : defaultMsg,
                style: GoogleFonts.inter(
                  fontSize: 13.5,
                  height: 1.45,
                  color: AppConstants.posTextDark,
                ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
              ),
            ),
            Container(
              padding: const EdgeInsets.fromLTRB(22, 12, 22, 18),
              decoration: const BoxDecoration(
                color: Colors.white,
                borderRadius:
                    BorderRadius.vertical(bottom: Radius.circular(18)),
                border: Border(
                  top: BorderSide(color: AppConstants.posBorder, width: 1),
                ),
              ),
              child: Align(
                alignment: Alignment.centerRight,
                child: SizedBox(
                  height: 42,
                  child: ElevatedButton(
                    onPressed: () => Navigator.of(context).pop(),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppConstants.posTextDark,
                      foregroundColor: Colors.white,
                      elevation: 0,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10),
                      ),
                    ),
                    child: Text(
                      'OK',
                      style: GoogleFonts.inter(
                        fontWeight: FontWeight.w700,
                        fontSize: 13,
                      ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
