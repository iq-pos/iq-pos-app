import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:flutter_frontend/services/order_service.dart';
import 'package:flutter_frontend/services/settings_service.dart';
import 'package:flutter_frontend/widgets/payment_method_dialog.dart';

http.Response _utf8Json(Map<String, dynamic> body, {int statusCode = 200}) =>
    http.Response(
      jsonEncode(body),
      statusCode,
      headers: {'content-type': 'application/json; charset=utf-8'},
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    SettingsService.instance.client = MockClient((request) async {
      return _utf8Json({
        'success': true,
        'payment_methods': [
          {'id': 1, 'name': 'Cash', 'code': 'cash', 'available_in': 'Both'},
          {'id': 2, 'name': 'Card', 'code': 'card', 'available_in': 'POS'},
          {'id': 3, 'name': 'Google Pay', 'code': 'gpay', 'available_in': 'POS'},
        ],
      });
    });
  });

  tearDown(() {
    SettingsService.instance.client = http.Client();
    OrderService.instance.client = http.Client();
  });

  group('Split Payment in PaymentMethodSelectionDialog', () {
    testWidgets('renders Single/Split mode switch when grandTotal is provided',
        (tester) async {
      tester.view.physicalSize = const Size(1024, 768);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      PaymentSelectionResult? capturedResult;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => ElevatedButton(
                onPressed: () async {
                  capturedResult = await showPaymentMethodSelectionDialog(
                    context,
                    orderNumber: 'ORD-SPLIT-1',
                    subtitle: 'Quick Sale',
                    grandTotal: 100.0,
                  );
                },
                child: const Text('Open Dialog'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open Dialog'));
      await tester.pumpAndSettle();

      // Verify header and mode switcher
      expect(find.text('Select Payment Type'), findsOneWidget);
      expect(find.text('Single Payment'), findsOneWidget);
      expect(find.text('Split Payment'), findsOneWidget);
      expect(find.text('Cash'), findsOneWidget);
      expect(find.text('Card'), findsOneWidget);
      expect(find.text('Google Pay'), findsOneWidget);

      // Confirm button is disabled in single mode until method selected
      await tester.tap(find.text('Confirm & Complete'));
      await tester.pumpAndSettle();
      expect(capturedResult, isNull);

      // Select Cash and confirm
      await tester.tap(find.text('Cash'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Confirm & Complete'));
      await tester.pumpAndSettle();

      expect(capturedResult, isNotNull);
      expect(capturedResult!.paymentMethod, 'Cash');
      expect(capturedResult!.isSplit, isFalse);
    });

    testWidgets('switches to Split Payment, allocates tenders, and returns split payments',
        (tester) async {
      tester.view.physicalSize = const Size(1024, 768);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      PaymentSelectionResult? capturedResult;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => ElevatedButton(
                onPressed: () async {
                  capturedResult = await showPaymentMethodSelectionDialog(
                    context,
                    orderNumber: 'ORD-SPLIT-2',
                    subtitle: 'Dine-In',
                    grandTotal: 60.0,
                  );
                },
                child: const Text('Open Dialog'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open Dialog'));
      await tester.pumpAndSettle();

      // Switch to Split Payment
      await tester.tap(find.text('Split Payment'));
      await tester.pumpAndSettle();

      expect(find.text('Split Payment'), findsWidgets);
      expect(find.text('Total Payable'), findsOneWidget);
      expect(find.text('Total Allocated'), findsOneWidget);

      // Initial state: remaining balance is 60.00
      expect(find.text('Remaining'), findsOneWidget);

      Future<void> enterViaKeypad(int lineIndex, String digits) async {
        await tester.tap(find.byKey(ValueKey('split_amount_field_$lineIndex')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('split_amount_keypad_dialog')), findsOneWidget);
        for (final ch in digits.split('')) {
          final btn = find.descendant(
            of: find.byKey(const Key('split_amount_keypad_dialog')),
            matching: find.text(ch),
          );
          await tester.tap(btn.first);
          await tester.pump();
        }
        await tester.tap(find.byKey(const Key('split_amount_keypad_apply')));
        await tester.pumpAndSettle();
      }

      // Enter 20.00 in first split tender using right-side custom keypad
      final textFields = find.byType(TextFormField);
      expect(textFields, findsNWidgets(2));
      final firstInnerField = tester.widget<TextField>(
        find.descendant(
          of: textFields.at(0),
          matching: find.byType(TextField),
        ),
      );
      expect(firstInnerField.readOnly, isTrue);

      await enterViaKeypad(0, '20');

      // Enter 40.00 in second split tender using right-side custom keypad
      await enterViaKeypad(1, '40');

      // Verify settled badge
      expect(find.text('Settled ✓'), findsOneWidget);

      // Confirm button is now enabled
      final confirmBtn = find.text('Confirm Split Payment (₹60.00)');
      expect(confirmBtn, findsOneWidget);

      await tester.tap(confirmBtn);
      await tester.pumpAndSettle();

      expect(capturedResult, isNotNull);
      expect(capturedResult!.paymentMethod, 'Split');
      expect(capturedResult!.isSplit, isTrue);
      expect(capturedResult!.splitPayments, isNotNull);
      expect(capturedResult!.splitPayments!.length, 2);
      expect(capturedResult!.splitPayments![0]['amount'], 20.0);
      expect(capturedResult!.splitPayments![1]['amount'], 40.0);
    });

    testWidgets('enforces customer credit limit on split credit tender',
        (tester) async {
      tester.view.physicalSize = const Size(1024, 768);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      PaymentSelectionResult? capturedResult;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => ElevatedButton(
                onPressed: () async {
                  capturedResult = await showPaymentMethodSelectionDialog(
                    context,
                    orderNumber: 'ORD-CREDIT-SPLIT',
                    subtitle: 'Quick Sale',
                    grandTotal: 100.0,
                    customerId: 42,
                    customerName: 'Alice',
                    customerCredits: 30.0,
                  );
                },
                child: const Text('Open Dialog'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open Dialog'));
      await tester.pumpAndSettle();

      // Switch to Split Payment
      await tester.tap(find.text('Split Payment'));
      await tester.pumpAndSettle();

      Future<void> enterViaKeypad(int lineIndex, String digits) async {
        await tester.tap(find.byKey(ValueKey('split_amount_field_$lineIndex')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('split_amount_keypad_dialog')), findsOneWidget);
        for (final ch in digits.split('')) {
          final btn = find.descendant(
            of: find.byKey(const Key('split_amount_keypad_dialog')),
            matching: find.text(ch),
          );
          await tester.tap(btn.first);
          await tester.pump();
        }
        await tester.tap(find.byKey(const Key('split_amount_keypad_apply')));
        await tester.pumpAndSettle();
      }

      // Line 1 is Credits by default since customerId is passed
      // Try to enter 50 (which exceeds available 30)
      await enterViaKeypad(0, '50');
      await enterViaKeypad(1, '50');

      // Should show error and confirm button should not execute
      expect(find.textContaining('Exceeds credit balance'), findsOneWidget);

      // Now fix Line 1 to 30 (exact balance) and Line 2 to 70
      await enterViaKeypad(0, '30');
      await enterViaKeypad(1, '70');

      expect(find.textContaining('Exceeds credit balance'), findsNothing);
      expect(find.text('Settled ✓'), findsOneWidget);

      final confirmBtn = find.text('Confirm Split Payment (₹100.00)');
      await tester.tap(confirmBtn);
      await tester.pumpAndSettle();

      expect(capturedResult, isNotNull);
      expect(capturedResult!.paymentMethod, 'Split');
      expect(capturedResult!.splitPayments![0]['method'] ?? capturedResult!.splitPayments![0]['payment_method'], 'Credits');
      expect(capturedResult!.splitPayments![0]['amount'], 30.0);
      expect(capturedResult!.splitPayments![1]['amount'], 70.0);
    });
  });
}
