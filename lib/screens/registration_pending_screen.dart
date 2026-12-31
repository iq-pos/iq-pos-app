import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';

import '../constants/app_constants.dart';
import '../services/auth_service.dart';
import '../widgets/api_error_toaster.dart';

/// Where a submitted registration waits.
///
/// Registration does not create an account, so there is nothing to sign in to
/// yet and dropping the customer back at the login form would just invite a
/// failed attempt. This screen holds the one thing they need to keep — the
/// Customer ID — and lets them re-check the decision without guessing.
class RegistrationPendingScreen extends StatefulWidget {
  const RegistrationPendingScreen({
    super.key,
    required this.customerId,
    this.businessName,
    this.initialStatus = 'Pending',
  });

  final String customerId;
  final String? businessName;

  /// What the caller already knows — a rejected login arrives here with
  /// `Rejected` rather than showing a hopeful "awaiting approval" first.
  final String initialStatus;

  @override
  State<RegistrationPendingScreen> createState() =>
      _RegistrationPendingScreenState();
}

class _RegistrationPendingScreenState extends State<RegistrationPendingScreen> {
  late String _status = widget.initialStatus;
  String? _expirationDate;
  bool _checking = false;
  String? _error;

  Future<void> _checkStatus() async {
    setState(() {
      _checking = true;
      _error = null;
    });

    final result =
        await AuthService.instance.registrationStatus(widget.customerId);

    if (!mounted) return;
    final isStandard = result['success'] != true &&
        ApiErrorToaster.showIfStandardFailure(context, result: result);

    setState(() {
      _checking = false;
      if (result['success'] == true) {
        final registration = result['registration'] as Map<String, dynamic>;
        _status = registration['status']?.toString() ?? 'Pending';
        _expirationDate = registration['expiration_date']?.toString();
      } else {
        _error = isStandard
            ? null
            : (result['message'] as String? ?? 'Could not check the status.');
      }
    });
  }

  Future<void> _copyCustomerId() async {
    await Clipboard.setData(ClipboardData(text: widget.customerId));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        backgroundColor: AppConstants.posTextDark,
        behavior: SnackBarBehavior.floating,
        margin: const EdgeInsets.all(16),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        duration: const Duration(seconds: 2),
        content: Text(
          'Customer ID copied',
          style: GoogleFonts.inter(fontWeight: FontWeight.w600).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
        ),
      ),
    );
  }

  bool get _accepted => _status == 'Accepted';
  bool get _rejected => _status == 'Rejected';

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppConstants.posBackground,
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 32),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 460),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _statusIcon(),
                  const SizedBox(height: 22),
                  Text(
                    _title,
                    textAlign: TextAlign.center,
                    style: GoogleFonts.inter(
                      fontSize: 26,
                      fontWeight: FontWeight.w800,
                      color: AppConstants.posTextDark,
                      letterSpacing: -0.5,
                    ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    _subtitle,
                    textAlign: TextAlign.center,
                    style: GoogleFonts.inter(
                      fontSize: 14,
                      height: 1.5,
                      color: AppConstants.posTextMedium,
                    ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                  ),
                  const SizedBox(height: 26),
                  _customerIdCard(),
                  const SizedBox(height: 16),
                  _detailsCard(),
                  if (_error != null) ...[
                    const SizedBox(height: 16),
                    _errorBanner(_error!),
                  ],
                  const SizedBox(height: 24),
                  _actions(),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  String get _title {
    if (_accepted) return 'Registration Approved';
    if (_rejected) return 'Registration Rejected';
    return 'Awaiting Approval';
  }

  String get _subtitle {
    if (_accepted) {
      return 'Your business has been approved. Sign in with the username and '
          'password you chose to finish setting up your POS.';
    }
    if (_rejected) {
      return 'Your registration has been rejected. Please contact your IQ '
          'Vision administrator, quoting the Customer ID below.';
    }
    return 'Your registration has been submitted and is waiting for admin '
        'approval. You will be able to sign in as soon as it is approved.';
  }

  Color get _accent {
    if (_accepted) return AppConstants.posGreen;
    if (_rejected) return AppConstants.posRed;
    return AppConstants.posOrange;
  }

  Widget _statusIcon() {
    final icon = _accepted
        ? Icons.verified_rounded
        : _rejected
            ? Icons.cancel_rounded
            : Icons.hourglass_top_rounded;

    return Container(
      width: 78,
      height: 78,
      decoration: BoxDecoration(
        color: _accent,
        borderRadius: BorderRadius.circular(24),
        boxShadow: [
          BoxShadow(
            color: _accent.withValues(alpha: 0.32),
            blurRadius: 24,
            offset: const Offset(0, 10),
          ),
        ],
      ),
      child: Icon(icon, color: Colors.white, size: 38),
    );
  }

  /// The one value worth writing down — big, monospaced-feeling, copyable.
  Widget _customerIdCard() {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 18),
      decoration: BoxDecoration(
        color: AppConstants.posSurface,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: _accent.withValues(alpha: 0.35), width: 1.4),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.04),
            blurRadius: 18,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: Column(
        children: [
          Text(
            'YOUR CUSTOMER ID',
            style: GoogleFonts.inter(
              fontSize: 11,
              fontWeight: FontWeight.w700,
              letterSpacing: 1.2,
              color: AppConstants.posTextLight,
            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
          ),
          const SizedBox(height: 8),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Text(
                widget.customerId,
                style: GoogleFonts.inter(
                  fontSize: 32,
                  fontWeight: FontWeight.w800,
                  color: AppConstants.posTextDark,
                  letterSpacing: 3,
                ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
              ),
              const SizedBox(width: 6),
              IconButton(
                onPressed: _copyCustomerId,
                tooltip: 'Copy',
                visualDensity: VisualDensity.compact,
                icon: const Icon(Icons.copy_rounded,
                    size: 18, color: AppConstants.posTextLight),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            'Keep this — it identifies your business for approvals and renewals.',
            textAlign: TextAlign.center,
            style: GoogleFonts.inter(
              fontSize: 11.5,
              color: AppConstants.posTextMedium,
            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
          ),
        ],
      ),
    );
  }

  Widget _detailsCard() {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 16),
      decoration: BoxDecoration(
        color: AppConstants.posSurface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppConstants.posBorderMedium),
      ),
      child: Column(
        children: [
          if (widget.businessName != null && widget.businessName!.isNotEmpty)
            _row(Icons.storefront_rounded, 'Business', widget.businessName!),
          if (widget.businessName != null && widget.businessName!.isNotEmpty)
            const Divider(height: 20, color: AppConstants.posBorder),
          _row(Icons.flag_rounded, 'Status', _status, valueColor: _accent),
          if (_accepted && _expirationDate != null) ...[
            const Divider(height: 20, color: AppConstants.posBorder),
            _row(
              Icons.event_available_rounded,
              'Valid Until',
              _formatDate(_expirationDate),
            ),
          ],
        ],
      ),
    );
  }

  Widget _row(
    IconData icon,
    String label,
    String value, {
    Color? valueColor,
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
        Flexible(
          child: Text(
            value,
            textAlign: TextAlign.right,
            overflow: TextOverflow.ellipsis,
            style: GoogleFonts.inter(
              fontSize: 13,
              fontWeight: FontWeight.w700,
              color: valueColor ?? AppConstants.posTextDark,
            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
          ),
        ),
      ],
    );
  }

  Widget _actions() {
    return Column(
      children: [
        if (!_rejected)
          SizedBox(
            width: double.infinity,
            height: 50,
            child: ElevatedButton(
              onPressed: _accepted
                  ? () => Navigator.of(context).pushReplacementNamed('/login')
                  : (_checking ? null : _checkStatus),
              style: ElevatedButton.styleFrom(
                backgroundColor: _accent,
                disabledBackgroundColor: _accent.withValues(alpha: 0.6),
                foregroundColor: Colors.white,
                elevation: 0,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(13),
                ),
              ),
              child: _checking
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
                        Icon(
                          _accepted
                              ? Icons.login_rounded
                              : Icons.refresh_rounded,
                          size: 19,
                        ),
                        const SizedBox(width: 9),
                        Text(
                          _accepted ? 'Sign In Now' : 'Check Status',
                          style: GoogleFonts.inter(
                            fontSize: 15,
                            fontWeight: FontWeight.w700,
                          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                        ),
                      ],
                    ),
            ),
          ),
        const SizedBox(height: 10),
        SizedBox(
          width: double.infinity,
          height: 46,
          child: TextButton(
            onPressed: () =>
                Navigator.of(context).pushReplacementNamed('/login'),
            style: TextButton.styleFrom(
              foregroundColor: AppConstants.posTextMedium,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(13),
              ),
            ),
            child: Text(
              'Back to Sign In',
              style: GoogleFonts.inter(
                fontSize: 14,
                fontWeight: FontWeight.w600,
              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
            ),
          ),
        ),
      ],
    );
  }

  Widget _errorBanner(String message) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: AppConstants.posRedLight,
        borderRadius: BorderRadius.circular(11),
        border: Border.all(color: AppConstants.posRed.withValues(alpha: 0.3)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Icon(Icons.error_outline_rounded,
              size: 17, color: AppConstants.posRed),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              message,
              style: GoogleFonts.inter(
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
                color: AppConstants.posRed,
              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
            ),
          ),
        ],
      ),
    );
  }

  static String _formatDate(String? iso) {
    if (iso == null || iso.isEmpty) return '—';
    final match = RegExp(r'^(\d{4})-(\d{2})-(\d{2})').firstMatch(iso);
    if (match == null) return iso;
    return '${match.group(3)}-${match.group(2)}-${match.group(1)}';
  }
}
