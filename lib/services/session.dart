import 'dart:async';

import 'package:shared_preferences/shared_preferences.dart';
import '../constants/app_constants.dart';
import '../data/business_details_sqlite.dart';
import '../data/floor_table_repository.dart';
import '../data/order_sqlite.dart';
import '../data/printer_sqlite.dart';
import '../data/product_repository.dart';
import '../models/user_model.dart';
import '../state/floor_plan_state.dart';
import '../state/product_catalog.dart';
import 'app_mode_controller.dart';
import 'auth_service.dart';
import 'barcode_scanner_service.dart';
import 'business_module_service.dart';
import 'cash_float_service.dart';
import 'kitchen_auto_print.dart';
import 'location_service.dart';
import 'notification_center.dart';
import 'post_payment_receipt_coordinator.dart';
import 'printer_service.dart';
import 'product_lookup_service.dart';
import 'receipt_auto_print.dart';
import 'settings_service.dart';
import 'socket_service.dart';
import 'terminal_service.dart';
import 'today_report_background_service.dart';

/// Clears branch-scoped local caches & synced settings when the device switches
/// to a different `(business_id, location_id)` than the one currently cached.
///
/// Reuses existing `retainOnly` cleanup on SQLite caches so records belonging
/// to the same branch stay intact across restarts and never duplicate.
/// Returns `true` when stale caches from another location were purged.
Future<bool> switchLocationCacheIfNeeded({
  required String businessId,
  int? newLocationId,
  bool isDefaultLocation = true,
}) async {
  final biz = businessId.trim();
  if (biz.isEmpty || newLocationId == null || newLocationId <= 0) return false;

  final nextContextKey = '$biz:$newLocationId';
  final prefs = await SharedPreferences.getInstance();
  final prevContextKey = prefs.getString(AppConstants.prefLastCachedLocationKey);

  // Skip purge when resuming the exact same branch, or upgrading an existing
  // single/default-location install for the very first time without switching.
  if (prevContextKey == nextContextKey ||
      (prevContextKey == null && isDefaultLocation)) {
    await prefs.setString(AppConstants.prefLastCachedLocationKey, nextContextKey);
    return false;
  }

  // Switched to another branch (or first boot directly into a non-default branch):
  // tear down runtime state & stale branch caches cleanly.
  ProductCatalog.instance.endSession();
  FloorPlanState.instance.endSession();
  ProductLookupService.instance.clearCache();
  await ProductRepository.instance.retainLocationContext(
    biz,
    locationId: newLocationId,
  );
  await FloorTableRepository.instance.retainLocationContext(
    biz,
    locationId: newLocationId,
  );
  await OrderSqlite.instance.retainOnly(biz, locationId: newLocationId);
  await PrinterSqlite.instance.retainOnly(biz, locationId: newLocationId);
  await BusinessDetailsSqlite.instance.retainOnly(biz, locationId: newLocationId);
  await PrinterService.instance.clearBranchPrinterCaches();
  await SettingsService.instance.clearBranchSyncedSettings();
  CashFloatService.instance.isOpen.value = false;
  CashFloatService.instance.currentShift.value = null;

  await prefs.setString(AppConstants.prefLastCachedLocationKey, nextContextKey);
  return true;
}

/// Tears down terminal-scoped services and clears the stored terminal selection
/// while keeping the user signed in so they can select a terminal on `/terminal`.
Future<void> leaveTerminalSession() async {
  await KitchenAutoPrint.instance.stop();
  ReceiptAutoPrint.instance.stop();
  await NotificationCenter.instance.stop();
  await BarcodeScannerService.instance.stop();
  ProductLookupService.instance.clearCache();
  await SocketService.instance.disconnect();
  await TerminalService.instance.clearTerminal();
  await LocationService.instance.clearLocation();
  CashFloatService.instance.isOpen.value = false;
  CashFloatService.instance.currentShift.value = null;
}

/// Clears every in-memory and runtime binding (auto-printers, scanner,
/// lookup caches, in-memory catalog/floors, notifications, socket, terminal,
/// cash shift state, printer group cache) without touching stored credentials.
Future<void> resetRuntimeServices({bool preserveTerminal = false}) async {
  // Auto-print services first: they are the only ones that put ink on paper,
  // so they must stop before anything else has a chance to deliver one more
  // event.
  await KitchenAutoPrint.instance.stop();
  ReceiptAutoPrint.instance.stop();

  // The scanner owns a global keyboard handler. Left installed it would read
  // the login screen the next user types their password into, and its cached
  // lookups belong to a catalogue this device is about to stop being signed in
  // to.
  await BarcodeScannerService.instance.stop();
  ProductLookupService.instance.clearCache();

  // The loaded catalogue goes; the stored one stays. Every cached row carries
  // the business it belongs to, so the next sign-in decides for itself.
  ProductCatalog.instance.endSession();
  FloorPlanState.instance.endSession();

  // Socket & notifications before clearing token/terminal so reconnects cannot
  // race teardown.
  await NotificationCenter.instance.stop();
  TodayReportBackgroundService.instance.reset();
  await SocketService.instance.disconnect();
  if (!preserveTerminal) {
    await TerminalService.instance.clearTerminal();
    CashFloatService.instance.isOpen.value = false;
    CashFloatService.instance.currentShift.value = null;
  }
  PrinterService.instance.clearSessionCache();
}

/// Starts background/local services bound to an authenticated POS terminal
/// without triggering automatic Product API or Product Image API network syncs.
Future<void> startActiveTerminalServices() async {
  if (!AppModeController.instance.isOfflineMode) {
    // Connect now so the terminal joins its business room for live events.
    await SocketService.instance.connect();
    KitchenAutoPrint.instance.start();
    // Companion service: silently prints customer receipts for Sub-terminal
    // orders on the Primary Terminal. Checks PrintGate.allowed internally.
    ReceiptAutoPrint.instance.start();
    unawaited(NotificationCenter.instance.start());
    unawaited(FloorPlanState.instance.syncTableStatusesOnLaunch());
  } else {
    // Strict Mode-Based Execution: stop online-only listeners in Offline Mode
    // and hydrate local cash register state directly from SQLite.
    await KitchenAutoPrint.instance.stop();
    ReceiptAutoPrint.instance.stop();
    await NotificationCenter.instance.stop();
    await SocketService.instance.disconnect();
    unawaited(FloorPlanState.instance.ensureLoaded());
    await CashFloatService.instance.checkStatus();
  }

  unawaited(ProductCatalog.instance.ensureLoaded());
  unawaited(SettingsService.instance.getLabelPrintingSettings());
  unawaited(SettingsService.instance.getBarcodeLabelPrintingSettings());
  unawaited(PostPaymentReceiptCoordinator.instance.recoverPendingJobs());
}

/// Transitions the running POS from Online Mode to Offline Mode in place
/// without restarting the app or clearing saved user/terminal/location data.
Future<void> switchToOfflineModeAndReinitialize() async {
  final user = await AuthService.instance.getStoredUser();
  final currentTerminal =
      TerminalService.instance.current ??
      await TerminalService.instance.loadStoredTerminal();
  final currentLocation =
      LocationService.instance.current ??
      await LocationService.instance.loadStoredLocation();

  // Guarantee the active terminal and branch stay permanently cached locally.
  if (currentTerminal != null) {
    await TerminalService.instance.persistTerminalSnapshot(
      currentTerminal,
      location: currentLocation,
    );
  }

  // Persist the active online cash register shift BEFORE flipping offline so
  // Dine-In and Quick Sale remain usable without a false Cash Register popup.
  await CashFloatService.instance.persistActiveShiftForOffline();

  await AppModeController.instance.setOfflineMode();

  // Tear down online-only listeners while keeping user, terminal, and shift intact.
  await KitchenAutoPrint.instance.stop();
  ReceiptAutoPrint.instance.stop();
  await NotificationCenter.instance.stop();
  await SocketService.instance.disconnect();
  ProductLookupService.instance.clearCache();

  // Reinitialize local state for Offline Mode (zero HTTP requests).
  final restoredTerminal = await TerminalService.instance.loadStoredTerminal();
  final activeLocId =
      LocationService.instance.currentLocationId ?? restoredTerminal?.locationId;
  await CashFloatService.instance.checkStatus(
    terminalId: restoredTerminal?.id,
    locationId: activeLocId,
  );
  if (user != null && user.businessId.isNotEmpty) {
    await BusinessModuleService.instance.initializeForSession(
      user.businessId,
      locationId: activeLocId,
    );
  }
  unawaited(ProductCatalog.instance.ensureLoaded());
  unawaited(FloorPlanState.instance.ensureLoaded());
  unawaited(
    OrderSqlite.instance.refreshAppModeQueueCounts(
      businessId: user?.businessId,
    ),
  );
}

/// Tears down everything a signed-in session owns while keeping previously
/// authenticated users saved in SQLite `users` with `is_active = 0`.
Future<void> signOut() async {
  await resetRuntimeServices();
  await AuthService.instance.logout();
}

/// Switches the POS application cleanly to [user] after login or session
/// validation, clearing any lingering runtime state from a previous user first.
///
/// When [preserveTerminal] is true (used by Offline Sign-In), the previously
/// saved terminal and branch remain bound so the app can resume directly into
/// `/main` without redirecting to `/terminal`.
Future<void> activateAuthenticatedUser({
  required UserModel user,
  required String token,
  Map<String, dynamic>? rawUserJson,
  bool preserveTerminal = false,
}) async {
  await resetRuntimeServices(preserveTerminal: preserveTerminal);
  await AuthService.instance.logout(preserveLocation: preserveTerminal);
  await AuthService.instance.activateSession(
    user: user,
    token: token,
    rawUserJson: rawUserJson,
  );
  if (user.businessId.isNotEmpty) {
    await BusinessModuleService.instance.initializeForSession(
      user.businessId,
      locationId: preserveTerminal
          ? LocationService.instance.currentLocationId
          : null,
    );
  }
}
