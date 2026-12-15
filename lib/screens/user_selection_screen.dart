import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../constants/app_constants.dart';
import '../data/user_sqlite.dart';
import '../services/app_mode_controller.dart';
import '../services/auth_service.dart';
import '../services/session.dart';
import '../widgets/api_error_toaster.dart';
import '../widgets/license_expired_dialog.dart';

/// Displays previously authenticated users saved locally in SQLite so
/// returning operators can switch accounts or launch directly into session
/// validation and Terminal Selection without re-entering credentials.
class UserSelectionScreen extends StatefulWidget {
  const UserSelectionScreen({super.key});

  @override
  State<UserSelectionScreen> createState() => _UserSelectionScreenState();
}

class _UserSelectionScreenState extends State<UserSelectionScreen> {
  List<StoredUserRecord> _users = [];
  bool _isLoading = true;
  int? _validatingUserId;

  @override
  void initState() {
    super.initState();
    _loadUsers();
  }

  Future<void> _loadUsers() async {
    setState(() => _isLoading = true);
    final users = await UserSqlite.instance.getAllUsers();
    if (!mounted) return;
    setState(() {
      _users = users;
      _isLoading = false;
    });
  }

  Future<void> _selectUser(StoredUserRecord record) async {
    if (_validatingUserId != null) return;
    setState(() => _validatingUserId = record.user.id);

    if (AppModeController.instance.isOfflineMode) {
      await _selectUserOffline(record);
      return;
    }

    final result = await AuthService.instance.validateStoredUser(record);
    if (!mounted) return;

    if (result.isValid && result.user != null && result.token != null) {
      await activateAuthenticatedUser(
        user: result.user!,
        token: result.token!,
        rawUserJson: result.rawUserJson,
      );
      if (!mounted) return;
      Navigator.of(context).pushNamedAndRemoveUntil('/terminal', (_) => false);
      return;
    }

    if (result.credentialsInvalid) {
      // Remove only the user whose credentials are no longer valid.
      await UserSqlite.instance.deleteUserById(record.user.id);
      await signOut();
      if (!mounted) return;
      setState(() => _validatingUserId = null);

      const message =
          'Your password has been changed in the Admin Panel. Please sign in again.';
      Navigator.of(context).pushNamedAndRemoveUntil(
        '/login',
        (_) => false,
        arguments: {
          'noticeMessage': result.message.isNotEmpty ? result.message : message,
          'initialIdentifier': record.user.username.isNotEmpty
              ? record.user.username
              : record.user.email,
        },
      );
      return;
    }

    setState(() => _validatingUserId = null);

    if (result.isLicenseExpired) {
      await LicenseExpiredDialog.show(
        context,
        response: result.responsePayload ??
            {
              'expiration_date': record.user.expirationDate,
              'business_name': record.user.companyName,
              'customer_id': record.user.customerId,
              'can_renew': record.user.isAdmin,
              'renewal_status': record.renewalStatus,
            },
      );
      return;
    }

    if (result.isNetworkError ||
        ApiErrorToaster.showIfStandardFailure(
          context,
          message: result.message,
        )) {
      ApiErrorToaster.show(context, isOffline: true);
      return;
    }

    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(
            result.message,
            style: GoogleFonts.inter(fontWeight: FontWeight.w600),
          ),
          backgroundColor: AppConstants.posRed,
        ),
      );
  }

  Future<void> _selectUserOffline(StoredUserRecord record) async {
    // 1. Check local license expiration without network dependency
    final isExpired =
        AuthService.instance.isLicenseExpired(record.user.expirationDate);
    if (isExpired) {
      if (!mounted) return;
      setState(() => _validatingUserId = null);
      await LicenseExpiredDialog.show(
        context,
        response: {
          'expiration_date': record.user.expirationDate,
          'business_name': record.user.companyName,
          'customer_id': record.user.customerId,
          'can_renew': record.user.isAdmin,
          'renewal_status': record.renewalStatus,
        },
      );
      return;
    }

    // 2. If switching to a different user that has a local salted password hash,
    // verify the password offline against SQLite.
    final activeUserId = AuthService.instance.activeUserNotifier.value?.id;
    final hasOfflineHash = record.offlineCredentialHash != null &&
        record.offlineCredentialHash!.isNotEmpty;
    if (hasOfflineHash && activeUserId != record.user.id) {
      final verified = await _promptOfflinePasswordDialog(record);
      if (!mounted) return;
      if (!verified) {
        setState(() => _validatingUserId = null);
        return;
      }
    } else if (!hasOfflineHash && record.sessionToken.trim().isEmpty) {
      if (!mounted) return;
      setState(() => _validatingUserId = null);
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text(
              'Connect to the internet once to sign in this user before using Offline Mode.',
              style: GoogleFonts.inter(fontWeight: FontWeight.w600),
            ),
            backgroundColor: AppConstants.posRed,
          ),
        );
      return;
    }

    final tokenToUse = record.sessionToken.isNotEmpty
        ? record.sessionToken
        : 'offline-session-${record.user.id}';

    await activateAuthenticatedUser(
      user: record.user,
      token: tokenToUse,
    );
    if (!mounted) return;
    Navigator.of(context).pushNamedAndRemoveUntil('/terminal', (_) => false);
  }

  Future<bool> _promptOfflinePasswordDialog(StoredUserRecord record) async {
    final ctrl = TextEditingController();
    var errorText = '';
    var obscure = true;

    final verified = await showDialog<bool>(
      context: context,
      barrierDismissible: true,
      builder: (dialogCtx) {
        return StatefulBuilder(
          builder: (ctx, setDialogState) {
            Future<void> submit() async {
              final ok = await UserSqlite.instance.verifyOfflineCredential(
                record.user.id,
                ctrl.text,
              );
              if (!ctx.mounted) return;
              if (ok) {
                Navigator.of(ctx).pop(true);
              } else {
                setDialogState(() {
                  errorText = 'Incorrect password for ${record.user.username}.';
                });
              }
            }

            return AlertDialog(
              title: Text(
                'Offline Sign In',
                style: GoogleFonts.inter(fontWeight: FontWeight.w700),
              ),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Enter password for ${record.user.username} to continue in Offline Mode.',
                    style: GoogleFonts.inter(fontSize: 13),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: ctrl,
                    obscureText: obscure,
                    autofocus: true,
                    onSubmitted: (_) => submit(),
                    decoration: InputDecoration(
                      labelText: 'Password',
                      errorText: errorText.isEmpty ? null : errorText,
                      border: const OutlineInputBorder(),
                      suffixIcon: IconButton(
                        icon: Icon(
                          obscure ? Icons.visibility_off : Icons.visibility,
                        ),
                        onPressed: () =>
                            setDialogState(() => obscure = !obscure),
                      ),
                    ),
                  ),
                ],
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.of(ctx).pop(false),
                  child: const Text('Cancel'),
                ),
                ElevatedButton(
                  onPressed: submit,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppConstants.posGreen,
                    foregroundColor: Colors.white,
                  ),
                  child: const Text('Unlock'),
                ),
              ],
            );
          },
        );
      },
    );
    ctrl.dispose();
    return verified == true;
  }

  void _openLoginScreen() {
    if (_validatingUserId != null) return;
    Navigator.of(context).pushNamed('/login');
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFF6FAF7),
      body: Stack(
        children: [
          const Positioned.fill(
            child: IgnorePointer(
              child: CustomPaint(
                painter: _UserSelectionBackgroundPainter(),
              ),
            ),
          ),
          SafeArea(
            child: Column(
              children: [
                _buildFixedHeader(context),
                Expanded(child: _buildScrollableUserList(context)),
                _buildFixedSignInFooter(),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildFixedHeader(BuildContext context) {
    final compact = MediaQuery.sizeOf(context).height < 640;
    return Padding(
      padding: EdgeInsets.fromLTRB(24, compact ? 16 : 28, 24, compact ? 10 : 16),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: compact ? 58 : 68,
            height: compact ? 58 : 68,
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(18),
              border: Border.all(
                color: AppConstants.posGreen.withValues(alpha: 0.45),
                width: 1.4,
              ),
              boxShadow: [
                BoxShadow(
                  color: AppConstants.posGreen.withValues(alpha: 0.20),
                  blurRadius: 18,
                  offset: const Offset(0, 6),
                ),
              ],
            ),
            clipBehavior: Clip.antiAlias,
            child: Image.asset(
              'assets/images/iq_logo_transparent_corners.png',
              fit: BoxFit.contain,
            ),
          ),
          SizedBox(height: compact ? 12 : 18),
          Text(
            'Select User',
            style: GoogleFonts.inter(
              fontSize: compact ? 24 : 29,
              fontWeight: FontWeight.w800,
              color: const Color(0xFF111827),
              letterSpacing: -0.6,
            ),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 6),
          Text(
            'Choose your account to verify access and continue',
            style: GoogleFonts.inter(
              fontSize: 14.5,
              color: const Color(0xFF6B7280),
            ),
            textAlign: TextAlign.center,
          ),
        ],
      ),
    );
  }

  Widget _buildScrollableUserList(BuildContext context) {
    return LayoutBuilder(
      builder: (context, viewportConstraints) {
        return ScrollConfiguration(
          behavior: ScrollConfiguration.of(context).copyWith(scrollbars: false),
          child: SingleChildScrollView(
            key: const Key('user_list_scroll_view'),
            physics: const BouncingScrollPhysics(),
            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 14),
            child: ConstrainedBox(
              constraints: BoxConstraints(
                minHeight: (viewportConstraints.maxHeight - 28)
                    .clamp(0.0, double.infinity),
              ),
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 820),
                  child: _buildBody(),
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildBody() {
    if (_isLoading) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 60),
        child: CircularProgressIndicator(color: AppConstants.posGreen),
      );
    }

    if (_users.isEmpty) {
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 34),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: AppConstants.posBorderMedium),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(
              Icons.person_outline_rounded,
              size: 46,
              color: AppConstants.posTextLight,
            ),
            const SizedBox(height: 12),
            Text(
              'No saved users found',
              style: GoogleFonts.inter(
                fontSize: 17,
                fontWeight: FontWeight.w700,
                color: AppConstants.posTextDark,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              'Sign in below to add your POS account.',
              style: GoogleFonts.inter(
                fontSize: 13.5,
                color: AppConstants.posTextMedium,
              ),
            ),
          ],
        ),
      );
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final wide = constraints.maxWidth >= 620;
        final cardWidth = wide
            ? (constraints.maxWidth - 18) / 2
            : constraints.maxWidth;

        return Wrap(
          spacing: 18,
          runSpacing: 18,
          alignment: WrapAlignment.center,
          children: _users
              .map(
                (record) => SizedBox(
                  width: _users.length == 1 && wide
                      ? (constraints.maxWidth * 0.62).clamp(320.0, 480.0)
                      : cardWidth,
                  child: _buildUserCard(record),
                ),
              )
              .toList(),
        );
      },
    );
  }

  Widget _buildUserCard(StoredUserRecord record) {
    final user = record.user;
    final isValidating = _validatingUserId == user.id;
    final disabled = _validatingUserId != null && !isValidating;
    final isAdmin = user.isAdmin;

    final accentColor =
        isAdmin ? const Color(0xFF16A34A) : const Color(0xFF4F46E5);
    final softBg =
        isAdmin ? const Color(0xFFEBF9EE) : const Color(0xFFEEF2FF);
    final displayTitle =
        user.username.trim().isNotEmpty ? user.username.trim() : user.email;
    final initial =
        displayTitle.isNotEmpty ? displayTitle[0].toUpperCase() : 'U';

    return AnimatedOpacity(
      duration: const Duration(milliseconds: 160),
      opacity: disabled ? 0.55 : 1.0,
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(18),
        child: InkWell(
          key: Key('user_card_${user.id}'),
          onTap: _validatingUserId == null ? () => _selectUser(record) : null,
          borderRadius: BorderRadius.circular(18),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 16),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(18),
              border: Border.all(
                color: isValidating
                    ? accentColor
                    : (isAdmin
                        ? AppConstants.posGreenBorder
                        : const Color(0xFFE5E7EB)),
                width: isValidating ? 1.8 : 1.2,
              ),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.045),
                  blurRadius: 16,
                  offset: const Offset(0, 6),
                ),
              ],
            ),
            child: Row(
              children: [
                Container(
                  width: 52,
                  height: 52,
                  decoration: BoxDecoration(
                    color: softBg,
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Center(
                    child: Text(
                      initial,
                      style: GoogleFonts.inter(
                        fontSize: 20,
                        fontWeight: FontWeight.w800,
                        color: accentColor,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        displayTitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: GoogleFonts.inter(
                          fontSize: 16.5,
                          fontWeight: FontWeight.w700,
                          color: const Color(0xFF111827),
                        ),
                      ),
                      const SizedBox(height: 5),
                      Wrap(
                        spacing: 8,
                        runSpacing: 4,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 9, vertical: 2),
                            decoration: BoxDecoration(
                              color: softBg,
                              borderRadius: BorderRadius.circular(999),
                            ),
                            child: Text(
                              user.role,
                              style: GoogleFonts.inter(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w700,
                                color: accentColor,
                              ),
                            ),
                          ),
                          if (user.companyName.trim().isNotEmpty)
                            Text(
                              user.companyName.trim(),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: GoogleFonts.inter(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w500,
                                color: const Color(0xFF4B5563),
                              ),
                            ),
                        ],
                      ),
                      if (user.email.trim().isNotEmpty) ...[
                        const SizedBox(height: 4),
                        Text(
                          user.email.trim(),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: GoogleFonts.inter(
                            fontSize: 12.5,
                            color: const Color(0xFF6B7280),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(width: 10),
                if (isValidating)
                  SizedBox(
                    width: 24,
                    height: 24,
                    child: CircularProgressIndicator(
                      strokeWidth: 2.4,
                      color: accentColor,
                    ),
                  )
                else
                  Container(
                    width: 34,
                    height: 34,
                    decoration: BoxDecoration(
                      color: const Color(0xFFF3F4F6),
                      shape: BoxShape.circle,
                    ),
                    child: Icon(
                      Icons.chevron_right_rounded,
                      size: 20,
                      color: accentColor,
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildFixedSignInFooter() {
    return Container(
      padding: const EdgeInsets.fromLTRB(24, 10, 24, 22),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 340),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              'Want to switch to a different account?',
              style: GoogleFonts.inter(
                fontSize: 13,
                color: const Color(0xFF6B7280),
              ),
            ),
            const SizedBox(height: 10),
            SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                key: const Key('user_selection_sign_in_btn'),
                onPressed: _validatingUserId == null ? _openLoginScreen : null,
                icon: const Icon(Icons.login_rounded, size: 18),
                label: Text(
                  'Sign In',
                  style: GoogleFonts.inter(
                    fontSize: 14.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                style: OutlinedButton.styleFrom(
                  foregroundColor: AppConstants.posGreenDark,
                  backgroundColor: Colors.white,
                  side: const BorderSide(
                    color: AppConstants.posGreen,
                    width: 1.4,
                  ),
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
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

class _UserSelectionBackgroundPainter extends CustomPainter {
  const _UserSelectionBackgroundPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final topLeft = Path()
      ..moveTo(0, 0)
      ..lineTo(size.width * 0.28, 0)
      ..quadraticBezierTo(
        size.width * 0.14,
        size.height * 0.14,
        0,
        size.height * 0.24,
      )
      ..close();

    canvas.drawPath(
      topLeft,
      Paint()
        ..shader = LinearGradient(
          colors: [
            const Color(0xFF4ADE80).withValues(alpha: 0.28),
            const Color(0xFF16A34A).withValues(alpha: 0.05),
          ],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ).createShader(Rect.fromLTWH(0, 0, size.width * 0.35, size.height * 0.3)),
    );

    final bottomRight = Path()
      ..moveTo(size.width, size.height)
      ..lineTo(size.width * 0.64, size.height)
      ..quadraticBezierTo(
        size.width * 0.85,
        size.height * 0.88,
        size.width,
        size.height * 0.72,
      )
      ..close();

    canvas.drawPath(
      bottomRight,
      Paint()
        ..shader = LinearGradient(
          colors: [
            const Color(0xFF16A34A).withValues(alpha: 0.08),
            const Color(0xFF4ADE80).withValues(alpha: 0.30),
          ],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ).createShader(Rect.fromLTWH(
          size.width * 0.6,
          size.height * 0.68,
          size.width * 0.4,
          size.height * 0.32,
        )),
    );
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
