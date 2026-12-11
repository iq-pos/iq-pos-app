import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:flutter_frontend/data/business_details_sqlite.dart';
import 'package:flutter_frontend/main.dart';
import 'package:flutter_frontend/models/business_module_config.dart';
import 'package:flutter_frontend/services/license_reminder_service.dart';
import 'package:flutter_frontend/widgets/license_expiration_reminder_dialog.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  GoogleFonts.config.allowRuntimeFetching = false;

  group('BusinessDetailsSqlite & LicenseReminderService (real SQLite)', () {
    late Directory tempDir;

    setUpAll(() {
      sqfliteFfiInit();
    });

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      LicenseReminderService.instance.startupDelay = const Duration(seconds: 3);
      LicenseReminderService.instance.clock = DateTime.now;
      tempDir = await Directory.systemTemp.createTemp('pos_reminder_sqlite_');
      BusinessDetailsSqlite.inMemoryOnly = false;
      BusinessDetailsSqlite.directoryOverride = tempDir.path;
      await BusinessDetailsSqlite.instance.open();
      await BusinessDetailsSqlite.instance.clearAll();
      await BusinessDetailsSqlite.instance.clearLicenseReminderForTesting();
    });

    tearDown(() async {
      await BusinessDetailsSqlite.instance.closeForTesting();
      BusinessDetailsSqlite.directoryOverride = null;
      if (tempDir.existsSync()) {
        await tempDir.delete(recursive: true);
      }
    });

    test('creates exact 3-column single-row reminder table without expiration_date',
        () async {
      final sqlite = BusinessDetailsSqlite.instance;
      final columns = await sqlite.getLicenseReminderColumnsForTesting();
      expect(columns, equals(['id', 'reminder_date', 'popup_count']));
      expect(columns.contains('expiration_date'), isFalse);

      await sqlite.upsertLicenseReminder(
        reminderDate: '2026-11-28',
        popupCount: 0,
      );
      await sqlite.upsertLicenseReminder(
        reminderDate: '2026-11-28',
        popupCount: 1,
      );
      await sqlite.upsertLicenseReminder(
        reminderDate: '2026-11-29',
        popupCount: 0,
      );

      final rows = await sqlite.getRawLicenseReminderRowsForTesting();
      expect(rows.length, 1);
      expect(rows.first['id'], 1);
      expect(rows.first['reminder_date'], '2026-11-29');
      expect(rows.first['popup_count'], 0);

      // Reopen database from disk to verify persistence.
      await sqlite.closeForTesting();
      final persisted = await sqlite.getLicenseReminder();
      expect(persisted, isNotNull);
      expect(persisted!.id, 1);
      expect(persisted.reminderDate, '2026-11-29');
      expect(persisted.popupCount, 0);
    });

    test('first launch >7 days initializes popup_count=0 and does not trigger',
        () async {
      final sqlite = BusinessDetailsSqlite.instance;
      await sqlite.upsertBusinessDetails(
        const BusinessModuleConfig(
          businessId: 'biz-988',
          companyName: 'IQ Kitchen',
          expirationDate: '2026-12-10',
        ),
      );

      final eval = await LicenseReminderService.instance.evaluateStartupReminder(
        now: DateTime(2026, 11, 28, 9, 30),
      );

      expect(eval.shouldShow, isFalse);
      expect(eval.remainingDays, 12);
      expect(eval.reminderDate, '2026-11-28');
      expect(eval.popupCount, 0);

      final row = await sqlite.getLicenseReminder();
      expect(row, isNotNull);
      expect(row!.reminderDate, '2026-11-28');
      expect(row.popupCount, 0);
    });

    test('triggers once per day at <=7 days, skips same day reopen, resets next day',
        () async {
      final sqlite = BusinessDetailsSqlite.instance;
      final service = LicenseReminderService.instance;
      await sqlite.upsertBusinessDetails(
        const BusinessModuleConfig(
          businessId: 'biz-988',
          companyName: 'IQ Kitchen',
          expirationDate: '2026-12-05',
        ),
      );

      // Day 1 (Nov 28 -> 7 days remaining): should show.
      final day1Eval = await service.evaluateStartupReminder(
        now: DateTime(2026, 11, 28, 8, 0),
      );
      expect(day1Eval.shouldShow, isTrue);
      expect(day1Eval.remainingDays, 7);
      expect(day1Eval.expirationDate, '2026-12-05');
      expect(day1Eval.businessName, 'IQ Kitchen');

      // Mark popup displayed on Day 1.
      await service.markPopupDisplayed(now: DateTime(2026, 11, 28, 8, 0));

      // Reopen on Day 1: popup_count == 1 -> skip.
      final day1Reopen = await service.evaluateStartupReminder(
        now: DateTime(2026, 11, 28, 18, 45),
      );
      expect(day1Reopen.shouldShow, isFalse);
      expect(day1Reopen.popupCount, 1);

      // Reopen on Day 2 (Nov 29 -> 6 days remaining): new date resets popup_count=0 and triggers.
      final day2Eval = await service.evaluateStartupReminder(
        now: DateTime(2026, 11, 29, 7, 15),
      );
      expect(day2Eval.shouldShow, isTrue);
      expect(day2Eval.remainingDays, 6);
      expect(day2Eval.reminderDate, '2026-11-29');
      expect(day2Eval.popupCount, 0);

      final rowAfterReset = await sqlite.getLicenseReminder();
      expect(rowAfterReset!.reminderDate, '2026-11-29');
      expect(rowAfterReset.popupCount, 0);
    });

    test('triggers accurately for 3 days remaining, 0 days (today), and expired',
        () async {
      final sqlite = BusinessDetailsSqlite.instance;
      final service = LicenseReminderService.instance;
      await sqlite.upsertBusinessDetails(
        const BusinessModuleConfig(
          businessId: 'biz-988',
          companyName: 'IQ Kitchen',
          expirationDate: '2026-12-01',
        ),
      );

      // 3 days left (Nov 28)
      final threeDays = await service.evaluateStartupReminder(
        now: DateTime(2026, 11, 28, 23, 59),
      );
      expect(threeDays.shouldShow, isTrue);
      expect(threeDays.remainingDays, 3);

      // 0 days left (Dec 1)
      final zeroDays = await service.evaluateStartupReminder(
        now: DateTime(2026, 12, 1, 12, 0),
      );
      expect(zeroDays.shouldShow, isTrue);
      expect(zeroDays.remainingDays, 0);

      // Expired by 2 days (Dec 3)
      final expiredDays = await service.evaluateStartupReminder(
        now: DateTime(2026, 12, 3, 9, 0),
      );
      expect(expiredDays.shouldShow, isTrue);
      expect(expiredDays.remainingDays, -2);
    });
  });

  group('LicenseExpirationReminderDialog & 3-second startup trigger', () {
    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      BusinessDetailsSqlite.inMemoryOnly = true;
      BusinessDetailsSqlite.directoryOverride = null;
      await BusinessDetailsSqlite.instance.closeForTesting();
      await BusinessDetailsSqlite.instance.clearAll();
      await BusinessDetailsSqlite.instance.clearLicenseReminderForTesting();
      LicenseReminderService.instance.startupDelay = const Duration(seconds: 3);
      LicenseReminderService.instance.clock = () => DateTime(2026, 11, 28, 10);
    });

    tearDown(() async {
      await BusinessDetailsSqlite.instance.closeForTesting();
      BusinessDetailsSqlite.inMemoryOnly = false;
      LicenseReminderService.instance.clock = DateTime.now;
      LicenseReminderService.instance.startupDelay = const Duration(seconds: 3);
      POSApp.resetNavigatorKey();
    });

    testWidgets(
        'renders Expiration Date, Remaining Days, colored icons, Contact Super Admin card, and Close button',
        (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: Center(
              child: LicenseExpirationReminderDialog(
                expirationDate: '2026-12-01',
                remainingDays: 3,
                businessName: 'Demo Cafe',
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('License Expiration Reminder'), findsOneWidget);
      expect(find.text('Demo Cafe'), findsOneWidget);
      expect(find.text('Expiration Date'), findsOneWidget);
      expect(find.textContaining('2026-12-01'), findsOneWidget);
      expect(find.text('Remaining Days'), findsOneWidget);
      expect(find.text('3 days remaining'), findsOneWidget);
      expect(find.text('Contact Super Admin'), findsOneWidget);
      expect(find.text('Close'), findsOneWidget);

      // Verify colored icons on header & all inner cards/rows.
      expect(find.byIcon(Icons.notifications_active_rounded), findsOneWidget);
      expect(find.byIcon(Icons.event_available_rounded), findsOneWidget);
      expect(find.byIcon(Icons.hourglass_bottom_rounded), findsOneWidget);
      expect(find.byIcon(Icons.support_agent_rounded), findsOneWidget);
    });

    testWidgets(
        'triggers popup 3 seconds after app open before login and preserves popup_count=1 after Close and backdrop tap',
        (tester) async {
      await BusinessDetailsSqlite.instance.upsertBusinessDetails(
        const BusinessModuleConfig(
          businessId: 'biz-988',
          companyName: 'IQ Bistro',
          expirationDate: '2026-12-01',
        ),
      );

      final navKey = GlobalKey<NavigatorState>();
      await tester.pumpWidget(
        _StartupReminderTestHost(navKey: navKey),
      );

      // At 2 seconds: popup must NOT be displayed yet and popup_count must still be absent/0.
      await tester.pump(const Duration(seconds: 2));
      expect(find.text('License Expiration Reminder'), findsNothing);

      // At 3 seconds (+1s -> 3s total): popup appears automatically without login.
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();

      expect(find.text('License Expiration Reminder'), findsOneWidget);
      expect(find.text('IQ Bistro'), findsOneWidget);
      expect(find.text('3 days remaining'), findsOneWidget);
      expect(find.text('Contact Super Admin'), findsOneWidget);

      final shownRecord =
          await BusinessDetailsSqlite.instance.getLicenseReminder();
      expect(shownRecord, isNotNull);
      expect(shownRecord!.reminderDate, '2026-11-28');
      expect(shownRecord.popupCount, 1);

      // Close via Close button -> dialog disappears and popup_count remains 1.
      await tester.tap(find.text('Close'));
      await tester.pumpAndSettle();
      expect(find.text('License Expiration Reminder'), findsNothing);

      final afterCloseRecord =
          await BusinessDetailsSqlite.instance.getLicenseReminder();
      expect(afterCloseRecord!.popupCount, 1);

      // Next day (Nov 29 -> 2 days remaining) reopen -> triggers again and backdrop dismissal keeps popup_count=1.
      LicenseReminderService.instance.clock = () => DateTime(2026, 11, 29, 9);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpWidget(_StartupReminderTestHost(navKey: GlobalKey()));
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();

      expect(find.text('License Expiration Reminder'), findsOneWidget);
      expect(find.text('2 days remaining'), findsOneWidget);

      // Dismiss by tapping outside dialog barrier.
      await tester.tapAt(const Offset(5, 5));
      await tester.pumpAndSettle();
      expect(find.text('License Expiration Reminder'), findsNothing);

      final day2Record =
          await BusinessDetailsSqlite.instance.getLicenseReminder();
      expect(day2Record!.reminderDate, '2026-11-29');
      expect(day2Record.popupCount, 1);
    });

    testWidgets(
        'POSApp schedules 3-second startup reminder on initState without waiting for login',
        (tester) async {
      await BusinessDetailsSqlite.instance.upsertBusinessDetails(
        const BusinessModuleConfig(
          businessId: 'biz-988',
          companyName: 'POS Root Cafe',
          expirationDate: '2026-12-03',
        ),
      );

      await tester.pumpWidget(const POSApp(initialRoute: '/register'));
      await tester.pump(const Duration(seconds: 2));
      expect(find.text('License Expiration Reminder'), findsNothing);

      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();
      expect(find.text('License Expiration Reminder'), findsOneWidget);
      expect(find.text('5 days remaining'), findsOneWidget);

      await tester.tap(find.text('Close'));
      await tester.pumpAndSettle();
      expect(find.text('License Expiration Reminder'), findsNothing);
    });
  });
}

class _StartupReminderTestHost extends StatefulWidget {
  final GlobalKey<NavigatorState> navKey;
  const _StartupReminderTestHost({required this.navKey});

  @override
  State<_StartupReminderTestHost> createState() =>
      _StartupReminderTestHostState();
}

class _StartupReminderTestHostState extends State<_StartupReminderTestHost> {
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _timer = Timer(LicenseReminderService.instance.startupDelay, () {
      if (!mounted) return;
      LicenseReminderService.instance.checkAndShowIfNeeded(
        () => widget.navKey.currentState?.overlay?.context ??
            widget.navKey.currentContext,
      );
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      navigatorKey: widget.navKey,
      home: const Scaffold(
        body: Center(child: Text('Pre-Login Screen')),
      ),
    );
  }
}
