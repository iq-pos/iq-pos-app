import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:flutter_frontend/constants/app_constants.dart';
import 'package:flutter_frontend/services/settings_service.dart';
import 'package:flutter_frontend/widgets/payment_method_dialog.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final mockPosMethods = [
    {
      'id': 1,
      'name': 'Cash',
      'code': 'cash',
      'channel': 'POS',
      'status': 1,
      'is_enabled': 1,
    },
    {
      'id': 2,
      'name': 'Card',
      'code': 'card',
      'channel': 'POS',
      'status': 1,
      'is_enabled': 1,
    },
  ];

  setUp(() {
    SettingsService.setMockSqliteDb(null);
    SharedPreferences.setMockInitialValues({
      AppConstants.prefToken: 'test-token',
      SettingsService.prefSyncedPosPaymentMethodsKey: jsonEncode(mockPosMethods),
    });
  });

  group('PaymentMethodSelectionDialog - Customer Credits', () {
    testWidgets('shows Credits option and defaults to Credits when customer is assigned',
        (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: PaymentMethodSelectionDialog(
              orderNumber: 'ORD-101',
              subtitle: 'Quick Sale · Order',
              grandTotal: 150.0,
              customerId: 42,
              customerName: 'Alice',
              customerCredits: 500.0,
            ),
          ),
        ),
      );

      await tester.pumpAndSettle();

      // Credits option is present
      expect(find.text('Credits'), findsOneWidget);
      expect(find.text('Available: ₹500.00'), findsOneWidget);

      // Confirm button is enabled because 500.0 >= 150.0
      final confirmBtn = tester.widget<ElevatedButton>(
        find.widgetWithText(ElevatedButton, 'Confirm & Complete'),
      );
      expect(confirmBtn.onPressed, isNotNull);
    });

    testWidgets('disables confirm button and shows warning when customer credits < grandTotal',
        (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: PaymentMethodSelectionDialog(
              orderNumber: 'ORD-102',
              subtitle: 'Quick Sale · Order',
              grandTotal: 300.0,
              customerId: 42,
              customerName: 'Alice',
              customerCredits: 100.0,
            ),
          ),
        ),
      );

      await tester.pumpAndSettle();

      // Credits is present with Available ₹100.00
      expect(find.text('Credits'), findsOneWidget);
      expect(find.text('Available: ₹100.00'), findsOneWidget);
      expect(find.text('Insufficient'), findsOneWidget);
      expect(find.text('Insufficient Credits'), findsOneWidget);

      // Confirm button should be DISABLED
      final confirmBtn = tester.widget<ElevatedButton>(
        find.widgetWithText(ElevatedButton, 'Confirm & Complete'),
      );
      expect(confirmBtn.onPressed, isNull);

      // Switching to Cash should enable Confirm button
      await tester.tap(find.text('Cash'));
      await tester.pumpAndSettle();

      final confirmBtnAfterCash = tester.widget<ElevatedButton>(
        find.widgetWithText(ElevatedButton, 'Confirm & Complete'),
      );
      expect(confirmBtnAfterCash.onPressed, isNotNull);
    });

    testWidgets('does not display Credits option when customer is walk-in (no customerId)',
        (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: PaymentMethodSelectionDialog(
              orderNumber: 'ORD-103',
              subtitle: 'Quick Sale · Order',
              grandTotal: 100.0,
              customerId: null,
            ),
          ),
        ),
      );

      await tester.pumpAndSettle();

      // Credits should NOT be displayed
      expect(find.text('Credits'), findsNothing);

      // Cash and Card should be present
      expect(find.text('Cash'), findsOneWidget);
      expect(find.text('Card'), findsOneWidget);

      // Confirm button should be enabled (Cash default selected)
      final confirmBtn = tester.widget<ElevatedButton>(
        find.widgetWithText(ElevatedButton, 'Confirm & Complete'),
      );
      expect(confirmBtn.onPressed, isNotNull);
    });
  });
}
