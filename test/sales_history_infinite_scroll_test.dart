import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:flutter_frontend/constants/app_constants.dart';
import 'package:flutter_frontend/models/terminal_model.dart';
import 'package:flutter_frontend/models/user_model.dart';
import 'package:flutter_frontend/screens/sales_history_screen.dart';
import 'package:flutter_frontend/services/cash_float_service.dart';
import 'package:flutter_frontend/services/order_service.dart';
import 'package:flutter_frontend/services/settings_service.dart';
import 'package:flutter_frontend/services/terminal_service.dart';

const _testUser = UserModel(
  id: 1,
  businessId: '100',
  companyName: 'Test Kitchen',
  username: 'Cashier',
  email: 'cashier@test.com',
  phone: '9999999999',
  industry: 'Restaurant',
  role: 'Admin',
);

const _testTerminal = TerminalModel(
  id: 1,
  businessId: '100',
  terminalName: 'POS-1',
  terminalCode: 'POS-1',
  terminalType: 'Primary',
  status: 'Active',
  printReceipt: false,
);

Map<String, dynamic> _makeOrder(int id) {
  final padded = id.toString().padLeft(4, '0');
  return {
    'id': id,
    'business_id': '100',
    'order_number': 'ORD-$padded',
    'order_type': 'QuickSale',
    'order_status': 'Completed',
    'refund_status': 'No Refund',
    'grand_total': 100.0 + id,
    'total_refunded_amount': 0.0,
    'created_at': '2026-12-20T${(id ~/ 60).toString().padLeft(2, '0')}:${(id % 60).toString().padLeft(2, '0')}:00Z',
    'items': [],
  };
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  GoogleFonts.config.allowRuntimeFetching = false;

  setUp(() async {
    SharedPreferences.setMockInitialValues({
      AppConstants.prefToken: 'test-token',
      AppConstants.prefUser: jsonEncode(_testUser.toJson()),
      AppConstants.prefTerminal: jsonEncode(_testTerminal.toJson()),
    });
    SettingsService.setMockSqliteDb(null);
    await TerminalService.instance.loadStoredTerminal();
  });

  tearDown(() async {
    OrderService.instance.client = http.Client();
    SettingsService.instance.client = http.Client();
    TerminalService.instance.client = http.Client();
    CashFloatService.instance.client = http.Client();
    await TerminalService.instance.clearTerminal();
  });

  testWidgets(
    'loads 20 orders initially, infinite-scrolls in batches of 20, deduplicates, stops at end, and refreshes cleanly',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 820);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final requestedPages = <String>[];
      var statsCalls = 0;

      final client = MockClient((request) async {
        final path = request.url.path;
        if (path.endsWith('/api/orders/stats')) {
          statsCalls++;
          return http.Response(
            jsonEncode({'success': true, 'stats': {}}),
            200,
          );
        }
        if (path == '/api/orders') {
          final page = int.parse(request.url.queryParameters['page'] ?? '1');
          final limit = int.parse(request.url.queryParameters['limit'] ?? '0');
          final status = request.url.queryParameters['status'] ?? '';
          requestedPages.add('page=$page&limit=$limit&status=$status');

          List<Map<String, dynamic>> batch;
          if (page == 1) {
            batch = List.generate(20, (i) => _makeOrder(i + 1)); // 1..20
          } else if (page == 2) {
            // Intentional duplicate id=20 across page boundary + 19 new (21..39)
            batch = List.generate(20, (i) => _makeOrder(i + 20)); // 20..39
          } else if (page == 3) {
            batch = List.generate(5, (i) => _makeOrder(i + 40)); // 40..44
          } else {
            batch = [];
          }

          return http.Response(
            jsonEncode({
              'success': true,
              'orders': batch,
              'pagination': {
                'page': page,
                'limit': limit,
                'total': 44,
                'totalPages': 3,
              },
            }),
            200,
          );
        }
        return http.Response(jsonEncode({'success': true}), 200);
      });

      OrderService.instance.client = client;
      SettingsService.instance.client = client;
      TerminalService.instance.client = client;
      CashFloatService.instance.client = client;

      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(body: SalesHistoryScreen()),
        ),
      );
      await tester.pumpAndSettle();

      // 1. Initial batch fetches page 1 with limit 20 & status=Completed; no stats call or other cards
      expect(statsCalls, 0);
      expect(requestedPages, ['page=1&limit=20&status=Completed']);
      expect(find.text('Completed'), findsOneWidget);
      expect(find.text('44'), findsOneWidget);
      expect(find.text('All Orders'), findsNothing);
      expect(find.text('Pending'), findsNothing);
      expect(find.text('Canceled'), findsNothing);
      expect(find.byIcon(Icons.chevron_left_rounded), findsNothing);
      expect(find.byIcon(Icons.chevron_right_rounded), findsNothing);
      expect(find.text('#ORD-0001'), findsOneWidget);

      final scrollFinder = find.byType(CustomScrollView);
      final scrollable = tester.state<ScrollableState>(
        find.descendant(of: scrollFinder, matching: find.byType(Scrollable)),
      );

      // 2. Scroll to bottom → fetches page 2 (with duplicate #ORD-0020)
      scrollable.position.jumpTo(scrollable.position.maxScrollExtent);
      await tester.pumpAndSettle();

      expect(requestedPages, [
        'page=1&limit=20&status=Completed',
        'page=2&limit=20&status=Completed',
      ]);

      // Verify #ORD-0020 is not duplicated when scrolled into view
      scrollable.position.jumpTo(0);
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.text('#ORD-0020'),
        300,
        scrollable: find.descendant(
          of: scrollFinder,
          matching: find.byType(Scrollable),
        ),
      );
      expect(find.text('#ORD-0020'), findsOneWidget);

      // 3. Scroll to bottom → fetches final page 3 (5 items: 40..44)
      scrollable.position.jumpTo(scrollable.position.maxScrollExtent);
      await tester.pumpAndSettle();
      // Jump to the newly extended bottom so lazy slivers render the end marker
      scrollable.position.jumpTo(scrollable.position.maxScrollExtent);
      await tester.pumpAndSettle();

      expect(
        requestedPages,
        [
          'page=1&limit=20&status=Completed',
          'page=2&limit=20&status=Completed',
          'page=3&limit=20&status=Completed',
        ],
      );
      expect(find.text('#ORD-0044'), findsOneWidget);
      expect(find.text('All 44 orders loaded'), findsOneWidget);

      // 4. Further scroll at end must NOT trigger page 4
      scrollable.position.jumpTo(scrollable.position.maxScrollExtent);
      await tester.pumpAndSettle();
      expect(requestedPages.length, 3);

      // 5. Refresh resets cleanly to page 1 with limit 20 & status=Completed
      await tester.tap(find.byTooltip('Refresh'));
      await tester.pumpAndSettle();
      expect(
        requestedPages,
        [
          'page=1&limit=20&status=Completed',
          'page=2&limit=20&status=Completed',
          'page=3&limit=20&status=Completed',
          'page=1&limit=20&status=Completed',
        ],
      );
      expect(statsCalls, 0);
      expect(find.text('#ORD-0001'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'preserves loaded orders and retries cleanly when fetching next page fails',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 820);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      var page2Attempts = 0;
      final client = MockClient((request) async {
        final path = request.url.path;
        if (path.endsWith('/api/orders/stats')) {
          return http.Response(
            jsonEncode({
              'success': true,
              'stats': {
                'all': 25,
                'completed': 25,
                'pending': 0,
                'cancelled': 0,
              },
            }),
            200,
          );
        }
        if (path == '/api/orders') {
          final page = int.parse(request.url.queryParameters['page'] ?? '1');
          if (page == 1) {
            return http.Response(
              jsonEncode({
                'success': true,
                'orders': List.generate(20, (i) => _makeOrder(i + 1)),
                'pagination': {
                  'page': 1,
                  'limit': 20,
                  'total': 25,
                  'totalPages': 2,
                },
              }),
              200,
            );
          }
          page2Attempts++;
          if (page2Attempts == 1) {
            return http.Response(
              jsonEncode({'success': false, 'message': 'Temporary timeout'}),
              500,
            );
          }
          return http.Response(
            jsonEncode({
              'success': true,
              'orders': List.generate(5, (i) => _makeOrder(i + 21)),
              'pagination': {
                'page': 2,
                'limit': 20,
                'total': 25,
                'totalPages': 2,
              },
            }),
            200,
          );
        }
        return http.Response(jsonEncode({'success': true}), 200);
      });

      OrderService.instance.client = client;
      SettingsService.instance.client = client;
      TerminalService.instance.client = client;
      CashFloatService.instance.client = client;

      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(body: SalesHistoryScreen()),
        ),
      );
      await tester.pumpAndSettle();

      final scrollFinder = find.byType(CustomScrollView);
      final scrollable = tester.state<ScrollableState>(
        find.descendant(of: scrollFinder, matching: find.byType(Scrollable)),
      );

      // Fail page 2 once
      scrollable.position.jumpTo(scrollable.position.maxScrollExtent);
      await tester.pumpAndSettle();

      expect(page2Attempts, 1);
      expect(find.text('Retry'), findsOneWidget);

      // Scroll jitter while error is shown must not auto-retry
      scrollable.position.jumpTo(scrollable.position.maxScrollExtent - 10);
      await tester.pumpAndSettle();
      expect(page2Attempts, 1);

      // Tap Retry to fetch page 2
      await tester.tap(find.text('Retry'));
      await tester.pumpAndSettle();
      scrollable.position.jumpTo(scrollable.position.maxScrollExtent);
      await tester.pumpAndSettle();

      expect(page2Attempts, 2);
      expect(find.text('#ORD-0025'), findsOneWidget);
      expect(find.text('All 25 orders loaded'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}
