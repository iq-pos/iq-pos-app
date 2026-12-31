import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';
import 'constants/app_constants.dart';
import 'constants/app_fonts.dart';
import 'data/business_details_sqlite.dart';
import 'data/order_sqlite.dart';
import 'data/user_sqlite.dart';
import 'models/location_model.dart';
import 'models/terminal_model.dart';
import 'screens/app_restart_loading_screen.dart';
import 'screens/app_update_screen.dart';
import 'screens/login_screen.dart';
import 'screens/register_screen.dart';
import 'screens/main_screen.dart';
import 'screens/terminal_selection_screen.dart';
import 'screens/user_selection_screen.dart';
import 'printing/inbuilt_printer.dart';
import 'services/app_mode_controller.dart';
import 'services/auth_service.dart';
import 'services/business_module_service.dart';
import 'services/license_reminder_service.dart';
import 'services/location_service.dart';
import 'services/image_sync_service.dart';
import 'services/offline_sync_service.dart';
import 'services/session.dart';
import 'services/startup_license_service.dart';
import 'services/terminal_service.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // Initialize local image storage directory before rendering the first frame
  // so cached product images load directly from Android storage with zero network calls.
  await ImageSyncService.instance.initialize();
  await AppModeController.instance.init();
  unawaited(OfflineSyncService.instance.configureAutoSwitchOnline());
  unawaited(OrderSqlite.instance.refreshAppModeQueueCounts());

  // Automatically detect and initialize supported built-in printers (SUNMI, iMin, PAX)
  // on Android without blocking startup or requiring manual setup.
  unawaited(InbuiltPrinterManager.instance.autoDetectAndInitialize());

  // Enable immersive sticky full-screen mode when the app launches:
  // Hides the Android status bar and navigation bar by default, while allowing
  // them to temporarily appear via system edge-swipe gestures and auto-hide afterward.
  await SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);

  // Always open onto the App Update Check screen first before any login/home screen.
  // Existing startup license validation and session restoration run when continuing
  // into the resolved POS route.
  runApp(
    RestartWidget(
      initialRoute: '/update-check',
      builder: (route) => POSApp(
        initialRoute: route,
        onResolveNextRoute: resolvePostUpdateStartupRoute,
      ),
    ),
  );
}

/// Validates previously stored `(business_id, location_id, terminal_id)` against
/// the backend on cold start before loading `/main` or syncing branch settings.
///
/// Offline startups safely preserve matching local bindings, while definitive
/// backend denials (deactivated branch, revoked staff location, or deactivated/moved
/// terminal) clear the stale binding so [resolveStartupRoute] redirects to `/terminal`.
Future<void> validateRestoredTerminalContext() async {
  TerminalService.instance.setStartupNotice(null);
  final user = await AuthService.instance.getStoredUser();
  final savedTerminal = await TerminalService.instance.loadStoredTerminal();
  if (user == null || savedTerminal == null) {
    if (savedTerminal == null) {
      await LocationService.instance.clearLocation();
    }
    return;
  }

  final bizId = user.businessId.trim();
  if (bizId.isEmpty || savedTerminal.businessId.trim() != bizId) {
    await TerminalService.instance.clearTerminal(
      clearPersistent: !AppModeController.instance.isOfflineMode,
    );
    TerminalService.instance.setStartupNotice(
      'Saved terminal did not match the signed-in business. Please choose a location and terminal.',
    );
    return;
  }

  // Strict Mode-Based Execution: in Offline Mode, rely strictly on saved local terminal/location bindings.
  // Pending and Rejected terminals are blocked even in Offline Mode.
  if (AppModeController.instance.isOfflineMode) {
    if (!savedTerminal.isApproved) {
      await TerminalService.instance.clearSelectedTerminalPreserveLocation();
      TerminalService.instance.setStartupNotice(
        savedTerminal.isRejectedApproval
            ? 'Terminal "${savedTerminal.terminalName}" has been rejected by Super Admin and cannot be used offline. Please choose another terminal.'
            : 'Terminal "${savedTerminal.terminalName}" is pending Super Admin approval and cannot be used offline.',
      );
    }
    return;
  }

  final locRes = await LocationService.instance.fetchActiveLocations(
    businessId: bizId,
    timeout: const Duration(seconds: 6),
  );

  if (locRes.unauthorized) {
    await TerminalService.instance.clearTerminal(clearPersistent: true);
    TerminalService.instance.setStartupNotice(
      locRes.message ??
          'Your branch access changed. Please select an authorized location and terminal.',
    );
    return;
  }

  if (!locRes.supported) {
    // Offline or legacy server without /api/locations: enforce local consistency.
    final storedLocId = LocationService.instance.currentLocationId;
    if (storedLocId != null &&
        savedTerminal.locationId != null &&
        storedLocId != savedTerminal.locationId) {
      await TerminalService.instance.clearTerminal();
    }
    return;
  }

  final targetLocId =
      LocationService.instance.currentLocationId ?? savedTerminal.locationId;
  LocationModel? matchedLoc;
  if (targetLocId != null && targetLocId > 0) {
    for (final loc in locRes.locations) {
      if (loc.id == targetLocId) {
        matchedLoc = loc;
        break;
      }
    }
  }

  if (matchedLoc == null) {
    await TerminalService.instance.clearTerminal(clearPersistent: true);
    TerminalService.instance.setStartupNotice(
      locRes.locations.isEmpty
          ? 'No active branches are assigned to your account.'
          : 'Your previously selected branch is no longer active or accessible. Please choose a location and terminal.',
    );
    return;
  }

  await LocationService.instance.saveLocation(matchedLoc);

  final termRes = await TerminalService.instance.fetchTerminals(
    locationId: matchedLoc.id,
  );
  if (termRes['unauthorized'] == true) {
    await TerminalService.instance.clearTerminal();
    TerminalService.instance.setStartupNotice(
      'Unable to verify terminal permissions. Please select a terminal again.',
    );
    return;
  }

  if (termRes['success'] == true) {
    final terminals = (termRes['terminals'] as List<dynamic>? ?? [])
        .whereType<TerminalModel>()
        .toList();
    TerminalModel? matchedTerminal;
    for (final t in terminals) {
      if (t.id == savedTerminal.id) {
        matchedTerminal = t;
        break;
      }
    }
    if (matchedTerminal == null ||
        (matchedTerminal.locationId != null &&
            matchedTerminal.locationId != matchedLoc.id)) {
      await TerminalService.instance.clearTerminal(clearPersistent: true);
      TerminalService.instance.setStartupNotice(
        'Terminal "${savedTerminal.terminalName}" is no longer active in ${matchedLoc.name}. Please choose a terminal.',
      );
      return;
    }

    // Situation 1 — Application Launch: validate device pairing & approval ONCE.
    final deviceCheck = await TerminalService.instance.checkDevice(
      terminal: matchedTerminal,
      locationId: matchedLoc.id,
    );

    if (deviceCheck.outcome == DeviceCheckOutcome.approvalPending ||
        deviceCheck.outcome == DeviceCheckOutcome.approvalRejected) {
      await TerminalService.instance.clearSelectedTerminalPreserveLocation();
      TerminalService.instance.setStartupNotice(deviceCheck.message);
      return;
    }

    if (deviceCheck.outcome == DeviceCheckOutcome.deviceConflict) {
      await TerminalService.instance.clearSelectedTerminalPreserveLocation();
      TerminalService.instance.setPendingPairingConflict(
        PendingPairingConflict(
          terminal: deviceCheck.terminal ?? matchedTerminal,
          location: matchedLoc,
          existingDeviceName:
              deviceCheck.existingDeviceName ?? 'Another Device',
          existingDeviceId: deviceCheck.existingDeviceId,
        ),
      );
      TerminalService.instance.setStartupNotice(
        'Terminal "${matchedTerminal.terminalName}" is already paired with ${deviceCheck.existingDeviceName ?? 'another device'}. Confirm pairing or choose another terminal.',
      );
      return;
    }

    if (deviceCheck.outcome == DeviceCheckOutcome.networkError &&
        !matchedTerminal.isApproved) {
      await TerminalService.instance.clearSelectedTerminalPreserveLocation();
      TerminalService.instance.setStartupNotice(
        matchedTerminal.isRejectedApproval
            ? 'Terminal "${matchedTerminal.terminalName}" has been rejected by Super Admin.'
            : 'Terminal "${matchedTerminal.terminalName}" is pending Super Admin approval.',
      );
      return;
    }

    if (deviceCheck.outcome == DeviceCheckOutcome.inactive ||
        deviceCheck.outcome == DeviceCheckOutcome.notFound) {
      await TerminalService.instance.clearSelectedTerminalPreserveLocation();
      TerminalService.instance.setStartupNotice(deviceCheck.message);
      return;
    }

    await TerminalService.instance.selectTerminal(
      deviceCheck.terminal ?? matchedTerminal,
      location: matchedLoc,
    );
  }
}

/// Executes the existing startup session restoration, license check, route
/// resolution, and terminal service initialization once the update screen continues.
Future<String> resolvePostUpdateStartupRoute() async {
  // Restore any active SQLite user credentials before validating context & license.
  if (!await AuthService.instance.isLoggedIn()) {
    final activeRecord = await UserSqlite.instance.getActiveUser();
    if (activeRecord != null && activeRecord.sessionToken.trim().isNotEmpty) {
      await AuthService.instance.restoreActiveUserSession(activeRecord);
    }
  }

  // Load & validate stored `(business_id, location_id, terminal_id)` BEFORE syncing
  // modules/settings so `X-Location-Id` targets the restored branch cleanly.
  await validateRestoredTerminalContext();

  // Validate license on startup (calls POS Modules API & Settings Sync with validated X-Location-Id)
  final licenseResult =
      await StartupLicenseService.instance.validateStartupLicense();
  final nextRoute = await resolveStartupRoute(
    licenseExpired: licenseResult.isExpired,
  );

  if (nextRoute == '/main') {
    unawaited(startActiveTerminalServices());
  }

  return nextRoute;
}

/// Resolves which screen the app opens onto on normal startup or reopen.
///
/// If an active user (`is_active = 1`) exists in local SQLite, restores their
/// session directly into `/main` (when a terminal is saved) or `/terminal`
/// without forcing `/user-selection`. Opens `/user-selection` only after logout
/// (when stored users exist with `is_active = 0`), or `/login` on first launch
/// or license expiry.
Future<String> resolveStartupRoute({required bool licenseExpired}) async {
  final isLoggedIn = await AuthService.instance.isLoggedIn();
  var hasStoredUsers = await UserSqlite.instance.hasUsers();

  // Backfill any pre-existing active user into SQLite on first upgrade.
  if (!hasStoredUsers && isLoggedIn) {
    final storedUser = await AuthService.instance.getStoredUser();
    final storedToken = await AuthService.instance.getToken();
    if (storedUser != null && storedToken != null && storedToken.isNotEmpty) {
      final savedTerminal = await TerminalService.instance.loadStoredTerminal();
      await UserSqlite.instance.upsertUser(
        storedUser,
        sessionToken: storedToken,
        isActive: savedTerminal != null,
      );
      hasStoredUsers = true;
    }
  }

  if (licenseExpired) {
    if (isLoggedIn || await UserSqlite.instance.getActiveUser() != null) {
      await signOut();
    }
    return '/login';
  }

  final activeRecord = await UserSqlite.instance.getActiveUser();
  if (activeRecord != null && activeRecord.sessionToken.trim().isNotEmpty) {
    await AuthService.instance.restoreActiveUserSession(activeRecord);
    final savedTerminal = await TerminalService.instance.loadStoredTerminal();
    final bizId = activeRecord.user.businessId;
    if (bizId.isNotEmpty) {
      final activeLocId = LocationService.instance.currentLocationId ??
          savedTerminal?.locationId ??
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
                  : null);
      final fallbackConfig = activeRecord.moduleConfig;
      if (localConfig != null) {
        BusinessModuleService.instance.configNotifier.value = localConfig;
      } else if (fallbackConfig != null) {
        BusinessModuleService.instance.configNotifier.value = fallbackConfig;
      }
    }
    return savedTerminal != null ? '/main' : '/terminal';
  }

  if (hasStoredUsers) {
    await signOut();
    return '/user-selection';
  }

  return '/login';
}

/// Root application widget that enables completely restarting the app lifecycle
/// and reconstructing the entire widget tree from scratch with a fresh route.
class RestartWidget extends StatefulWidget {
  final Widget Function(String route) builder;
  final String initialRoute;

  const RestartWidget({
    super.key,
    required this.builder,
    required this.initialRoute,
  });

  /// Triggers a complete application restart from the root widget.
  static void restartApp(BuildContext context, {String nextRoute = '/login'}) {
    POSApp.resetNavigatorKey();
    final state = context.findAncestorStateOfType<_RestartWidgetState>();
    if (state != null) {
      state.restartApp(nextRoute: nextRoute);
    } else {
      try {
        Navigator.of(context).pushNamedAndRemoveUntil(nextRoute, (route) => false);
      } catch (_) {
        Navigator.of(context).pushAndRemoveUntil(
          MaterialPageRoute(builder: (_) => const LoginScreen()),
          (route) => false,
        );
      }
    }
  }

  @override
  State<RestartWidget> createState() => _RestartWidgetState();
}

class _RestartWidgetState extends State<RestartWidget> {
  Key _key = UniqueKey();
  late String _currentRoute;

  @override
  void initState() {
    super.initState();
    _currentRoute = widget.initialRoute;
  }

  void restartApp({String nextRoute = '/login'}) {
    POSApp.resetNavigatorKey();
    setState(() {
      _currentRoute = nextRoute;
      _key = UniqueKey();
    });
  }

  @override
  Widget build(BuildContext context) {
    return KeyedSubtree(
      key: _key,
      child: widget.builder(_currentRoute),
    );
  }
}

class POSApp extends StatefulWidget {
  static GlobalKey<NavigatorState> navigatorKey = GlobalKey<NavigatorState>();

  /// Resets the navigator key so that subsequent application rebuilds create a
  /// completely fresh [NavigatorState] starting at the new initialRoute instead of
  /// retaining the previous route stack.
  static void resetNavigatorKey() {
    navigatorKey = GlobalKey<NavigatorState>();
  }

  final String initialRoute;
  final Future<String> Function()? onResolveNextRoute;

  const POSApp({
    super.key,
    required this.initialRoute,
    this.onResolveNextRoute,
  });

  @override
  State<POSApp> createState() => _POSAppState();
}

class _POSAppState extends State<POSApp> {
  Timer? _licenseReminderTimer;

  @override
  void initState() {
    super.initState();
    if (widget.initialRoute != '/update-check') {
      _scheduleLicenseReminder();
    }
  }

  void _scheduleLicenseReminder() {
    _licenseReminderTimer?.cancel();
    _licenseReminderTimer = Timer(
      LicenseReminderService.instance.startupDelay,
      () {
        if (!mounted) return;
        LicenseReminderService.instance.checkAndShowIfNeeded(
          () => POSApp.navigatorKey.currentState?.overlay?.context ??
              POSApp.navigatorKey.currentContext,
        );
      },
    );
  }

  @override
  void dispose() {
    _licenseReminderTimer?.cancel();
    _licenseReminderTimer = null;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      navigatorKey: POSApp.navigatorKey,
      title: 'IQ Pos',
      debugShowCheckedModeBanner: false,
      theme: _buildTheme(),
      initialRoute: widget.initialRoute,
      routes: {
        '/update-check': (_) => AppUpdateScreen(
              resolveNextRoute:
                  widget.onResolveNextRoute ?? resolvePostUpdateStartupRoute,
              onNavigateNext: (nextRoute) {
                _scheduleLicenseReminder();
                POSApp.navigatorKey.currentState?.pushNamedAndRemoveUntil(
                  nextRoute,
                  (_) => false,
                );
              },
            ),
        '/login': (_) => const LoginScreen(),
        '/user-selection': (_) => const UserSelectionScreen(),
        '/register': (_) => const RegisterScreen(),
        '/terminal': (_) => const TerminalSelectionScreen(),
        '/main': (_) => const MainScreen(),
        '/restart': (_) => const AppRestartLoadingScreen(),
      },
    );
  }

  ThemeData _buildTheme() {
    final base = ThemeData.dark();
    return base.copyWith(
      scaffoldBackgroundColor: AppConstants.backgroundDark,
      colorScheme: const ColorScheme.dark(
        primary: AppConstants.primary,
        secondary: AppConstants.accent,
        surface: AppConstants.surfaceDark,
        error: AppConstants.error,
      ),
      textTheme: withTamilFallback(
        GoogleFonts.interTextTheme(base.textTheme).apply(
          bodyColor: AppConstants.textPrimary,
          displayColor: AppConstants.textPrimary,
        ),
      ),
      inputDecorationTheme: const InputDecorationTheme(
        filled: true,
        fillColor: AppConstants.inputFill,
      ),
      snackBarTheme: const SnackBarThemeData(
        backgroundColor: AppConstants.surfaceDark,
        contentTextStyle: TextStyle(color: AppConstants.textPrimary),
      ),
    );
  }
}
