import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Operating connectivity mode controlled explicitly from the POS Header switch.
enum PosConnectionMode {
  online,
  offline,
  syncing,
}

/// Manages explicit Online / Offline POS mode and tracks pending local queue counts.
///
/// Offline Mode is opt-in via the Header mode switch and persists across app restarts.
/// Switching Offline -> Online triggers batch synchronization on-demand rather than
/// uploading implicitly in the background while Offline Mode is selected.
class AppModeController {
  AppModeController._();
  static final AppModeController instance = AppModeController._();

  static const String prefConnectionMode = 'pos_connection_mode';
  static const String prefModeChangedAt = 'pos_mode_changed_at';

  final ValueNotifier<PosConnectionMode> modeNotifier =
      ValueNotifier<PosConnectionMode>(PosConnectionMode.online);

  final ValueNotifier<int> pendingQueueCount = ValueNotifier<int>(0);
  final ValueNotifier<int> omittedConflictCount = ValueNotifier<int>(0);
  final ValueNotifier<int> failedQueueCount = ValueNotifier<int>(0);
  final ValueNotifier<int> outOfStockQueueCount = ValueNotifier<int>(0);

  PosConnectionMode get mode => modeNotifier.value;
  bool get isOfflineMode => modeNotifier.value == PosConnectionMode.offline;
  bool get isOnlineMode => modeNotifier.value == PosConnectionMode.online;
  bool get isSyncing => modeNotifier.value == PosConnectionMode.syncing;

  /// True while explicitly Offline OR while synchronizing out of Offline Mode,
  /// so concurrent Quick Sale orders always queue safely in local SQLite
  /// instead of hitting live endpoints mid-sync.
  bool _syncingFromOffline = false;
  bool get isLocalQueueMode =>
      isOfflineMode || (isSyncing && _syncingFromOffline);

  static final math.Random _rng = math.Random.secure();

  /// Generates an RFC 4122 UUID v4 string without requiring external packages.
  static String generateUuidV4() {
    final bytes = List<int>.generate(16, (_) => _rng.nextInt(256));
    bytes[6] = (bytes[6] & 0x0f) | 0x40;
    bytes[8] = (bytes[8] & 0x3f) | 0x80;
    final h = bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
    return '${h.substring(0, 8)}-${h.substring(8, 12)}-${h.substring(12, 16)}-${h.substring(16, 20)}-${h.substring(20, 32)}';
  }

  /// Restores saved connection mode from local preferences during startup.
  Future<void> init() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(prefConnectionMode)?.trim().toLowerCase();
      if (raw == 'offline') {
        modeNotifier.value = PosConnectionMode.offline;
      } else {
        modeNotifier.value = PosConnectionMode.online;
      }
    } catch (e) {
      debugPrint('AppModeController.init warning: $e');
    }
  }

  Future<void> setOfflineMode() async {
    _syncingFromOffline = false;
    modeNotifier.value = PosConnectionMode.offline;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(prefConnectionMode, 'offline');
      await prefs.setString(
        prefModeChangedAt,
        DateTime.now().toUtc().toIso8601String(),
      );
    } catch (_) {}
  }

  void setSyncingMode({bool? fromOffline}) {
    _syncingFromOffline =
        fromOffline ?? (modeNotifier.value == PosConnectionMode.offline);
    modeNotifier.value = PosConnectionMode.syncing;
  }

  Future<void> setOnlineMode() async {
    _syncingFromOffline = false;
    modeNotifier.value = PosConnectionMode.online;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(prefConnectionMode, 'online');
      await prefs.setString(
        prefModeChangedAt,
        DateTime.now().toUtc().toIso8601String(),
      );
    } catch (_) {}
  }

  void updateQueueCounts({
    int? pending,
    int? omitted,
    int? failed,
    int? outOfStock,
  }) {
    if (pending != null) pendingQueueCount.value = pending;
    if (omitted != null) omittedConflictCount.value = omitted;
    if (failed != null) failedQueueCount.value = failed;
    if (outOfStock != null) outOfStockQueueCount.value = outOfStock;
  }

  Future<void> resetForLogout() async {
    await setOnlineMode();
    pendingQueueCount.value = 0;
    omittedConflictCount.value = 0;
    failedQueueCount.value = 0;
    outOfStockQueueCount.value = 0;
  }
}
