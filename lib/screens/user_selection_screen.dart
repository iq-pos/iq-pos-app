import 'dart:async';

import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../constants/app_constants.dart';
import '../data/business_details_sqlite.dart';
import '../data/user_sqlite.dart';
import '../models/business_module_config.dart';
import '../services/app_mode_controller.dart';
import '../services/auth_service.dart';
import '../services/business_module_service.dart';
import '../services/location_service.dart';
import '../services/session.dart';
import '../services/terminal_service.dart';
import '../widgets/api_error_toaster.dart';
import '../widgets/license_expired_dialog.dart';
import '../widgets/offline_mode_dialog.dart';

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
  bool _isRefreshing = false;
  String? _syncWarning;
  int _loadGeneration = 0;
  int? _validatingUserId;

  @override
  void initState() {
    super.initState();
    _loadUsers();
  }

  Future<void> _loadUsers({bool refreshFromApi = true}) async {
    final gen = ++_loadGeneration;
    setState(() {
      _isLoading = _users.isEmpty;
      _syncWarning = null;
    });
    final users = await UserSqlite.instance.getAllUsers();
    if (!mounted || gen != _loadGeneration) return;
    setState(() {
      _users = users;
      _isLoading = false;
    });

    unawaited(_syncModuleConfigForUsers(users, gen: gen));

    if (refreshFromApi &&
        users.isNotEmpty &&
        !AppModeController.instance.isOfflineMode) {
      await _refreshUsersFromApi(users, gen: gen);
    }
  }

  Future<void> _syncModuleConfigForUsers(
    List<StoredUserRecord> users, {
    required int gen,
  }) async {
    if (users.isEmpty) return;
    final preferred = users.firstWhere(
      (r) => r.isActive,
      orElse: () => users.first,
    );
    final bizId = preferred.user.businessId.trim();
    if (bizId.isEmpty) return;
    final savedTerm = await TerminalService.instance.getSavedTerminal(
      businessId: bizId,
    );
    final savedLoc = await LocationService.instance.loadSavedLocation(
      businessId: bizId,
    );
    final locId = savedTerm?.locationId ?? savedLoc?.id ?? 0;
    final localConfig =
        await BusinessDetailsSqlite.instance.getBusinessDetails(
              bizId,
              locationId: locId,
            ) ??
            (locId > 0
                ? await BusinessDetailsSqlite.instance.getBusinessDetails(
                    bizId,
                    locationId: 0,
                  )
                : null) ??
            preferred.moduleConfig;
    if (!mounted || gen != _loadGeneration) return;
    if (localConfig != null) {
      BusinessModuleService.instance.configNotifier.value = localConfig;
    }
    if (!AppModeController.instance.isOfflineMode) {
      unawaited(
        BusinessModuleService.instance.refreshFromBackend(
          bizId,
          locationId: locId > 0 ? locId : null,
        ),
      );
    }
  }

  /// Always attempts to validate/refresh locally cached users against the
  /// backend API in both Online and Offline Modes without removing cached
  /// entries if the network/server is unreachable.
  Future<void> _refreshUsersFromApi(
    List<StoredUserRecord> snapshot, {
    required int gen,
  }) async {
    final candidates =
        snapshot.where((r) => r.sessionToken.trim().isNotEmpty).toList();
    if (candidates.isEmpty) return;

    if (mounted && gen == _loadGeneration) {
      setState(() => _isRefreshing = true);
    }

    var anyUpdated = false;
    var hadNetworkFailure = false;

    for (final record in candidates) {
      if (!mounted || gen != _loadGeneration) return;
      final res = await AuthService.instance.validateStoredUser(record);
      if (!mounted || gen != _loadGeneration) return;

      if (res.isValid &&
          res.user != null &&
          res.token != null &&
          res.user!.id == record.user.id) {
        // Refresh cached profile/module metadata without silently swapping an
        // unselected user's stored session token before they actually sign in.
        await UserSqlite.instance.upsertUser(
          res.user!,
          sessionToken: record.sessionToken.trim().isNotEmpty
              ? record.sessionToken
              : res.token!,
          rawUserJson: res.rawUserJson,
        );
        anyUpdated = true;
      } else if (res.isNetworkError) {
        hadNetworkFailure = true;
      }
    }

    final refreshedUsers =
        anyUpdated ? await UserSqlite.instance.getAllUsers() : snapshot;
    if (!mounted || gen != _loadGeneration) return;
    setState(() {
      _users = refreshedUsers;
      _isRefreshing = false;
      _syncWarning = hadNetworkFailure
          ? 'Could not reach the server. Showing locally cached users.'
          : null;
    });
  }

  Future<void> _selectUser(StoredUserRecord record) async {
    if (_validatingUserId != null) return;
    setState(() => _validatingUserId = record.user.id);

    // Strict Offline Mode isolation: never call user validation API while offline.
    if (AppModeController.instance.isOfflineMode) {
      await _selectUserOffline(record);
      return;
    }

    final result = await AuthService.instance.validateStoredUser(record);
    if (!mounted) return;

    if (result.isValid && result.user != null && result.token != null) {
      if (AppModeController.instance.isOfflineMode) {
        await _activateAndRouteOffline(
          user: result.user!,
          token: result.token!,
          rawUserJson: result.rawUserJson,
          fallbackModuleConfig: record.moduleConfig,
        );
        return;
      }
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

    if (result.isLicenseExpired) {
      setState(() => _validatingUserId = null);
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

    // API unreachable: fall back to locally cached Offline Sign-In when Offline Mode is active.
    if (result.isNetworkError && AppModeController.instance.isOfflineMode) {
      await _selectUserOffline(record);
      return;
    }

    setState(() {
      _validatingUserId = null;
      if (result.isNetworkError) {
        _syncWarning =
            'Could not reach the server. Showing locally cached users.';
      }
    });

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
            style: GoogleFonts.inter(fontWeight: FontWeight.w600).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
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
              style: GoogleFonts.inter(fontWeight: FontWeight.w600).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
            ),
            backgroundColor: AppConstants.posRed,
          ),
        );
      return;
    }

    final tokenToUse = record.sessionToken.isNotEmpty
        ? record.sessionToken
        : 'offline-session-${record.user.id}';

    await _activateAndRouteOffline(
      user: record.user,
      token: tokenToUse,
      fallbackModuleConfig: record.moduleConfig,
    );
  }

  Future<void> _activateAndRouteOffline({
    required dynamic user,
    required String token,
    Map<String, dynamic>? rawUserJson,
    dynamic fallbackModuleConfig,
  }) async {
    final savedTerminal = await TerminalService.instance.getSavedTerminal(
      businessId: user.businessId as String,
    );
    final savedLocation = await LocationService.instance.loadSavedLocation(
      businessId: user.businessId as String,
    );

    // Keep the previously saved terminal & location bound during Offline Sign-In
    // so the user resumes straight into /main instead of hitting /terminal again.
    await activateAuthenticatedUser(
      user: user,
      token: token,
      rawUserJson: rawUserJson,
      preserveTerminal: savedTerminal != null,
    );

    if (savedTerminal != null) {
      await TerminalService.instance.selectTerminal(
        savedTerminal,
        location: (savedLocation != null &&
                (savedTerminal.locationId == null ||
                    savedLocation.id == savedTerminal.locationId))
            ? savedLocation
            : null,
      );

      final bizId = (user.businessId as String).trim();
      if (bizId.isNotEmpty) {
        final activeLocId = LocationService.instance.currentLocationId ??
            savedTerminal.locationId ??
            0;
        final localConfig =
            await BusinessDetailsSqlite.instance.getBusinessDetails(
                  bizId,
                  locationId: activeLocId,
                ) ??
                (activeLocId > 0
                    ? await BusinessDetailsSqlite.instance.getBusinessDetails(
                        bizId,
                        locationId: 0,
                      )
                    : null) ??
                fallbackModuleConfig;
        if (localConfig != null) {
          BusinessModuleService.instance.configNotifier.value = localConfig;
        }
      }

      await AuthService.instance.markCurrentUserActive();
      await startActiveTerminalServices();
      if (!mounted) return;
      Navigator.of(context).pushNamedAndRemoveUntil('/main', (_) => false);
      return;
    }

    if (!mounted) return;
    Navigator.of(context).pushNamedAndRemoveUntil('/terminal', (_) => false);
  }

  Future<bool> _promptOfflinePasswordDialog(StoredUserRecord record) async {
    final verified = await showDialog<bool>(
      context: context,
      barrierDismissible: true,
      builder: (_) => _OfflinePasswordDialog(record: record),
    );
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
            child: Stack(
              children: [
                Column(
                  children: [
                    _buildFixedHeader(context),
                    Expanded(child: _buildScrollableUserList(context)),
                    _buildFixedSignInFooter(),
                  ],
                ),
                ValueListenableBuilder<BusinessModuleConfig>(
                  valueListenable: BusinessModuleService.instance.configNotifier,
                  builder: (context, moduleConfig, _) {
                    if (!moduleConfig.isOnlineModeEnabled) {
                      return const SizedBox.shrink();
                    }
                    return Positioned(
                      top: 10,
                      right: 16,
                      child: PosModeSwitchPill(
                        showLabel: MediaQuery.sizeOf(context).width >= 520,
                        allowOnlineSwitchWithoutSession: true,
                        onSwitchedToOffline: _loadUsers,
                        onSwitchedToOnline: _loadUsers,
                      ),
                    );
                  },
                ),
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
            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 6),
          Text(
            'Choose your account to verify access and continue',
            style: GoogleFonts.inter(
              fontSize: 14.5,
              color: const Color(0xFF6B7280),
            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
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
      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (_syncWarning != null) ...[
            _buildSyncWarningBanner(_syncWarning!),
            const SizedBox(height: 16),
          ],
          Container(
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
                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                ),
                const SizedBox(height: 6),
                Text(
                  'Sign in below to add your POS account.',
                  style: GoogleFonts.inter(
                    fontSize: 13.5,
                    color: AppConstants.posTextMedium,
                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                ),
              ],
            ),
          ),
        ],
      );
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final wide = constraints.maxWidth >= 620;
        final cardWidth = wide
            ? (constraints.maxWidth - 18) / 2
            : constraints.maxWidth;

        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (_syncWarning != null) ...[
              _buildSyncWarningBanner(_syncWarning!),
              const SizedBox(height: 16),
            ],
            Wrap(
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
            ),
          ],
        );
      },
    );
  }

  Widget _buildSyncWarningBanner(String message) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: const Color(0xFFFFFBEB),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFFFDE68A)),
      ),
      child: Row(
        children: [
          const Icon(
            Icons.wifi_off_rounded,
            color: Color(0xFFD97706),
            size: 19,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              message,
              style: GoogleFonts.inter(
                fontSize: 13,
                fontWeight: FontWeight.w500,
                color: const Color(0xFF92400E),
              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
            ),
          ),
          const SizedBox(width: 8),
          TextButton.icon(
            key: const Key('user_selection_try_again_btn'),
            onPressed: _isRefreshing ? null : _loadUsers,
            icon: _isRefreshing
                ? const SizedBox(
                    width: 14,
                    height: 14,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: Color(0xFF92400E),
                    ),
                  )
                : const Icon(Icons.refresh_rounded, size: 16),
            label: Text(
              'Try Again',
              style: GoogleFonts.inter(
                fontSize: 12.5,
                fontWeight: FontWeight.w700,
              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
            ),
            style: TextButton.styleFrom(
              foregroundColor: const Color(0xFF92400E),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            ),
          ),
        ],
      ),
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
                      ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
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
                        ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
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
                              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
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
                              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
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
                          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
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
              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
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
                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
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

class _OfflinePasswordDialog extends StatefulWidget {
  final StoredUserRecord record;

  const _OfflinePasswordDialog({required this.record});

  @override
  State<_OfflinePasswordDialog> createState() => _OfflinePasswordDialogState();
}

class _OfflinePasswordDialogState extends State<_OfflinePasswordDialog> {
  final TextEditingController _ctrl = TextEditingController();
  String _errorText = '';
  bool _obscure = true;
  bool _submitting = false;

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  String _initials(String name) {
    final parts = name
        .trim()
        .split(RegExp(r'\s+'))
        .where((s) => s.isNotEmpty)
        .toList();
    if (parts.isEmpty) return 'U';
    if (parts.length == 1) {
      return parts.first.substring(0, parts.first.length >= 2 ? 2 : 1).toUpperCase();
    }
    return '${parts.first[0]}${parts.last[0]}'.toUpperCase();
  }

  Future<void> _submit() async {
    if (_submitting) return;
    setState(() => _submitting = true);
    final ok = await UserSqlite.instance.verifyOfflineCredential(
      widget.record.user.id,
      _ctrl.text,
    );
    if (!mounted) return;
    if (ok) {
      Navigator.of(context).pop(true);
    } else {
      setState(() {
        _submitting = false;
        _errorText = 'Incorrect password for ${widget.record.user.username}.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final user = widget.record.user;
    final role = user.role.trim().isEmpty ? 'Staff' : user.role.trim();
    final isAdmin = role.toLowerCase() == 'admin';
    final roleBg = isAdmin
        ? AppConstants.posGreenLight
        : const Color(0xFFEFF6FF);
    final roleBorder = isAdmin
        ? AppConstants.posGreenBorder
        : const Color(0xFFBFDBFE);
    final roleFg = isAdmin
        ? AppConstants.posGreenDark
        : const Color(0xFF1D4ED8);
    final hasError = _errorText.isNotEmpty;

    return Dialog(
      backgroundColor: Colors.white,
      surfaceTintColor: Colors.white,
      insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      clipBehavior: Clip.antiAlias,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Tinted banner header
              Container(
                padding: const EdgeInsets.fromLTRB(20, 18, 12, 16),
                decoration: const BoxDecoration(
                  color: AppConstants.posGreenLight,
                  border: Border(
                    bottom: BorderSide(
                      color: AppConstants.posGreenBorder,
                      width: 1,
                    ),
                  ),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    Container(
                      width: 44,
                      height: 44,
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(13),
                        border: Border.all(
                          color: AppConstants.posGreenBorder,
                        ),
                        boxShadow: [
                          BoxShadow(
                            color: AppConstants.posGreen.withValues(alpha: 0.14),
                            blurRadius: 10,
                            offset: const Offset(0, 3),
                          ),
                        ],
                      ),
                      child: const Icon(
                        Icons.lock_rounded,
                        color: AppConstants.posGreenDark,
                        size: 22,
                      ),
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Offline Sign In',
                            style: GoogleFonts.inter(
                              fontSize: 17,
                              fontWeight: FontWeight.w800,
                              color: AppConstants.posTextDark,
                              letterSpacing: -0.2,
                            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            'Verify your password to continue offline',
                            style: GoogleFonts.inter(
                              fontSize: 12.5,
                              color: AppConstants.posTextMedium,
                              fontWeight: FontWeight.w500,
                            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      tooltip: 'Close',
                      onPressed: _submitting
                          ? null
                          : () => Navigator.of(context).pop(false),
                      style: IconButton.styleFrom(
                        foregroundColor: AppConstants.posTextMedium,
                      ),
                      icon: const Icon(Icons.close_rounded, size: 20),
                    ),
                  ],
                ),
              ),

              // Body
              Padding(
                padding: const EdgeInsets.fromLTRB(22, 20, 22, 20),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // Selected user summary card
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: const Color(0xFFF8FAFC),
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(color: AppConstants.posBorderMedium),
                      ),
                      child: Row(
                        children: [
                          Container(
                            width: 44,
                            height: 44,
                            decoration: BoxDecoration(
                              gradient: LinearGradient(
                                colors: isAdmin
                                    ? const [
                                        AppConstants.posGreen,
                                        AppConstants.posGreenDark,
                                      ]
                                    : const [
                                        Color(0xFF3B82F6),
                                        Color(0xFF1D4ED8),
                                      ],
                                begin: Alignment.topLeft,
                                end: Alignment.bottomRight,
                              ),
                              borderRadius: BorderRadius.circular(12),
                            ),
                            alignment: Alignment.center,
                            child: Text(
                              _initials(user.username),
                              style: GoogleFonts.inter(
                                fontSize: 15,
                                fontWeight: FontWeight.w800,
                                color: Colors.white,
                              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    Flexible(
                                      child: Text(
                                        user.username,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: GoogleFonts.inter(
                                          fontSize: 14.5,
                                          fontWeight: FontWeight.w700,
                                          color: AppConstants.posTextDark,
                                        ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 8,
                                        vertical: 2.5,
                                      ),
                                      decoration: BoxDecoration(
                                        color: roleBg,
                                        borderRadius: BorderRadius.circular(999),
                                        border: Border.all(color: roleBorder),
                                      ),
                                      child: Text(
                                        role,
                                        style: GoogleFonts.inter(
                                          fontSize: 10.5,
                                          fontWeight: FontWeight.w700,
                                          color: roleFg,
                                        ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                      ),
                                    ),
                                  ],
                                ),
                                if (user.email.trim().isNotEmpty) ...[
                                  const SizedBox(height: 3),
                                  Text(
                                    user.email.trim(),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: GoogleFonts.inter(
                                      fontSize: 12,
                                      color: AppConstants.posTextMedium,
                                    ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 18),
                    Text(
                      'Password',
                      style: GoogleFonts.inter(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w700,
                        color: AppConstants.posTextDark,
                      ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                    ),
                    const SizedBox(height: 7),
                    TextField(
                      controller: _ctrl,
                      obscureText: _obscure,
                      autofocus: true,
                      enabled: !_submitting,
                      onChanged: (_) {
                        if (_errorText.isNotEmpty) {
                          setState(() => _errorText = '');
                        }
                      },
                      onSubmitted: (_) => _submit(),
                      style: GoogleFonts.inter(
                        fontSize: 14,
                        fontWeight: FontWeight.w500,
                        color: AppConstants.posTextDark,
                      ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                      decoration: InputDecoration(
                        hintText: 'Enter password for ${user.username}',
                        hintStyle: GoogleFonts.inter(
                          fontSize: 13,
                          color: AppConstants.posTextLight,
                        ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                        filled: true,
                        fillColor: const Color(0xFFF8FAFC),
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 14,
                        ),
                        prefixIcon: const Icon(
                          Icons.key_rounded,
                          size: 19,
                          color: AppConstants.posTextMedium,
                        ),
                        suffixIcon: IconButton(
                          tooltip: _obscure ? 'Show password' : 'Hide password',
                          icon: Icon(
                            _obscure
                                ? Icons.visibility_off_outlined
                                : Icons.visibility_outlined,
                            size: 19,
                            color: AppConstants.posTextMedium,
                          ),
                          onPressed: () => setState(() => _obscure = !_obscure),
                        ),
                        enabledBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(12),
                          borderSide: BorderSide(
                            color: hasError
                                ? AppConstants.posRed
                                : AppConstants.posBorderMedium,
                            width: hasError ? 1.4 : 1.0,
                          ),
                        ),
                        focusedBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(12),
                          borderSide: BorderSide(
                            color: hasError
                                ? AppConstants.posRed
                                : AppConstants.posGreen,
                            width: 1.6,
                          ),
                        ),
                        disabledBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(12),
                          borderSide: const BorderSide(
                            color: AppConstants.posBorder,
                          ),
                        ),
                      ),
                    ),
                    if (hasError) ...[
                      const SizedBox(height: 10),
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 11,
                          vertical: 8,
                        ),
                        decoration: BoxDecoration(
                          color: AppConstants.posRedLight,
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: const Color(0xFFFECACA)),
                        ),
                        child: Row(
                          children: [
                            const Icon(
                              Icons.error_outline_rounded,
                              size: 16,
                              color: AppConstants.posRed,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                _errorText,
                                style: GoogleFonts.inter(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                  color: AppConstants.posRed,
                                ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ] else ...[
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          const Icon(
                            Icons.offline_bolt_outlined,
                            size: 14,
                            color: AppConstants.posTextLight,
                          ),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              'Uses your locally cached credential while offline.',
                              style: GoogleFonts.inter(
                                fontSize: 11.5,
                                color: AppConstants.posTextMedium,
                              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ],
                ),
              ),

              // Footer actions
              Container(
                padding: const EdgeInsets.fromLTRB(22, 14, 22, 18),
                decoration: const BoxDecoration(
                  color: Colors.white,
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
                          onPressed: _submitting
                              ? null
                              : () => Navigator.of(context).pop(false),
                          style: OutlinedButton.styleFrom(
                            foregroundColor: AppConstants.posTextDark,
                            backgroundColor: Colors.white,
                            side: const BorderSide(
                              color: AppConstants.posBorderMedium,
                            ),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(11),
                            ),
                          ),
                          child: Text(
                            'Cancel',
                            style: GoogleFonts.inter(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w600,
                            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: SizedBox(
                        height: 44,
                        child: ElevatedButton.icon(
                          onPressed: _submitting ? null : _submit,
                          style: ElevatedButton.styleFrom(
                            backgroundColor: AppConstants.posGreen,
                            foregroundColor: Colors.white,
                            disabledBackgroundColor:
                                AppConstants.posGreen.withValues(alpha: 0.6),
                            disabledForegroundColor: Colors.white,
                            elevation: 0,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(11),
                            ),
                          ),
                          icon: _submitting
                              ? const SizedBox(
                                  width: 16,
                                  height: 16,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: Colors.white,
                                  ),
                                )
                              : const Icon(Icons.lock_open_rounded, size: 17),
                          label: Text(
                            'Unlock',
                            style: GoogleFonts.inter(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w700,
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
