import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../constants/app_constants.dart';
import '../models/business_module_config.dart';
import '../models/location_model.dart';
import '../models/user_model.dart';
import '../services/account_service.dart';
import '../services/business_module_service.dart';
import '../services/location_service.dart';
import '../widgets/account_form.dart';
import '../widgets/api_error_toaster.dart';
import '../widgets/location_picker_dialog.dart';
import 'change_password_screen.dart';

/// The signed-in user's account page.
///
/// Split into three cards so the difference between "yours to change", "ours to
/// manage" and "never shown" is a layout fact rather than something the user
/// has to discover by clicking.
class AccountScreen extends StatefulWidget {
  const AccountScreen({super.key});

  @override
  State<AccountScreen> createState() => _AccountScreenState();
}

class _AccountScreenState extends State<AccountScreen> {
  final _formKey = GlobalKey<FormState>();

  final _companyCtrl = TextEditingController();
  final _usernameCtrl = TextEditingController();
  final _emailCtrl = TextEditingController();
  final _phoneCtrl = TextEditingController();
  final _industryCtrl = TextEditingController();

  /// The account as last loaded or saved. Dirty state is measured against
  /// this, so a field edited back to its original value re-disarms Save.
  UserModel? _account;

  bool _isLoading = true;
  bool _isSaving = false;
  bool _isDirty = false;
  String? _loadError;
  ({String message, bool isError})? _feedback;

  @override
  void initState() {
    super.initState();
    _loadAccount();
  }

  @override
  void dispose() {
    _companyCtrl.dispose();
    _usernameCtrl.dispose();
    _emailCtrl.dispose();
    _phoneCtrl.dispose();
    _industryCtrl.dispose();
    super.dispose();
  }

  // ── Data ──────────────────────────────────────────

  Future<void> _loadAccount() async {
    setState(() {
      _isLoading = true;
      _loadError = null;
      _feedback = null;
    });

    final result = await AccountService.instance.getAccount();
    if (!mounted) return;

    if (result['success'] != true) {
      ApiErrorToaster.showIfStandardFailure(context, result: result);
    }

    setState(() {
      _isLoading = false;
      if (result['success'] == true) {
        _applyAccount(result['user'] as UserModel);
        if (result['offline'] == true) {
          _feedback = (message: result['message'] as String, isError: true);
        }
      } else {
        _loadError = result['message'] as String;
      }
    });
  }

  /// Seeds the controllers from [user] and treats that as the clean baseline.
  void _applyAccount(UserModel user) {
    _account = user;
    _companyCtrl.text = user.companyName;
    _usernameCtrl.text = user.username;
    _emailCtrl.text = user.email;
    _phoneCtrl.text = user.phone;
    _industryCtrl.text = user.industry;
    _isDirty = false;
  }

  void _recomputeDirty() {
    final user = _account;
    if (user == null) return;

    final dirty = _companyCtrl.text.trim() != user.companyName ||
        _usernameCtrl.text.trim() != user.username ||
        _emailCtrl.text.trim() != user.email ||
        _phoneCtrl.text.trim() != user.phone ||
        _industryCtrl.text.trim() != user.industry;

    if (dirty != _isDirty) setState(() => _isDirty = dirty);
  }

  Future<void> _save() async {
    if (!(_formKey.currentState?.validate() ?? false)) return;

    setState(() {
      _isSaving = true;
      _feedback = null;
    });

    final result = await AccountService.instance.updateAccount(
      companyName: _companyCtrl.text.trim(),
      username: _usernameCtrl.text.trim(),
      email: _emailCtrl.text.trim(),
      phone: _phoneCtrl.text.trim(),
      industry: _industryCtrl.text.trim(),
    );

    if (!mounted) return;

    final isStandard = result['success'] != true &&
        ApiErrorToaster.showIfStandardFailure(context, result: result);

    setState(() {
      _isSaving = false;
      if (result['success'] == true) {
        _applyAccount(result['user'] as UserModel);
        _feedback = (
          message: result['message'] as String? ??
              'Account details updated successfully.',
          isError: false,
        );
      } else if (isStandard) {
        _feedback = null;
      } else {
        // The duplicate-username and duplicate-email cases land here — the
        // backend owns uniqueness, so its message is the one worth showing.
        _feedback = (message: result['message'] as String, isError: true);
      }
    });
  }

  Future<void> _openChangePassword() async {
    final changed = await Navigator.of(context).push<bool>(
      MaterialPageRoute(builder: (_) => const ChangePasswordScreen()),
    );

    if (changed == true && mounted) {
      setState(() {
        _feedback = (message: 'Password changed successfully.', isError: false);
      });
    }
  }

  // ── Validation ────────────────────────────────────

  String? _required(String? value, String field) {
    if (value == null || value.trim().isEmpty) return '$field is required';
    return null;
  }

  String? _validateUsername(String? value) {
    final error = _required(value, 'Username');
    if (error != null) return error;
    if (value!.trim().length < 3) return 'Minimum 3 characters';
    return null;
  }

  String? _validateEmail(String? value) {
    final error = _required(value, 'Email address');
    if (error != null) return error;
    if (!RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]{2,}$').hasMatch(value!.trim())) {
      return 'Enter a valid email address';
    }
    return null;
  }

  String? _validatePhone(String? value) {
    final error = _required(value, 'Phone number');
    if (error != null) return error;
    if (!RegExp(r'^\+?[0-9][0-9\s\-()]{6,19}$').hasMatch(value!.trim())) {
      return 'Enter a valid phone number';
    }
    return null;
  }

  // ── Build ─────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    return Container(
      color: AppConstants.posBackground,
      child: Column(
        children: [
          _buildHeader(),
          Expanded(child: _buildBody()),
        ],
      ),
    );
  }

  Widget _buildBody() {
    if (_isLoading) {
      return const Center(
        child: CircularProgressIndicator(color: AppConstants.posGreen),
      );
    }

    if (_loadError != null) {
      return _buildLoadError();
    }

    // No max-width clamp: each card spans the full content area, and the
    // fields inside reflow on their own once a card gets wide or narrow.
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(28, 0, 28, 28),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _buildDetailsCard(),
          const SizedBox(height: 24),
          _buildSystemCard(),
          const SizedBox(height: 24),
          _buildBusinessLocationCard(),
          _buildSecurityCard(),
        ],
      ),
    );
  }

  Widget _buildHeader() {
    // Sits directly on the page background — no surface, no divider — so the
    // cards below are the only thing carrying elevation.
    return Padding(
      padding: const EdgeInsets.fromLTRB(28, 24, 28, 20),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Account',
                  style: GoogleFonts.inter(
                    fontSize: 22,
                    fontWeight: FontWeight.w800,
                    color: AppConstants.posTextDark,
                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                ),
                const SizedBox(height: 4),
                Text(
                  'View and update your account details. Locked fields are managed by the system.',
                  style: GoogleFonts.inter(
                    fontSize: 14,
                    color: AppConstants.posTextMedium,
                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                ),
              ],
            ),
          ),
          IconButton(
            onPressed: _isLoading ? null : _loadAccount,
            icon: const Icon(Icons.refresh_rounded, color: Color(0xFF6B7280)),
            tooltip: 'Reload account details',
          ),
        ],
      ),
    );
  }

  Widget _buildLoadError() {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.cloud_off_rounded,
              size: 44, color: AppConstants.posTextLight),
          const SizedBox(height: 14),
          Text(
            _loadError!,
            textAlign: TextAlign.center,
            style: GoogleFonts.inter(
                fontSize: 14, color: AppConstants.posTextMedium).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
          ),
          const SizedBox(height: 18),
          ElevatedButton.icon(
            onPressed: _loadAccount,
            icon: const Icon(Icons.refresh_rounded, size: 18),
            label: Text('Try Again',
                style: GoogleFonts.inter(
                    fontSize: 13.5, fontWeight: FontWeight.w700).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil'])),
            style: ElevatedButton.styleFrom(
              backgroundColor: AppConstants.posGreen,
              foregroundColor: Colors.white,
              elevation: 0,
              padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 14),
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10)),
            ),
          ),
        ],
      ),
    );
  }

  // ── Card 1: editable details ──

  Widget _buildDetailsCard() {
    return _card(
      icon: Icons.badge_rounded,
      title: 'Account Information',
      subtitle: 'These details are yours to change.',
      child: Form(
        key: _formKey,
        onChanged: _recomputeDirty,
        child: Column(
          children: [
            _fieldRow(
              AccountTextField(
                label: 'Company Name',
                controller: _companyCtrl,
                icon: Icons.storefront_rounded,
                validator: (v) => _required(v, 'Company name'),
              ),
              AccountTextField(
                label: 'Username',
                controller: _usernameCtrl,
                icon: Icons.person_outline_rounded,
                validator: _validateUsername,
              ),
            ),
            const SizedBox(height: 20),
            _fieldRow(
              AccountTextField(
                label: 'Email Address',
                controller: _emailCtrl,
                icon: Icons.mail_outline_rounded,
                keyboardType: TextInputType.emailAddress,
                validator: _validateEmail,
              ),
              AccountTextField(
                label: 'Phone Number',
                controller: _phoneCtrl,
                icon: Icons.phone_outlined,
                keyboardType: TextInputType.phone,
                validator: _validatePhone,
              ),
            ),
            const SizedBox(height: 20),
            _fieldRow(
              AccountTextField(
                label: 'Industry',
                controller: _industryCtrl,
                icon: Icons.category_outlined,
                validator: (v) => _required(v, 'Industry'),
              ),
              const SizedBox.shrink(),
            ),
          ],
        ),
      ),
      footer: Row(
        children: [
          Expanded(
            child: _feedback == null
                ? Text(
                    _isDirty
                        ? 'You have unsaved changes.'
                        : 'All changes saved.',
                    style: GoogleFonts.inter(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w500,
                      color: _isDirty
                          ? AppConstants.posOrange
                          : AppConstants.posTextLight,
                    ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                  )
                : AccountFeedback(
                    message: _feedback!.message,
                    isError: _feedback!.isError,
                  ),
          ),
          const SizedBox(width: 16),
          ElevatedButton(
            onPressed: (!_isDirty || _isSaving) ? null : _save,
            style: ElevatedButton.styleFrom(
              backgroundColor: AppConstants.posGreen,
              foregroundColor: Colors.white,
              disabledBackgroundColor: const Color(0xFFE5E7EB),
              disabledForegroundColor: AppConstants.posTextLight,
              elevation: 0,
              padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 14),
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10)),
            ),
            child: _isSaving
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(
                        strokeWidth: 2, color: Colors.white),
                  )
                : Text('Save Changes',
                    style: GoogleFonts.inter(
                        fontSize: 13.5, fontWeight: FontWeight.w700).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil'])),
          ),
        ],
      ),
    );
  }

  // ── Card 2: read-only, system-managed ──

  Widget _buildSystemCard() {
    final user = _account;

    return _card(
      icon: Icons.verified_user_rounded,
      title: 'System Details',
      subtitle: 'Assigned when your account was created — read only.',
      child: Column(
        children: [
          _fieldRow(
            AccountTextField(
              label: 'Role',
              value: user?.role,
              icon: Icons.shield_outlined,
              isReadOnly: true,
            ),
            AccountTextField(
              label: 'Business ID',
              value: user?.businessId,
              icon: Icons.tag_rounded,
              isReadOnly: true,
            ),
          ),
          const SizedBox(height: 20),
          _fieldRow(
            AccountTextField(
              label: 'Account Created',
              value: _formatCreatedAt(user?.createdAt),
              icon: Icons.event_outlined,
              isReadOnly: true,
            ),
            AccountTextField(
              label: 'User ID',
              value: user == null ? null : '#${user.id}',
              icon: Icons.fingerprint_rounded,
              isReadOnly: true,
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _openAddLocation() async {
    var activeLoc = LocationService.instance.current;
    activeLoc ??= await LocationService.instance.loadStoredLocation();
    if (!mounted) return;
    if (activeLoc == null || activeLoc.id <= 0) {
      setState(() {
        _feedback = (
          message: 'No active branch location is selected. Please select a branch terminal first.',
          isError: true,
        );
      });
      return;
    }

    final updated = await BusinessLocationPickerDialog.show(
      context,
      location: activeLoc,
    );
    if (updated != null && mounted) {
      setState(() {
        _feedback = (
          message: 'Business location saved successfully.',
          isError: false,
        );
      });
    }
  }

  Widget _buildBusinessLocationCard() {
    return ValueListenableBuilder<BusinessModuleConfig>(
      valueListenable: BusinessModuleService.instance.configNotifier,
      builder: (context, cfg, _) {
        if (!cfg.isLocationMapEnabled) {
          return const SizedBox.shrink();
        }
        return ValueListenableBuilder<LocationModel?>(
          valueListenable: LocationService.instance.currentNotifier,
          builder: (context, loc, _) {
            final hasCoords = loc?.hasCoordinates == true;
            final subtitleText = hasCoords
                ? (loc!.formattedAddress?.trim().isNotEmpty == true
                    ? loc.formattedAddress!.trim()
                    : '${loc.latitude!.toStringAsFixed(6)}, ${loc.longitude!.toStringAsFixed(6)}')
                : 'Set your restaurant map pin to display driving route, distance, and ETA in Food Delivery.';

            return Padding(
              padding: const EdgeInsets.only(bottom: 24),
              child: _card(
                icon: Icons.location_on_rounded,
                title: 'Business Location',
                subtitle: 'Used for delivery route monitoring and ETA calculations.',
                child: Container(
                  padding: const EdgeInsets.all(18),
                  decoration: BoxDecoration(
                    color: hasCoords ? AppConstants.posGreenLight : const Color(0xFFF8FAFC),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: hasCoords
                          ? AppConstants.posGreenBorder
                          : AppConstants.posBorderMedium,
                    ),
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Icon(
                                  hasCoords
                                      ? Icons.check_circle_rounded
                                      : Icons.add_location_alt_outlined,
                                  size: 16,
                                  color: hasCoords
                                      ? AppConstants.posGreenDark
                                      : AppConstants.posTextMedium,
                                ),
                                const SizedBox(width: 8),
                                Flexible(
                                  child: Text(
                                    loc != null
                                        ? '${loc.name} (Location #${loc.id})'
                                        : 'No active branch selected',
                                    style: GoogleFonts.inter(
                                      fontSize: 13.5,
                                      fontWeight: FontWeight.w700,
                                      color: AppConstants.posTextDark,
                                    ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 5),
                            Text(
                              subtitleText,
                              style: GoogleFonts.inter(
                                fontSize: 12.5,
                                color: AppConstants.posTextMedium,
                                height: 1.4,
                              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 16),
                      ElevatedButton.icon(
                        key: const Key('account_add_location_btn'),
                        onPressed: _openAddLocation,
                        icon: Icon(
                          hasCoords
                              ? Icons.edit_location_alt_rounded
                              : Icons.add_location_alt_rounded,
                          size: 18,
                        ),
                        label: Text(
                          hasCoords ? 'Update Location' : 'Add Location',
                          style: GoogleFonts.inter(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w700,
                          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                        ),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: AppConstants.posGreen,
                          foregroundColor: Colors.white,
                          elevation: 0,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 18,
                            vertical: 13,
                          ),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(10),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            );
          },
        );
      },
    );
  }

  // ── Card 3: password ──

  Widget _buildSecurityCard() {
    return _card(
      icon: Icons.lock_outline_rounded,
      title: 'Password & Security',
      subtitle: 'Your password is never displayed here.',
      child: Container(
        padding: const EdgeInsets.all(18),
        decoration: BoxDecoration(
          color: const Color(0xFFF8FAFC),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: AppConstants.posBorderMedium),
        ),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Text(
                        'Password',
                        style: GoogleFonts.inter(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w700,
                          color: AppConstants.posTextDark,
                        ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                      ),
                      const SizedBox(width: 10),
                      Text(
                        '••••••••',
                        style: GoogleFonts.inter(
                          fontSize: 15,
                          letterSpacing: 2,
                          color: AppConstants.posTextLight,
                        ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'Changing it requires your current password.',
                    style: GoogleFonts.inter(
                      fontSize: 12.5,
                      color: AppConstants.posTextMedium,
                    ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 16),
            OutlinedButton.icon(
              onPressed: _openChangePassword,
              icon: const Icon(Icons.lock_reset_rounded, size: 18),
              label: Text('Change Password',
                  style: GoogleFonts.inter(
                      fontSize: 13.5, fontWeight: FontWeight.w700).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil'])),
              style: OutlinedButton.styleFrom(
                foregroundColor: AppConstants.posGreen,
                side: const BorderSide(color: AppConstants.posGreen, width: 1.5),
                padding:
                    const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10)),
              ),
            ),
          ],
        ),
      ),
    );
  }

  // ── Shared chrome ──

  /// Two fields side by side on wide screens, stacked once the column gets
  /// narrow enough that a half-width input would start truncating.
  Widget _fieldRow(Widget left, Widget right) {
    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth < 620) {
          return Column(
            children: [
              left,
              if (right is! SizedBox) ...[const SizedBox(height: 20), right],
            ],
          );
        }
        return Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(child: left),
            const SizedBox(width: 20),
            Expanded(child: right),
          ],
        );
      },
    );
  }

  Widget _card({
    required IconData icon,
    required String title,
    required String subtitle,
    required Widget child,
    Widget? footer,
  }) {
    return Container(
      padding: const EdgeInsets.all(24),
      decoration: accountCardDecoration(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 42,
                height: 42,
                decoration: BoxDecoration(
                  color: AppConstants.posGreenLight,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(icon, color: AppConstants.posGreen, size: 22),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: GoogleFonts.inter(
                        fontSize: 18,
                        fontWeight: FontWeight.w800,
                        color: AppConstants.posTextDark,
                      ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                    ),
                    Text(
                      subtitle,
                      style: GoogleFonts.inter(
                          fontSize: 13, color: AppConstants.posTextMedium).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 20),
          child,
          if (footer != null) ...[
            const SizedBox(height: 20),
            const Divider(height: 1, color: AppConstants.posBorder),
            const SizedBox(height: 16),
            footer,
          ],
        ],
      ),
    );
  }

  /// MySQL hands back an ISO timestamp; show the date part in a readable form
  /// and fall back to the raw string if it ever arrives in another shape.
  String? _formatCreatedAt(String? raw) {
    if (raw == null || raw.isEmpty) return null;

    final parsed = DateTime.tryParse(raw);
    if (parsed == null) return raw;

    const months = [
      'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
      'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
    ];
    final local = parsed.toLocal();
    return '${local.day} ${months[local.month - 1]} ${local.year}';
  }
}
