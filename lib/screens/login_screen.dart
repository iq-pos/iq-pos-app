import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import '../constants/app_constants.dart';
import '../data/business_details_sqlite.dart';
import '../models/user_model.dart';
import '../services/auth_service.dart';
import '../services/business_module_service.dart';
import '../services/session.dart';
import '../utils/api_error_helper.dart';
import '../widgets/api_error_toaster.dart';
import '../widgets/custom_text_field.dart';
import '../widgets/license_expired_dialog.dart';
import '../widgets/primary_button.dart';
import 'registration_pending_screen.dart';

class LoginScreen extends StatefulWidget {
  final String? initialErrorMessage;
  final String? initialIdentifier;

  const LoginScreen({
    super.key,
    this.initialErrorMessage,
    this.initialIdentifier,
  });

  /// Resets the static startup popup flag for testing.
  @visibleForTesting
  static void resetStartupPopup() {
    _LoginScreenState.hasShownStartupPopup = false;
  }

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen>
    with SingleTickerProviderStateMixin {
  static bool hasShownStartupPopup = false;
  final _formKey = GlobalKey<FormState>();
  final _identifierCtrl = TextEditingController();
  final _passwordCtrl = TextEditingController();

  bool _isLoading = false;
  bool _appliedRouteArgs = false;
  String? _errorMessage;
  String? _expirationDate;
  UserModel? _storedUser;

  late AnimationController _animController;
  late Animation<double> _fadeAnim;
  late Animation<Offset> _slideAnim;

  @override
  void initState() {
    super.initState();
    _errorMessage = widget.initialErrorMessage;
    if (widget.initialIdentifier != null &&
        widget.initialIdentifier!.trim().isNotEmpty) {
      _identifierCtrl.text = widget.initialIdentifier!.trim();
    }
    _animController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 700),
    );
    _fadeAnim = CurvedAnimation(parent: _animController, curve: Curves.easeOut);
    _slideAnim = Tween<Offset>(
      begin: const Offset(0, 0.06),
      end: Offset.zero,
    ).animate(CurvedAnimation(parent: _animController, curve: Curves.easeOut));
    _animController.forward();

    WidgetsBinding.instance.addPostFrameCallback((_) {
      _checkLicenseState();
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_appliedRouteArgs) return;
    _appliedRouteArgs = true;
    final args = ModalRoute.of(context)?.settings.arguments;
    if (args is Map) {
      final notice = args['noticeMessage']?.toString().trim();
      if (notice != null && notice.isNotEmpty) {
        _errorMessage = notice;
      }
      final prefill = args['initialIdentifier']?.toString().trim();
      if (prefill != null &&
          prefill.isNotEmpty &&
          _identifierCtrl.text.trim().isEmpty) {
        _identifierCtrl.text = prefill;
      }
    }
  }

  Future<void> _checkLicenseState() async {
    if (hasShownStartupPopup) return;
    final user = await AuthService.instance.getStoredUser();
    var expDate = user?.expirationDate;
    if (expDate == null || expDate.isEmpty) {
      try {
        final latestBiz = await BusinessDetailsSqlite.instance.getLatestBusinessDetails();
        expDate = latestBiz?.expirationDate;
      } catch (_) {}
    }
    final expired = AuthService.instance.isLicenseExpired(expDate);

    if (expired && mounted) {
      hasShownStartupPopup = true;
      _expirationDate = expDate;
      _storedUser = user;
      await _showLicenseExpiredDialog();
    }
  }

  Future<void> _showLicenseExpiredDialog() async {
    if (!mounted) return;
    final user = _storedUser ?? await AuthService.instance.getStoredUser();
    var expDate = _expirationDate ?? user?.expirationDate;
    var bizName = user?.companyName;
    if (expDate == null || expDate.isEmpty || bizName == null || bizName.isEmpty) {
      try {
        final latestBiz = await BusinessDetailsSqlite.instance.getLatestBusinessDetails();
        expDate ??= latestBiz?.expirationDate;
        bizName ??= latestBiz?.companyName;
      } catch (_) {}
    }

    if (!mounted) return;
    await LicenseExpiredDialog.show(
      context,
      response: {
        'expiration_date': expDate,
        'business_name': bizName,
        'customer_id': user?.customerId,
        'can_renew': false,
        'renewal_token': null,
        'renewal_status': 'None',
      },
    );
  }

  @override
  void dispose() {
    _animController.dispose();
    _identifierCtrl.dispose();
    _passwordCtrl.dispose();
    super.dispose();
  }

  Future<void> _handleLogin() async {
    if (!_formKey.currentState!.validate()) return;

    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });

    final result = await AuthService.instance.login(
      emailOrUsername: _identifierCtrl.text.trim(),
      password: _passwordCtrl.text,
    );

    if (!mounted) return;
    setState(() => _isLoading = false);

    if (result['success'] == true) {
      final userMap = result['user'] as Map<String, dynamic>?;
      final token = result['token']?.toString() ?? '';
      if (userMap != null && token.isNotEmpty) {
        await activateAuthenticatedUser(
          user: UserModel.fromJson(userMap),
          token: token,
          rawUserJson: userMap,
        );
      } else {
        final bizId = userMap?['business_id']?.toString() ?? '';
        if (bizId.isNotEmpty) {
          await BusinessModuleService.instance.initializeForSession(bizId);
        }
      }
      if (!mounted) return;
      // Terminal selection, not the dashboard: the device has to say which
      // station it is before it can print or place an attributable order.
      Navigator.of(context).pushNamedAndRemoveUntil('/terminal', (_) => false);
      return;
    }

    // A refusal can mean four different things, and only one of them is worth
    // showing as a red line under the password box.
    switch (result['code']) {
      // The license lapsed. Nobody gets in; only the Admin is offered the
      // renewal button, and the server decides which of them this is.
      case 'LICENSE_EXPIRED':
        await LicenseExpiredDialog.show(context, response: result);
        return;

      // Registered but not yet decided on — there is no account to sign in to,
      // so send them to the screen that tracks the decision.
      case 'REGISTRATION_PENDING':
      case 'REGISTRATION_REJECTED':
        final customerId = result['customer_id']?.toString();
        if (customerId != null && customerId.isNotEmpty) {
          if (!mounted) return;
          Navigator.of(context).push(
            MaterialPageRoute(
              builder: (_) => RegistrationPendingScreen(
                customerId: customerId,
                initialStatus: result['code'] == 'REGISTRATION_REJECTED'
                    ? 'Rejected'
                    : 'Pending',
              ),
            ),
          );
          return;
        }
        if (ApiErrorToaster.showIfStandardFailure(context, result: result)) {
          setState(() => _errorMessage = null);
        } else {
          setState(
            () => _errorMessage = ApiErrorHelper.sanitizeFailureMessage(
              result['message']?.toString(),
            ),
          );
        }
        return;

      default:
        if (ApiErrorToaster.showIfStandardFailure(context, result: result)) {
          setState(() => _errorMessage = null);
        } else {
          setState(
            () => _errorMessage = ApiErrorHelper.sanitizeFailureMessage(
              result['message']?.toString(),
            ),
          );
        }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppConstants.posBackground,
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 32),
            child: FadeTransition(
              opacity: _fadeAnim,
              child: SlideTransition(
                position: _slideAnim,
                child: ConstrainedBox(
                  // Keeps the form a comfortable reading width on a desktop
                  // display while still filling a phone screen.
                  constraints: const BoxConstraints(maxWidth: 440),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      _buildHeader(),
                      const SizedBox(height: 32),
                      _buildCard(),
                      const SizedBox(height: 24),
                      _buildRegisterLink(),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildHeader() {
    return Column(
      children: [
        Container(
          width: 72,
          height: 72,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(18),
          ),
          clipBehavior: Clip.antiAlias,
          child: Image.asset(
            'assets/images/iq_logo_transparent_corners.png',
            fit: BoxFit.contain,
          ),
        ),
        const SizedBox(height: 20),
        Text(
          'Welcome Back',
          style: GoogleFonts.inter(
            fontSize: 28,
            fontWeight: FontWeight.w800,
            color: AppConstants.posTextDark,
            letterSpacing: -0.5,
          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
        ),
        const SizedBox(height: 6),
        Text(
          'Sign in to your POS account',
          style: GoogleFonts.inter(
            fontSize: 14.5,
            color: AppConstants.posTextMedium,
          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
        ),
      ],
    );
  }

  Widget _buildCard() {
    return Container(
      padding: const EdgeInsets.all(28),
      decoration: BoxDecoration(
        color: AppConstants.posSurface,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: const Color(0xFFE5E7EB)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.05),
            blurRadius: 24,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      child: Form(
        key: _formKey,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (_errorMessage != null) ...[
              _buildErrorBanner(_errorMessage!),
              const SizedBox(height: 20),
            ],
            CustomTextField(
              label: 'Email or Username',
              hint: 'Enter your email or username',
              controller: _identifierCtrl,
              keyboardType: TextInputType.emailAddress,
              prefixIcon: Icons.person_outline_rounded,
              validator: (v) {
                if (v == null || v.trim().isEmpty) {
                  return 'Email or username is required';
                }
                return null;
              },
            ),
            const SizedBox(height: 20),
            CustomTextField(
              label: 'Password',
              hint: 'Enter your password',
              controller: _passwordCtrl,
              isPassword: true,
              prefixIcon: Icons.lock_outline_rounded,
              validator: (v) {
                if (v == null || v.isEmpty) return 'Password is required';
                return null;
              },
            ),
            const SizedBox(height: 28),
            PrimaryButton(
              text: 'Sign In',
              icon: Icons.login_rounded,
              isLoading: _isLoading,
              onPressed: _handleLogin,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildErrorBanner(String message) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: AppConstants.posRedLight,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: AppConstants.posRed.withValues(alpha: 0.35)),
      ),
      child: Row(
        children: [
          const Icon(Icons.error_outline_rounded,
              color: AppConstants.posRed, size: 18),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              message,
              style: GoogleFonts.inter(
                color: AppConstants.posRed,
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildRegisterLink() {
    final canGoBack = Navigator.of(context).canPop();
    // Wraps rather than a Row: on a narrow screen the prompt and the link move
    // onto two lines instead of overflowing.
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Wrap(
          alignment: WrapAlignment.center,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(
              "Don't have an account? ",
              style: GoogleFonts.inter(
                color: AppConstants.posTextMedium,
                fontSize: 14,
              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
            ),
            MouseRegion(
              cursor: SystemMouseCursors.click,
              child: GestureDetector(
                onTap: () => Navigator.of(context).pushNamed('/register'),
                child: Text(
                  'Create Account',
                  style: GoogleFonts.inter(
                    color: AppConstants.posGreen,
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                ),
              ),
            ),
          ],
        ),
        if (canGoBack) ...[
          const SizedBox(height: 14),
          TextButton.icon(
            onPressed: () => Navigator.of(context).maybePop(),
            icon: const Icon(Icons.arrow_back_rounded, size: 16),
            label: Text(
              'Back to Saved Users',
              style: GoogleFonts.inter(
                fontSize: 13.5,
                fontWeight: FontWeight.w600,
              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
            ),
            style: TextButton.styleFrom(
              foregroundColor: AppConstants.posTextMedium,
            ),
          ),
        ],
      ],
    );
  }
}
