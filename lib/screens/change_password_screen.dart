import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../constants/app_constants.dart';
import '../services/account_service.dart';
import '../widgets/account_form.dart';
import '../widgets/api_error_toaster.dart';

/// Standalone Change Password screen, pushed from the Account page.
///
/// Kept off the Account form on purpose: a password change needs the current
/// password to authorise it, which has nothing to do with saving profile
/// fields, and mixing the two would let one Save button do two very different
/// things.
class ChangePasswordScreen extends StatefulWidget {
  const ChangePasswordScreen({super.key});

  @override
  State<ChangePasswordScreen> createState() => _ChangePasswordScreenState();
}

class _ChangePasswordScreenState extends State<ChangePasswordScreen> {
  final _formKey = GlobalKey<FormState>();

  final _currentCtrl = TextEditingController();
  final _newCtrl = TextEditingController();
  final _confirmCtrl = TextEditingController();

  bool _showCurrent = false;
  bool _showNew = false;
  bool _showConfirm = false;

  bool _isSaving = false;
  bool _isDone = false;
  String? _error;

  @override
  void dispose() {
    _currentCtrl.dispose();
    _newCtrl.dispose();
    _confirmCtrl.dispose();
    super.dispose();
  }

  /// Mirrors the backend's policy so the common failures are caught before a
  /// round trip. The backend still enforces it — this is convenience, not the
  /// security boundary.
  String? _validateNewPassword(String? value) {
    final password = value ?? '';
    if (password.isEmpty) return 'New password is required';
    if (password.length < 8) return 'Must be at least 8 characters';
    if (!RegExp(r'[A-Za-z]').hasMatch(password)) {
      return 'Must contain at least one letter';
    }
    if (!RegExp(r'[0-9]').hasMatch(password)) {
      return 'Must contain at least one number';
    }
    if (password == _currentCtrl.text) {
      return 'Must be different from your current password';
    }
    return null;
  }

  Future<void> _submit() async {
    setState(() => _error = null);

    if (!(_formKey.currentState?.validate() ?? false)) return;

    setState(() => _isSaving = true);

    final result = await AccountService.instance.changePassword(
      currentPassword: _currentCtrl.text,
      newPassword: _newCtrl.text,
      confirmPassword: _confirmCtrl.text,
    );

    if (!mounted) return;

    setState(() {
      _isSaving = false;
      if (result['success'] == true) {
        _isDone = true;
        // Clear the fields as soon as the change lands — no password lingers
        // in a controller after it has been used.
        _currentCtrl.clear();
        _newCtrl.clear();
        _confirmCtrl.clear();
      } else if (ApiErrorToaster.showIfStandardFailure(context, result: result)) {
        _error = null;
      } else {
        _error = result['message']?.toString();
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppConstants.posBackground,
      body: Column(
        children: [
          _buildHeader(),
          Expanded(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(28),
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 560),
                  child: _isDone ? _buildSuccessCard() : _buildFormCard(),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  // ── Header ──

  Widget _buildHeader() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
      decoration: const BoxDecoration(
        color: Colors.white,
        border: Border(bottom: BorderSide(color: AppConstants.posBorder)),
      ),
      child: Row(
        children: [
          IconButton(
            onPressed: () => Navigator.of(context).pop(),
            icon: const Icon(Icons.arrow_back_rounded,
                color: AppConstants.posTextDark),
            tooltip: 'Back to Account',
          ),
          const SizedBox(width: 4),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Change Password',
                  style: GoogleFonts.inter(
                    fontSize: 20,
                    fontWeight: FontWeight.w800,
                    color: AppConstants.posTextDark,
                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                ),
                const SizedBox(height: 2),
                Text(
                  'Confirm your current password, then choose a new one.',
                  style: GoogleFonts.inter(
                    fontSize: 13.5,
                    color: AppConstants.posTextMedium,
                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  // ── Form ──

  Widget _buildFormCard() {
    return Container(
      padding: const EdgeInsets.all(28),
      decoration: accountCardDecoration(),
      child: Form(
        key: _formKey,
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
                  child: const Icon(Icons.lock_reset_rounded,
                      color: AppConstants.posGreen, size: 22),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Text(
                    'Update your password',
                    style: GoogleFonts.inter(
                      fontSize: 17,
                      fontWeight: FontWeight.w800,
                      color: AppConstants.posTextDark,
                    ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 24),
            AccountTextField(
              label: 'Current Password',
              controller: _currentCtrl,
              obscureText: !_showCurrent,
              suffixIcon: _visibilityToggle(
                isVisible: _showCurrent,
                onToggle: () => setState(() => _showCurrent = !_showCurrent),
              ),
              validator: (v) => (v == null || v.isEmpty)
                  ? 'Current password is required'
                  : null,
            ),
            const SizedBox(height: 18),
            AccountTextField(
              label: 'New Password',
              controller: _newCtrl,
              obscureText: !_showNew,
              suffixIcon: _visibilityToggle(
                isVisible: _showNew,
                onToggle: () => setState(() => _showNew = !_showNew),
              ),
              validator: _validateNewPassword,
              helper: 'At least 8 characters, including a letter and a number.',
            ),
            const SizedBox(height: 18),
            AccountTextField(
              label: 'Confirm New Password',
              controller: _confirmCtrl,
              obscureText: !_showConfirm,
              suffixIcon: _visibilityToggle(
                isVisible: _showConfirm,
                onToggle: () => setState(() => _showConfirm = !_showConfirm),
              ),
              validator: (v) {
                if (v == null || v.isEmpty) {
                  return 'Please confirm your new password';
                }
                if (v != _newCtrl.text) return 'Passwords do not match';
                return null;
              },
            ),
            if (_error != null) ...[
              const SizedBox(height: 20),
              AccountFeedback(message: _error!, isError: true, asBanner: true),
            ],
            const SizedBox(height: 26),
            Row(
              children: [
                TextButton(
                  onPressed:
                      _isSaving ? null : () => Navigator.of(context).pop(),
                  style: TextButton.styleFrom(
                    foregroundColor: AppConstants.posTextMedium,
                    padding:
                        const EdgeInsets.symmetric(horizontal: 18, vertical: 16),
                  ),
                  child: Text('Cancel',
                      style: GoogleFonts.inter(
                          fontSize: 13.5, fontWeight: FontWeight.w600).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil'])),
                ),
                const Spacer(),
                ElevatedButton(
                  onPressed: _isSaving ? null : _submit,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppConstants.posGreen,
                    foregroundColor: Colors.white,
                    disabledBackgroundColor: const Color(0xFFE5E7EB),
                    disabledForegroundColor: AppConstants.posTextLight,
                    elevation: 0,
                    padding:
                        const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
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
                      : Text('Change Password',
                          style: GoogleFonts.inter(
                              fontSize: 13.5, fontWeight: FontWeight.w700).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil'])),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSuccessCard() {
    return Container(
      padding: const EdgeInsets.all(36),
      decoration: accountCardDecoration(),
      child: Column(
        children: [
          Container(
            width: 64,
            height: 64,
            decoration: const BoxDecoration(
              color: AppConstants.posGreenLight,
              shape: BoxShape.circle,
            ),
            child: const Icon(Icons.check_rounded,
                color: AppConstants.posGreen, size: 34),
          ),
          const SizedBox(height: 20),
          Text(
            'Password changed successfully',
            style: GoogleFonts.inter(
              fontSize: 18,
              fontWeight: FontWeight.w800,
              color: AppConstants.posTextDark,
            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
          ),
          const SizedBox(height: 8),
          Text(
            'Use your new password the next time you sign in.',
            textAlign: TextAlign.center,
            style: GoogleFonts.inter(
                fontSize: 13.5, color: AppConstants.posTextMedium).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
          ),
          const SizedBox(height: 26),
          ElevatedButton(
            onPressed: () => Navigator.of(context).pop(true),
            style: ElevatedButton.styleFrom(
              backgroundColor: AppConstants.posGreen,
              foregroundColor: Colors.white,
              elevation: 0,
              padding: const EdgeInsets.symmetric(horizontal: 26, vertical: 16),
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10)),
            ),
            child: Text('Back to Account',
                style: GoogleFonts.inter(
                    fontSize: 13.5, fontWeight: FontWeight.w700).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil'])),
          ),
        ],
      ),
    );
  }

  Widget _visibilityToggle({
    required bool isVisible,
    required VoidCallback onToggle,
  }) {
    return IconButton(
      onPressed: onToggle,
      icon: Icon(
        isVisible ? Icons.visibility_off_rounded : Icons.visibility_rounded,
        size: 19,
        color: AppConstants.posTextLight,
      ),
      tooltip: isVisible ? 'Hide password' : 'Show password',
    );
  }
}
