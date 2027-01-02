import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:flutter_frontend/constants/pos_sections.dart';
import 'package:flutter_frontend/services/app_mode_controller.dart';
import 'package:flutter_frontend/services/pending_emergency_train_service.dart';
import 'package:flutter_frontend/services/settings_service.dart';
import 'package:flutter_frontend/widgets/pending_emergency_train_bar.dart';

Map<String, dynamic> _sampleTrainPayload() => {
      'success': true,
      'orders': [
        {
          'order_number': 'QS-101',
          'order_status': 'Pending',
          'order_type': 'QuickSale',
        },
        {
          'order_number': 'DL-202',
          'order_status': 'Accepted',
          'order_type': 'Delivery',
        },
        {
          'order_number': 'SO-303',
          'order_status': 'Pending',
          'order_type': 'SmartOrdering',
        },
      ],
      'counts': {
        'quick_sale': 1,
        'delivery': 1,
        'smart_ordering': 1,
        'total': 3,
      },
      'fetched_at': '2027-01-02T12:00:00.000Z',
    };

Map<String, dynamic> _longTrainPayload(int count) => {
      'success': true,
      'orders': List.generate(
        count,
        (i) => {
          'order_number': 'ORD-${1000 + i}',
          'order_status': 'Pending',
          'order_type': i % 3 == 0
              ? 'Delivery'
              : (i % 3 == 1 ? 'SmartOrdering' : 'QuickSale'),
        },
      ),
      'counts': {
        'quick_sale': count ~/ 3,
        'delivery': count ~/ 3,
        'smart_ordering': count - 2 * (count ~/ 3),
        'total': count,
      },
      'fetched_at': '2027-01-02T12:00:00.000Z',
    };

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    SettingsService.setMockSqliteDb(null);
    SettingsService.instance.client = MockClient(
      (req) async => http.Response(jsonEncode({'success': true}), 200),
    );
    SettingsService.instance.pendingTrainEnabledNotifier.value = false;
    SettingsService.instance.pendingTrainIntervalSecondsNotifier.value =
        SettingsService.defaultPendingEmergencyTrainIntervalSeconds;
    SettingsService.instance.pendingTrainSpeedNotifier.value =
        SettingsService.defaultPendingEmergencyTrainSpeed;
    await SettingsService.instance.setViewOrdersMode(
      SettingsService.kViewOrdersModeIndividual,
    );
    await AppModeController.instance.setOnlineMode();
    PendingEmergencyTrainService.instance.resetForTests();
  });

  tearDown(() async {
    PendingEmergencyTrainService.instance.resetForTests();
    await AppModeController.instance.setOnlineMode();
    SettingsService.setMockSqliteDb(null);
  });

  test('scrollPixelsPerSecond scales monotonically from extremely slow (1) to fast (100)', () {
    final s1 = PendingEmergencyTrainService.scrollPixelsPerSecond(1);
    final s25 = PendingEmergencyTrainService.scrollPixelsPerSecond(25);
    final s50 = PendingEmergencyTrainService.scrollPixelsPerSecond(50);
    final s100 = PendingEmergencyTrainService.scrollPixelsPerSecond(100);

    expect(s1, closeTo(6.0, 0.001));
    expect(s100, closeTo(180.0, 0.001));
    expect(s1 < s25, isTrue);
    expect(s25 < s50, isTrue);
    expect(s50 < s100, isTrue);
    // Clamps out-of-range inputs cleanly
    expect(PendingEmergencyTrainService.scrollPixelsPerSecond(0), closeTo(s1, 0.001));
    expect(PendingEmergencyTrainService.scrollPixelsPerSecond(999), closeTo(s100, 0.001));
  });

  testWidgets('toggle OFF makes zero API calls and hides train bar', (
    tester,
  ) async {
    var apiCalls = 0;
    PendingEmergencyTrainService.instance.client = MockClient((req) async {
      if (req.url.path.endsWith('/api/orders/pending-train')) {
        apiCalls++;
      }
      return http.Response(jsonEncode(_sampleTrainPayload()), 200);
    });

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: PendingEmergencyTrainBar(
            onNavigateSection: (_) {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(apiCalls, 0);
    expect(find.byKey(const Key('pending_emergency_train_bar')), findsNothing);
    expect(PendingEmergencyTrainService.instance.ordersNotifier.value, isEmpty);
  });

  testWidgets(
    'holds 10s after pass completes, closes smoothly, reopens after interval with zero extra API calls, and hides offline',
    (tester) async {
      tester.view.physicalSize = const Size(1400, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      var apiCalls = 0;
      SharedPreferences.setMockInitialValues({
        SettingsService.prefPendingEmergencyTrainEnabledKey: true,
        SettingsService.prefPendingEmergencyTrainIntervalSecondsKey: 15,
        SettingsService.prefPendingEmergencyTrainSpeedKey: 50,
      });

      PendingEmergencyTrainService.instance.client = MockClient((req) async {
        if (req.url.path.endsWith('/api/orders/pending-train')) {
          apiCalls++;
          return http.Response(jsonEncode(_sampleTrainPayload()), 200);
        }
        return http.Response(jsonEncode({'success': true}), 200);
      });

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: PendingEmergencyTrainBar(
              onNavigateSection: (_) {},
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      expect(apiCalls, 1);
      expect(
        find.byKey(const Key('pending_emergency_train_bar')),
        findsOneWidget,
      );
      expect(find.text('View (3)'), findsOneWidget);
      expect(find.text('#QS-101'), findsOneWidget);
      expect(find.text('#DL-202'), findsOneWidget);
      expect(find.text('#SO-303'), findsOneWidget);

      // Still open at 9s into the 10-second post-scroll hold
      await tester.pump(const Duration(seconds: 9));
      expect(
        find.byKey(const Key('pending_emergency_train_bar')),
        findsOneWidget,
      );
      expect(apiCalls, 1);

      // Hold expires after 10s -> begins smooth 320ms close animation
      await tester.pump(const Duration(seconds: 2));
      await tester.pump(const Duration(milliseconds: 400));
      expect(
        find.byKey(const Key('pending_emergency_train_bar')),
        findsNothing,
      );
      expect(PendingEmergencyTrainService.instance.isVisibleNotifier.value, isFalse);
      expect(apiCalls, 1);

      // Still closed 12s into the 15s wait interval
      await tester.pump(const Duration(seconds: 12));
      expect(
        find.byKey(const Key('pending_emergency_train_bar')),
        findsNothing,
      );
      expect(apiCalls, 1);

      // Once 15s display interval elapses -> smoothly reopens with zero extra API call
      await tester.pump(const Duration(seconds: 4));
      expect(
        find.byKey(const Key('pending_emergency_train_bar')),
        findsOneWidget,
      );
      expect(apiCalls, 1);

      // Advance remaining time up to 5 minutes -> background API poll runs once more
      await tester.pump(const Duration(minutes: 4, seconds: 45));
      expect(apiCalls, 2);

      // Switch to Offline Mode -> bar hides and zero further API calls run
      await AppModeController.instance.setOfflineMode();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(
        find.byKey(const Key('pending_emergency_train_bar')),
        findsNothing,
      );
      await tester.pump(const Duration(minutes: 10));
      expect(apiCalls, 2);
    },
  );

  testWidgets(
    'long overflowing train at speed 1 stays scrolling far longer than speed 100 before closing',
    (tester) async {
      SharedPreferences.setMockInitialValues({
        SettingsService.prefPendingEmergencyTrainEnabledKey: true,
        SettingsService.prefPendingEmergencyTrainIntervalSecondsKey: 60,
        SettingsService.prefPendingEmergencyTrainSpeedKey: 1,
      });

      PendingEmergencyTrainService.instance.client = MockClient((req) async {
        return http.Response(jsonEncode(_longTrainPayload(18)), 200);
      });

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: PendingEmergencyTrainBar(
              onNavigateSection: (_) {},
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(
        find.byKey(const Key('pending_emergency_train_bar')),
        findsOneWidget,
      );

      // At speed 1 (6 px/s) a long 18-item train is STILL open & scrolling after 30s
      // (it would have already finished and closed after 10s hold if capped at 28s or running fast)
      await tester.pump(const Duration(seconds: 30));
      expect(
        find.byKey(const Key('pending_emergency_train_bar')),
        findsOneWidget,
      );
      expect(PendingEmergencyTrainService.instance.isVisibleNotifier.value, isTrue);

      // Switching speed to 100 mid-scroll speeds up the remaining scroll dramatically
      final scrollView = tester.widget<SingleChildScrollView>(
        find.byType(SingleChildScrollView),
      );
      final remainingAfterSlow = scrollView.controller!.position.maxScrollExtent -
          scrollView.controller!.offset;
      final expectedFastMs =
          ((remainingAfterSlow / PendingEmergencyTrainService.scrollPixelsPerSecond(100)) * 1000)
              .ceil();

      // Still would take far longer at speed 1 than at speed 100
      expect(remainingAfterSlow, greaterThan(500));
      expect(
        remainingAfterSlow / PendingEmergencyTrainService.scrollPixelsPerSecond(1),
        greaterThan(80),
      );

      await SettingsService.instance.setPendingEmergencyTrainSpeed(100);
      await tester.pump();
      // Finish scrolling at speed 100, then complete 10s hold + 320ms smooth close
      await tester.pump(Duration(milliseconds: expectedFastMs + 500));
      await tester.pump(const Duration(seconds: 11));
      await tester.pump(const Duration(milliseconds: 400));
      expect(
        find.byKey(const Key('pending_emergency_train_bar')),
        findsNothing,
      );
      expect(PendingEmergencyTrainService.instance.isVisibleNotifier.value, isFalse);

      // Tear down cleanly via disable
      await AppModeController.instance.setOfflineMode();
      await tester.pump();
    },
  );

  testWidgets(
    'View popup shows counts and navigates correctly in Individual and Common View modes',
    (tester) async {
      final navigated = <PosSection>[];
      SharedPreferences.setMockInitialValues({
        SettingsService.prefPendingEmergencyTrainEnabledKey: true,
        SettingsService.prefPendingEmergencyTrainIntervalSecondsKey: 30,
      });

      PendingEmergencyTrainService.instance.client = MockClient((req) async {
        return http.Response(jsonEncode(_sampleTrainPayload()), 200);
      });

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Align(
              alignment: Alignment.topCenter,
              child: PendingEmergencyTrainBar(
                onNavigateSection: navigated.add,
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      // Individual mode: Quick Sale -> kitchenInT
      await tester.tap(find.byKey(const Key('pending_train_view_btn')));
      await tester.pumpAndSettle();
      expect(find.text('Pending Orders by Type'), findsOneWidget);
      await tester.tap(find.text('Quick Sale').last);
      await tester.pumpAndSettle();
      expect(navigated.last, PosSection.kitchenInT);

      // Delivery -> delivery
      await tester.tap(find.byKey(const Key('pending_train_view_btn')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Delivery').last);
      await tester.pumpAndSettle();
      expect(navigated.last, PosSection.delivery);

      // Smart Ordering -> smartOrdering
      await tester.tap(find.byKey(const Key('pending_train_view_btn')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Smart Ordering').last);
      await tester.pumpAndSettle();
      expect(navigated.last, PosSection.smartOrdering);

      // Common View mode: Quick Sale & Smart Ordering -> viewOrders
      await SettingsService.instance.setViewOrdersMode(
        SettingsService.kViewOrdersModeCommon,
      );
      await tester.tap(find.byKey(const Key('pending_train_view_btn')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Quick Sale').last);
      await tester.pumpAndSettle();
      expect(navigated.last, PosSection.viewOrders);

      await tester.tap(find.byKey(const Key('pending_train_view_btn')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Smart Ordering').last);
      await tester.pumpAndSettle();
      expect(navigated.last, PosSection.viewOrders);
    },
  );

  test('SettingsService.syncSettings persists pending emergency train settings including speed',
      () async {
    SettingsService.instance.client = MockClient((req) async {
      return http.Response(
        jsonEncode({
          'success': true,
          'settings': {
            'pending_emergency_train_enabled': 'true',
            'pending_emergency_train_interval_seconds': '60',
            'pending_emergency_train_speed': '18',
          },
          'pending_emergency_train_enabled': true,
          'pending_emergency_train_interval_seconds': 60,
          'pending_emergency_train_speed': 18,
        }),
        200,
      );
    });

    await SettingsService.instance.syncSettings();

    expect(
      SettingsService.instance.pendingTrainEnabledNotifier.value,
      isTrue,
    );
    expect(
      SettingsService.instance.pendingTrainIntervalSecondsNotifier.value,
      60,
    );
    expect(
      SettingsService.instance.pendingTrainSpeedNotifier.value,
      18,
    );
    expect(
      await SettingsService.instance.getPendingEmergencyTrainEnabled(),
      isTrue,
    );
    expect(
      await SettingsService.instance.getPendingEmergencyTrainIntervalSeconds(),
      60,
    );
    expect(
      await SettingsService.instance.getPendingEmergencyTrainSpeed(),
      18,
    );
  });
}
