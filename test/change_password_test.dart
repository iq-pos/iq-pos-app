import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:flutter_frontend/constants/app_constants.dart';
import 'package:flutter_frontend/screens/change_password_screen.dart';
import 'package:flutter_frontend/services/account_service.dart';

/// Records every password-change request the screen sends.
class _Captured {
  final List<Map<String, dynamic>> requests = [];
  final List<Map<String, String>> headers = [];
}

/// Stands in for the backend's password check: 'correct-1' is the account's
/// current password, anything else is rejected the way the real API would.
http.Client _stubClient(_Captured captured) {
  return MockClient((request) async {
    captured.headers.add(request.headers);
    final body = jsonDecode(request.body) as Map<String, dynamic>;
    captured.requests.add(body);

    if (body['current_password'] != 'correct-1') {
      return http.Response(
        jsonEncode({
          'success': false,
          'message': 'Current password is incorrect.',
        }),
        401,
      );
    }

    return http.Response(
      jsonEncode({
        'success': true,
        'message': 'Password changed successfully.',
      }),
      200,
    );
  });
}

Future<void> _pumpChangePassword(WidgetTester tester) async {
  tester.view.devicePixelRatio = 1.0;
  tester.view.physicalSize = const Size(1200, 1400);
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);

  await tester.pumpWidget(const MaterialApp(home: ChangePasswordScreen()));
  await tester.pumpAndSettle();
}

/// The three password inputs, in the order they appear on screen.
Finder _field(int index) => find.byType(TextFormField).at(index);

/// Whether the field at [index] is masked. `obscureText` is settled on the
/// inner [EditableText], not on the [TextFormField] wrapper.
bool _isObscured(WidgetTester tester, int index) {
  return tester
      .widget<EditableText>(find.byType(EditableText).at(index))
      .obscureText;
}

Future<void> _fillAndSubmit(
  WidgetTester tester, {
  required String current,
  required String next,
  required String confirm,
}) async {
  await tester.enterText(_field(0), current);
  await tester.enterText(_field(1), next);
  await tester.enterText(_field(2), confirm);
  await tester.pump();
  await tester.tap(find.widgetWithText(ElevatedButton, 'Change Password'));
  await tester.pumpAndSettle();
}

void main() {
  late _Captured captured;

  setUp(() {
    SharedPreferences.setMockInitialValues({AppConstants.prefToken: 'test-token'});
    captured = _Captured();
    AccountService.instance.client = _stubClient(captured);
  });

  tearDown(() => AccountService.instance.client = http.Client());

  testWidgets('every field starts obscured', (tester) async {
    await _pumpChangePassword(tester);

    expect(find.byType(TextFormField), findsNWidgets(3));
    for (var i = 0; i < 3; i++) {
      expect(_isObscured(tester, i), isTrue);
    }
  });

  testWidgets('the visibility toggle reveals only its own field',
      (tester) async {
    await _pumpChangePassword(tester);

    await tester.tap(find.byTooltip('Show password').first);
    await tester.pump();

    expect(_isObscured(tester, 0), isFalse);
    expect(_isObscured(tester, 1), isTrue);
    expect(_isObscured(tester, 2), isTrue);
  });

  testWidgets('a mismatched confirmation never reaches the backend',
      (tester) async {
    await _pumpChangePassword(tester);

    await _fillAndSubmit(
      tester,
      current: 'correct-1',
      next: 'newpass123',
      confirm: 'newpass124',
    );

    expect(find.text('Passwords do not match'), findsOneWidget);
    expect(captured.requests, isEmpty);
  });

  testWidgets('a password below the policy never reaches the backend',
      (tester) async {
    await _pumpChangePassword(tester);

    await _fillAndSubmit(
      tester,
      current: 'correct-1',
      next: 'short1',
      confirm: 'short1',
    );

    expect(find.text('Must be at least 8 characters'), findsOneWidget);
    expect(captured.requests, isEmpty);
  });

  testWidgets('a new password with no digit is rejected', (tester) async {
    await _pumpChangePassword(tester);

    await _fillAndSubmit(
      tester,
      current: 'correct-1',
      next: 'onlyletters',
      confirm: 'onlyletters',
    );

    expect(find.text('Must contain at least one number'), findsOneWidget);
    expect(captured.requests, isEmpty);
  });

  testWidgets('reusing the current password is rejected', (tester) async {
    await _pumpChangePassword(tester);

    await _fillAndSubmit(
      tester,
      current: 'correct-1',
      next: 'correct-1',
      confirm: 'correct-1',
    );

    expect(find.text('Must be different from your current password'),
        findsOneWidget);
    expect(captured.requests, isEmpty);
  });

  testWidgets('a wrong current password surfaces the backend error',
      (tester) async {
    await _pumpChangePassword(tester);

    await _fillAndSubmit(
      tester,
      current: 'wrong-one1',
      next: 'newpass123',
      confirm: 'newpass123',
    );

    expect(captured.requests, hasLength(1));
    expect(find.text('Current password is incorrect.'), findsOneWidget);
    // Still on the form, so the user can retry.
    expect(find.byType(TextFormField), findsNWidgets(3));
  });

  testWidgets('a valid change succeeds and clears the fields', (tester) async {
    await _pumpChangePassword(tester);

    await _fillAndSubmit(
      tester,
      current: 'correct-1',
      next: 'newpass123',
      confirm: 'newpass123',
    );

    expect(captured.requests.single, {
      'current_password': 'correct-1',
      'new_password': 'newpass123',
      'confirm_password': 'newpass123',
    });
    expect(captured.headers.last['Authorization'], 'Bearer test-token');

    expect(find.text('Password changed successfully'), findsOneWidget);
    // The form is gone, so nothing holds the entered passwords any more.
    expect(find.byType(TextFormField), findsNothing);
  });
}
