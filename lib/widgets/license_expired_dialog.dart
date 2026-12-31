import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../constants/app_constants.dart';
import '../services/auth_service.dart';

/// The wall a lapsed license puts in front of a login.
///
/// Two audiences, one screen. The Admin owns the license and gets the button
/// that files a renewal request; everyone else gets the same explanation with no
/// button, because only the Admin may ask — a cashier hitting "renew" would
/// create a second request for a business they do not own.
///
/// Which of the two a viewer sees is decided by the server: it only issues a
/// [renewalToken] to the Admin, and the endpoint refuses anything else.
class LicenseExpiredDialog extends StatefulWidget {
  const LicenseExpiredDialog({
    super.key,
    required this.customerId,
    required this.expirationDate,
    required this.canRenew,
    this.businessName,
    this.renewalToken,
    this.renewalStatus = 'None',
  });

  final String? customerId;
  final String? expirationDate;
  final bool canRenew;
  final String? businessName;
  final String? renewalToken;

  /// `None` / `Pending` / `Approved` / `Rejected` as MySQL last recorded it.
  /// A `Pending` request is shown as already sent rather than offered again.
  final String renewalStatus;

  static Future<void> show(
    BuildContext context, {
    required Map<String, dynamic> response,
  }) {
    return showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => LicenseExpiredDialog(
        customerId: response['customer_id']?.toString(),
        expirationDate: response['expiration_date']?.toString(),
        businessName: response['business_name']?.toString(),
        canRenew: response['can_renew'] == true,
        renewalToken: response['renewal_token']?.toString(),
        renewalStatus: response['renewal_status']?.toString() ?? 'None',
      ),
    );
  }

  @override
  State<LicenseExpiredDialog> createState() => _LicenseExpiredDialogState();
}

class _LicenseExpiredDialogState extends State<LicenseExpiredDialog> {
  bool _sending = false;
  String? _error;

  /// Set once the request is in — either because this dialog just sent it or
  /// because the server said one was already outstanding.
  late bool _requestSent = widget.renewalStatus == 'Pending';

  Future<void> _requestRenewal() async {
    final token = widget.renewalToken;
    if (token == null || token.isEmpty) {
      setState(() {
        _error = 'Please sign in with your Admin account credentials to request a renewal.';
      });
      return;
    }

    setState(() {
      _sending = true;
      _error = null;
    });

    final result = await AuthService.instance.renewLicense(renewalToken: token);

    if (!mounted) return;
    setState(() {
      _sending = false;
      if (result['success'] == true) {
        _requestSent = true;
      } else {
        _error = result['message'] as String? ?? 'Could not send the request.';
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: Colors.transparent,
      insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 32),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 460),
        child: Container(
          decoration: BoxDecoration(
            color: AppConstants.posSurface,
            borderRadius: BorderRadius.circular(22),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.18),
                blurRadius: 34,
                offset: const Offset(0, 14),
              ),
            ],
          ),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                _header(),
                Padding(
                  padding: const EdgeInsets.fromLTRB(24, 20, 24, 24),
                  child: _requestSent ? _sentBody() : _expiredBody(),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _header() {
    final sent = _requestSent;
    final colors = sent
        ? const [Color(0xFF2A8328), AppConstants.posGreen]
        : const [Color(0xFFB91C1C), AppConstants.posRed];

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(24, 28, 24, 24),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: colors,
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: const BorderRadius.vertical(top: Radius.circular(22)),
      ),
      child: Column(
        children: [
          Container(
            width: 62,
            height: 62,
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.18),
              shape: BoxShape.circle,
              border: Border.all(color: Colors.white.withValues(alpha: 0.35)),
            ),
            child: Icon(
              sent
                  ? Icons.mark_email_read_rounded
                  : Icons.gpp_maybe_rounded,
              color: Colors.white,
              size: 32,
            ),
          ),
          const SizedBox(height: 14),
          Text(
            sent ? 'Renewal Request Sent' : 'License Expired',
            textAlign: TextAlign.center,
            style: GoogleFonts.inter(
              fontSize: 21,
              fontWeight: FontWeight.w800,
              color: Colors.white,
              letterSpacing: -0.3,
            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
          ),
          if (widget.businessName != null &&
              widget.businessName!.isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(
              widget.businessName!,
              textAlign: TextAlign.center,
              style: GoogleFonts.inter(
                fontSize: 13,
                color: Colors.white.withValues(alpha: 0.85),
              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
            ),
          ],
        ],
      ),
    );
  }

  // ── Expired, not yet requested ──

  Widget _expiredBody() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          widget.canRenew
              ? 'Your POS license has expired. Send a renewal request to the '
                  'administrator to continue.'
              : 'This business\'s POS license has expired. Please sign in with your '
                  'Admin account to request a renewal.',
          textAlign: TextAlign.center,
          style: GoogleFonts.inter(
            fontSize: 13.5,
            height: 1.5,
            color: AppConstants.posTextMedium,
          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
        ),
        const SizedBox(height: 18),
        _detailPanel(),
        if (_error != null) ...[
          const SizedBox(height: 16),
          _errorBanner(_error!),
        ],
        const SizedBox(height: 22),
        if (widget.canRenew) ...[
          _primaryAction(
            label: 'Renew License',
            icon: Icons.autorenew_rounded,
            color: AppConstants.posGreen,
            busy: _sending,
            onPressed: _requestRenewal,
          ),
          const SizedBox(height: 10),
        ],
        _closeButton(widget.canRenew ? 'Cancel' : 'Close'),
      ],
    );
  }

  // ── Request filed ──

  Widget _sentBody() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'Renewal request sent successfully.\nPlease wait for admin approval.',
          textAlign: TextAlign.center,
          style: GoogleFonts.inter(
            fontSize: 13.5,
            height: 1.5,
            color: AppConstants.posTextMedium,
          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
        ),
        const SizedBox(height: 18),
        _detailPanel(),
        const SizedBox(height: 14),
        Container(
          padding: const EdgeInsets.all(13),
          decoration: BoxDecoration(
            color: AppConstants.posGreenLight,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: AppConstants.posGreenBorder),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Icon(Icons.info_outline_rounded,
                  size: 16, color: AppConstants.posGreenDark),
              const SizedBox(width: 9),
              Expanded(
                child: Text(
                  'Once the administrator approves the new expiry date, simply '
                  'sign in again — the POS picks it up automatically.',
                  style: GoogleFonts.inter(
                    fontSize: 12,
                    height: 1.45,
                    fontWeight: FontWeight.w500,
                    color: AppConstants.posGreenDark,
                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 22),
        _closeButton('Done'),
      ],
    );
  }

  // ── Pieces ──

  /// Customer ID first: it is what the customer has to quote to the
  /// administrator, and it is the one value that never changes.
  Widget _detailPanel() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      decoration: BoxDecoration(
        color: AppConstants.posBackground,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppConstants.posBorderMedium),
      ),
      child: Column(
        children: [
          _detailRow(
            Icons.badge_outlined,
            'Customer ID',
            widget.customerId ?? '—',
            emphasise: true,
          ),
          const Divider(height: 20, color: AppConstants.posBorderMedium),
          _detailRow(
            Icons.event_busy_outlined,
            'Expired On',
            _formatDate(widget.expirationDate),
          ),
        ],
      ),
    );
  }

  Widget _detailRow(
    IconData icon,
    String label,
    String value, {
    bool emphasise = false,
  }) {
    return Row(
      children: [
        Icon(icon, size: 17, color: AppConstants.posTextLight),
        const SizedBox(width: 10),
        Text(
          label,
          style: GoogleFonts.inter(
            fontSize: 12.5,
            fontWeight: FontWeight.w600,
            color: AppConstants.posTextMedium,
          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
        ),
        const Spacer(),
        Text(
          value,
          style: GoogleFonts.inter(
            fontSize: emphasise ? 15 : 13,
            fontWeight: emphasise ? FontWeight.w800 : FontWeight.w700,
            color: emphasise
                ? AppConstants.posTextDark
                : AppConstants.posTextDark,
            letterSpacing: emphasise ? 0.4 : 0,
          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
        ),
      ],
    );
  }

  Widget _primaryAction({
    required String label,
    required IconData icon,
    required Color color,
    required bool busy,
    required VoidCallback onPressed,
  }) {
    return SizedBox(
      height: 50,
      child: ElevatedButton(
        onPressed: busy ? null : onPressed,
        style: ElevatedButton.styleFrom(
          backgroundColor: color,
          disabledBackgroundColor: color.withValues(alpha: 0.6),
          foregroundColor: Colors.white,
          elevation: 0,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(13),
          ),
        ),
        child: busy
            ? const SizedBox(
                width: 20,
                height: 20,
                child: CircularProgressIndicator(
                  strokeWidth: 2.2,
                  color: Colors.white,
                ),
              )
            : Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(icon, size: 19),
                  const SizedBox(width: 9),
                  Text(
                    label,
                    style: GoogleFonts.inter(
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                    ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                  ),
                ],
              ),
      ),
    );
  }

  Widget _closeButton(String label) {
    return SizedBox(
      height: 46,
      child: TextButton(
        onPressed: () => Navigator.of(context).pop(),
        style: TextButton.styleFrom(
          foregroundColor: AppConstants.posTextMedium,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(13),
          ),
        ),
        child: Text(
          label,
          style: GoogleFonts.inter(fontSize: 14, fontWeight: FontWeight.w600).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
        ),
      ),
    );
  }

  Widget _errorBanner(String message) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 11),
      decoration: BoxDecoration(
        color: AppConstants.posRedLight,
        borderRadius: BorderRadius.circular(11),
        border: Border.all(color: AppConstants.posRed.withValues(alpha: 0.3)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Icon(Icons.error_outline_rounded,
              size: 16, color: AppConstants.posRed),
          const SizedBox(width: 9),
          Expanded(
            child: Text(
              message,
              style: GoogleFonts.inter(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: AppConstants.posRed,
              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
            ),
          ),
        ],
      ),
    );
  }

  /// `2027-12-31` reads as `31-12-2027`, the form the licensing paperwork uses.
  static String _formatDate(String? iso) {
    if (iso == null || iso.isEmpty) return '—';
    final match = RegExp(r'^(\d{4})-(\d{2})-(\d{2})').firstMatch(iso);
    if (match == null) return iso;
    return '${match.group(3)}-${match.group(2)}-${match.group(1)}';
  }
}
