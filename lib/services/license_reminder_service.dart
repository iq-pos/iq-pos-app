import 'package:flutter/material.dart';

import '../data/business_details_sqlite.dart';
import '../widgets/license_expiration_reminder_dialog.dart';
import 'auth_service.dart';
import 'startup_license_service.dart';

/// Result returned after evaluating daily license reminder eligibility.
class LicenseReminderEvaluation {
  final bool shouldShow;
  final String reminderDate;
  final int popupCount;
  final String? expirationDate;
  final int? remainingDays;
  final String businessName;

  const LicenseReminderEvaluation({
    required this.shouldShow,
    required this.reminderDate,
    required this.popupCount,
    this.expirationDate,
    this.remainingDays,
    this.businessName = '',
  });
}

/// Manages local SQLite daily state and startup triggering for the
/// License Expiration Reminder popup without performing any network calls.
class LicenseReminderService {
  LicenseReminderService._();
  static final LicenseReminderService instance = LicenseReminderService._();

  static const int thresholdDays = 7;

  Duration _startupDelay = const Duration(seconds: 3);

  /// Delay after application open before checking and displaying the reminder.
  Duration get startupDelay => _startupDelay;

  /// Overrides the startup delay during tests.
  @visibleForTesting
  set startupDelay(Duration value) => _startupDelay = value;

  /// Overridable local system clock for deterministic unit and widget tests.
  @visibleForTesting
  DateTime Function() clock = DateTime.now;

  bool _isChecking = false;
  bool _isDialogVisible = false;

  /// Formats [date] as local `YYYY-MM-DD`.
  static String formatDateYmd(DateTime date) {
    final y = date.year.toString().padLeft(4, '0');
    final m = date.month.toString().padLeft(2, '0');
    final d = date.day.toString().padLeft(2, '0');
    return '$y-$m-$d';
  }

  /// Parses an ISO/date string into a midnight local calendar [DateTime].
  static DateTime? parseCalendarDate(String? raw) {
    if (raw == null) return null;
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return null;

    final leadingYmd = RegExp(r'^(\d{4})-(\d{2})-(\d{2})').firstMatch(trimmed);
    if (leadingYmd != null) {
      final y = int.tryParse(leadingYmd.group(1)!);
      final m = int.tryParse(leadingYmd.group(2)!);
      final d = int.tryParse(leadingYmd.group(3)!);
      if (y != null && m != null && d != null) {
        return DateTime(y, m, d);
      }
    }

    final parsed = DateTime.tryParse(trimmed);
    if (parsed == null) return null;
    return DateTime(parsed.year, parsed.month, parsed.day);
  }

  /// Calculates whole calendar days remaining until [expirationDate].
  static int? calculateRemainingDays({
    required String? expirationDate,
    DateTime? now,
  }) {
    final exp = parseCalendarDate(expirationDate);
    if (exp == null) return null;
    final current = now ?? DateTime.now();
    final today = DateTime(current.year, current.month, current.day);
    return exp.difference(today).inDays;
  }

  /// Evaluates SQLite `license_expiration_reminder` and TOS `business_details`
  /// to decide whether the reminder popup must be shown for today.
  Future<LicenseReminderEvaluation> evaluateStartupReminder({
    DateTime? now,
    String? businessId,
  }) async {
    final sqlite = BusinessDetailsSqlite.instance;
    final current = now ?? clock();
    final todayStr = formatDateYmd(current);

    var row = await sqlite.getLicenseReminder();
    if (row == null || row.reminderDate != todayStr) {
      row = await sqlite.upsertLicenseReminder(
        reminderDate: todayStr,
        popupCount: 0,
      );
    }

    if (row.popupCount >= 1) {
      return LicenseReminderEvaluation(
        shouldShow: false,
        reminderDate: row.reminderDate,
        popupCount: row.popupCount,
      );
    }

    final licenseInfo = await _resolveSqliteLicenseInfo(
      sqlite: sqlite,
      businessId: businessId,
    );
    final expDate = licenseInfo.expirationDate;
    final remainingDays = calculateRemainingDays(
      expirationDate: expDate,
      now: current,
    );

    final shouldShow =
        remainingDays != null && remainingDays <= thresholdDays;

    return LicenseReminderEvaluation(
      shouldShow: shouldShow,
      reminderDate: row.reminderDate,
      popupCount: row.popupCount,
      expirationDate: expDate,
      remainingDays: remainingDays,
      businessName: licenseInfo.businessName,
    );
  }

  /// Marks `popup_count = 1` for [now] (defaults to current system date).
  Future<LicenseReminderRecord> markPopupDisplayed({DateTime? now}) {
    final current = now ?? clock();
    return BusinessDetailsSqlite.instance.upsertLicenseReminder(
      reminderDate: formatDateYmd(current),
      popupCount: 1,
    );
  }

  /// Checks eligibility from SQLite and shows the dialog if required,
  /// setting `popup_count = 1` before awaiting dismissal.
  Future<bool> checkAndShowIfNeeded(
    BuildContext? Function() contextResolver, {
    DateTime? now,
    String? businessId,
  }) async {
    if (_isChecking || _isDialogVisible) return false;
    _isChecking = true;
    try {
      final evaluation = await evaluateStartupReminder(
        now: now,
        businessId: businessId,
      );
      if (!evaluation.shouldShow ||
          evaluation.expirationDate == null ||
          evaluation.remainingDays == null) {
        return false;
      }

      final context = contextResolver();
      if (context == null || !context.mounted) {
        return false;
      }

      _isDialogVisible = true;
      await markPopupDisplayed(now: now);
      if (!context.mounted) return true;

      try {
        await showDialog<void>(
          context: context,
          barrierDismissible: true,
          builder: (_) => LicenseExpirationReminderDialog(
            expirationDate: evaluation.expirationDate!,
            remainingDays: evaluation.remainingDays!,
            businessName: evaluation.businessName,
          ),
        );
      } finally {
        _isDialogVisible = false;
      }
      return true;
    } finally {
      _isChecking = false;
    }
  }

  Future<({String? expirationDate, String businessName})>
      _resolveSqliteLicenseInfo({
    required BusinessDetailsSqlite sqlite,
    String? businessId,
  }) async {
    String? resolvedBizId = businessId?.trim();
    String fallbackBizName = '';
    String? fallbackExpDate;

    try {
      final storedUser = await AuthService.instance.getStoredUser();
      if (storedUser != null) {
        if ((resolvedBizId == null || resolvedBizId.isEmpty) &&
            storedUser.businessId.trim().isNotEmpty) {
          resolvedBizId = storedUser.businessId.trim();
        }
        fallbackBizName = storedUser.companyName;
        fallbackExpDate = storedUser.expirationDate;
      }
    } catch (_) {
      // Ignore auth preference lookup failures during pre-login startup.
    }

    var details = (resolvedBizId != null && resolvedBizId.isNotEmpty)
        ? await sqlite.getBusinessDetails(resolvedBizId)
        : null;
    details ??= await sqlite.getLatestBusinessDetails();

    final startupExp = StartupLicenseService.instance.lastResult?.expirationDate;
    final expDate = details?.expirationDate?.trim().isNotEmpty == true
        ? details!.expirationDate!.trim()
        : (startupExp?.trim().isNotEmpty == true
            ? startupExp!.trim()
            : (fallbackExpDate?.trim().isNotEmpty == true
                ? fallbackExpDate!.trim()
                : null));

    final businessName = details?.companyName.trim().isNotEmpty == true
        ? details!.companyName.trim()
        : fallbackBizName.trim();

    return (expirationDate: expDate, businessName: businessName);
  }
}
