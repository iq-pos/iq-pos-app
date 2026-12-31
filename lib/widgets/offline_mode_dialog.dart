import 'dart:async';

import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../constants/app_constants.dart';
import '../services/app_mode_controller.dart';
import '../services/auth_service.dart';
import '../services/device_identity_service.dart';
import '../services/location_service.dart';
import '../services/offline_sync_service.dart';
import '../services/session.dart';
import '../services/terminal_service.dart';
import 'offline_sync_conflict_dialog.dart';
import 'sync_fly_overlay.dart';
import 'terminal_pairing_dialog.dart';

/// Shared Online / Offline Mode switch pill used in [AppHeader],
/// [UserSelectionScreen], and [TerminalSelectionScreen].
class PosModeSwitchPill extends StatelessWidget {
  final bool showLabel;
  final VoidCallback? onOpenOfflineHistory;
  final VoidCallback? onSwitchedToOffline;
  final VoidCallback? onSwitchedToOnline;
  final bool allowOnlineSwitchWithoutSession;

  const PosModeSwitchPill({
    super.key,
    this.showLabel = true,
    this.onOpenOfflineHistory,
    this.onSwitchedToOffline,
    this.onSwitchedToOnline,
    this.allowOnlineSwitchWithoutSession = false,
  });

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<PosConnectionMode>(
      valueListenable: AppModeController.instance.modeNotifier,
      builder: (context, mode, _) {
        final isOffline = mode == PosConnectionMode.offline;
        final isSyncing = mode == PosConnectionMode.syncing;
        final bg = isOffline
            ? const Color(0xFFFFFBEB)
            : (isSyncing ? const Color(0xFFEFF6FF) : AppConstants.posGreenLight);
        final border = isOffline
            ? const Color(0xFFFDE68A)
            : (isSyncing ? const Color(0xFFBFDBFE) : AppConstants.posGreenBorder);
        final fg = isOffline
            ? const Color(0xFFB45309)
            : (isSyncing ? const Color(0xFF1D4ED8) : AppConstants.posGreenDark);
        final label = isOffline
            ? 'Offline Mode'
            : (isSyncing ? 'Syncing...' : 'Online Mode');
        final icon = isOffline
            ? Icons.cloud_off_rounded
            : (isSyncing ? Icons.sync_rounded : Icons.cloud_done_rounded);

        return ValueListenableBuilder<int>(
          valueListenable: AppModeController.instance.pendingQueueCount,
          builder: (context, pending, _) {
            final queueTotal = pending +
                AppModeController.instance.failedQueueCount.value +
                AppModeController.instance.omittedConflictCount.value;
            final fullLabel = queueTotal > 0 && showLabel
                ? '$label ($queueTotal)'
                : label;

            return Tooltip(
              message: 'Switch POS Online / Offline Mode',
              child: Material(
                color: Colors.transparent,
                borderRadius: BorderRadius.circular(12),
                child: InkWell(
                  key: const Key('pos_mode_switch_pill'),
                  onTap: isSyncing
                      ? null
                      : () => showSwitchPosModeDialog(
                            context,
                            onOpenOfflineHistory: onOpenOfflineHistory,
                            onSwitchedToOffline: onSwitchedToOffline,
                            onSwitchedToOnline: onSwitchedToOnline,
                            allowOnlineSwitchWithoutSession:
                                allowOnlineSwitchWithoutSession,
                          ),
                  borderRadius: BorderRadius.circular(12),
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 180),
                    height: 44,
                    padding: EdgeInsets.symmetric(horizontal: showLabel ? 16 : 12),
                    decoration: BoxDecoration(
                      color: bg,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: border),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(icon, size: 19, color: fg),
                        if (showLabel) ...[
                          const SizedBox(width: 9),
                          Text(
                            fullLabel,
                            style: GoogleFonts.inter(
                              fontSize: 14,
                              fontWeight: FontWeight.w600,
                              color: fg,
                            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                          ),
                          const SizedBox(width: 4),
                          Icon(Icons.swap_horiz_rounded, size: 18, color: fg),
                        ],
                      ],
                    ),
                  ),
                ),
              ),
            );
          },
        );
      },
    );
  }
}

/// Opens the confirmation modal when clicking the Header Online / Offline Mode
/// switch, handling explicit mode switching and Offline -> Online batch sync.
Future<void> showSwitchPosModeDialog(
  BuildContext context, {
  VoidCallback? onOpenOfflineHistory,
  VoidCallback? onSwitchedToOffline,
  VoidCallback? onSwitchedToOnline,
  bool allowOnlineSwitchWithoutSession = false,
}) async {
  final isOffline = AppModeController.instance.isOfflineMode;
  final pendingCount = AppModeController.instance.pendingQueueCount.value;
  final failedCount = AppModeController.instance.failedQueueCount.value;
  final outOfStockCount = AppModeController.instance.outOfStockQueueCount.value;
  final omittedCount = AppModeController.instance.omittedConflictCount.value;

  final chosenMode = await showDialog<PosConnectionMode>(
    context: context,
    barrierDismissible: true,
    barrierColor: Colors.black.withValues(alpha: 0.48),
    builder: (ctx) => _SwitchPosModeDialog(
      currentlyOffline: isOffline,
      pendingCount: pendingCount,
      failedCount: failedCount,
      outOfStockCount: outOfStockCount,
      omittedCount: omittedCount,
    ),
  );

  if (chosenMode == null || !context.mounted) return;

  final queuedTotal = pendingCount + failedCount + outOfStockCount;
  final confirmed = await showDialog<bool>(
    context: context,
    barrierDismissible: true,
    barrierColor: Colors.black.withValues(alpha: 0.48),
    builder: (ctx) => _ConfirmModeSwitchDialog(
      targetMode: chosenMode,
      queuedTotal: queuedTotal,
    ),
  );

  if (confirmed != true || !context.mounted) return;

  if (chosenMode == PosConnectionMode.offline) {
    await switchToOfflineModeAndReinitialize();
    if (!context.mounted) return;
    onSwitchedToOffline?.call();
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(
            'Switched to Offline Mode. Orders are stored locally in SQLite until you return Online.',
            style: GoogleFonts.inter(
              fontWeight: FontWeight.w600,
              color: Colors.white,
            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
          ),
          backgroundColor: const Color(0xFFB45309),
          duration: const Duration(seconds: 4),
        ),
      );
    return;
  }

  if (chosenMode == PosConnectionMode.online) {
    final loggedIn = await AuthService.instance.isLoggedIn();
    if (!context.mounted) return;
    if (allowOnlineSwitchWithoutSession && !loggedIn) {
      await AppModeController.instance.setOnlineMode();
      if (!context.mounted) return;
      onSwitchedToOnline?.call();
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text(
              'Switched to Online Mode.',
              style: GoogleFonts.inter(
                fontWeight: FontWeight.w600,
                color: Colors.white,
              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
            ),
            backgroundColor: AppConstants.posGreen,
            duration: const Duration(seconds: 3),
          ),
        );
      return;
    }

    // Situation 3 — Offline to Online Switching: validate the selected terminal
    // and device BEFORE running Online sync or initialization.
    final activeTerminal = TerminalService.instance.current ??
        await TerminalService.instance.getSavedTerminal();
    if (activeTerminal != null) {
      final checkRes = await TerminalService.instance.checkDevice(
        terminal: activeTerminal,
        locationId: LocationService.instance.currentLocationId ??
            activeTerminal.locationId,
      );
      if (!context.mounted) return;

      if (checkRes.outcome == DeviceCheckOutcome.approvalPending ||
          checkRes.outcome == DeviceCheckOutcome.approvalRejected) {
        await TerminalApprovalBlockedDialog.show(
          context,
          terminalName: activeTerminal.terminalName,
          isRejected: checkRes.outcome == DeviceCheckOutcome.approvalRejected,
          message: checkRes.message,
        );
        return;
      }

      if (checkRes.outcome == DeviceCheckOutcome.deviceConflict) {
        final identity =
            await DeviceIdentityService.instance.getDeviceIdentity();
        if (!context.mounted) return;
        final shouldPair = await TerminalPairingDialog.show(
          context,
          terminalName: activeTerminal.terminalName,
          existingDeviceName:
              checkRes.existingDeviceName ?? 'Another Device',
          currentDeviceName: identity.deviceName,
        );
        if (!context.mounted) return;
        if (!shouldPair) {
          await TerminalService.instance.clearSelectedTerminalPreserveLocation();
          if (!context.mounted) return;
          Navigator.of(context).pushNamedAndRemoveUntil(
            '/terminal',
            (route) => false,
          );
          return;
        }
        final pairRes = await TerminalService.instance.pairDevice(
          terminal: activeTerminal,
          locationId: LocationService.instance.currentLocationId ??
              activeTerminal.locationId,
        );
        if (!context.mounted) return;
        if (!pairRes.isAllowed) {
          if (pairRes.outcome == DeviceCheckOutcome.approvalPending ||
              pairRes.outcome == DeviceCheckOutcome.approvalRejected) {
            await TerminalApprovalBlockedDialog.show(
              context,
              terminalName: activeTerminal.terminalName,
              isRejected: pairRes.outcome == DeviceCheckOutcome.approvalRejected,
              message: pairRes.message,
            );
          } else {
            await showDialog<void>(
              context: context,
              barrierColor: Colors.black.withValues(alpha: 0.5),
              builder: (ctx) => _UnableToSwitchOnlineDialog(
                message: pairRes.message,
                onOpenOfflineHistory: onOpenOfflineHistory,
              ),
            );
          }
          return;
        }
        await TerminalService.instance.selectTerminal(
          pairRes.terminal ?? activeTerminal,
        );
      } else if (checkRes.outcome == DeviceCheckOutcome.allowed) {
        await TerminalService.instance.selectTerminal(
          checkRes.terminal ?? activeTerminal,
        );
      } else {
        await showDialog<void>(
          context: context,
          barrierColor: Colors.black.withValues(alpha: 0.5),
          builder: (ctx) => _UnableToSwitchOnlineDialog(
            message: checkRes.message,
            onOpenOfflineHistory: onOpenOfflineHistory,
          ),
        );
        return;
      }
    }

    if (!context.mounted) return;

    // When `AppHeader`'s Sync Icon is mounted (inside `MainScreen`), launch
    // the non-blocking background sync with a 2-second intro popup that flies
    // smoothly to the header Sync Icon; MainScreen presents the final popup.
    if (SyncOverlayController.isHeaderTargetMounted) {
      unawaited(OfflineSyncService.instance.startBackgroundSyncToOnline());
      await showDialog<void>(
        context: context,
        barrierDismissible: false,
        barrierColor: Colors.black.withValues(alpha: 0.45),
        builder: (_) => const _OfflineSyncProgressDialog(
          autoMinimizeAfter: Duration(seconds: 2),
          isBackgroundTracked: true,
        ),
      );
      return;
    }

    // Fallback for pre-shell screens (`TerminalSelectionScreen` /
    // `UserSelectionScreen`) where neither `AppHeader` nor `MainScreen` exists.
    final report = await showDialog<OfflineSyncReport>(
      context: context,
      barrierDismissible: false,
      barrierColor: Colors.black.withValues(alpha: 0.55),
      builder: (_) => const _OfflineSyncProgressDialog(
        autoMinimizeAfter: null,
        isBackgroundTracked: false,
      ),
    );

    if (!context.mounted || report == null) return;
    await presentOfflineSyncOutcome(
      context,
      report: report,
      onOpenOfflineHistory: onOpenOfflineHistory,
      onSwitchedToOnline: onSwitchedToOnline,
    );
  }
}

/// Tracks the currently open background-sync progress dialog route so
/// `MainScreen` can close **only** that dialog when background sync finishes
/// without ever popping an unrelated modal (e.g., Quick Sale payment).
class SyncDialogTracker {
  SyncDialogTracker._();

  static Route<dynamic>? _activeProgressRoute;
  static NavigatorState? _activeNavigator;

  static void register(Route<dynamic>? route, NavigatorState? navigator) {
    _activeProgressRoute = route;
    _activeNavigator = navigator;
  }

  static void unregisterRoute(Route<dynamic>? route) {
    if (route != null && _activeProgressRoute == route) {
      _activeProgressRoute = null;
      _activeNavigator = null;
    }
  }

  static bool get isProgressDialogOpen =>
      _activeProgressRoute != null &&
      _activeProgressRoute!.isActive &&
      _activeNavigator != null &&
      _activeNavigator!.mounted;

  static void closeIfOpen() {
    final route = _activeProgressRoute;
    final nav = _activeNavigator;
    _activeProgressRoute = null;
    _activeNavigator = null;
    if (route != null && route.isActive && nav != null && nav.mounted) {
      nav.removeRoute(route);
    }
  }
}

/// Exposes the 2-second auto-minimize intro dialog for direct widget testing.
@visibleForTesting
Future<void> showIntroSyncProgressDialogForTest(
  BuildContext context, {
  Duration autoMinimizeAfter = const Duration(seconds: 2),
}) {
  return showDialog<void>(
    context: context,
    barrierDismissible: false,
    barrierColor: Colors.black.withValues(alpha: 0.45),
    builder: (_) => _OfflineSyncProgressDialog(
      autoMinimizeAfter: autoMinimizeAfter,
      isBackgroundTracked: true,
    ),
  );
}

/// Re-opens the live `"Synchronizing Offline POS Data"` dialog when the user
/// taps the spinning Sync Icon in `AppHeader`. Tapping outside closes only the
/// modal while background sync keeps running uninterrupted.
Future<void> showReopenSyncProgressDialog(BuildContext context) async {
  if (!OfflineSyncService.instance.isSyncingNotifier.value) return;
  if (SyncDialogTracker.isProgressDialogOpen) return;

  await showDialog<void>(
    context: context,
    barrierDismissible: true,
    barrierColor: Colors.black.withValues(alpha: 0.45),
    builder: (_) => const _OfflineSyncProgressDialog(
      autoMinimizeAfter: null,
      isBackgroundTracked: true,
    ),
  );
}

/// Shared final-outcome presenter reused by manual sync, background sync, and
/// automatic Online switch.
Future<void> presentOfflineSyncOutcome(
  BuildContext context, {
  required OfflineSyncReport report,
  VoidCallback? onOpenOfflineHistory,
  VoidCallback? onSwitchedToOnline,
  bool isAutoSwitch = false,
}) async {
  if (!context.mounted) return;

  if (!report.switchedToOnline) {
    await showDialog<void>(
      context: context,
      barrierColor: Colors.black.withValues(alpha: 0.5),
      builder: (ctx) => _UnableToSwitchOnlineDialog(
        message: report.message,
        onOpenOfflineHistory: onOpenOfflineHistory,
      ),
    );
    return;
  }

  onSwitchedToOnline?.call();

  // Show the 3-option conflict resolution popup ONLY when actual
  // Primary vs Sub-Terminal conflicts were detected.
  final resolvableConflicts = report.omittedOrders
      .where((o) => o.canResolveInteractively)
      .toList();
  final unresolvedOmitted = <OfflineOmittedOrderInfo>[
    for (final o in report.omittedOrders)
      if (!o.canResolveInteractively) o,
  ];
  int resolvedCount = 0;

  for (var i = 0; i < resolvableConflicts.length; i++) {
    final conflict = resolvableConflicts[i];
    if (!context.mounted) break;
    final choice = await OfflineSyncConflictDialog.show(
      context,
      conflict: conflict,
      index: i + 1,
      total: resolvableConflicts.length,
    );
    if (choice == null || !context.mounted) {
      unresolvedOmitted.add(conflict);
      continue;
    }
    final res = await OfflineSyncService.instance.resolveSyncConflict(
      conflict: conflict,
      resolution: choice,
    );
    if (res['success'] == true) {
      resolvedCount++;
    } else {
      unresolvedOmitted.add(conflict);
      if (context.mounted) {
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(
            SnackBar(
              content: Text(
                res['message']?.toString() ??
                    'Failed to resolve conflict for ${conflict.tableName}.',
                style: GoogleFonts.inter(
                  fontWeight: FontWeight.w600,
                  color: Colors.white,
                ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
              ),
              backgroundColor: AppConstants.posRed,
            ),
          );
      }
    }
  }

  if (!context.mounted) return;

  final adjustedReport = OfflineSyncReport(
    ok: report.ok && unresolvedOmitted.isEmpty,
    reachedServer: report.reachedServer,
    switchedToOnline: report.switchedToOnline,
    syncedCount: report.syncedCount + resolvedCount,
    omittedCount: unresolvedOmitted.length,
    outOfStockCount: report.outOfStockCount,
    failedCount: report.failedCount,
    removedLocalCount: report.removedLocalCount,
    remainingPendingCount: report.remainingPendingCount,
    omittedOrders: unresolvedOmitted,
    outOfStockOrders: report.outOfStockOrders,
    message: resolvedCount > 0 && unresolvedOmitted.isEmpty
        ? 'Online Mode active. Synchronized ${report.syncedCount} order(s) and resolved $resolvedCount conflict(s).'
        : report.message,
  );

  if (adjustedReport.omittedCount > 0 ||
      adjustedReport.failedCount > 0 ||
      adjustedReport.outOfStockCount > 0) {
    await showDialog<void>(
      context: context,
      barrierColor: Colors.black.withValues(alpha: 0.5),
      builder: (ctx) => OfflineSyncNoticesDialog(
        report: adjustedReport,
        onOpenOfflineHistory: onOpenOfflineHistory,
      ),
    );
  } else {
    final successMessage = adjustedReport.syncedCount > 0 && resolvedCount == 0
        ? 'Successfully synchronized ${adjustedReport.syncedCount} order(s) to the backend and KDS.'
        : adjustedReport.message;
    await showDialog<void>(
      context: context,
      barrierColor: Colors.black.withValues(alpha: 0.45),
      builder: (ctx) => _OfflineSyncSuccessDialog(
        message: isAutoSwitch
            ? 'Automatically switched to Online Mode. $successMessage'
            : successMessage,
        syncedCount: adjustedReport.syncedCount,
      ),
    );
  }
}

class _OfflineSyncSuccessDialog extends StatelessWidget {
  final String message;
  final int syncedCount;

  const _OfflineSyncSuccessDialog({
    required this.message,
    required this.syncedCount,
  });

  @override
  Widget build(BuildContext context) {
    return Dialog(
      key: const Key('offline_sync_success_dialog'),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      backgroundColor: Colors.white,
      surfaceTintColor: Colors.white,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: Padding(
          padding: const EdgeInsets.all(22),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    width: 44,
                    height: 44,
                    decoration: BoxDecoration(
                      color: AppConstants.posGreenLight,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: AppConstants.posGreenBorder),
                    ),
                    child: const Icon(
                      Icons.check_circle_rounded,
                      color: AppConstants.posGreen,
                      size: 24,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Sync Complete',
                          style: GoogleFonts.inter(
                            fontSize: 17,
                            fontWeight: FontWeight.w800,
                            color: AppConstants.posTextDark,
                          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          'Online Mode is now active',
                          style: GoogleFonts.inter(
                            fontSize: 12.5,
                            color: AppConstants.posTextMedium,
                          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              Text(
                message,
                style: GoogleFonts.inter(
                  fontSize: 13.5,
                  height: 1.45,
                  color: AppConstants.posTextDark,
                ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
              ),
              const SizedBox(height: 14),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  _ProgressStatPill(
                    label: 'Synced: $syncedCount',
                    background: AppConstants.posGreenLight,
                    border: AppConstants.posGreenBorder,
                    textColor: AppConstants.posGreenDark,
                  ),
                  const _ProgressStatPill(
                    label: 'Mode: Online',
                    background: Color(0xFFF0FDF4),
                    border: AppConstants.posGreenBorder,
                    textColor: AppConstants.posGreenDark,
                  ),
                ],
              ),
              const SizedBox(height: 18),
              SizedBox(
                width: double.infinity,
                child: ElevatedButton(
                  onPressed: () => Navigator.of(context).pop(),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppConstants.posGreen,
                    foregroundColor: Colors.white,
                    elevation: 0,
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(11),
                    ),
                  ),
                  child: Text(
                    'Done',
                    style: GoogleFonts.inter(
                      fontWeight: FontWeight.w700,
                      fontSize: 14,
                    ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Summary popup shown after switching Online when one or more offline orders
/// were omitted due to online/sub-terminal conflicts or failed to sync.
class OfflineSyncNoticesDialog extends StatelessWidget {
  final OfflineSyncReport report;
  final VoidCallback? onOpenOfflineHistory;

  const OfflineSyncNoticesDialog({
    super.key,
    required this.report,
    this.onOpenOfflineHistory,
  });

  @override
  Widget build(BuildContext context) {
    final hasOmitted = report.omittedCount > 0;
    final hasOutOfStock = report.outOfStockCount > 0;
    final hasFailed = report.failedCount > 0;
    final isErrorOnly = !hasOmitted && (hasFailed || hasOutOfStock);

    final headerBg =
        isErrorOnly ? AppConstants.posRedLight : const Color(0xFFFFFBEB);
    final headerBorder =
        isErrorOnly ? const Color(0xFFFECACA) : const Color(0xFFFDE68A);
    final badgeBg =
        isErrorOnly ? const Color(0xFFFEE2E2) : const Color(0xFFFEF3C7);
    final accentColor =
        isErrorOnly ? AppConstants.posRed : const Color(0xFFD97706);

    final screenSize = MediaQuery.sizeOf(context);

    return Dialog(
      backgroundColor: Colors.white,
      surfaceTintColor: Colors.white,
      insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: 500,
          maxHeight: screenSize.height * 0.85,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _DialogBannerHeader(
              backgroundColor: headerBg,
              borderColor: headerBorder,
              badgeBackground: badgeBg,
              icon: isErrorOnly
                  ? Icons.error_outline_rounded
                  : Icons.warning_amber_rounded,
              accentColor: accentColor,
              title: 'Online Sync Complete with Notices',
              subtitle: hasOutOfStock
                  ? 'Please update affected Out of Stock order(s) before retrying synchronization.'
                  : (hasOmitted
                      ? 'POS switched Online. Conflicting orders were kept locally.'
                      : 'POS switched Online. Some orders need attention.'),
            ),
            Flexible(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(20, 18, 20, 18),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: _SyncCountCard(
                            icon: Icons.check_circle_rounded,
                            label: 'Synced',
                            count: report.syncedCount,
                            subtitle: report.syncedCount == 1
                                ? 'order synced'
                                : 'orders synced',
                            background: AppConstants.posGreenLight,
                            border: AppConstants.posGreenBorder,
                            accentColor: AppConstants.posGreenDark,
                            valueColor: AppConstants.posGreenDark,
                          ),
                        ),
                        if (hasOmitted) ...[
                          const SizedBox(width: 10),
                          Expanded(
                            child: _SyncCountCard(
                              icon: Icons.warning_amber_rounded,
                              label: 'Omitted',
                              count: report.omittedCount,
                              subtitle: report.omittedCount == 1
                                  ? 'conflict skipped'
                                  : 'conflicts skipped',
                              background: const Color(0xFFFFFBEB),
                              border: const Color(0xFFFDE68A),
                              accentColor: const Color(0xFFB45309),
                              valueColor: const Color(0xFF92400E),
                            ),
                          ),
                        ],
                        if (hasOutOfStock) ...[
                          const SizedBox(width: 10),
                          Expanded(
                            child: _SyncCountCard(
                              icon: Icons.inventory_2_outlined,
                              label: 'Unsynced (Out of Stock)',
                              count: report.outOfStockCount,
                              subtitle: 'update order to retry',
                              background: AppConstants.posRedLight,
                              border: const Color(0xFFFECACA),
                              accentColor: AppConstants.posRed,
                              valueColor: AppConstants.posRed,
                            ),
                          ),
                        ],
                        if (hasFailed) ...[
                          const SizedBox(width: 10),
                          Expanded(
                            child: _SyncCountCard(
                              icon: Icons.error_outline_rounded,
                              label: 'Failed',
                              count: report.failedCount,
                              subtitle: report.failedCount == 1
                                  ? 'order failed'
                                  : 'orders failed',
                              background: AppConstants.posRedLight,
                              border: const Color(0xFFFECACA),
                              accentColor: AppConstants.posRed,
                              valueColor: AppConstants.posRed,
                            ),
                          ),
                        ],
                      ],
                    ),
                    if (report.outOfStockOrders.isNotEmpty) ...[
                      const SizedBox(height: 14),
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: const Color(0xFFFEF2F2),
                          borderRadius: BorderRadius.circular(11),
                          border: Border.all(color: const Color(0xFFFECACA)),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Out of Stock – Please Update Order (${report.outOfStockOrders.length})',
                              style: GoogleFonts.inter(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w800,
                                color: AppConstants.posRed,
                              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              'Open affected orders in Offline Sales History to remove unavailable products and recalculate totals before retrying.',
                              style: GoogleFonts.inter(
                                fontSize: 11.5,
                                color: const Color(0xFF7F1D1D),
                              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                            ),
                            const SizedBox(height: 8),
                            for (final oos in report.outOfStockOrders.take(5))
                              Padding(
                                padding: const EdgeInsets.only(bottom: 4),
                                child: Text(
                                  '• ${oos.orderNumber}: ${oos.insufficientItems.map((i) => '${i.displayName} (Req ${i.requestedStock}, Avail ${i.availableStock})').join(', ')}',
                                  style: GoogleFonts.inter(
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.w600,
                                    color: AppConstants.posTextDark,
                                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                ),
                              ),
                            if (report.outOfStockOrders.length > 5)
                              Text(
                                '+ ${report.outOfStockOrders.length - 5} more affected order(s)',
                                style: GoogleFonts.inter(
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w700,
                                  color: AppConstants.posRed,
                                ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                              ),
                          ],
                        ),
                      ),
                    ],
                    if (report.message.trim().isNotEmpty) ...[
                      const SizedBox(height: 14),
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 10,
                        ),
                        decoration: BoxDecoration(
                          color: const Color(0xFFF8FAFC),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(
                            color: AppConstants.posBorderMedium,
                          ),
                        ),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Padding(
                              padding: EdgeInsets.only(top: 1),
                              child: Icon(
                                Icons.info_outline_rounded,
                                size: 16,
                                color: AppConstants.posTextMedium,
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                report.message,
                                style: GoogleFonts.inter(
                                  fontSize: 12.5,
                                  height: 1.4,
                                  fontWeight: FontWeight.w500,
                                  color: AppConstants.posTextDark,
                                ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                    if (report.omittedOrders.isNotEmpty) ...[
                      const SizedBox(height: 16),
                      Row(
                        children: [
                          Text(
                            'Omitted Orders',
                            style: GoogleFonts.inter(
                              fontSize: 13,
                              fontWeight: FontWeight.w700,
                              color: AppConstants.posTextDark,
                            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                          ),
                          const SizedBox(width: 8),
                          Flexible(
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 3,
                              ),
                              decoration: BoxDecoration(
                                color: const Color(0xFFFEF3C7),
                                borderRadius: BorderRadius.circular(999),
                              ),
                              child: Text(
                                'Online / Sub-Terminal Precedence',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: GoogleFonts.inter(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w700,
                                  color: const Color(0xFFB45309),
                                ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      ConstrainedBox(
                        constraints: const BoxConstraints(maxHeight: 200),
                        child: ListView.separated(
                          shrinkWrap: true,
                          itemCount: report.omittedOrders.length,
                          separatorBuilder: (_, _) => const SizedBox(height: 8),
                          itemBuilder: (_, idx) => _OmittedOrderTile(
                            item: report.omittedOrders[idx],
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
            Container(
              padding: const EdgeInsets.fromLTRB(20, 14, 20, 18),
              decoration: const BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.vertical(
                  bottom: Radius.circular(18),
                ),
                border: Border(
                  top: BorderSide(color: AppConstants.posBorder, width: 1),
                ),
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  if (onOpenOfflineHistory != null) ...[
                    Expanded(
                      child: SizedBox(
                        height: 44,
                        child: OutlinedButton.icon(
                          onPressed: () {
                            Navigator.of(context).pop();
                            onOpenOfflineHistory!();
                          },
                          style: OutlinedButton.styleFrom(
                            backgroundColor: Colors.white,
                            foregroundColor: AppConstants.posTextDark,
                            side: const BorderSide(
                              color: AppConstants.posBorderMedium,
                            ),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(11),
                            ),
                            padding: const EdgeInsets.symmetric(horizontal: 14),
                          ),
                          icon: const Icon(
                            Icons.history_rounded,
                            size: 17,
                            color: AppConstants.posTextDark,
                          ),
                          label: Text(
                            'Review in Offline Sales History',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: GoogleFonts.inter(
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                              color: AppConstants.posTextDark,
                            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                  ],
                  SizedBox(
                    height: 44,
                    child: ElevatedButton(
                      onPressed: () => Navigator.of(context).pop(),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppConstants.posGreen,
                        foregroundColor: Colors.white,
                        elevation: 0,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(11),
                        ),
                        padding: const EdgeInsets.symmetric(horizontal: 26),
                      ),
                      child: Text(
                        'OK',
                        style: GoogleFonts.inter(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w700,
                          color: Colors.white,
                        ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _DialogBannerHeader extends StatelessWidget {
  final Color backgroundColor;
  final Color borderColor;
  final Color badgeBackground;
  final IconData icon;
  final Color accentColor;
  final String title;
  final String? subtitle;

  const _DialogBannerHeader({
    required this.backgroundColor,
    required this.borderColor,
    required this.badgeBackground,
    required this.icon,
    required this.accentColor,
    required this.title,
    this.subtitle,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(20, 16, 14, 16),
      decoration: BoxDecoration(
        color: backgroundColor,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(18)),
        border: Border(bottom: BorderSide(color: borderColor, width: 1)),
      ),
      child: Row(
        children: [
          Container(
            width: 42,
            height: 42,
            decoration: BoxDecoration(
              color: badgeBackground,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: borderColor),
            ),
            child: Icon(icon, color: accentColor, size: 22),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: GoogleFonts.inter(
                    fontSize: 16.5,
                    fontWeight: FontWeight.w800,
                    color: AppConstants.posTextDark,
                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                ),
                if (subtitle != null && subtitle!.isNotEmpty) ...[
                  const SizedBox(height: 2),
                  Text(
                    subtitle!,
                    style: GoogleFonts.inter(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w500,
                      color: AppConstants.posTextMedium,
                    ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                  ),
                ],
              ],
            ),
          ),
          IconButton(
            tooltip: 'Close',
            onPressed: () => Navigator.of(context).pop(),
            icon: const Icon(
              Icons.close_rounded,
              size: 20,
              color: AppConstants.posTextMedium,
            ),
          ),
        ],
      ),
    );
  }
}

class _SyncCountCard extends StatelessWidget {
  final IconData icon;
  final String label;
  final int count;
  final String subtitle;
  final Color background;
  final Color border;
  final Color accentColor;
  final Color valueColor;

  const _SyncCountCard({
    required this.icon,
    required this.label,
    required this.count,
    required this.subtitle,
    required this.background,
    required this.border,
    required this.accentColor,
    required this.valueColor,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, size: 15, color: accentColor),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: GoogleFonts.inter(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: accentColor,
                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            '$count',
            style: GoogleFonts.inter(
              fontSize: 22,
              fontWeight: FontWeight.w800,
              height: 1.1,
              color: valueColor,
            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
          ),
          const SizedBox(height: 2),
          Text(
            subtitle,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: GoogleFonts.inter(
              fontSize: 11,
              fontWeight: FontWeight.w600,
              color: accentColor.withValues(alpha: 0.85),
            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
          ),
        ],
      ),
    );
  }
}

class _OmittedOrderTile extends StatelessWidget {
  final OfflineOmittedOrderInfo item;

  const _OmittedOrderTile({required this.item});

  @override
  Widget build(BuildContext context) {
    final badgeLabel = item.isOrderClosed
        ? 'Closed Online'
        : (item.conflictType == 'subterminal_modified'
            ? 'Modified Online'
            : (item.occupiedByOrder.isNotEmpty
                ? 'Live: ${item.occupiedByOrder}'
                : 'Occupied'));
    final addedRaw = item.omittedChanges?['added_items'];
    final addedList = addedRaw is List
        ? addedRaw.whereType<Map>().toList()
        : const <Map>[];

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: const Color(0xFFFFFBEB),
        borderRadius: BorderRadius.circular(11),
        border: Border.all(color: const Color(0xFFFDE68A)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(
                Icons.receipt_long_rounded,
                size: 16,
                color: Color(0xFFB45309),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      item.orderNumber,
                      style: GoogleFonts.inter(
                        fontWeight: FontWeight.w700,
                        fontSize: 13,
                        color: AppConstants.posTextDark,
                      ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                    ),
                    if (item.tableName.trim().isNotEmpty)
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 7,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(6),
                          border: Border.all(color: const Color(0xFFFDE68A)),
                        ),
                        child: Text(
                          item.tableName,
                          style: GoogleFonts.inter(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            color: const Color(0xFF92400E),
                          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: const Color(0xFFFEF3C7),
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(color: const Color(0xFFFCD34D)),
                ),
                child: Text(
                  badgeLabel,
                  style: GoogleFonts.inter(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    color: const Color(0xFF92400E),
                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                ),
              ),
            ],
          ),
          if (item.error.trim().isNotEmpty) ...[
            const SizedBox(height: 5),
            Padding(
              padding: const EdgeInsets.only(left: 24),
              child: Text(
                item.error,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: GoogleFonts.inter(
                  fontSize: 11.5,
                  height: 1.35,
                  color: const Color(0xFF78350F),
                ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
              ),
            ),
          ],
          if (addedList.isNotEmpty || item.omittedChanges != null) ...[
            const SizedBox(height: 6),
            Container(
              width: double.infinity,
              margin: const EdgeInsets.only(left: 24),
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: const Color(0xFFFDE68A)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Omitted Changes:',
                    style: GoogleFonts.inter(
                      fontSize: 11,
                      fontWeight: FontWeight.w800,
                      color: const Color(0xFF92400E),
                    ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                  ),
                  if (addedList.isNotEmpty)
                    Text(
                      addedList
                          .map((a) =>
                              '+ ${a['quantity'] ?? 1}x ${a['product_name'] ?? 'Item'}')
                          .join(', '),
                      style: GoogleFonts.inter(
                        fontSize: 11,
                        color: AppConstants.posTextDark,
                      ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                    ),
                  if ((item.omittedChanges?['target_order_status']
                              ?.toString() ??
                          '')
                      .isNotEmpty)
                    Text(
                      'Offline Status: ${item.omittedChanges!['target_order_status']}',
                      style: GoogleFonts.inter(
                        fontSize: 11,
                        color: AppConstants.posTextMedium,
                      ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                    ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _UnableToSwitchOnlineDialog extends StatelessWidget {
  final String message;
  final VoidCallback? onOpenOfflineHistory;

  const _UnableToSwitchOnlineDialog({
    required this.message,
    this.onOpenOfflineHistory,
  });

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: Colors.white,
      surfaceTintColor: Colors.white,
      insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 440),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const _DialogBannerHeader(
              backgroundColor: AppConstants.posRedLight,
              borderColor: Color(0xFFFECACA),
              badgeBackground: Color(0xFFFEE2E2),
              icon: Icons.cloud_off_rounded,
              accentColor: AppConstants.posRed,
              title: 'Unable to Switch Online',
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 18, 20, 18),
              child: Container(
                width: double.infinity,
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: const Color(0xFFF8FAFC),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: AppConstants.posBorderMedium),
                ),
                child: Text(
                  message,
                  style: GoogleFonts.inter(
                    fontSize: 13.5,
                    height: 1.45,
                    color: AppConstants.posTextDark,
                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                ),
              ),
            ),
            Container(
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 18),
              decoration: const BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.vertical(
                  bottom: Radius.circular(18),
                ),
                border: Border(
                  top: BorderSide(color: AppConstants.posBorder, width: 1),
                ),
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  if (onOpenOfflineHistory != null) ...[
                    Flexible(
                      child: SizedBox(
                        height: 42,
                        child: OutlinedButton(
                          onPressed: () {
                            Navigator.of(context).pop();
                            onOpenOfflineHistory!();
                          },
                          style: OutlinedButton.styleFrom(
                            backgroundColor: Colors.white,
                            foregroundColor: AppConstants.posTextDark,
                            side: const BorderSide(
                              color: AppConstants.posBorderMedium,
                            ),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(10),
                            ),
                            padding: const EdgeInsets.symmetric(horizontal: 14),
                          ),
                          child: Text(
                            'Offline Sales History',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: GoogleFonts.inter(
                              fontWeight: FontWeight.w600,
                              fontSize: 13,
                              color: AppConstants.posTextDark,
                            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                  ],
                  SizedBox(
                    height: 42,
                    child: ElevatedButton(
                      onPressed: () => Navigator.of(context).pop(),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppConstants.posGreen,
                        foregroundColor: Colors.white,
                        elevation: 0,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(10),
                        ),
                        padding: const EdgeInsets.symmetric(horizontal: 18),
                      ),
                      child: Text(
                        'Stay in Offline Mode',
                        style: GoogleFonts.inter(
                          fontWeight: FontWeight.w700,
                          fontSize: 13,
                          color: Colors.white,
                        ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SwitchPosModeDialog extends StatelessWidget {
  final bool currentlyOffline;
  final int pendingCount;
  final int failedCount;
  final int outOfStockCount;
  final int omittedCount;

  const _SwitchPosModeDialog({
    required this.currentlyOffline,
    required this.pendingCount,
    required this.failedCount,
    this.outOfStockCount = 0,
    required this.omittedCount,
  });

  @override
  Widget build(BuildContext context) {
    final queuedTotal = pendingCount + failedCount + outOfStockCount;
    return Dialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      backgroundColor: Colors.white,
      surfaceTintColor: Colors.white,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 480),
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(9),
                    decoration: BoxDecoration(
                      color: AppConstants.posGreenLight,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: const Icon(
                      Icons.swap_horiz_rounded,
                      color: AppConstants.posGreenDark,
                      size: 22,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Switch POS Mode',
                          style: GoogleFonts.inter(
                            fontSize: 18,
                            fontWeight: FontWeight.w800,
                            color: AppConstants.posTextDark,
                          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          'How would you like to operate the POS?',
                          style: GoogleFonts.inter(
                            fontSize: 13,
                            color: AppConstants.posTextMedium,
                          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: 'Close',
                    icon: const Icon(
                      Icons.close_rounded,
                      size: 20,
                      color: AppConstants.posTextMedium,
                    ),
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ],
              ),
              const SizedBox(height: 18),
              _ModeChoiceCard(
                icon: Icons.cloud_done_rounded,
                title: 'Online Mode',
                subtitle: 'Existing mode',
                description:
                    'Continue using the existing backend APIs and complete current POS functionality.${currentlyOffline && queuedTotal > 0 ? '\nWill automatically synchronize $queuedTotal pending order(s) to the backend & KDS.' : ''}',
                selected: !currentlyOffline,
                accentColor: AppConstants.posGreen,
                onTap: () => Navigator.of(context).pop(
                  currentlyOffline ? PosConnectionMode.online : null,
                ),
              ),
              const SizedBox(height: 12),
              _ModeChoiceCard(
                icon: Icons.storage_rounded,
                title: 'Offline Mode',
                subtitle: 'Local SQLite',
                description:
                    'Save orders and related transactions locally. Synchronize them when switching back to Online Mode.',
                selected: currentlyOffline,
                accentColor: const Color(0xFFD97706),
                onTap: () => Navigator.of(context).pop(
                  !currentlyOffline ? PosConnectionMode.offline : null,
                ),
              ),
              if (omittedCount > 0) ...[
                const SizedBox(height: 12),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 10,
                  ),
                  decoration: BoxDecoration(
                    color: const Color(0xFFFFFBEB),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: const Color(0xFFFDE68A)),
                  ),
                  child: Row(
                    children: [
                      const Icon(
                        Icons.warning_amber_rounded,
                        size: 17,
                        color: Color(0xFFB45309),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          '$omittedCount omitted table order(s) awaiting review in Offline Sales History.',
                          style: GoogleFonts.inter(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                            color: const Color(0xFF92400E),
                          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _ModeChoiceCard extends StatelessWidget {
  final IconData icon;
  final String title;
  final String subtitle;
  final String description;
  final bool selected;
  final Color accentColor;
  final VoidCallback onTap;

  const _ModeChoiceCard({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.description,
    required this.selected,
    required this.accentColor,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(14),
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.all(15),
        decoration: BoxDecoration(
          color: selected
              ? accentColor.withValues(alpha: 0.08)
              : const Color(0xFFF9FAFB),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: selected ? accentColor : AppConstants.posBorder,
            width: selected ? 1.8 : 1.0,
          ),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: accentColor.withValues(alpha: 0.14),
                borderRadius: BorderRadius.circular(11),
              ),
              child: Icon(icon, color: accentColor, size: 22),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Flexible(
                        child: Text(
                          title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: GoogleFonts.inter(
                            fontSize: 15,
                            fontWeight: FontWeight.w800,
                            color: AppConstants.posTextDark,
                          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: accentColor.withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: Text(
                          subtitle,
                          style: GoogleFonts.inter(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            color: accentColor,
                          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                        ),
                      ),
                      const Spacer(),
                      if (selected)
                        Icon(
                          Icons.check_circle_rounded,
                          color: accentColor,
                          size: 20,
                        ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text(
                    description,
                    style: GoogleFonts.inter(
                      fontSize: 12.5,
                      height: 1.4,
                      color: AppConstants.posTextMedium,
                    ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ConfirmModeSwitchDialog extends StatelessWidget {
  final PosConnectionMode targetMode;
  final int queuedTotal;

  const _ConfirmModeSwitchDialog({
    required this.targetMode,
    required this.queuedTotal,
  });

  @override
  Widget build(BuildContext context) {
    final toOffline = targetMode == PosConnectionMode.offline;
    final accent = toOffline ? const Color(0xFFD97706) : AppConstants.posGreen;
    final headerBg =
        toOffline ? const Color(0xFFFFFBEB) : AppConstants.posGreenLight;
    final headerBorder =
        toOffline ? const Color(0xFFFDE68A) : AppConstants.posGreenBorder;
    final badgeBg =
        toOffline ? const Color(0xFFFEF3C7) : const Color(0xFFDCFCE7);

    final title = toOffline
        ? 'Switch to Offline Mode?'
        : 'Switch to Online Mode?';
    final subtitle = toOffline
        ? 'Orders will be stored locally using your saved terminal'
        : 'Local data will synchronize with the backend server';
    final body = toOffline
        ? 'Are you sure you want to switch from Online Mode to Offline Mode?\n\n'
            'Your current user session and saved terminal will be kept automatically, '
            'and you will be navigated directly to the Dashboard without restarting the app.'
        : 'Are you sure you want to switch from Offline Mode to Online Mode?'
            '${queuedTotal > 0 ? '\n\n$queuedTotal pending offline order(s) will be synchronized to the backend & KDS.' : '\n\nLive backend synchronization and real-time updates will resume.'}';

    return Dialog(
      backgroundColor: Colors.white,
      surfaceTintColor: Colors.white,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 440),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _DialogBannerHeader(
              backgroundColor: headerBg,
              borderColor: headerBorder,
              badgeBackground: badgeBg,
              icon: toOffline
                  ? Icons.cloud_off_rounded
                  : Icons.cloud_done_rounded,
              accentColor: accent,
              title: title,
              subtitle: subtitle,
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 18, 20, 18),
              child: Text(
                body,
                style: GoogleFonts.inter(
                  fontSize: 13.5,
                  height: 1.48,
                  color: AppConstants.posTextDark,
                ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
              ),
            ),
            Container(
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 18),
              decoration: const BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.vertical(
                  bottom: Radius.circular(18),
                ),
                border: Border(
                  top: BorderSide(color: AppConstants.posBorder, width: 1),
                ),
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  OutlinedButton(
                    key: const Key('confirm_mode_switch_cancel_btn'),
                    onPressed: () => Navigator.of(context).pop(false),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: AppConstants.posTextDark,
                      side: const BorderSide(
                        color: AppConstants.posBorderMedium,
                      ),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10),
                      ),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 18,
                        vertical: 12,
                      ),
                    ),
                    child: Text(
                      'Cancel',
                      style: GoogleFonts.inter(
                        fontWeight: FontWeight.w600,
                        fontSize: 13.5,
                      ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                    ),
                  ),
                  const SizedBox(width: 10),
                  ElevatedButton(
                    key: const Key('confirm_mode_switch_ok_btn'),
                    onPressed: () => Navigator.of(context).pop(true),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: accent,
                      foregroundColor: Colors.white,
                      elevation: 0,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10),
                      ),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 20,
                        vertical: 12,
                      ),
                    ),
                    child: Text(
                      toOffline ? 'Switch to Offline' : 'Switch to Online',
                      style: GoogleFonts.inter(
                        fontWeight: FontWeight.w700,
                        fontSize: 13.5,
                        color: Colors.white,
                      ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _OfflineSyncProgressDialog extends StatefulWidget {
  final Duration? autoMinimizeAfter;
  final bool isBackgroundTracked;

  const _OfflineSyncProgressDialog({
    this.autoMinimizeAfter,
    this.isBackgroundTracked = true,
  });

  @override
  State<_OfflineSyncProgressDialog> createState() =>
      _OfflineSyncProgressDialogState();
}

class _OfflineSyncProgressDialogState
    extends State<_OfflineSyncProgressDialog> {
  final GlobalKey _cardKey = GlobalKey();
  Timer? _minimizeTimer;
  Route<dynamic>? _myRoute;
  NavigatorState? _myNavigator;
  bool _closing = false;

  OfflineSyncProgress _progress = const OfflineSyncProgress(
    stage: 'health',
    totalOrders: 0,
    processedOrders: 0,
    syncedOrders: 0,
    omittedOrders: 0,
    failedOrders: 0,
    message: 'Starting synchronization...',
  );

  @override
  void initState() {
    super.initState();
    final current = OfflineSyncService.instance.progressNotifier.value;
    if (current != null) {
      _progress = current;
    }

    if (widget.isBackgroundTracked) {
      OfflineSyncService.instance.progressNotifier
          .addListener(_onProgressChanged);
      OfflineSyncService.instance.isSyncingNotifier
          .addListener(_onSyncingChanged);

      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _myRoute = ModalRoute.of(context);
        _myNavigator = Navigator.of(context);
        SyncDialogTracker.register(_myRoute, _myNavigator);
        if (!OfflineSyncService.instance.isSyncingNotifier.value) {
          _closeWithoutFly();
          return;
        }
        final delay = widget.autoMinimizeAfter;
        if (delay != null) {
          _minimizeTimer = Timer(delay, _minimizeToHeaderIcon);
        }
      });
    } else {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _startBlockingSync();
      });
    }
  }

  @override
  void dispose() {
    _minimizeTimer?.cancel();
    if (widget.isBackgroundTracked) {
      OfflineSyncService.instance.progressNotifier
          .removeListener(_onProgressChanged);
      OfflineSyncService.instance.isSyncingNotifier
          .removeListener(_onSyncingChanged);
      SyncDialogTracker.unregisterRoute(_myRoute);
    }
    super.dispose();
  }

  void _onProgressChanged() {
    final p = OfflineSyncService.instance.progressNotifier.value;
    if (p != null && mounted) {
      setState(() => _progress = p);
    }
  }

  void _onSyncingChanged() {
    if (!OfflineSyncService.instance.isSyncingNotifier.value) {
      _minimizeTimer?.cancel();
      _closeWithoutFly();
    }
  }

  void _closeWithoutFly() {
    if (_closing || !mounted) return;
    _closing = true;
    final route = ModalRoute.of(context);
    final nav = Navigator.of(context);
    if (route != null && route.isActive) {
      nav.removeRoute(route);
    }
  }

  void _minimizeToHeaderIcon() {
    if (_closing || !mounted) return;
    if (!OfflineSyncService.instance.isSyncingNotifier.value) {
      _closeWithoutFly();
      return;
    }
    _closing = true;
    final sourceRect = SyncOverlayController.getRectForKey(_cardKey);
    final targetRect = SyncOverlayController.getHeaderTargetRect();
    final rootNav = Navigator.of(context, rootNavigator: true);
    final route = ModalRoute.of(context);
    final nav = Navigator.of(context);
    if (route != null && route.isActive) {
      nav.removeRoute(route);
    }
    if (rootNav.mounted) {
      playFlyToSyncIcon(
        context: rootNav.context,
        sourceRect: sourceRect,
        targetRect: targetRect,
      );
    }
  }

  Future<void> _startBlockingSync() async {
    final report = await OfflineSyncService.instance.synchronizeAndSwitchOnline(
      onProgress: (p) {
        if (mounted) setState(() => _progress = p);
      },
    );
    if (mounted) Navigator.of(context).pop(report);
  }

  @override
  Widget build(BuildContext context) {
    final hasProgress = _progress.totalOrders > 0;
    final pct = (_progress.fraction * 100).round();

    return Dialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      backgroundColor: Colors.white,
      surfaceTintColor: Colors.white,
      child: ConstrainedBox(
        key: _cardKey,
        constraints: const BoxConstraints(maxWidth: 440),
        child: Padding(
          padding: const EdgeInsets.all(22),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    width: 40,
                    height: 40,
                    padding: const EdgeInsets.all(9),
                    decoration: BoxDecoration(
                      color: AppConstants.posGreenLight,
                      borderRadius: BorderRadius.circular(11),
                      border: Border.all(color: AppConstants.posGreenBorder),
                    ),
                    child: const CircularProgressIndicator(
                      strokeWidth: 2.5,
                      color: AppConstants.posGreen,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Synchronizing Offline POS Data',
                          style: GoogleFonts.inter(
                            fontSize: 16,
                            fontWeight: FontWeight.w800,
                            color: AppConstants.posTextDark,
                          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          _progress.message,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: GoogleFonts.inter(
                            fontSize: 12.5,
                            color: AppConstants.posTextMedium,
                          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              Row(
                children: [
                  Expanded(
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(999),
                      child: LinearProgressIndicator(
                        value: hasProgress ? _progress.fraction : null,
                        minHeight: 8,
                        color: AppConstants.posGreen,
                        backgroundColor: AppConstants.posGreenLight,
                      ),
                    ),
                  ),
                  if (hasProgress) ...[
                    const SizedBox(width: 10),
                    Text(
                      '$pct%',
                      style: GoogleFonts.inter(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w800,
                        color: AppConstants.posGreenDark,
                      ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                    ),
                  ],
                ],
              ),
              if (hasProgress) ...[
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    _ProgressStatPill(
                      label:
                          'Processed ${_progress.processedOrders}/${_progress.totalOrders}',
                      background: const Color(0xFFF8FAFC),
                      border: AppConstants.posBorderMedium,
                      textColor: AppConstants.posTextDark,
                    ),
                    _ProgressStatPill(
                      label: 'Synced: ${_progress.syncedOrders}',
                      background: AppConstants.posGreenLight,
                      border: AppConstants.posGreenBorder,
                      textColor: AppConstants.posGreenDark,
                    ),
                    if (_progress.outOfStockOrders > 0)
                      _ProgressStatPill(
                        label: 'Out of Stock: ${_progress.outOfStockOrders}',
                        background: AppConstants.posRedLight,
                        border: const Color(0xFFFECACA),
                        textColor: AppConstants.posRed,
                      ),
                    if (_progress.omittedOrders > 0)
                      _ProgressStatPill(
                        label: 'Omitted: ${_progress.omittedOrders}',
                        background: const Color(0xFFFFFBEB),
                        border: const Color(0xFFFDE68A),
                        textColor: const Color(0xFFB45309),
                      ),
                    if (_progress.failedOrders > 0)
                      _ProgressStatPill(
                        label: 'Failed: ${_progress.failedOrders}',
                        background: AppConstants.posRedLight,
                        border: const Color(0xFFFECACA),
                        textColor: AppConstants.posRed,
                      ),
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _ProgressStatPill extends StatelessWidget {
  final String label;
  final Color background;
  final Color border;
  final Color textColor;

  const _ProgressStatPill({
    required this.label,
    required this.background,
    required this.border,
    required this.textColor,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: border),
      ),
      child: Text(
        label,
        style: GoogleFonts.inter(
          fontSize: 11.5,
          fontWeight: FontWeight.w700,
          color: textColor,
        ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
      ),
    );
  }
}
