import 'dart:async';
import 'package:flutter/foundation.dart';
import '../data/business_details_sqlite.dart';
import '../data/user_sqlite.dart';
import '../models/user_model.dart';
import '../screens/login_screen.dart';
import 'app_mode_controller.dart';
import 'auth_service.dart';
import 'business_module_service.dart';
import 'location_service.dart';
import 'settings_service.dart';
import 'terminal_service.dart';

/// Result snapshot of the startup license validation check.
class StartupLicenseResult {
  final bool isExpired;
  final String? expirationDate;
  final int? licenseDaysRemaining;
  final String? businessId;
  final String? customerId;
  final String? businessName;
  final bool canRenew;

  const StartupLicenseResult({
    required this.isExpired,
    this.expirationDate,
    this.licenseDaysRemaining,
    this.businessId,
    this.customerId,
    this.businessName,
    this.canRenew = false,
  });

  /// Map suitable for passing directly into [LicenseExpiredDialog.show].
  Map<String, dynamic> toDialogResponse() => {
        'expiration_date': expirationDate,
        'license_days_remaining': licenseDaysRemaining,
        'business_name': businessName,
        'customer_id': customerId,
        'can_renew': canRenew,
        'renewal_status': 'None',
      };
}

/// Validates license state upon POS application launch.
///
/// Execution Flow:
/// 1. Calls existing POS Modules API with a strict network timeout to avoid hanging.
/// 2. Retrieves and updates existing locally stored License Expiration Date in SharedPreferences.
/// 3. Validates the stored expiration date before displaying the Login screen.
/// 4. Provides [isExpired] status to prevent unauthorized POS login when expired.
class StartupLicenseService {
  StartupLicenseService._();
  static final StartupLicenseService instance = StartupLicenseService._();

  /// Maximum time allowed for startup network verification.
  /// Strictly prevents application from remaining stuck on loading screens.
  @visibleForTesting
  Duration networkTimeout = const Duration(seconds: 4);

  /// Central cached result from the last startup check.
  StartupLicenseResult? _lastResult;
  StartupLicenseResult? get lastResult => _lastResult;

  /// Executes startup validation sequence.
  Future<StartupLicenseResult> validateStartupLicense() async {
    UserModel? storedUser;
    try {
      storedUser = await AuthService.instance.getStoredUser();
      if (storedUser == null) {
        final activeRecord = await UserSqlite.instance.getActiveUser();
        if (activeRecord != null) {
          storedUser = activeRecord.user;
        }
      }
    } catch (e) {
      debugPrint('[StartupLicenseService] Error reading stored user: $e');
    }

    var businessId = storedUser?.businessId ?? '';
    if (businessId.isEmpty) {
      businessId = BusinessModuleService.instance.currentConfig.businessId;
    }
    if (businessId.isEmpty) {
      try {
        final latest = await BusinessDetailsSqlite.instance.getLatestBusinessDetails();
        businessId = latest?.businessId ?? '';
      } catch (_) {}
    }

    // Ensure stored location/terminal are loaded in memory before hitting
    // location-scoped endpoints (/api/account/modules & /api/settings/sync).
    if (!LocationService.instance.hasLocation &&
        !TerminalService.instance.hasTerminal) {
      try {
        await TerminalService.instance.loadStoredTerminal();
      } catch (_) {}
    }

    // 1 & 2: Call existing POS Modules API to retrieve and update local expiration date
    // Strict Mode-Based Execution: NEVER call backend APIs on startup when Offline Mode is active.
    if (businessId.isNotEmpty && !AppModeController.instance.isOfflineMode) {
      try {
        await BusinessModuleService.instance
            .refreshFromBackend(businessId)
            .timeout(networkTimeout);

        // Re-read updated user to obtain latest locally persisted expiration date
        storedUser = await AuthService.instance.getStoredUser();
      } catch (e) {
        debugPrint('[StartupLicenseService] POS Modules API check error / offline: $e');
        // Network failed or device offline: proceed gracefully using existing locally stored date
      }

      // Immediately after existing POS Modules API call: add ONE Settings API call and store in local database
      try {
        await SettingsService.instance
            .syncSettings()
            .timeout(networkTimeout);
      } catch (e) {
        debugPrint('[StartupLicenseService] Settings API sync error / offline: $e');
      }
    }

    // Retrieve the locally updated Business Expiration Date from SQLite and stored user
    final activeLocId = LocationService.instance.currentLocationId ?? 0;
    final localDetails = businessId.isNotEmpty
        ? (await BusinessDetailsSqlite.instance.getBusinessDetails(
              businessId,
              locationId: activeLocId,
            ) ??
            (activeLocId > 0
                ? await BusinessDetailsSqlite.instance.getBusinessDetails(
                    businessId,
                    locationId: 0,
                  )
                : null))
        : null;
    final expirationDate = localDetails?.expirationDate ?? storedUser?.expirationDate;
    final daysRemaining = localDetails?.licenseDaysRemaining ?? storedUser?.licenseDaysRemaining;
    final isExpired = AuthService.instance.isLicenseExpired(expirationDate);

    if (isExpired) {
      LoginScreen.resetStartupPopup();
    }

    final result = StartupLicenseResult(
      isExpired: isExpired,
      expirationDate: expirationDate,
      licenseDaysRemaining: daysRemaining,
      businessId: businessId,
      customerId: storedUser?.customerId,
      businessName: localDetails?.companyName ?? storedUser?.companyName,
      canRenew: storedUser?.isAdmin == true,
    );

    _lastResult = result;
    return result;
  }
}
