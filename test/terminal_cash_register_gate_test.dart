import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:flutter_frontend/constants/app_constants.dart';
import 'package:flutter_frontend/screens/terminal_selection_screen.dart';
import 'package:flutter_frontend/services/cash_float_service.dart';
import 'package:flutter_frontend/services/terminal_service.dart';

final _terminalsPayload = {
  'success': true,
  'terminals': [
    {
      'id': 1,
      'business_id': '100',
      'terminal_name': 'Front Counter',
      'terminal_code': 'POS-01',
      'terminal_type': 'Primary',
      'status': 'Active',
      'print_receipt': true,
    },
    {
      'id': 2,
      'business_id': '100',
      'terminal_name': 'Waiter Tablet',
      'terminal_code': 'SUB-01',
      'terminal_type': 'Sub',
      'status': 'Active',
      'print_receipt': true,
    },
  ],
};

final _closedStatusPayload = {
  'success': true,
  'isOpen': false,
  'activeShift': null,
  'primaryTerminal': {
    'id': 1,
    'terminal_name': 'Front Counter',
    'terminal_code': 'POS-01',
    'terminal_type': 'Primary',
    'status': 'Active',
  },
};

void main() {
  setUp(() async {
    SharedPreferences.setMockInitialValues({
      AppConstants.prefToken: 'test-token',
      AppConstants.prefUser: jsonEncode({
        'id': 5,
        'business_id': '100',
        'username': 'cashier1',
        'email': 'cashier1@example.com',
        'role': 'Staff',
        'status': 'Active',
      }),
    });
    await TerminalService.instance.clearTerminal();
    CashFloatService.instance.isOpen.value = false;
    CashFloatService.instance.currentShift.value = null;
  });

  tearDown(() async {
    TerminalService.instance.client = http.Client();
    CashFloatService.instance.client = http.Client();
    await TerminalService.instance.clearTerminal();
  });

  Future<bool Function()> mountPicker(WidgetTester tester) async {
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(1200, 1000);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final mockClient = MockClient((request) async {
      final path = request.url.path;
      if (path.endsWith('/api/terminals')) {
        return http.Response(jsonEncode(_terminalsPayload), 200,
            headers: {'content-type': 'application/json'});
      }
      if (path.endsWith('/api/cash-float/status')) {
        return http.Response(jsonEncode(_closedStatusPayload), 200,
            headers: {'content-type': 'application/json'});
      }
      return http.Response('{"success":false}', 404);
    });

    TerminalService.instance.client = mockClient;
    CashFloatService.instance.client = mockClient;

    var navigatedToMain = false;
    await tester.pumpWidget(
      MaterialApp(
        initialRoute: '/terminal',
        routes: {
          '/terminal': (_) => const TerminalSelectionScreen(),
          '/main': (_) {
            navigatedToMain = true;
            return const Scaffold(body: Text('MAIN_SCREEN_SENTINEL'));
          },
        },
      ),
    );
    await tester.pumpAndSettle();

    return () => navigatedToMain;
  }

  testWidgets(
      'Subterminal with closed Cash Register shows dialog and stays on TerminalSelectionScreen after clicking Understood',
      (tester) async {
    final didNavigateToMain = await mountPicker(tester);

    expect(find.text('Select Your Terminal'), findsOneWidget);
    expect(find.text('Waiter Tablet'), findsOneWidget);

    await tester.tap(find.text('Waiter Tablet'));
    await tester.pumpAndSettle();

    expect(find.text('Cash Register Closed'), findsOneWidget);
    expect(find.text('Understood'), findsOneWidget);
    expect(didNavigateToMain(), isFalse);
    expect(find.text('MAIN_SCREEN_SENTINEL'), findsNothing);
    expect(TerminalService.instance.current, isNull);

    // Tapping outside the modal must not dismiss it.
    await tester.tapAt(const Offset(5, 5));
    await tester.pumpAndSettle();
    expect(find.text('Cash Register Closed'), findsOneWidget);

    // Clicking Understood closes the modal and keeps the user on TerminalSelectionScreen.
    await tester.tap(find.text('Understood'));
    await tester.pumpAndSettle();

    expect(find.text('Cash Register Closed'), findsNothing);
    expect(find.byType(TerminalSelectionScreen), findsOneWidget);
    expect(didNavigateToMain(), isFalse);
    expect(find.text('MAIN_SCREEN_SENTINEL'), findsNothing);
    expect(TerminalService.instance.current, isNull);

    // Selecting Subterminal again works because pending selection state was reset.
    await tester.tap(find.text('Waiter Tablet'));
    await tester.pumpAndSettle();
    expect(find.text('Cash Register Closed'), findsOneWidget);
    await tester.tap(find.text('Understood'));
    await tester.pumpAndSettle();
    expect(didNavigateToMain(), isFalse);
  });

  testWidgets(
      'Primary terminal with closed Cash Register blocks entry into /main when Cancel is clicked',
      (tester) async {
    final didNavigateToMain = await mountPicker(tester);

    expect(find.text('Front Counter'), findsOneWidget);

    await tester.tap(find.text('Front Counter'));
    await tester.pumpAndSettle();

    expect(find.text('Open Cash Register'), findsOneWidget);
    expect(find.text('Cancel'), findsOneWidget);
    expect(didNavigateToMain(), isFalse);

    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();

    expect(find.text('Open Cash Register'), findsNothing);
    expect(find.byType(TerminalSelectionScreen), findsOneWidget);
    expect(didNavigateToMain(), isFalse);
    expect(find.text('MAIN_SCREEN_SENTINEL'), findsNothing);
    expect(TerminalService.instance.current, isNull);
    expect(
      find.text('Cash Register must be opened before logging into the POS.'),
      findsOneWidget,
    );
  });
}

