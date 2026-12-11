import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:flutter_frontend/constants/app_constants.dart';
import 'package:flutter_frontend/screens/account_screen.dart';
import 'package:flutter_frontend/services/account_service.dart';

/// The account the fake backend holds, shaped exactly like the real payload.
Map<String, dynamic> _account({
  String username = 'sam',
  String email = 'sam@iqpos.com',
  String company = 'IQ Restaurant',
  String phone = '9876543210',
  String industry = 'Restaurant',
}) {
  return {
    'id': 7,
    'business_id': '482',
    'company_name': company,
    'username': username,
    'email': email,
    'phone': phone,
    'industry': industry,
    'role': 'Admin',
    'created_at': '2026-03-14T09:20:00.000Z',
  };
}

/// Captures what the screen sent, so a test can assert on the request body
/// rather than only on what came back.
class _Captured {
  final List<Map<String, dynamic>> updates = [];
  final List<Map<String, String>> headers = [];
}

http.Client _stubClient(
  _Captured captured, {
  Map<String, dynamic>? updateFailure,
}) {
  return MockClient((request) async {
    captured.headers.add(request.headers);

    if (request.method == 'GET') {
      return http.Response(
        jsonEncode({'success': true, 'user': _account()}),
        200,
      );
    }

    if (request.method == 'PUT') {
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      captured.updates.add(body);

      if (updateFailure != null) {
        return http.Response(jsonEncode(updateFailure), 409);
      }

      return http.Response(
        jsonEncode({
          'success': true,
          'message': 'Account details updated successfully.',
          'user': _account(
            username: body['username'] as String,
            email: body['email'] as String,
            company: body['company_name'] as String,
            phone: body['phone'] as String,
            industry: body['industry'] as String,
          ),
        }),
        200,
      );
    }

    return http.Response('{"success":false,"message":"unexpected"}', 400);
  });
}

Future<void> _pumpAccount(WidgetTester tester) async {
  tester.view.devicePixelRatio = 1.0;
  tester.view.physicalSize = const Size(1400, 1600);
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);

  await tester.pumpWidget(const MaterialApp(home: Scaffold(body: AccountScreen())));
  await tester.pumpAndSettle();
}

bool _saveIsEnabled(WidgetTester tester) {
  final button = tester.widget<ElevatedButton>(
    find.widgetWithText(ElevatedButton, 'Save Changes'),
  );
  return button.onPressed != null;
}

void main() {
  late _Captured captured;

  setUp(() {
    SharedPreferences.setMockInitialValues({AppConstants.prefToken: 'test-token'});
    captured = _Captured();
    AccountService.instance.client = _stubClient(captured);
  });

  tearDown(() => AccountService.instance.client = http.Client());

  testWidgets('loads the account and fills the editable fields', (tester) async {
    await _pumpAccount(tester);

    expect(find.text('Account Information'), findsOneWidget);
    expect(find.widgetWithText(TextFormField, 'IQ Restaurant'), findsOneWidget);
    expect(find.widgetWithText(TextFormField, 'sam'), findsOneWidget);
    expect(find.widgetWithText(TextFormField, 'sam@iqpos.com'), findsOneWidget);
    expect(find.widgetWithText(TextFormField, '9876543210'), findsOneWidget);
    expect(find.widgetWithText(TextFormField, 'Restaurant'), findsOneWidget);
  });

  testWidgets('read-only details render as text, not as inputs', (tester) async {
    await _pumpAccount(tester);

    // Exactly the five editable fields are inputs — nothing else on the page
    // can be typed into.
    expect(find.byType(TextFormField), findsNWidgets(5));

    // The system-managed values are still shown, just not editable.
    expect(find.text('Admin'), findsOneWidget);
    expect(find.text('482'), findsOneWidget);
    expect(find.text('#7'), findsOneWidget);
    expect(find.text('14 Mar 2026'), findsOneWidget);
  });

  testWidgets('the password is never displayed', (tester) async {
    await _pumpAccount(tester);

    expect(find.text('Password & Security'), findsOneWidget);
    expect(find.text('••••••••'), findsOneWidget);
    expect(find.widgetWithText(OutlinedButton, 'Change Password'), findsOneWidget);
  });

  testWidgets('Save stays disabled until an editable field actually changes',
      (tester) async {
    await _pumpAccount(tester);

    expect(_saveIsEnabled(tester), isFalse);

    await tester.enterText(
        find.widgetWithText(TextFormField, 'IQ Restaurant'), 'IQ Bistro');
    await tester.pump();
    expect(_saveIsEnabled(tester), isTrue);

    // Edited back to the loaded value — nothing is pending any more.
    await tester.enterText(
        find.widgetWithText(TextFormField, 'IQ Bistro'), 'IQ Restaurant');
    await tester.pump();
    expect(_saveIsEnabled(tester), isFalse);
  });

  testWidgets('saving sends only the editable fields, with the bearer token',
      (tester) async {
    await _pumpAccount(tester);

    await tester.enterText(find.widgetWithText(TextFormField, 'sam'), 'sam.k');
    await tester.pump();
    await tester.tap(find.widgetWithText(ElevatedButton, 'Save Changes'));
    await tester.pumpAndSettle();

    expect(captured.updates, hasLength(1));
    expect(captured.updates.single.keys.toSet(), {
      'company_name',
      'username',
      'email',
      'phone',
      'industry',
    });
    expect(captured.updates.single['username'], 'sam.k');

    // No route to changing role, business_id or the password from this form.
    expect(captured.updates.single.containsKey('role'), isFalse);
    expect(captured.updates.single.containsKey('business_id'), isFalse);
    expect(captured.updates.single.containsKey('password'), isFalse);

    expect(captured.headers.last['Authorization'], 'Bearer test-token');
    expect(find.text('Account details updated successfully.'), findsOneWidget);
    expect(_saveIsEnabled(tester), isFalse);
  });

  testWidgets('an invalid email blocks the save before any request goes out',
      (tester) async {
    await _pumpAccount(tester);

    await tester.enterText(
        find.widgetWithText(TextFormField, 'sam@iqpos.com'), 'not-an-email');
    await tester.pump();
    await tester.tap(find.widgetWithText(ElevatedButton, 'Save Changes'));
    await tester.pumpAndSettle();

    expect(find.text('Enter a valid email address'), findsOneWidget);
    expect(captured.updates, isEmpty);
  });

  testWidgets('an invalid phone number blocks the save', (tester) async {
    await _pumpAccount(tester);

    await tester.enterText(
        find.widgetWithText(TextFormField, '9876543210'), 'call me');
    await tester.pump();
    await tester.tap(find.widgetWithText(ElevatedButton, 'Save Changes'));
    await tester.pumpAndSettle();

    expect(find.text('Enter a valid phone number'), findsOneWidget);
    expect(captured.updates, isEmpty);
  });

  testWidgets('a required field cannot be cleared and saved', (tester) async {
    await _pumpAccount(tester);

    await tester.enterText(
        find.widgetWithText(TextFormField, 'IQ Restaurant'), '');
    await tester.pump();
    await tester.tap(find.widgetWithText(ElevatedButton, 'Save Changes'));
    await tester.pumpAndSettle();

    expect(find.text('Company name is required'), findsOneWidget);
    expect(captured.updates, isEmpty);
  });

  testWidgets('a duplicate username is reported from the backend message',
      (tester) async {
    AccountService.instance.client = _stubClient(
      captured,
      updateFailure: {
        'success': false,
        'message': 'Username is already taken.',
      },
    );

    await _pumpAccount(tester);

    await tester.enterText(find.widgetWithText(TextFormField, 'sam'), 'taken');
    await tester.pump();
    await tester.tap(find.widgetWithText(ElevatedButton, 'Save Changes'));
    await tester.pumpAndSettle();

    expect(find.text('Username is already taken.'), findsOneWidget);
    // The edit is still pending, so the user can correct it and retry.
    expect(_saveIsEnabled(tester), isTrue);
  });
}
