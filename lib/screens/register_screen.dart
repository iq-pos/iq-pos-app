import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import '../constants/app_constants.dart';
import '../services/auth_service.dart';
import '../widgets/api_error_toaster.dart';
import '../widgets/custom_text_field.dart';
import '../widgets/primary_button.dart';
import 'registration_pending_screen.dart';

class RegisterScreen extends StatefulWidget {
  const RegisterScreen({super.key});

  @override
  State<RegisterScreen> createState() => _RegisterScreenState();
}

class _RegisterScreenState extends State<RegisterScreen>
    with SingleTickerProviderStateMixin {
  final _formKey = GlobalKey<FormState>();

  final _companyCtrl = TextEditingController();
  final _ownerCtrl = TextEditingController();
  final _usernameCtrl = TextEditingController();
  final _emailCtrl = TextEditingController();
  final _phoneCtrl = TextEditingController();
  final _passwordCtrl = TextEditingController();
  final _confirmPasswordCtrl = TextEditingController();

  String? _selectedIndustry;
  bool _isLoading = false;
  String? _errorMessage;

  late AnimationController _animController;
  late Animation<double> _fadeAnim;
  late Animation<Offset> _slideAnim;

  static const List<String> _industries = [
    'Retail',
    'Food & Beverage',
    'Healthcare',
    'Education',
    'Technology',
    'Fashion & Apparel',
    'Electronics',
    'Grocery',
    'Beauty & Wellness',
    'Automotive',
    'Home & Furniture',
    'Sports & Fitness',
    'Other',
  ];

  @override
  void initState() {
    super.initState();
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
  }

  @override
  void dispose() {
    _animController.dispose();
    _companyCtrl.dispose();
    _ownerCtrl.dispose();
    _usernameCtrl.dispose();
    _emailCtrl.dispose();
    _phoneCtrl.dispose();
    _passwordCtrl.dispose();
    _confirmPasswordCtrl.dispose();
    super.dispose();
  }

  Future<void> _handleRegister() async {
    if (!_formKey.currentState!.validate()) return;
    if (_selectedIndustry == null) {
      setState(() => _errorMessage = 'Please select an industry.');
      return;
    }

    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });

    final result = await AuthService.instance.register(
      companyName: _companyCtrl.text.trim(),
      ownerName: _ownerCtrl.text.trim(),
      username: _usernameCtrl.text.trim(),
      email: _emailCtrl.text.trim(),
      phone: _phoneCtrl.text.trim(),
      password: _passwordCtrl.text,
      confirmPassword: _confirmPasswordCtrl.text,
      industry: _selectedIndustry!,
    );

    if (!mounted) return;
    setState(() => _isLoading = false);

    // A submitted registration is not an account yet, so this does not lead
    // back to the login form — it leads to the screen that holds the Customer
    // ID and tracks the approval.
    if (result['success'] == true) {
      final customerId = result['customer_id']?.toString() ?? '';

      if (!mounted) return;
      Navigator.of(context).pushReplacement(
        MaterialPageRoute(
          builder: (_) => RegistrationPendingScreen(
            customerId: customerId,
            businessName: _companyCtrl.text.trim(),
          ),
        ),
      );
    } else if (result['code'] == 'REGISTRATION_PENDING' &&
        result['customer_id'] != null) {
      // These details were already submitted and are still waiting. Show the
      // existing request rather than an error the customer can do nothing about.
      if (!mounted) return;
      Navigator.of(context).pushReplacement(
        MaterialPageRoute(
          builder: (_) => RegistrationPendingScreen(
            customerId: result['customer_id'].toString(),
            businessName: _companyCtrl.text.trim(),
          ),
        ),
      );
    } else {
      if (ApiErrorToaster.showIfStandardFailure(context, result: result)) {
        setState(() => _errorMessage = null);
      } else {
        setState(() => _errorMessage = result['message'] as String?);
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
                  // Wider than the login card because the fields pair up
                  // two-across once there is room for it.
                  constraints: const BoxConstraints(maxWidth: 640),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      _buildHeader(),
                      const SizedBox(height: 32),
                      _buildFormCard(),
                      const SizedBox(height: 24),
                      _buildLoginLink(),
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
          width: 68,
          height: 68,
          decoration: BoxDecoration(
            color: AppConstants.posGreen,
            borderRadius: BorderRadius.circular(20),
            boxShadow: [
              BoxShadow(
                color: AppConstants.posGreen.withValues(alpha: 0.3),
                blurRadius: 20,
                offset: const Offset(0, 8),
              ),
            ],
          ),
          child: const Icon(
            Icons.business_center_rounded,
            color: Colors.white,
            size: 32,
          ),
        ),
        const SizedBox(height: 20),
        Text(
          'Create Account',
          style: GoogleFonts.inter(
            fontSize: 28,
            fontWeight: FontWeight.w800,
            color: AppConstants.posTextDark,
            letterSpacing: -0.5,
          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
        ),
        const SizedBox(height: 6),
        Text(
          'Register your business for POS access',
          style: GoogleFonts.inter(
            fontSize: 14.5,
            color: AppConstants.posTextMedium,
          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
        ),
      ],
    );
  }

  Widget _buildFormCard() {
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
              const SizedBox(height: 24),
            ],

            // ── Business Information ──
            _sectionLabel('Business Information', Icons.storefront_rounded),
            const SizedBox(height: 16),
            _fieldRow(
              CustomTextField(
                label: 'Company Name',
                hint: 'e.g. Acme Retail Inc.',
                controller: _companyCtrl,
                prefixIcon: Icons.storefront_rounded,
                validator: (v) {
                  if (v == null || v.trim().isEmpty) {
                    return 'Company name is required';
                  }
                  return null;
                },
              ),
              // The person the license is issued to. Shown on the approval card
              // in the admin console, so it is asked for rather than guessed
              // from the company name.
              CustomTextField(
                label: 'Owner Name',
                hint: 'Full name of the business owner',
                controller: _ownerCtrl,
                prefixIcon: Icons.badge_outlined,
                validator: (v) {
                  if (v == null || v.trim().isEmpty) {
                    return 'Owner name is required';
                  }
                  return null;
                },
              ),
            ),
            const SizedBox(height: 18),
            _buildIndustryDropdown(),

            const SizedBox(height: 28),

            // ── Account Details ──
            _sectionLabel('Account Details', Icons.person_outline_rounded),
            const SizedBox(height: 16),
            _fieldRow(
              CustomTextField(
                label: 'Username',
                hint: 'Choose a unique username',
                controller: _usernameCtrl,
                prefixIcon: Icons.alternate_email_rounded,
                validator: (v) {
                  if (v == null || v.trim().isEmpty) {
                    return 'Username is required';
                  }
                  if (v.trim().length < 3) return 'Minimum 3 characters';
                  return null;
                },
              ),
              CustomTextField(
                label: 'Email Address',
                hint: 'your@company.com',
                controller: _emailCtrl,
                keyboardType: TextInputType.emailAddress,
                prefixIcon: Icons.email_outlined,
                validator: (v) {
                  if (v == null || v.trim().isEmpty) return 'Email is required';
                  final emailRegex = RegExp(r'^[^@]+@[^@]+\.[^@]+');
                  if (!emailRegex.hasMatch(v.trim())) {
                    return 'Enter a valid email';
                  }
                  return null;
                },
              ),
            ),
            const SizedBox(height: 18),
            CustomTextField(
              label: 'Phone Number',
              hint: '+1 234 567 8900',
              controller: _phoneCtrl,
              keyboardType: TextInputType.phone,
              prefixIcon: Icons.phone_outlined,
              validator: (v) {
                if (v == null || v.trim().isEmpty) {
                  return 'Phone number is required';
                }
                if (v.trim().length < 7) return 'Enter a valid phone number';
                return null;
              },
            ),

            const SizedBox(height: 28),

            // ── Security ──
            _sectionLabel('Security', Icons.lock_outline_rounded),
            const SizedBox(height: 16),
            _fieldRow(
              CustomTextField(
                label: 'Password',
                hint: 'Minimum 8 characters',
                controller: _passwordCtrl,
                isPassword: true,
                prefixIcon: Icons.lock_outline_rounded,
                validator: (v) {
                  if (v == null || v.isEmpty) return 'Password is required';
                  if (v.length < 8) return 'Minimum 8 characters';
                  return null;
                },
              ),
              CustomTextField(
                label: 'Confirm Password',
                hint: 'Re-enter your password',
                controller: _confirmPasswordCtrl,
                isPassword: true,
                prefixIcon: Icons.lock_reset_rounded,
                validator: (v) {
                  if (v == null || v.isEmpty) {
                    return 'Please confirm your password';
                  }
                  if (v != _passwordCtrl.text) return 'Passwords do not match';
                  return null;
                },
              ),
            ),

            const SizedBox(height: 20),
            _buildInfoPanel(),

            const SizedBox(height: 28),
            PrimaryButton(
              text: 'Submit Registration',
              icon: Icons.send_rounded,
              isLoading: _isLoading,
              onPressed: _handleRegister,
            ),
          ],
        ),
      ),
    );
  }

  // ── Pieces ──

  /// Two fields side by side when the card is wide enough, stacked otherwise.
  Widget _fieldRow(Widget left, Widget right) {
    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth < 520) {
          return Column(
            children: [left, const SizedBox(height: 18), right],
          );
        }
        return Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(child: left),
            const SizedBox(width: 18),
            Expanded(child: right),
          ],
        );
      },
    );
  }

  Widget _sectionLabel(String text, IconData icon) {
    return Row(
      children: [
        Container(
          width: 30,
          height: 30,
          decoration: BoxDecoration(
            color: AppConstants.posGreenLight,
            borderRadius: BorderRadius.circular(9),
          ),
          child: Icon(icon, size: 16, color: AppConstants.posGreen),
        ),
        const SizedBox(width: 10),
        Text(
          text,
          style: GoogleFonts.inter(
            fontSize: 14,
            fontWeight: FontWeight.w800,
            color: AppConstants.posTextDark,
          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
        ),
        const SizedBox(width: 12),
        const Expanded(child: Divider(height: 1, color: Color(0xFFEFEFEF))),
      ],
    );
  }

  Widget _buildIndustryDropdown() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Industry',
          style: GoogleFonts.inter(
            color: AppConstants.posTextDark,
            fontSize: 13,
            fontWeight: FontWeight.w700,
          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
        ),
        const SizedBox(height: 8),
        DropdownButtonFormField<String>(
          initialValue: _selectedIndustry,
          isExpanded: true,
          dropdownColor: Colors.white,
          borderRadius: BorderRadius.circular(12),
          style: GoogleFonts.inter(
            color: AppConstants.posTextDark,
            fontSize: 14.5,
          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
          icon: const Icon(Icons.keyboard_arrow_down_rounded,
              color: AppConstants.posTextMedium),
          hint: Text(
            'Select your industry',
            style: GoogleFonts.inter(
              color: AppConstants.posTextLight,
              fontSize: 14,
            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
          ),
          decoration: InputDecoration(
            filled: true,
            fillColor: Colors.white,
            prefixIcon: const Icon(Icons.category_outlined,
                color: AppConstants.posGreen, size: 20),
            prefixIconConstraints:
                const BoxConstraints(minWidth: 48, minHeight: 48),
            contentPadding:
                const EdgeInsets.symmetric(horizontal: 16, vertical: 15),
            border: _dropdownBorder(AppConstants.posBorderMedium),
            enabledBorder: _dropdownBorder(AppConstants.posBorderMedium),
            focusedBorder: _dropdownBorder(AppConstants.posGreen, width: 1.6),
          ),
          items: _industries
              .map(
                (industry) => DropdownMenuItem(
                  value: industry,
                  child: Text(industry),
                ),
              )
              .toList(),
          onChanged: (val) => setState(() {
            _selectedIndustry = val;
            if (_errorMessage != null && _errorMessage!.contains('industry')) {
              _errorMessage = null;
            }
          }),
        ),
      ],
    );
  }

  OutlineInputBorder _dropdownBorder(Color color, {double width = 1}) {
    return OutlineInputBorder(
      borderRadius: BorderRadius.circular(12),
      borderSide: BorderSide(color: color, width: width),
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

  /// What happens after Submit — said up front, because a registration that
  /// does not immediately let you in would otherwise read as a failure.
  Widget _buildInfoPanel() {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppConstants.posGreenLight,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppConstants.posGreenBorder),
      ),
      child: Column(
        children: [
          _infoLine(
            'A permanent Customer ID is issued to you on submission — keep it '
            'for approvals and license renewals.',
          ),
          const SizedBox(height: 8),
          _infoLine(
            'Your registration is reviewed by an administrator. You can sign in '
            'once it has been approved.',
          ),
          const SizedBox(height: 8),
          _infoLine('This first account becomes the Admin for your business.'),
        ],
      ),
    );
  }

  Widget _infoLine(String text) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Icon(Icons.info_outline_rounded,
            color: AppConstants.posGreenDark, size: 15),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            text,
            style: GoogleFonts.inter(
              color: AppConstants.posGreenDark,
              fontSize: 12,
              fontWeight: FontWeight.w500,
            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
          ),
        ),
      ],
    );
  }

  Widget _buildLoginLink() {
    // Wraps rather than a Row: on a narrow screen the prompt and the link move
    // onto two lines instead of overflowing.
    return Wrap(
      alignment: WrapAlignment.center,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Text(
          'Already have an account? ',
          style: GoogleFonts.inter(
            color: AppConstants.posTextMedium,
            fontSize: 14,
          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
        ),
        MouseRegion(
          cursor: SystemMouseCursors.click,
          child: GestureDetector(
            onTap: () => Navigator.of(context).pop(),
            child: Text(
              'Sign In',
              style: GoogleFonts.inter(
                color: AppConstants.posGreen,
                fontSize: 14,
                fontWeight: FontWeight.w700,
              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
            ),
          ),
        ),
      ],
    );
  }
}
