import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:flutter_frontend/constants/app_constants.dart';
import 'package:flutter_frontend/models/user_model.dart';
import 'package:flutter_frontend/screens/terminal_selection_screen.dart';
import 'package:flutter_frontend/services/terminal_service.dart';

const _user = UserModel(
  id: 1,
  businessId: '988',
  companyName: 'IQ Bistro',
  username: 'santhosh',
  email: 'santhosh@iq.test',
  phone: '9999999999',
  industry: 'Restaurant',
  role: 'Admin',
);

List<Map<String, dynamic>> _sampleTerminals(int count) => [
  {
    'id': 1,
    'business_id': '988',
    'terminal_name': 'New Terminal',
    'terminal_code': '35252',
    'terminal_type': 'Primary',
    'status': 'Active',
  },
  for (var i = 2; i <= count; i++)
    {
      'id': i,
      'business_id': '988',
      'terminal_name': 'Sub Station $i',
      'terminal_code': '${412410 + i}',
      'terminal_type': 'Sub',
      'status': 'Active',
    },
];

void main() {
  late http.Client originalClient;

  setUp(() {
    originalClient = TerminalService.instance.client;
    SharedPreferences.setMockInitialValues({
      AppConstants.prefToken: 'test-token',
      AppConstants.prefUser: _user.toJsonString(),
    });
  });

  tearDown(() {
    TerminalService.instance.client = originalClient;
  });

  Future<void> mountScreen(
    WidgetTester tester, {
    Size size = const Size(1200, 620),
    int terminalCount = 10,
  }) async {
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = size;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    TerminalService.instance.client = MockClient((req) async {
      if (req.url.path == '/api/terminals') {
        return http.Response(
          jsonEncode({
            'success': true,
            'terminals': _sampleTerminals(terminalCount),
          }),
          200,
        );
      }
      return http.Response('{"success":true}', 200);
    });

    await tester.pumpWidget(
      const MaterialApp(home: TerminalSelectionScreen()),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('keeps header and footer fixed while only the inner terminal list scrolls without a visible scrollbar', (tester) async {
    await mountScreen(tester, size: const Size(1024, 560), terminalCount: 12);

    final headingFinder = find.text('Select Your Terminal');
    final footerFinder = find.text('Signed in as santhosh');
    final signOutFinder = find.text('Sign out');
    final scrollerFinder = find.byKey(const Key('terminal_list_scroll_view'));

    expect(headingFinder, findsOneWidget);
    expect(footerFinder, findsOneWidget);
    expect(signOutFinder, findsOneWidget);
    expect(scrollerFinder, findsOneWidget);
    expect(find.text('Primary'), findsOneWidget);
    expect(find.text('New Terminal'), findsOneWidget);

    // Verify scrollbar is explicitly suppressed in the inner scroll view.
    final scrollConfig = tester.widget<ScrollConfiguration>(
      find
          .ancestor(
            of: scrollerFinder,
            matching: find.byType(ScrollConfiguration),
          )
          .first,
    );
    expect(
      scrollConfig.behavior.buildScrollbar(
        tester.element(scrollerFinder),
        const SizedBox(),
        ScrollableDetails.vertical(),
      ),
      isA<SizedBox>(),
    );

    final headerPosBefore = tester.getTopLeft(headingFinder);
    final footerPosBefore = tester.getTopLeft(footerFinder);
    final firstCardPosBefore = tester.getTopLeft(find.text('New Terminal'));

    // Scroll inner terminal list down cleanly.
    await tester.drag(scrollerFinder, const Offset(0, -320));
    await tester.pumpAndSettle();

    final headerPosAfter = tester.getTopLeft(headingFinder);
    final footerPosAfter = tester.getTopLeft(footerFinder);
    final firstCardPosAfter = tester.getTopLeft(find.text('New Terminal'));

    expect(headerPosAfter, headerPosBefore);
    expect(footerPosAfter, footerPosBefore);
    expect(firstCardPosAfter.dy, lessThan(firstCardPosBefore.dy));
    expect(find.text('Sub Station 12'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('adapts cleanly on compact portrait viewport without overlap', (tester) async {
    await mountScreen(tester, size: const Size(420, 620), terminalCount: 3);

    expect(find.text('Select Your Terminal'), findsOneWidget);
    expect(find.text('New Terminal'), findsOneWidget);
    expect(find.text('Sub Station 2'), findsOneWidget);
    expect(find.text('Sub Station 3'), findsOneWidget);
    expect(find.text('Signed in as santhosh'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
