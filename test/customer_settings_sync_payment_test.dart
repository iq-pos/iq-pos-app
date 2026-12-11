import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:flutter_frontend/constants/app_constants.dart';
import 'package:flutter_frontend/models/user_model.dart';
import 'package:flutter_frontend/services/customer_service.dart';
import 'package:flutter_frontend/services/order_service.dart';
import 'package:flutter_frontend/services/settings_service.dart';
import 'package:flutter_frontend/widgets/payment_method_dialog.dart';

const _testUser = UserModel(
  id: 1,
  businessId: '100',
  companyName: 'Test Diner',
  username: 'Cashier',
  email: 'cashier@test.com',
  phone: '1234567890',
  industry: 'Restaurant',
  role: 'Admin',
);

void main() {
  late bool? mockCreditsEnabled;
  late bool? mockPointsEnabled;
  late bool includeSyncEndpoint;

  setUp(() async {
    SettingsService.setMockSqliteDb(null);
    mockCreditsEnabled = true;
    mockPointsEnabled = true;
    includeSyncEndpoint = true;

    final mockClient = MockClient((request) async {
      final path = request.url.path;

      Map<String, dynamic> buildSettingsPayload() {
        final settingsMap = <String, dynamic>{
          'tax_percentage': '5',
          'round_off_enabled': 'false',
        };
        if (mockCreditsEnabled != null) {
          settingsMap['customer_credits_enabled'] =
              mockCreditsEnabled! ? 'true' : 'false';
        }
        if (mockPointsEnabled != null) {
          settingsMap['customer_points_enabled'] =
              mockPointsEnabled! ? 'true' : 'false';
        }

        final payload = <String, dynamic>{
          'success': true,
          'synced_at': '2026-11-28T20:00:00Z',
          'tax_percentage': '5',
          'settings': settingsMap,
          'floors': <dynamic>[],
          'tables': <dynamic>[],
          'payment_methods': [
            {'id': 1, 'name': 'Cash', 'status': 'Active'},
            {'id': 2, 'name': 'Card', 'status': 'Active'},
            {'id': 3, 'name': 'Points', 'status': 'Active'},
          ],
          'lan_printers': <dynamic>[],
          'points_config': {
            'points_per_currency': 1,
            'currency_per_point': 1,
            'min_redeem_points': 10,
            'max_redeem_percent': 100,
          },
        };
        if (mockCreditsEnabled != null) {
          payload['customer_credits_enabled'] = mockCreditsEnabled;
        }
        if (mockPointsEnabled != null) {
          payload['customer_points_enabled'] = mockPointsEnabled;
        }
        return payload;
      }

      if (path.startsWith('/api/floors')) {
        return http.Response(
          jsonEncode({'success': true, 'floors': <dynamic>[]}),
          200,
          headers: {'content-type': 'application/json'},
        );
      }

      if (path.startsWith('/api/tables')) {
        return http.Response(
          jsonEncode({'success': true, 'tables': <dynamic>[]}),
          200,
          headers: {'content-type': 'application/json'},
        );
      }

      if (path.startsWith('/api/settings/sync')) {
        if (!includeSyncEndpoint) {
          return http.Response('{"success":false}', 404);
        }
        return http.Response(
          jsonEncode(buildSettingsPayload()),
          200,
          headers: {'content-type': 'application/json'},
        );
      }

      if (path.startsWith('/api/settings')) {
        return http.Response(
          jsonEncode(buildSettingsPayload()),
          200,
          headers: {'content-type': 'application/json'},
        );
      }

      if (path.startsWith('/api/payment-methods')) {
        return http.Response(
          jsonEncode({
            'success': true,
            'payment_methods': [
              {'id': 1, 'name': 'Cash', 'status': 'Active'},
              {'id': 2, 'name': 'Card', 'status': 'Active'},
              {'id': 3, 'name': 'Points', 'status': 'Active'},
            ],
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }

      if (path.startsWith('/api/customers')) {
        return http.Response(
          jsonEncode({
            'success': true,
            'credits': 250.0,
            'points': 120,
            'customer': {
              'id': 7,
              'name': 'Ravi Kumar',
              'phone': '9999999999',
              'credits': 250.0,
              'points': 120,
            },
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }

      return http.Response('{"success":false}', 404);
    });

    SettingsService.instance.client = mockClient;
    OrderService.instance.client = mockClient;
    CustomerService.instance.client = mockClient;

    SharedPreferences.setMockInitialValues({
      AppConstants.prefToken: 'test-jwt-token',
      AppConstants.prefUser: _testUser.toJsonString(),
    });
  });

  group('SettingsService Customer Feature Synchronization', () {
    test('syncSettings stores customer_credits_enabled and customer_points_enabled locally', () async {
      mockCreditsEnabled = false;
      mockPointsEnabled = true;

      final result = await SettingsService.instance.syncSettings();
      expect(result['customerCreditsEnabled'], isFalse);
      expect(result['customerPointsEnabled'], isTrue);
      expect(await SettingsService.instance.getCustomerCreditsEnabled(), isFalse);
      expect(await SettingsService.instance.getCustomerPointsEnabled(), isTrue);
      expect(SettingsService.instance.cachedCustomerCreditsEnabled, isFalse);
      expect(SettingsService.instance.cachedCustomerPointsEnabled, isTrue);

      final prefs = await SharedPreferences.getInstance();
      expect(
        prefs.getBool(SettingsService.prefSyncedCustomerCreditsEnabledKey),
        isFalse,
      );
      expect(
        prefs.getBool(SettingsService.prefSyncedCustomerPointsEnabledKey),
        isTrue,
      );

      // Flip values via sync
      mockCreditsEnabled = true;
      mockPointsEnabled = false;
      final result2 = await SettingsService.instance.syncSettings();
      expect(result2['customerCreditsEnabled'], isTrue);
      expect(result2['customerPointsEnabled'], isFalse);
      expect(await SettingsService.instance.getCustomerCreditsEnabled(), isTrue);
      expect(await SettingsService.instance.getCustomerPointsEnabled(), isFalse);
    });

    test('syncSettings defaults both flags to true when omitted and works with /api/settings fallback', () async {
      includeSyncEndpoint = false;
      mockCreditsEnabled = null;
      mockPointsEnabled = null;

      final result = await SettingsService.instance.syncSettings();
      expect(result['success'], isTrue);
      expect(result['customerCreditsEnabled'], isTrue);
      expect(result['customerPointsEnabled'], isTrue);
      expect(await SettingsService.instance.getCustomerCreditsEnabled(), isTrue);
      expect(await SettingsService.instance.getCustomerPointsEnabled(), isTrue);
    });
  });

  Future<void> openPaymentDialog(WidgetTester tester) async {
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(1280, 960);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => Center(
              child: ElevatedButton(
                onPressed: () {
                  showPaymentMethodSelectionDialog(
                    context,
                    grandTotal: 100.0,
                    customerId: 7,
                    customerName: 'Ravi Kumar',
                    customerCredits: 250.0,
                    customerPoints: 120,
                  );
                },
                child: const Text('Open Payment'),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Open Payment'));
    await tester.pumpAndSettle();
  }

  group('PaymentMethodSelectionDialog Credits & Points Visibility', () {
    testWidgets('shows both Credits and Points when both settings are enabled', (tester) async {
      mockCreditsEnabled = true;
      mockPointsEnabled = true;
      await SettingsService.instance.syncSettings();

      await openPaymentDialog(tester);

      expect(find.text('Cash'), findsWidgets);
      expect(find.text('Card'), findsWidgets);
      expect(find.text('Credits'), findsWidgets);
      expect(find.text('Points'), findsWidgets);
    });

    testWidgets('hides Credits but keeps Points when customer_credits_enabled is false', (tester) async {
      mockCreditsEnabled = false;
      mockPointsEnabled = true;
      await SettingsService.instance.syncSettings();

      await openPaymentDialog(tester);

      expect(find.text('Cash'), findsWidgets);
      expect(find.text('Card'), findsWidgets);
      expect(find.text('Points'), findsWidgets);
      expect(find.text('Credits'), findsNothing);

      // Verify Split Payment dropdown also excludes Credits
      await tester.tap(find.textContaining('Split').first);
      await tester.pumpAndSettle();
      expect(find.text('Credits'), findsNothing);
    });

    testWidgets('hides Points but keeps Credits when customer_points_enabled is false', (tester) async {
      mockCreditsEnabled = true;
      mockPointsEnabled = false;
      await SettingsService.instance.syncSettings();

      await openPaymentDialog(tester);

      expect(find.text('Cash'), findsWidgets);
      expect(find.text('Card'), findsWidgets);
      expect(find.text('Credits'), findsWidgets);
      expect(find.text('Points'), findsNothing);

      // Verify Split Payment dropdown also excludes Points
      await tester.tap(find.textContaining('Split').first);
      await tester.pumpAndSettle();
      expect(find.text('Points'), findsNothing);
    });

    testWidgets('hides both Credits and Points when both are disabled while Cash and Card remain', (tester) async {
      mockCreditsEnabled = false;
      mockPointsEnabled = false;
      await SettingsService.instance.syncSettings();

      await openPaymentDialog(tester);

      expect(find.text('Cash'), findsWidgets);
      expect(find.text('Card'), findsWidgets);
      expect(find.text('Credits'), findsNothing);
      expect(find.text('Points'), findsNothing);
    });
  });
}
