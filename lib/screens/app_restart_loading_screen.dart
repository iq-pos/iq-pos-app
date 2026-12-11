import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../constants/app_constants.dart';
import '../data/business_details_sqlite.dart';
import '../models/business_module_config.dart';
import '../main.dart';
import '../services/auth_service.dart';
import '../services/barcode_scanner_service.dart';
import '../services/business_module_service.dart';
import '../services/image_sync_service.dart';
import '../services/kitchen_auto_print.dart';
import '../services/notification_center.dart';
import '../services/product_lookup_service.dart';
import '../services/receipt_auto_print.dart';
import '../services/settings_service.dart';
import '../services/socket_service.dart';
import '../services/terminal_service.dart';
import '../state/floor_plan_state.dart';
import '../state/product_catalog.dart';
import 'login_screen.dart';
import 'main_screen.dart';

/// Full-screen white restart loading screen.
///
/// Displayed when the user taps "Restart" in the Settings & POS Configuration screen.
/// Completely restarts the application lifecycle:
/// 1. Tears down active runtime sessions, background listeners, and sockets.
/// 2. Calls the unified Sync Settings API and POS Modules API as part of startup.
/// 3. Reinitializes storage, image sync directories, and system UI mode.
/// 4. Re-establishes background listeners and returns directly to the Quick Sale screen (/main).
class AppRestartLoadingScreen extends StatefulWidget {
  /// Minimum time the white splash screen remains visible for visual stability.
  final Duration minDisplayDuration;

  /// Optional override for the restart sequence in unit and widget tests.
  final Future<void> Function()? onRestartSequence;

  /// Optional callback invoked upon completing the restart sequence.
  final VoidCallback? onComplete;

  /// Target route to navigate to upon completing the restart sequence.
  /// Defaults to '/main' (the Quick Sale screen).
  final String targetRoute;

  const AppRestartLoadingScreen({
    super.key,
    this.minDisplayDuration = const Duration(milliseconds: 1400),
    this.onRestartSequence,
    this.onComplete,
    this.targetRoute = '/main',
  });

  @override
  State<AppRestartLoadingScreen> createState() => _AppRestartLoadingScreenState();
}

class _AppRestartLoadingScreenState extends State<AppRestartLoadingScreen> {
  String _statusMessage = 'Restarting application...';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _executeAppRestart();
    });
  }

  Future<void> _executeAppRestart() async {
    final startTime = DateTime.now();
    String effectiveTargetRoute = widget.targetRoute;

    if (widget.onRestartSequence != null) {
      await widget.onRestartSequence!();
    } else {
      try {
        // 1. Capture current business ID while still authenticated
        final user = await AuthService.instance.getStoredUser();
        var businessId = user?.businessId ?? '';
        if (businessId.isEmpty) {
          businessId = BusinessModuleService.instance.currentConfig.businessId;
        }
        if (businessId.isEmpty) {
          try {
            final latest = await BusinessDetailsSqlite.instance.getLatestBusinessDetails();
            businessId = latest?.businessId ?? '';
          } catch (_) {}
        }

        if (widget.targetRoute == '/login') {
          // Teardown active background tasks, hardware listeners, and socket connection
          if (mounted) setState(() => _statusMessage = 'Stopping active services...');
          await KitchenAutoPrint.instance.stop();
          ReceiptAutoPrint.instance.stop();
          await NotificationCenter.instance.stop();
          await BarcodeScannerService.instance.stop();
          ProductLookupService.instance.clearCache();
          ProductCatalog.instance.endSession();
          FloorPlanState.instance.endSession();
          await SocketService.instance.disconnect();
          await TerminalService.instance.clearTerminal();
        } else {
          // For Settings restart to Quick Sale, do NOT clear product cache, end catalog session,
          // or reload product data and images. Reuse existing locally cached product data and images intact.
        }

        // 3. Call existing POS Modules API, followed immediately by one Settings API call
        if (mounted) setState(() => _statusMessage = 'Synchronizing settings & POS modules...');
        BusinessModuleConfig? refreshedConfig;
        if (businessId.isNotEmpty) {
          try {
            refreshedConfig = await BusinessModuleService.instance.refreshFromBackend(businessId).timeout(const Duration(seconds: 5));
          } catch (e) {
            debugPrint('[AppRestart] refreshFromBackend warning: $e');
          }
          if (refreshedConfig == null) {
            final savedConfig = await BusinessDetailsSqlite.instance.getBusinessDetails(businessId);
            if (savedConfig != null) {
              BusinessModuleService.instance.configNotifier.value = savedConfig;
              refreshedConfig = savedConfig;
            } else {
              refreshedConfig = await BusinessModuleService.instance.initializeForSession(businessId);
            }
          }

          // Immediately after this existing POS Modules API call, add one Settings API call
          try {
            await SettingsService.instance.syncSettings().timeout(const Duration(seconds: 5));
          } catch (e) {
            debugPrint('[AppRestart] syncSettings warning: $e');
          }
        } else {
          try {
            await SettingsService.instance.syncSettings().timeout(const Duration(seconds: 5));
          } catch (e) {
            debugPrint('[AppRestart] syncSettings warning: $e');
          }
        }

        // 3b. License Expiration Validation on Settings Restart:
        // Compare current date with locally updated Business Expiration Date
        final localDetails = businessId.isNotEmpty
            ? await BusinessDetailsSqlite.instance.getBusinessDetails(businessId)
            : null;
        final updatedUser = await AuthService.instance.getStoredUser();
        final expDate = localDetails?.expirationDate ?? updatedUser?.expirationDate ?? refreshedConfig?.expirationDate;
        final isLicenseExpired = AuthService.instance.isLicenseExpired(expDate);

        if (isLicenseExpired) {
          debugPrint('[AppRestart] Business license expired ($expDate). Redirecting to Login screen.');
          effectiveTargetRoute = '/login';
          LoginScreen.resetStartupPopup();

          // Teardown active background tasks, hardware listeners, and socket connection
          await KitchenAutoPrint.instance.stop();
          ReceiptAutoPrint.instance.stop();
          await NotificationCenter.instance.stop();
          await BarcodeScannerService.instance.stop();
          ProductLookupService.instance.clearCache();
          ProductCatalog.instance.endSession();
          FloorPlanState.instance.endSession();
          await SocketService.instance.disconnect();
          await TerminalService.instance.clearTerminal();
          await AuthService.instance.logout();
        }

        // 4. Reinitialize application storage and system UI mode from the beginning
        if (mounted) setState(() => _statusMessage = 'Reinitializing system components...');
        try {
          await ImageSyncService.instance.initialize().timeout(const Duration(seconds: 5));
          if (Platform.isAndroid || Platform.isIOS) {
            await SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
          }
        } catch (e) {
          debugPrint('[AppRestart] reinit storage/UI warning: $e');
        }

        if (effectiveTargetRoute == '/login' && widget.targetRoute != '/login') {
          try {
            await AuthService.instance.logout();
          } catch (e) {
            debugPrint('[AppRestart] logout warning: $e');
          }
          LoginScreen.resetStartupPopup();
        } else if (widget.targetRoute == '/login') {
          // Clear stored session only if explicitly targeting login
          try {
            await AuthService.instance.logout();
          } catch (e) {
            debugPrint('[AppRestart] logout warning: $e');
          }
        }
      } catch (err, stack) {
        debugPrint('[AppRestart] Unexpected error during restart lifecycle: $err\n$stack');
      }
    }

    // 6. Ensure smooth minimum duration so loading screen is visible and non-jarring
    final elapsed = DateTime.now().difference(startTime);
    if (elapsed < widget.minDisplayDuration) {
      await Future.delayed(widget.minDisplayDuration - elapsed);
    }

    if (!mounted) return;

    if (widget.onComplete != null) {
      widget.onComplete!();
      return;
    }

    // 7. Complete restart: Trigger full widget tree rebuild and navigate to effective target route
    RestartWidget.restartApp(context, nextRoute: effectiveTargetRoute);
    if (mounted) {
      // In case the widget tree is awaiting the next frame or not wrapped in RestartWidget,
      // explicitly navigate to targetRoute so it is impossible to stay stuck on this screen.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          try {
            Navigator.of(context).pushNamedAndRemoveUntil(effectiveTargetRoute, (route) => false);
          } catch (_) {
            try {
              Navigator.of(context).pushAndRemoveUntil(
                MaterialPageRoute(
                  builder: (_) => effectiveTargetRoute == '/main'
                      ? const MainScreen()
                      : const LoginScreen(),
                ),
                (route) => false,
              );
            } catch (_) {}
          }
        }
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.white,
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              // Application Logo
              Container(
                key: const ValueKey('restart_app_logo'),
                width: 120,
                height: 120,
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(24),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.06),
                      blurRadius: 20,
                      offset: const Offset(0, 8),
                    ),
                  ],
                ),
                padding: const EdgeInsets.all(16),
                child: Image.asset(
                  'assets/images/IQ.png',
                  fit: BoxFit.contain,
                ),
              ),
              const SizedBox(height: 32),

              // Loader below the logo
              const SizedBox(
                key: ValueKey('restart_app_loader'),
                width: 36,
                height: 36,
                child: CircularProgressIndicator(
                  strokeWidth: 3.2,
                  valueColor: AlwaysStoppedAnimation<Color>(AppConstants.posGreenDark),
                ),
              ),
              const SizedBox(height: 20),

              // Status indicator text below loader
              Text(
                _statusMessage,
                key: const ValueKey('restart_app_status'),
                textAlign: TextAlign.center,
                style: const TextStyle(
                  fontFamily: 'Inter',
                  fontSize: 13.5,
                  fontWeight: FontWeight.w600,
                  color: Color(0xFF4B5563),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
