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
    'toggle ON fetches immediately, replays cycle without extra API calls, and hides offline',
    (tester) async {
      var apiCalls = 0;
      SharedPreferences.setMockInitialValues({
        SettingsService.prefPendingEmergencyTrainEnabledKey: true,
        SettingsService.prefPendingEmergencyTrainIntervalSecondsKey: 15,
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
      await tester.pump(const Duration(milliseconds: 100));

      expect(apiCalls, 1);
      expect(
        find.byKey(const Key('pending_emergency_train_bar')),
        findsOneWidget,
      );
      expect(find.text('View (3)'), findsOneWidget);
      expect(find.text('#QS-101'), findsOneWidget);
      expect(find.text('#DL-202'), findsOneWidget);
      expect(find.text('#SO-303'), findsOneWidget);

      final svc = PendingEmergencyTrainService.instance;
      expect(svc.ordersNotifier.value.length, 3);
      expect(svc.countsNotifier.value.quickSale, 1);
      expect(svc.countsNotifier.value.delivery, 1);
      expect(svc.countsNotifier.value.smartOrdering, 1);
      expect(svc.countsNotifier.value.total, 3);

      final cycleBefore = svc.cycleRevisionNotifier.value;
      // Advance 15 seconds -> display cycle increments with zero extra API calls
      await tester.pump(const Duration(seconds: 15));
      expect(svc.cycleRevisionNotifier.value, greaterThan(cycleBefore));
      expect(apiCalls, 1);

      // Advance to 5 minutes -> background API poll fires once more
      await tester.pump(const Duration(minutes: 4, seconds: 45));
      expect(apiCalls, 2);

      // Switch to Offline Mode -> bar hides and zero further API calls run
      await AppModeController.instance.setOfflineMode();
      await tester.pump();
      expect(
        find.byKey(const Key('pending_emergency_train_bar')),
        findsNothing,
      );
      await tester.pump(const Duration(minutes: 10));
      expect(apiCalls, 2);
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
      await tester.pump(const Duration(milliseconds: 100));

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

  test('SettingsService.syncSettings persists pending emergency train settings',
      () async {
    SettingsService.instance.client = MockClient((req) async {
      return http.Response(
        jsonEncode({
          'success': true,
          'settings': {
            'pending_emergency_train_enabled': 'true',
            'pending_emergency_train_interval_seconds': '60',
          },
          'pending_emergency_train_enabled': true,
          'pending_emergency_train_interval_seconds': 60,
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
      await SettingsService.instance.getPendingEmergencyTrainEnabled(),
      isTrue,
    );
    expect(
      await SettingsService.instance.getPendingEmergencyTrainIntervalSeconds(),
      60,
    );
  });
}
