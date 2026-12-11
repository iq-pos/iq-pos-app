import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:flutter_frontend/constants/app_constants.dart';
import 'package:flutter_frontend/services/customer_service.dart';
import 'package:flutter_frontend/widgets/add_customer_dialog.dart';
import 'package:flutter_frontend/widgets/custom_numeric_keypad.dart';
import 'package:flutter_frontend/widgets/customer_details_dialog.dart';
import 'package:flutter_frontend/widgets/customer_order_section.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  GoogleFonts.config.allowRuntimeFetching = false;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  ThemeData darkBaseTheme() {
    // Mirrors main.dart dark theme where default inputFill is dark/black
    return ThemeData.dark().copyWith(
      inputDecorationTheme: const InputDecorationTheme(
        filled: true,
        fillColor: AppConstants.inputFill,
      ),
    );
  }

  testWidgets('Add Customer dialog shows "Add Customer" title instead of "Customer Details"', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1024, 768));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(
      MaterialApp(
        theme: darkBaseTheme(),
        home: const Scaffold(
          body: AddCustomerDialog(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Header title is "Add Customer" (also tab label "Add Customer"), never "Customer Details"
    expect(find.text('Add Customer'), findsWidgets);
    expect(find.text('Customer Details'), findsNothing);
    expect(find.text('Search Customer'), findsOneWidget);
  });

  testWidgets('CustomerOrderSection opens Customer Details popup with Add Credit option after customer is added', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1024, 768));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    CustomerService.instance.client = MockClient((req) async {
      return http.Response(
        jsonEncode({
          'success': true,
          'customer': {
            'id': 42,
            'name': 'Arun Kumar',
            'phone': '9876543210',
            'credits': 150.0,
            'points': 25,
          },
          'transactions': [],
        }),
        200,
        headers: {'content-type': 'application/json'},
      );
    });

    await tester.pumpWidget(
      MaterialApp(
        theme: darkBaseTheme(),
        home: Scaffold(
          body: CustomerOrderSection(
            customerId: 42,
            customerName: 'Arun Kumar',
            customerPhone: '9876543210',
            customerCredits: 150.0,
            customerPoints: 25,
            onCustomerChanged: (_) {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Tap Customer Details in the cart
    await tester.tap(find.text('Customer Details'));
    await tester.pumpAndSettle();

    // Customer Details popup opens with customer info, credits, points, and Add Credit option
    expect(find.byType(CustomerDetailsDialog), findsOneWidget);
    expect(find.text('Arun Kumar'), findsWidgets);
    expect(find.text('9876543210'), findsWidgets);
    expect(find.text('Available Credits'), findsOneWidget);
    expect(find.text('Available Points'), findsOneWidget);
    expect(find.text('25 pts'), findsOneWidget);
    expect(find.text('Add Credit'), findsOneWidget);
  });

  testWidgets('Add Credit popup has light input background, no Reference field, right-side keypad, and readOnly keyboardType.none input', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1024, 768));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    Map<String, dynamic>? capturedTopupBody;
    CustomerService.instance.client = MockClient((req) async {
      if (req.url.path.contains('/api/customer/credits/topup')) {
        capturedTopupBody = jsonDecode(req.body) as Map<String, dynamic>;
        return http.Response(
          jsonEncode({
            'success': true,
            'customer': {
              'id': 42,
              'name': 'Arun Kumar',
              'phone': '9876543210',
              'credits': 400.0,
              'points': 25,
            },
          }),
          201,
          headers: {'content-type': 'application/json'},
        );
      }
      return http.Response('{"success": true, "payment_methods": []}', 200);
    });

    double? returnedBalance;

    await tester.pumpWidget(
      MaterialApp(
        theme: darkBaseTheme(),
        home: Scaffold(
          body: Builder(
            builder: (context) => ElevatedButton(
              onPressed: () async {
                returnedBalance = await showCreditTopupDialog(
                  context,
                  customerId: 42,
                  customerName: 'Arun Kumar',
                  currentCredits: 150.0,
                );
              },
              child: const Text('Open Add Credit'),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Open Add Credit'));
    await tester.pumpAndSettle();

    // 1. Verify Value Given input exists and Reference Given field is removed
    expect(find.text('Value Given (₹)'), findsOneWidget);
    expect(find.textContaining('Reference'), findsNothing);
    expect(find.byType(TextField), findsOneWidget);

    // 2. Verify input field has light background (not dark AppConstants.inputFill) & suppresses Android keyboard
    final valueField = tester.widget<TextField>(find.byKey(const Key('add_credit_value_input')));
    expect(valueField.decoration?.filled, isTrue);
    expect(valueField.decoration?.fillColor, const Color(0xFFF9FAFB));
    expect(valueField.readOnly, isTrue);
    expect(valueField.keyboardType, TextInputType.none);
    expect(valueField.showCursor, isTrue);

    // 3. Verify right-side CustomNumericKeypad is to the right of the Value Given input
    final inputRect = tester.getRect(find.byKey(const Key('add_credit_value_input')));
    final keypadFinder = find.byType(CustomNumericKeypad);
    expect(keypadFinder, findsOneWidget);
    final keypadRect = tester.getRect(keypadFinder);
    expect(keypadRect.left, greaterThan(inputRect.right));

    // 4. Enter "250" using the right-side numeric keypad
    await tester.tap(find.descendant(of: keypadFinder, matching: find.text('2')));
    await tester.pump();
    await tester.tap(find.descendant(of: keypadFinder, matching: find.text('5')));
    await tester.pump();
    await tester.tap(find.descendant(of: keypadFinder, matching: find.text('0')));
    await tester.pump();

    expect(valueField.controller?.text, '250');

    // 5. Submit top-up and verify payload has no payment_reference
    await tester.tap(find.text('Complete Top-Up'));
    await tester.pumpAndSettle();

    expect(capturedTopupBody, isNotNull);
    expect(capturedTopupBody!['customer_id'], 42);
    expect(capturedTopupBody!['amount'], 250.0);
    expect(capturedTopupBody!.containsKey('payment_reference'), isFalse);
    expect(returnedBalance, 400.0);
  });

  testWidgets('AddCustomerDialog smoothly switches between Search Customer and Add Customer tabs', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1024, 768));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(
      MaterialApp(
        theme: darkBaseTheme(),
        home: const Scaffold(
          body: AddCustomerDialog(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Verify initial state: Search Customer tab active
    final alignFinder = find.byType(AnimatedAlign);
    expect(alignFinder, findsOneWidget);
    var animatedAlign = tester.widget<AnimatedAlign>(alignFinder);
    expect(animatedAlign.alignment, Alignment.centerLeft);

    final crossFadeFinder = find.byType(AnimatedCrossFade);
    expect(crossFadeFinder, findsOneWidget);
    var crossFade = tester.widget<AnimatedCrossFade>(crossFadeFinder);
    expect(crossFade.crossFadeState, CrossFadeState.showFirst);

    // Switch to Add Customer tab
    await tester.tap(find.byKey(const ValueKey('tab_add_customer')));
    // Pump midway through transition (100ms) to ensure smooth interpolation
    await tester.pump(const Duration(milliseconds: 100));
    crossFade = tester.widget<AnimatedCrossFade>(crossFadeFinder);
    expect(crossFade.crossFadeState, CrossFadeState.showSecond);

    // Complete transition
    await tester.pumpAndSettle();
    animatedAlign = tester.widget<AnimatedAlign>(alignFinder);
    expect(animatedAlign.alignment, Alignment.centerRight);
    expect(find.text('Customer Name *'), findsOneWidget);

    // Switch back to Search Customer tab
    await tester.tap(find.byKey(const ValueKey('tab_search_customer')));
    await tester.pumpAndSettle();
    animatedAlign = tester.widget<AnimatedAlign>(alignFinder);
    expect(animatedAlign.alignment, Alignment.centerLeft);
    crossFade = tester.widget<AnimatedCrossFade>(crossFadeFinder);
    expect(crossFade.crossFadeState, CrossFadeState.showFirst);
    expect(find.text('Customer Phone Number'), findsOneWidget);
  });

  testWidgets('CreditTopupDialog Complete Top-up button shows inline loader, remains visible, and prevents multiple clicks', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1024, 768));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    int topupCallCount = 0;
    final topupCompleter = Completer<http.Response>();

    CustomerService.instance.client = MockClient((req) async {
      if (req.url.path.contains('/api/customer/credits/topup')) {
        topupCallCount++;
        return topupCompleter.future;
      }
      return http.Response('{"success": true, "payment_methods": []}', 200);
    });

    double? returnedBalance;

    await tester.pumpWidget(
      MaterialApp(
        theme: darkBaseTheme(),
        home: Scaffold(
          body: Builder(
            builder: (context) => ElevatedButton(
              onPressed: () async {
                returnedBalance = await showCreditTopupDialog(
                  context,
                  customerId: 42,
                  customerName: 'Arun Kumar',
                  currentCredits: 100.0,
                );
              },
              child: const Text('Open Add Credit'),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Open Add Credit'));
    await tester.pumpAndSettle();

    // Enter amount '100'
    final keypadFinder = find.byType(CustomNumericKeypad);
    await tester.tap(find.descendant(of: keypadFinder, matching: find.text('1')));
    await tester.pump();
    await tester.tap(find.descendant(of: keypadFinder, matching: find.text('0')));
    await tester.pump();
    await tester.tap(find.descendant(of: keypadFinder, matching: find.text('0')));
    await tester.pump();

    // Verify initial button state: Complete Top-Up is visible, no spinner
    final buttonFinder = find.byKey(const ValueKey('complete_topup_button'));
    expect(buttonFinder, findsOneWidget);
    expect(find.text('Complete Top-Up'), findsOneWidget);
    expect(find.byKey(const ValueKey('topup_loading_indicator')), findsNothing);

    // Tap Complete Top-Up button
    await tester.tap(buttonFinder);
    await tester.pump(); // Advance frame to trigger loading state

    // Button must remain visible throughout the process
    expect(buttonFinder, findsOneWidget);
    // Button text must remain visible
    expect(find.text('Complete Top-Up'), findsOneWidget);
    // Inline loading indicator must be displayed inside the button
    expect(find.byKey(const ValueKey('topup_loading_indicator')), findsOneWidget);
    expect(topupCallCount, 1);

    // Attempt second tap while operation is processing (multiple click prevention)
    await tester.tap(buttonFinder, warnIfMissed: false);
    await tester.pump();
    expect(topupCallCount, 1); // Still exactly 1 call

    // Complete the pending HTTP request
    topupCompleter.complete(
      http.Response(
        jsonEncode({
          'success': true,
          'customer': {
            'id': 42,
            'credits': 200.0,
          },
        }),
        201,
        headers: {'content-type': 'application/json'},
      ),
    );

    await tester.pumpAndSettle();

    // Dialog pops and returns updated balance
    expect(find.byType(CreditTopupDialog), findsNothing);
    expect(returnedBalance, 200.0);
  });
}
