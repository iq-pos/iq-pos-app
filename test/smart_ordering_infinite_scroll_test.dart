import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:flutter_frontend/constants/app_constants.dart';
import 'package:flutter_frontend/screens/smart_ordering_screen.dart';
import 'package:flutter_frontend/services/cash_float_service.dart';
import 'package:flutter_frontend/services/order_service.dart';

Map<String, dynamic> _makeSmartOrder(
  int id, {
  required String status,
  required String prefix,
  required int minuteOffset,
}) {
  final ts = DateTime.utc(2026, 12, 24, 12, 0).subtract(Duration(minutes: minuteOffset));
  return {
    'id': id,
    'business_id': '100',
    'order_number': '$prefix-${id.toString().padLeft(4, '0')}',
    'order_source': 'Smart Ordering',
    'order_type': 'DineIn',
    'table_name': 'Table ${(id % 10) + 1}',
    'order_status': status,
    'payment_method': status == 'Completed' ? 'Card' : null,
    'grand_total': 100.0 + id,
    'created_at': ts.toIso8601String(),
    'items': [
      {
        'product_id': id,
        'product_name': 'Item $id',
        'quantity': 1,
        'price': 100.0 + id,
      },
    ],
  };
}

http.Response _jsonResp(Map<String, dynamic> body, {int status = 200}) {
  return http.Response(
    jsonEncode(body),
    status,
    headers: {'content-type': 'application/json; charset=utf-8'},
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  GoogleFonts.config.allowRuntimeFetching = false;

  setUp(() async {
    SharedPreferences.setMockInitialValues({
      'user_data': jsonEncode({
        'id': 1,
        'business_id': '100',
        'username': 'admin',
        'email': 'admin@example.com',
      }),
      'token': 'test-token',
      AppConstants.prefToken: 'test-token',
    });
  });

  tearDown(() {
    OrderService.instance.client = http.Client();
    CashFloatService.instance.client = http.Client();
  });

  testWidgets(
    'Ongoing and Completed tabs infinite-scroll independently in batches of 20 with dedupe, ordering, and end stop',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final ongoingReqs = <String>[];
      final completedReqs = <Uri>[];

      final client = MockClient((request) async {
        final path = request.url.path;
        if (path.contains('/api/cash-float/')) {
          return _jsonResp({'success': true, 'shift': null});
        }
        if (path == '/api/orders') {
          final status = request.url.queryParameters['status']?.toLowerCase();
          final page = int.parse(request.url.queryParameters['page'] ?? '1');
          final limit = int.parse(request.url.queryParameters['limit'] ?? '0');

          if (status == 'ongoing') {
            ongoingReqs.add('page=$page&limit=$limit');
            List<Map<String, dynamic>> batch;
            if (page == 1) {
              // 1..20 (newest first: minuteOffset = id)
              batch = List.generate(
                20,
                (i) => _makeSmartOrder(i + 1, status: 'KitchenIn', prefix: 'ONG', minuteOffset: i + 1),
              );
            } else if (page == 2) {
              // Intentional duplicate id=20 across boundary + 21..39
              batch = List.generate(
                20,
                (i) => _makeSmartOrder(i + 20, status: 'KitchenIn', prefix: 'ONG', minuteOffset: i + 20),
              );
            } else if (page == 3) {
              // Final 5 orders: 40..44
              batch = List.generate(
                5,
                (i) => _makeSmartOrder(i + 40, status: 'KitchenIn', prefix: 'ONG', minuteOffset: i + 40),
              );
            } else {
              batch = [];
            }

            return _jsonResp({
              'success': true,
              'orders': batch,
              'pagination': {
                'page': page,
                'limit': limit,
                'total': 44,
                'totalPages': 3,
              },
            });
          }

          if (status == 'completed') {
            completedReqs.add(request.url);
            List<Map<String, dynamic>> batch;
            if (page == 1) {
              batch = List.generate(
                20,
                (i) => _makeSmartOrder(101 + i, status: 'Completed', prefix: 'CMP', minuteOffset: i + 1),
              );
            } else if (page == 2) {
              // Intentional duplicate id=120 + 121..139
              batch = List.generate(
                20,
                (i) => _makeSmartOrder(120 + i, status: 'Completed', prefix: 'CMP', minuteOffset: 20 + i),
              );
            } else if (page == 3) {
              batch = List.generate(
                5,
                (i) => _makeSmartOrder(140 + i, status: 'Completed', prefix: 'CMP', minuteOffset: 40 + i),
              );
            } else {
              batch = [];
            }

            return _jsonResp({
              'success': true,
              'orders': batch,
              'pagination': {
                'page': page,
                'limit': limit,
                'total': 44,
                'totalPages': 3,
              },
            });
          }
        }
        return _jsonResp({'success': true});
      });

      OrderService.instance.client = client;
      CashFloatService.instance.client = client;

      await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: SmartOrderingScreen())),
      );
      await tester.pumpAndSettle();

      // 1. Ongoing tab loads page 1 with limit 20; Completed not fetched yet
      expect(ongoingReqs, ['page=1&limit=20']);
      expect(completedReqs, isEmpty);
      expect(find.text('ONG-0001'), findsOneWidget);

      final ongoingScrollFinder = find.descendant(
        of: find.byKey(const ValueKey('smart_ordering_ongoing_list')),
        matching: find.byType(Scrollable),
      );
      final ongoingScrollable = tester.state<ScrollableState>(ongoingScrollFinder);

      // 2. Scroll Ongoing to bottom → fetches page 2 (contains duplicate id=20)
      ongoingScrollable.position.jumpTo(ongoingScrollable.position.maxScrollExtent);
      await tester.pumpAndSettle();
      expect(ongoingReqs, ['page=1&limit=20', 'page=2&limit=20']);

      // Confirm #ONG-0020 appears exactly once when scrolled into view
      ongoingScrollable.position.jumpTo(0);
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.text('ONG-0020'),
        300,
        scrollable: ongoingScrollFinder,
      );
      expect(find.text('ONG-0020'), findsOneWidget);

      // 3. Scroll Ongoing to bottom → fetches page 3 and stops
      ongoingScrollable.position.jumpTo(ongoingScrollable.position.maxScrollExtent);
      await tester.pumpAndSettle();
      ongoingScrollable.position.jumpTo(ongoingScrollable.position.maxScrollExtent);
      await tester.pumpAndSettle();

      expect(ongoingReqs, ['page=1&limit=20', 'page=2&limit=20', 'page=3&limit=20']);
      expect(find.text('ONG-0044'), findsOneWidget);
      expect(find.text('All 44 ongoing orders loaded'), findsOneWidget);

      // Verify no page 4 request on further scroll
      ongoingScrollable.position.jumpTo(ongoingScrollable.position.maxScrollExtent);
      await tester.pumpAndSettle();
      expect(ongoingReqs.length, 3);

      // 4. Switch to Completed tab — independent infinite scrolling
      await tester.tap(find.byKey(const ValueKey('tab_completed_orders')));
      await tester.pumpAndSettle();

      expect(ongoingReqs.length, 3); // Ongoing untouched
      expect(completedReqs.length, 1);
      expect(completedReqs.first.queryParameters['page'], '1');
      expect(completedReqs.first.queryParameters['limit'], '20');
      expect(find.text('CMP-0101'), findsOneWidget);

      final initialStart = completedReqs.first.queryParameters['start_time'];
      final initialEnd = completedReqs.first.queryParameters['end_time'];

      final completedScrollFinder = find.descendant(
        of: find.byKey(const ValueKey('smart_ordering_completed_list')),
        matching: find.byType(Scrollable),
      );
      final completedScrollable = tester.state<ScrollableState>(completedScrollFinder);

      // Scroll Completed → page 2 (contains duplicate id=120)
      completedScrollable.position.jumpTo(completedScrollable.position.maxScrollExtent);
      await tester.pumpAndSettle();
      expect(completedReqs.length, 2);
      expect(completedReqs[1].queryParameters['page'], '2');
      expect(completedReqs[1].queryParameters['limit'], '20');
      // Same snapshot time window reused across scroll pages
      expect(completedReqs[1].queryParameters['start_time'], initialStart);
      expect(completedReqs[1].queryParameters['end_time'], initialEnd);

      completedScrollable.position.jumpTo(0);
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.text('CMP-0120'),
        300,
        scrollable: completedScrollFinder,
      );
      expect(find.text('CMP-0120'), findsOneWidget);

      // Scroll Completed → page 3 (final 5 items)
      completedScrollable.position.jumpTo(completedScrollable.position.maxScrollExtent);
      await tester.pumpAndSettle();
      completedScrollable.position.jumpTo(completedScrollable.position.maxScrollExtent);
      await tester.pumpAndSettle();

      expect(completedReqs.length, 3);
      expect(completedReqs[2].queryParameters['page'], '3');
      expect(find.text('CMP-0144'), findsOneWidget);
      expect(find.text('All 44 completed orders loaded'), findsOneWidget);

      // Further scroll does NOT fetch page 4
      completedScrollable.position.jumpTo(completedScrollable.position.maxScrollExtent);
      await tester.pumpAndSettle();
      expect(completedReqs.length, 3);

      // 5. Refresh resets only Completed tab back to page 1
      await tester.tap(find.byKey(const ValueKey('smart_ordering_refresh_btn')));
      await tester.pumpAndSettle();
      expect(ongoingReqs.length, 3);
      expect(completedReqs.length, 4);
      expect(completedReqs[3].queryParameters['page'], '1');
      expect(completedReqs[3].queryParameters['limit'], '20');

      // 6. Switching back to Ongoing preserves loaded Ongoing list without wiping
      await tester.tap(find.byKey(const ValueKey('tab_ongoing_orders')));
      await tester.pumpAndSettle();
      expect(ongoingReqs.length, 3);
      expect(find.text('ONG-0001'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Ongoing tab keeps loaded orders and retries cleanly after load-more error',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      var page2Attempts = 0;

      final client = MockClient((request) async {
        if (request.url.path.contains('/api/cash-float/')) {
          return _jsonResp({'success': true, 'shift': null});
        }
        if (request.url.path == '/api/orders') {
          final page = int.parse(request.url.queryParameters['page'] ?? '1');
          if (page == 1) {
            return _jsonResp({
              'success': true,
              'orders': List.generate(
                20,
                (i) => _makeSmartOrder(i + 1, status: 'KitchenIn', prefix: 'ONG', minuteOffset: i + 1),
              ),
              'pagination': {'page': 1, 'limit': 20, 'total': 25, 'totalPages': 2},
            });
          }
          page2Attempts++;
          if (page2Attempts == 1) {
            return _jsonResp({'success': false, 'message': 'Temporary timeout'}, status: 500);
          }
          return _jsonResp({
            'success': true,
            'orders': List.generate(
              5,
              (i) => _makeSmartOrder(21 + i, status: 'KitchenIn', prefix: 'ONG', minuteOffset: 21 + i),
            ),
            'pagination': {'page': 2, 'limit': 20, 'total': 25, 'totalPages': 2},
          });
        }
        return _jsonResp({'success': true});
      });

      OrderService.instance.client = client;
      CashFloatService.instance.client = client;

      await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: SmartOrderingScreen())),
      );
      await tester.pumpAndSettle();

      final scrollFinder = find.descendant(
        of: find.byKey(const ValueKey('smart_ordering_ongoing_list')),
        matching: find.byType(Scrollable),
      );
      final scrollable = tester.state<ScrollableState>(scrollFinder);

      scrollable.position.jumpTo(scrollable.position.maxScrollExtent);
      await tester.pumpAndSettle();

      expect(page2Attempts, 1);
      expect(find.text('Retry'), findsOneWidget);

      // Scroll jitter must not auto-retry while error is displayed
      scrollable.position.jumpTo(scrollable.position.maxScrollExtent - 10);
      await tester.pumpAndSettle();
      expect(page2Attempts, 1);

      await tester.tap(find.text('Retry'));
      await tester.pumpAndSettle();
      scrollable.position.jumpTo(scrollable.position.maxScrollExtent);
      await tester.pumpAndSettle();

      expect(page2Attempts, 2);
      expect(find.text('ONG-0025'), findsOneWidget);
      expect(find.text('All 25 ongoing orders loaded'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}
